//
//  ImageMeasurements.swift
//  Role: the one owner of the marks on one open file: distances, angles and line profiles, each its
//        points in the image's pixel coordinates (`ImagePoint`: column x, row y, a pixel's centre at integers), a
//        profile's width, and which mark is selected. The numbers are TEMCore's (`ImageMeasurement`, `LineProfile`,
//        gated against the closed form and scikit-image); this owner holds the marks and the profiles computed from
//        them, and the file's session record: the live lineage (one node per mark, from the
//        first mark) and what saving and restoring it need.
//
//        A profile needs the pixels, so it is computed when its mark is made or changed, against the image the caller
//        passes (the file's own `CalibratedImage`, never the display canvas: no contrast setting reaches a number), and
//        again for every profile when the file is read again (`refresh`), in case the file changed on disk.
//
//        THE SESSION RECORD ("Slice B; the core"). Every mutator records: a new mark adds its node, a move
//        or a width change replaces it in place (R3), a removal removes it. Points and widths are clamped here as the
//        room clamps them (the image from −0.5 to W − 0.5; widths 1…25), so the owner never holds a mark the reader would
//        refuse. Nodes are a verbatim record: `refresh` and `restore` never rewrite one. A save is taken here as one
//        Sendable request (`saveRequest`) and written off the main actor (`SessionSave.write`); `didSave` then marks the
//        revision it wrote as saved. A restore (`SessionRestore.restore`, off the main actor) is adopted here in one
//        synchronous step, only into an owner that holds nothing. Not wired to the app yet: the menu, the panel, the
//        bookmark and restoring at a file's first read are the UI slice's.
//

import ImagoCore
import Foundation
import Observation
import TEMCore

/// One mark on an image.
package nonisolated struct ImageMark: Sendable, Equatable, Identifiable {
    package enum Kind: String, Sendable, Equatable, CaseIterable {
        case distance, angle, profile

        /// How many points the kind takes: a segment's two ends; an angle's A, its vertex B, and C.
        package var pointCount: Int { self == .angle ? 3 : 2 }
    }

    package let id: UUID
    package let kind: Kind
    /// `kind.pointCount` points; for an angle the middle one is the vertex.
    package var points: [ImagePoint]
    /// A profile's width in pixels (1 for the other kinds).
    package var width: Int

    package init(id: UUID = UUID(), kind: Kind, points: [ImagePoint], width: Int = 1) {
        precondition(points.count == kind.pointCount, "ImageMark: \(points.count) points for a \(kind)")
        self.id = id
        self.kind = kind
        self.points = points
        self.width = max(1, width)
    }

    /// The mark as the sidecar records it.
    package var sessionMark: SessionMark {
        let kind: SessionMark.Kind = switch self.kind {
        case .distance: .distance
        case .angle: .angle
        case .profile: .profile
        }
        return SessionMark(kind: kind, points: points, width: width)
    }

    /// A drawable mark from a recorded one (a new id: ids are the session's, the node's id is the sidecar's).
    package init(_ mark: SessionMark) {
        let kind: Kind = switch mark.kind {
        case .distance: .distance
        case .angle: .angle
        case .profile: .profile
        }
        self.init(kind: kind, points: mark.points, width: mark.width)
    }
}

@Observable
package final class ImageMeasurements {
    package private(set) var marks: [ImageMark] = []
    /// The selected mark (drawn in the accent colour; its profile is charted).
    package var selection: ImageMark.ID?
    /// The profile of each profile mark, computed from the image's pixels.
    package private(set) var profiles: [ImageMark.ID: LineProfile] = [:]

    /// The widest profile the Width control offers, in pixels (TEMCore's, which the sidecar's reader holds it to).
    package static let maximumWidth = SessionMarks.maximumWidth

    // MARK: The session record

    /// What became of this file's sidecar.
    package enum Sidecar: Equatable, Sendable {
        /// None restored or saved yet.
        case none
        /// Restored when the file was opened.
        case restored
        /// Refused when the file was opened, with the sentence why; saving waits for `replaceRefusedSidecar`.
        case refused(String)
        /// Written by this window.
        case saved
    }

    /// A fact about the marks a reader should see beside them; cleared by a save.
    package enum Note: Equatable, Sendable {
        /// The image's pixels are not the ones the marks were drawn on.
        case pixelsDiffer
        /// The marks were saved for a file of another name.
        case renamed(from: String)
        /// The session file beside the image holds other marks than these, which the app kept.
        case sessionFileDiffers
        /// A restored mark was measured with other scales or units than the file has now.
        case calibrationDiffers
        /// An undo left this many marks out: a part of each lies on rows that are not shown (the databar's).
        case notBroughtBack(Int)

        package var isAboutAnUndo: Bool { if case .notBroughtBack = self { true } else { false } }

        package var sentence: String {
            switch self {
            case .pixelsDiffer: "The image differs from when the marks were drawn."
            case .renamed(let name): "The marks were saved for “\(name)”."
            case .sessionFileDiffers: "The session file beside the image holds other marks."
            case .calibrationDiffers: "The image's calibration differs from when the marks were measured."
            case .notBroughtBack(let count):
                count == 1 ? "1 mark was not brought back: it reaches beyond the picture shown."
                    : "\(count) marks were not brought back: they reach beyond the picture shown."
            }
        }
    }

    package enum RestoreRefusal: Error, Equatable, Sendable {
        /// A restore adopts only into an owner that holds no mark and no node, so it never replaces unsaved work.
        case notEmpty
    }

    /// One node per mark, from the first mark; other kinds and removed nodes a restore kept.
    package private(set) var lineage = SessionLineage() { didSet { lineageBytesMemo = nil } }
    /// The bytes of `lineage`'s canonical JSON, once worked out for it (`.some(nil)`: it cannot be written); let go when it changes.
    /// The Image room's tail reads `recordingRefusal` on every body, a drag's too (#623).
    @ObservationIgnored private var lineageBytesMemo: Int??
    /// How many times the whole lineage was encoded to count its bytes: a test pins that a drag encodes none.
    @ObservationIgnored package private(set) var lineageEncodes = 0
    package private(set) var sidecar = Sidecar.none
    package private(set) var notes: [Note] = []
    /// The app gave back marks it had kept as the file opened.
    package var cameBack: Bool { broughtBack != nil }
    /// Those marks, as they were read.
    private var broughtBack: KeptMarksRestore?
    /// Raised by every change to the lineage; the file is saved when the sidecar holds this revision.
    package private(set) var revision = 0
    package private(set) var savedRevision = 0
    package var isDirty: Bool { revision != savedRevision }

    /// Why a new mark would not be recorded now, or nil: what the tools ask before a gesture. The one place the limits meet
    /// (`mintRefusal`'s: a read-only lineage, 2 000 nodes, every id spent; and the sidecar's byte budget: the smallest node a mark
    /// can record would take the saved text past `SessionSidecarFile.maxTotalTextBytes`). `add` is the exact check.
    package var recordingRefusal: SessionLineage.Refusal? {
        if let refusal = lineage.mintRefusal { return refusal }
        guard let lineageBytes = lineageByteCount else { return .tooLargeToSave(bytes: SessionLineage.maximumJSONBytes, limit: SessionSidecarFile.maxTotalTextBytes) }
        let total = SessionSidecarFile.totalTextBytes(sourceBytes: sourceBytes, lineageBytes: lineageBytes + SessionMarks.smallestNodeBytes)
        return total > SessionSidecarFile.maxTotalTextBytes ? .tooLargeToSave(bytes: total, limit: SessionSidecarFile.maxTotalTextBytes) : nil
    }

    /// The bytes of the source identity a save would write: the opened image's, once known, else a reserve for a typical one.
    private var sourceBytes: Int {
        guard let drawnOn, let text = try? drawnOn.jsonString() else { return Self.sourceReserveBytes }
        return text.utf8.count
    }
    /// What the source identity is assumed to take before the first image identity is known (a 60-character file name, an
    /// object, a shape and the 64-digit fingerprint come to about 250).
    private static let sourceReserveBytes = 512

    private func lineageBytes(_ lineage: SessionLineage) -> Int? {
        lineageEncodes += 1
        // try? OK: a lineage that cannot be written (over the 4 MiB cap) is over the budget; the caller says so.
        return (try? lineage.jsonString())?.utf8.count
    }

    /// The bytes of `lineage`'s canonical JSON (nil: it cannot be written), worked out once per lineage.
    package var lineageByteCount: Int? {
        if let memo = lineageBytesMemo { return memo }
        let bytes = lineageBytes(lineage)
        lineageBytesMemo = .some(bytes)
        return bytes
    }

    /// The headroom under the sidecar budget within which a replaced node's size is trusted without encoding the whole lineage.
    private static let derivedBudgetMargin = 1024

    /// The bytes of `candidate`, `lineage` with node `id` replaced, from the known size and the two nodes' own (`jsonBytes(of:)`); nil
    /// when that cannot be worked out.
    private func replacedBytes(_ candidate: SessionLineage, node id: String) -> Int? {
        guard let current = lineageBytesMemo ?? nil,
              let old = lineage.nodes.first(where: { $0.id == id }), let new = candidate.nodes.first(where: { $0.id == id }),
              let oldBytes = SessionLineage.jsonBytes(of: old), let newBytes = SessionLineage.jsonBytes(of: new) else { return nil }
        return current - oldBytes + newBytes
    }

    /// The refusal for a lineage that, saved, would hold more than a sidecar may, or nil.
    private func budgetRefusal(of candidate: SessionLineage) -> SessionLineage.Refusal? {
        budgetRefusal(bytes: lineageBytes(candidate))
    }

    /// The same for a lineage of `bytes` (nil: it cannot be written).
    private func budgetRefusal(bytes: Int?) -> SessionLineage.Refusal? {
        let limit = SessionSidecarFile.maxTotalTextBytes
        guard let bytes else { return .tooLargeToSave(bytes: SessionLineage.maximumJSONBytes, limit: limit) }
        let total = SessionSidecarFile.totalTextBytes(sourceBytes: sourceBytes, lineageBytes: bytes)
        return total > limit ? .tooLargeToSave(bytes: total, limit: limit) : nil
    }

    /// Why a save would be refused before it is tried, or nil.
    package var savingRefusal: SessionSave.Refusal? {
        if lineage.isReadOnly { return .readOnly(lineage.fileVersion) }
        if case .refused(let reason) = sidecar, !replacing { return .sidecarRefused(reason) }
        return nil
    }

    /// The pixel size set by hand for this file (#1317), recorded as the lineage's `set_scale` node; nil with the file's calibration.
    package private(set) var handScale: HandScale?
    @ObservationIgnored private var scaleNode: String?
    @ObservationIgnored private var nodeIDs: [ImageMark.ID: String] = [:]
    /// The identity of the image the marks were drawn on: set by `noteOpened` while nothing is drawn, a restore or a save.
    @ObservationIgnored private var drawnOn: SessionSourceIdentity?
    /// The object of the image the latest read opened (`noteOpened`), which a mark's node records: an image's own `source`, or
    /// an image stack's (`SessionSourceIdentity.ofStack`), so a mark drawn on any frame is restored with the stack. Nil until a
    /// read names one; a node then records the image's `source`.
    @ObservationIgnored private var openedObject: String?
    /// The lineage the sidecar on disk held when it was restored or last saved; a save checks it is still there.
    @ObservationIgnored private var onDisk: String?
    /// The source attribute the sidecar on disk held then; a save checks it too.
    @ObservationIgnored private var sourceOnDisk: String?
    /// The lineage of the session file that kept marks go on from, while that file is not there or out of reach.
    @ObservationIgnored private var keptBase: String?
    @ObservationIgnored private var replacing = false
    /// The pixels the user chose Save Anyway for after a re-read: a save of exactly those takes the new image.
    @ObservationIgnored private var acceptedPixels: String?
    @ObservationIgnored private let now: @Sendable () -> Date

    /// `now` stamps every node's `recorded` (a test passes its own clock).
    package init(now: @escaping @Sendable () -> Date = { Date() }) {
        self.now = now
    }

    package func mark(_ id: ImageMark.ID?) -> ImageMark? {
        guard let id else { return nil }
        return marks.first { $0.id == id }
    }

    /// The lineage node of mark `id`, or nil (a mark drawn on a read-only lineage has none).
    package func nodeID(of id: ImageMark.ID) -> String? { nodeIDs[id] }

    // MARK: Marks

    /// Adds `mark`, clamped to the image (a profile's width too; another kind's width is not recorded), records its node
    /// and selects it. A lineage that can take no node (full, or a
    /// newer version's) refuses it: the refusal is returned and the mark is not added — except on a read-only lineage,
    /// where marks are drawn and not recorded (its saving is refused).
    @discardableResult
    package func add(_ mark: ImageMark, on image: CalibratedImage) -> SessionLineage.Refusal? {
        guard mark.points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return .notFinite }
        let mark = Self.clamped(mark, to: image)
        let profile = Self.profile(of: mark, on: image)
        if !lineage.isReadOnly {
            do throws(SessionLineage.Refusal) {
                let session = mark.sessionMark
                var candidate = lineage
                let id = try candidate.add(kind: session.kind.rawValue,
                                           parameters: SessionMarks.parameters(of: session, object: openedObject ?? image.source),
                                           results: SessionMarks.results(of: session, x: image.x, y: image.y,
                                                                         samples: profile?.samples.count),
                                           recorded: SessionLineage.milliseconds(now()))
                if let refusal = budgetRefusal(of: candidate) { return refusal }
                lineage = candidate
                nodeIDs[mark.id] = id
                revision += 1
            } catch {
                return error
            }
        }
        marks.append(mark)
        selection = mark.id
        if let profile { profiles[mark.id] = profile }
        noteNotBroughtBack(0)
        return nil
    }

    /// Moves point `index` of mark `id` to `point` (a dragged endpoint), clamped to the image.
    package func move(_ id: ImageMark.ID, point index: Int, to point: ImagePoint, on image: CalibratedImage) {
        guard let i = marks.firstIndex(where: { $0.id == id }), marks[i].points.indices.contains(index) else { return }
        guard point.x.isFinite, point.y.isFinite else { return }
        let point = Self.clamped(point, to: image)
        guard marks[i].points[index] != point else { return }
        let before = marks[i].points[index]
        marks[i].points[index] = point
        if !changed(marks[i], on: image) { marks[i].points[index] = before }
    }

    /// Sets a profile's width (1…`maximumWidth` px).
    package func setWidth(_ id: ImageMark.ID, _ width: Int, on image: CalibratedImage) {
        guard let i = marks.firstIndex(where: { $0.id == id }), marks[i].kind == .profile else { return }
        let clamped = min(max(width, 1), Self.maximumWidth)
        guard marks[i].width != clamped else { return }
        let before = marks[i].width
        marks[i].width = clamped
        if !changed(marks[i], on: image) { marks[i].width = before }
    }

    /// Puts back a removed mark (Edit > Undo, #325) with its id, kind, points and width, at `index` in the list (the end when past it), as `add`
    /// records it: a new node, since the removed one stays dated in the lineage. A refusal is `add`'s, and the mark is then not back.
    @discardableResult
    package func restore(_ mark: ImageMark, at index: Int, on image: CalibratedImage) -> SessionLineage.Refusal? {
        guard !marks.contains(where: { $0.id == mark.id }) else { return nil }
        if let refusal = add(mark, on: image) { return refusal }
        if let from = marks.lastIndex(where: { $0.id == mark.id }) {
            let to = min(max(index, 0), marks.count - 1)
            if from != to { marks.insert(marks.remove(at: from), at: to) }
        }
        return nil
    }

    package func remove(_ id: ImageMark.ID) {
        if let node = nodeIDs.removeValue(forKey: id) {
            lineage.remove(id: node, at: SessionLineage.milliseconds(now()))
            revision += 1
        }
        marks.removeAll { $0.id == id }
        profiles[id] = nil
        if selection == id { selection = nil }
        noteNotBroughtBack(0)
    }

    /// Removes every mark and its node; nodes of other kinds stay (a cited mark node stays dated, as `remove` keeps it).
    package func removeAll() {
        let at = SessionLineage.milliseconds(now())
        for mark in marks {
            if let node = nodeIDs[mark.id] {
                lineage.remove(id: node, at: at)
                revision += 1
            }
        }
        nodeIDs = [:]
        marks = []
        profiles = [:]
        selection = nil
        noteNotBroughtBack(0)
    }

    // MARK: The scale set by hand

    /// Records `scale` as this file's pixel size: its node replaces an earlier one. The refusal of a lineage that can take no node
    /// is returned and nothing changes, except on a read-only lineage, where the scale holds and is not recorded (as a mark there).
    /// The caller then measures the image with it (`OpenItem.setScale`) and calls `restate`.
    @discardableResult
    package func setScale(_ scale: HandScale, object: String) -> SessionLineage.Refusal? {
        if !lineage.isReadOnly {
            var candidate = lineage
            let at = SessionLineage.milliseconds(now())
            if let scaleNode { candidate.remove(id: scaleNode, at: at) }
            do throws(SessionLineage.Refusal) {
                let id = try candidate.add(kind: HandScale.nodeKind, parameters: scale.parameters(object: openedObject ?? object),
                                           results: scale.results, recorded: at)
                if let refusal = budgetRefusal(of: candidate) { return refusal }
                lineage = candidate
                scaleNode = id
                revision += 1
            } catch {
                return error
            }
        }
        handScale = scale
        return nil
    }

    /// Back to the file's calibration: the scale's node is removed. The caller then calls `restate`.
    package func clearScale() {
        guard handScale != nil else { return }
        if let scaleNode {
            lineage.remove(id: scaleNode, at: SessionLineage.milliseconds(now()))
            revision += 1
        }
        scaleNode = nil
        handScale = nil
    }

    /// Every mark's node and profile again, against `image` with its new axes: the record then states each length in the unit the
    /// room shows it in.
    package func restate(on image: CalibratedImage) {
        for mark in marks { _ = changed(mark, on: image) }
    }

    /// Every profile again, against `image` (the file was read again). The nodes are not touched.
    package func refresh(on image: CalibratedImage) {
        for mark in marks where mark.kind == .profile { profiles[mark.id] = Self.profile(of: mark, on: image) }
    }

    // MARK: What an undo needs

    /// The session whose image the marks are drawn on. `OpenItem` puts a fresh one here when its image goes out of memory; nil where
    /// marks have no item.
    @ObservationIgnored package weak var session: ImageSession?
    /// How many rows the picture has moved down under the marks since it was opened: a databar at the top, put back or left out.
    @ObservationIgnored package private(set) var rowsMoved = 0
    @ObservationIgnored private var waiting: [@MainActor (CalibratedImage) -> Void] = []
    @ObservationIgnored private var isClosed = false

    /// Keeps an undo's step until the image, which is out of memory, is read again. False when it will not be: the file is closed, or the
    /// marks belong to none.
    package func whenRead(_ step: @escaping @MainActor (CalibratedImage) -> Void) -> Bool {
        guard session != nil, !isClosed else { return false }
        waiting.append(step)
        return true
    }

    /// The image was read again: the steps that waited for it run, in their order, each on the image as the one before left it (a scale
    /// gives it other axes).
    package func runWaiting() {
        let steps = waiting
        waiting = []
        for step in steps {
            guard let image = session?.image else { return }
            step(image)
        }
    }

    /// The file closes: nothing waits for its image any more.
    package func close() {
        isClosed = true
        waiting = []
    }

    /// Says how many marks an undo could not bring back; 0 takes the note away, as the next change of a mark or of the picture does.
    package func noteNotBroughtBack(_ count: Int) {
        if let index = notes.firstIndex(where: \.isAboutAnUndo) { notes.remove(at: index) }
        if count > 0 { notes.append(.notBroughtBack(count)) }
    }

    /// `mark`, noted when the picture had moved by `rows`, at its place on the picture as it is now. Nil when a point of it lies on rows
    /// that are not shown: it would come back cut short.
    package func placed(_ mark: ImageMark, since rows: Int, on image: CalibratedImage) -> ImageMark? {
        var mark = mark
        let by = Double(rowsMoved - rows)
        if by != 0 { mark.points = mark.points.map { ImagePoint(x: $0.x, y: $0.y + by) } }
        // A hair of tolerance: a point on the picture's own edge may have moved there and back.
        return mark.points.allSatisfy { abs($0.y - Self.clamped($0, to: image).y) < 1e-6 && abs($0.x - Self.clamped($0, to: image).x) < 1e-6 } ? mark : nil
    }

    /// The picture the marks are drawn on was given its databar back, or left without it (#1315): the marks move `rows` down with
    /// their pixels (a databar at the top moves the picture; one at the bottom moves nothing, 0), and `identity` is now the image
    /// they are drawn on, so nothing says that the image differs and a save describes the picture shown. Marks drawn on other pixels
    /// than `old`'s (a file changed on disk) stay marked as such.
    package func pictureChanged(from old: SessionSourceIdentity?, to identity: SessionSourceIdentity?, shiftedBy rows: Int, on image: CalibratedImage) {
        noteNotBroughtBack(0)
        if rows != 0 {
            rowsMoved += rows
            for i in marks.indices {
                let before = marks[i]
                for k in before.points.indices {
                    marks[i].points[k] = Self.clamped(ImagePoint(x: before.points[k].x, y: before.points[k].y + Double(rows)), to: image)
                }
                if !changed(marks[i], on: image) { marks[i] = before }
            }
        }
        if let identity, drawnOn == nil || drawnOn == old { drawnOn = identity }
    }

    /// The identity of the image a read has just opened (computed off the main actor by the caller). While nothing is
    /// drawn it is the image the marks will be drawn on; a later one with other pixels, while there are marks, notes that
    /// they differ. Its object is the one a mark recorded from now on names (`openedObject`).
    package func noteOpened(_ identity: SessionSourceIdentity) {
        openedObject = identity.object
        guard let drawnOn, !marks.isEmpty || !lineage.nodes.isEmpty else { self.drawnOn = identity; return }
        if drawnOn.pixelSHA256 != identity.pixelSHA256, !lineage.nodes.isEmpty || !marks.isEmpty,
           !notes.contains(.pixelsDiffer) {
            notes.append(.pixelsDiffer)
        }
    }

    // MARK: Save

    /// What a save of this file's marks writes: the opened image's identity and the lineage, every mark node checked with
    /// the restore's own checks. Take it on the main actor; write it with `SessionSave.write` off it; then `didSave`.
    package func saveRequest(opened identity: SessionSourceIdentity) throws(SessionSave.Refusal) -> SessionSave.Request {
        if let refusal = savingRefusal { throw refusal }
        if acceptedPixels != identity.pixelSHA256, let drawnOn, drawnOn.pixelSHA256 != identity.pixelSHA256,
           !marks.isEmpty || !lineage.nodes.isEmpty {
            throw .pixelsChanged
        }
        return try SessionSave.request(identity: identity, lineage: lineage, revision: revision,
                                       expectedOnDisk: onDisk, expectedSource: sourceOnDisk, replacing: replacing)
    }

    /// `request` was written: its revision is saved (a mark changed during the write leaves the file unsaved), the image
    /// it describes is the one the marks are drawn on, and the notes are answered.
    package func didSave(_ request: SessionSave.Request, opened identity: SessionSourceIdentity) {
        savedRevision = request.revision
        broughtBack = nil
        keptBase = nil
        onDisk = request.lineage
        sourceOnDisk = request.source
        replacing = false
        acceptedPixels = nil
        sidecar = .saved
        drawnOn = identity
        notes = []
    }

    /// The user chose to replace the sidecar on disk (one refused when the file was opened, or one this window never
    /// read): the next save writes over it.
    package func replaceRefusedSidecar() {
        replacing = true
    }

    /// The user chose Save Anyway after a re-read with other pixels: a save of `identity`'s pixels writes the marks
    /// against them; a read of yet other pixels is refused again.
    package func acceptNewPixels(_ identity: SessionSourceIdentity) {
        acceptedPixels = identity.pixelSHA256
    }

    // MARK: Restore

    /// Adopts a restore of this file's sidecar, whole and at once: the lineage as read, the marks it draws (each
    /// profile measured again on `image`'s own pixels), the notes the verdict and the calibration call for. Refused,
    /// changing nothing, unless the owner holds no mark and no node.
    package func restore(_ restored: SessionRestore.Restored, opened identity: SessionSourceIdentity,
                         on image: CalibratedImage) throws(RestoreRefusal) {
        guard marks.isEmpty, lineage.nodes.isEmpty, lineage.nextID == 1, !lineage.isReadOnly else { throw .notEmpty }
        var newMarks: [ImageMark] = []
        var newIDs: [ImageMark.ID: String] = [:]
        var newProfiles: [ImageMark.ID: LineProfile] = [:]
        for entry in restored.marks {
            let mark = ImageMark(entry.mark)
            newMarks.append(mark)
            newIDs[mark.id] = entry.nodeID
            if let profile = Self.profile(of: mark, on: image) { newProfiles[mark.id] = profile }
        }
        var newNotes: [Note] = []
        switch restored.verdict {
        case .adoptPixelsDiffer: newNotes.append(.pixelsDiffer)
        case .adoptRenamed(let name): newNotes.append(.renamed(from: name))
        case .adopt, .refuse: break
        }
        if restored.calibrationDiffers { newNotes.append(.calibrationDiffers) }

        let scale = HandScale.latest(in: restored.lineage, object: identity.object)
        handScale = scale?.scale
        scaleNode = scale?.id
        lineage = restored.lineage
        marks = newMarks
        nodeIDs = newIDs
        profiles = newProfiles
        selection = nil
        notes = newNotes
        sidecar = .restored
        onDisk = restored.lineageText
        sourceOnDisk = restored.sourceText
        drawnOn = identity
        replacing = false
        savedRevision = revision
    }

    /// Adopts marks the app kept, by `restore`'s rules: they are not in the session file, so the file is unsaved. A save goes on from the session
    /// file beside the image only when it is the one they were made on.
    package func restore(_ kept: KeptMarksRestore, opened identity: SessionSourceIdentity,
                         on image: CalibratedImage) throws(RestoreRefusal) {
        try restore(kept.restored, opened: identity, on: image)
        // Found by the file's contents: another name is no news.
        notes.removeAll { if case .renamed = $0 { true } else { false } }
        if case .adoptPixelsDiffer = kept.restored.verdict { drawnOn = kept.identity }
        revision += 1
        broughtBack = kept
        sidecar = .none
        onDisk = nil
        sourceOnDisk = nil
        keptBase = kept.base
        take(kept.beside)
    }

    /// What is beside the image, for marks that are not the session file's. They stay as they are.
    func take(_ beside: KeptMarksRestore.Beside) {
        switch beside {
        case .nothing, .needsAccess: break
        case .same(let lineage, let source):
            sidecar = .restored
            onDisk = lineage
            sourceOnDisk = source
        case .other:
            sidecar = .none
            if !notes.contains(.sessionFileDiffers) { notes.append(.sessionFileDiffers) }
        case .refused(let why): sidecar = .refused(why)
        }
    }

    /// Whether the session file beside the image has marks to go back to: marks here were changed, and it was restored, saved, or holds others.
    package static func canGoBack(sidecar: Sidecar, notes: [Note], isDirty: Bool) -> Bool {
        isDirty && (sidecar == .restored || sidecar == .saved || notes.contains(.sessionFileDiffers))
    }

    /// The marks and the hand scale for the app to keep; nil when they are saved, or none was ever drawn.
    package var kept: KeptMarks? {
        guard isDirty, !lineage.isReadOnly, let drawnOn else { return nil }
        let base = onDisk ?? keptBase
        return base != nil || !lineage.liveNodes.isEmpty ? KeptMarks(identity: drawnOn, lineage: lineage, base: base) : nil
    }

    /// Whether these marks are the ones `kept` holds.
    package func goesOn(from kept: KeptMarks) -> Bool {
        kept.lineage == lineage && kept.identity.pixelSHA256 == drawnOn?.pixelSHA256
    }

    /// Whether these marks are, or were before the person went on, the ones `kept` holds: the read gave them back. Not when another window
    /// has changed the record since that read.
    package func wereBroughtBack(from kept: KeptMarks) -> Bool {
        guard let broughtBack else { return false }
        return kept == KeptMarks(identity: broughtBack.identity, lineage: broughtBack.restored.lineage, base: broughtBack.base)
    }

    /// Whether marks kept now come back with the picture `opened`: they are of its shape, and no newer version's.
    package func canBeKept(for opened: SessionSourceIdentity?) -> Bool {
        guard !lineage.isReadOnly else { return false }
        guard let drawnOn, let opened else { return true }
        return drawnOn.width == opened.width && drawnOn.height == opened.height
    }

    /// Whether the marks are those the app gave back, untouched since.
    package var isAsItCameBack: Bool { cameBack && revision == savedRevision + 1 }

    /// Lets go of every mark, the hand scale and the record, for the session file's in their place.
    func clear() {
        marks = []
        selection = nil
        profiles = [:]
        nodeIDs = [:]
        lineage = SessionLineage()
        handScale = nil
        scaleNode = nil
        notes = []
        sidecar = .none
        broughtBack = nil
        keptBase = nil
        onDisk = nil
        sourceOnDisk = nil
        drawnOn = nil
        replacing = false
        acceptedPixels = nil
        savedRevision = revision
    }

    /// The sidecar beside the file was refused or could not be read when the file was opened: saving waits for the
    /// user's choice to replace it.
    package func sidecarRefused(_ reason: String) {
        sidecar = .refused(reason)
    }

    // MARK: Helpers

    /// Records the change of `mark` in its node (R3). False, changing nothing, when the replaced node would take the saved
    /// text past the budget: the caller puts the mark back.
    private func changed(_ mark: ImageMark, on image: CalibratedImage) -> Bool {
        noteNotBroughtBack(0)
        let profile = Self.profile(of: mark, on: image)
        guard let node = nodeIDs[mark.id] else { profiles[mark.id] = profile; return true }
        let session = mark.sessionMark
        var candidate = lineage
        if candidate.replace(id: node, parameters: SessionMarks.parameters(of: session, object: openedObject ?? image.source),
                             results: SessionMarks.results(of: session, x: image.x, y: image.y,
                                                           samples: profile?.samples.count),
                             recorded: SessionLineage.milliseconds(now())) {
            // A drag sample replaces one node: its size follows from the known size and the two nodes' own, and the whole lineage
            // is encoded only near the budget (#623).
            let derived = replacedBytes(candidate, node: node)
            let limit = SessionSidecarFile.maxTotalTextBytes
            if let derived, SessionSidecarFile.totalTextBytes(sourceBytes: sourceBytes, lineageBytes: derived) + Self.derivedBudgetMargin <= limit {
                lineage = candidate
                lineageBytesMemo = .some(derived)
            } else {
                let bytes = lineageBytes(candidate)
                if budgetRefusal(bytes: bytes) != nil { return false }
                lineage = candidate
                lineageBytesMemo = .some(bytes)
            }
            revision += 1
        }
        profiles[mark.id] = profile
        return true
    }

    /// The samples along a profile mark; nil for another kind.
    package static func profile(of mark: ImageMark, on image: CalibratedImage) -> LineProfile? {
        guard mark.kind == .profile else { return nil }
        return LineProfile.sample(image, from: mark.points[0], to: mark.points[1], width: mark.width)
    }

    private static func clamped(_ point: ImagePoint, to image: CalibratedImage) -> ImagePoint {
        ImagePoint(x: min(max(point.x, -0.5), Double(image.width) - 0.5),
                   y: min(max(point.y, -0.5), Double(image.height) - 0.5))
    }

    private static func clamped(_ mark: ImageMark, to image: CalibratedImage) -> ImageMark {
        ImageMark(id: mark.id, kind: mark.kind, points: mark.points.map { clamped($0, to: image) },
                  width: mark.kind == .profile ? min(max(mark.width, 1), maximumWidth) : mark.width)
    }
}
