//
//  MarkKeeping.swift
//  Role: marks and a scale set by hand that are not in the session file are kept by the app (#1378), on the Mac and on iPad, where an app
//        may often not write beside the image. The read of a file gives them back with the picture (`SidecarOutcome.kept`), and
//        `WorkKeeping` follows them, as it does every other work, in a section of their own.
//
//  WHEN BOTH EXIST: the marks kept are not in the session file, whoever wrote that one last. They are shown, and the session
//  file stays as it is until the person saves: a save over a session file that is not the one they go on from asks first. So neither is lost.
//

import Foundation
import TEMCore

/// Where the marks kept for one image are read from.
package nonisolated struct KeptMarksPlace: Sendable {
    package let store: WorkStore
    package let section: String

    package init(store: WorkStore, section: String) { self.store = store; self.section = section }

    /// The marks kept for the file at `url`.
    func read(ofFileAt url: URL) -> KeptMarksRead {
        // The first bytes of a file read with its folder may need the folder's grant, as `WorkKeeping.follow` holds it.
        let folder = FolderGrants.hold(forFolderOf: url)
        defer { folder?.release() }
        guard let key = try? WorkKey(ofFileAt: url) else { return KeptMarksRead() }
        return switch store.load(KeptMarks.self, section: section, of: key) {
        case .found(let kept): KeptMarksRead(marks: kept)
        case .newer: KeptMarksRead(isNewer: true)
        case .none, .unreadable, .unavailable: KeptMarksRead()
        }
    }
}

/// What the app's record of an image's marks held as the file was read.
package nonisolated struct KeptMarksRead: Sendable {
    var marks: KeptMarks?
    var isNewer = false

    /// What of it is not shown on `image`, whose identity is `opened`.
    func left(on opened: SessionSourceIdentity, image: CalibratedImage) -> KeptMarksLeft? {
        if isNewer { return .newerVersion }
        return marks.flatMap { $0.restored(on: opened, x: image.x, y: image.y) == nil ? .otherPicture($0) : nil }
    }
}

/// Marks the app kept for a file and does not show. They stay as they are, and what is drawn on the image now is not kept.
package nonisolated enum KeptMarksLeft: Sendable, Equatable {
    /// They are of a picture of another shape. The person may delete them (`WorkKeeping.deleteKeptMarks`).
    case otherPicture(KeptMarks)
    case newerVersion

    package var sentence: String {
        switch self {
        case .otherPicture:
            "Marks kept for this file earlier do not fit this picture. They stay as they are, and marks drawn now are not kept beside them."
        case .newerVersion:
            "Marks kept for this file by a newer version of \(AppName.display) are not shown. They stay as they are, and marks drawn now are not "
                + "kept beside them."
        }
    }
}

/// Kept marks that are this picture's, with what is beside the image.
package nonisolated struct KeptMarksRestore: Sendable, Equatable {
    package enum Beside: Sendable, Equatable {
        case nothing
        /// The session file the marks go on from: its two texts.
        case same(lineage: String, source: String)
        /// A session file with other marks.
        case other
        case refused(String)
        case needsAccess
    }

    /// The picture the marks were drawn on.
    package let identity: SessionSourceIdentity
    package let restored: SessionRestore.Restored
    /// The session file they go on from, though it may not be the one beside the image now.
    package let base: String?
    package let beside: Beside
}

extension SidecarOutcome {
    /// This, the outcome of the session file, with the marks the app kept for the image; the session file's alone when those are not this
    /// picture's, or say the same. `file` reads what the session file holds, for one that is of another picture of the same image (with its
    /// databar, or without): the marks kept may still go on from it. `turned` is the outcome for that other picture.
    package nonisolated func with(_ kept: KeptMarks?, opened: SessionSourceIdentity, image: CalibratedImage,
                                  turned: () -> SidecarOutcome = { .none }, file: () -> SessionSidecarFile.Contents?) -> SidecarOutcome {
        guard let kept, let restored = kept.restored(on: opened, x: image.x, y: image.y) else { return self }
        let beside: KeptMarksRestore.Beside
        switch self {
        case .none, .kept: beside = .nothing
        case .needsAccess: beside = .needsAccess
        case .refused(let why):
            if let base = kept.base, let held = file(), held.lineage == base, let source = held.source {
                beside = .same(lineage: base, source: source)
            } else if case .restored(let file) = turned(), !file.lineage.isReadOnly {
                beside = .other   // marks to go back to, on that picture
            } else {
                beside = .refused(why)
            }
        case .restored(let file) where file.lineage.isReadOnly:
            // Never written over, nor gone back to: its marks cannot be shown.
            beside = .refused(SessionSave.Refusal.readOnly(file.lineage.fileVersion).reason)
        case .restored(let file):
            if file.lineageText == restored.lineageText { return self }
            beside = file.lineageText == kept.base ? .same(lineage: file.lineageText, source: file.sourceText) : .other
        }
        return .kept(KeptMarksRestore(identity: kept.identity, restored: restored, base: kept.base, beside: beside))
    }
}

extension OpenItem {
    /// The section of the file's record its marks are in: one of its own for each image of a file that holds several.
    package var marksSection: String { "marks" + workSection.dropFirst("image".count) }

    /// Whether marks kept for the file earlier do not fit its picture, for the person to delete.
    package var hasKeptMarksToDelete: Bool { if case .otherPicture = keptMarksLeft { true } else { false } }

    /// Whether Go Back to Session File is offered.
    package var canGoBack: Bool {
        !isSaving && ImageMeasurements.canGoBack(sidecar: measurements.sidecar, notes: measurements.notes, isDirty: measurements.isDirty)
    }

    /// Reads the session file and shows its marks and scale in place of those here, on the picture they were drawn on: with the databar in
    /// it, or without. False, changing nothing, when it has none for this file, or when a mark was drawn or the picture changed meanwhile;
    /// `outcome` says which. The steps on the window's undo are of the marks let go: the caller takes them off.
    package func goBackToSessionFile() async -> (wentBack: Bool, outcome: SidecarOutcome) {
        await databarSettled()
        guard let identity = openedIdentity, let image = session.fileImage else { return (false, .none) }
        let revision = measurements.revision
        let outcome = await sessionFileOutcome(opened: identity, image: image)
        guard case .refused = outcome else { return (isStill(identity, at: revision) && goBack(to: outcome), outcome) }
        let turned = await turnedOutcome()
        guard case .restored(let file) = turned, !file.lineage.isReadOnly else { return (false, outcome) }
        // Picture and marks change in one step, so no mark can be drawn between them. One on the databar does not hold it here: it is let go
        // with the others.
        let answer = Answer()
        await setKeepsDatabar(!keepsDatabar, when: { self.isStill(identity, at: revision) }, then: { answer.wentBack = self.goBack(to: turned) })?.value
        return (answer.wentBack, turned)
    }

    private final class Answer { var wentBack = false }

    /// Whether picture and marks are those that were there when a file began to be read: another frame keeps the identity, a databar turned
    /// does not.
    private func isStill(_ identity: SessionSourceIdentity, at revision: Int) -> Bool {
        openedIdentity == identity && measurements.revision == revision && !isSaving
    }

    /// The session file at `sidecar` became readable under marks that stay: Save then asks before it writes over other marks, and Go Back
    /// shows the file's. `outcome` is what the file is for `image`, already offered to `adopt`. False when it is not a file to save to; when
    /// the picture changed while it was read, it can be chosen again.
    package func meet(_ outcome: SidecarOutcome, at sidecar: URL, identity: SessionSourceIdentity, on image: CalibratedImage) async -> Bool {
        let held = await Self.contents(of: sidecar)
        var other = false
        if case .refused = outcome, case .restored(let file) = await turnedOutcome(at: sidecar) { other = !file.lineage.isReadOnly }
        guard openedIdentity == identity else {
            sidecarNeedsAccess = true
            return false
        }
        let kept = measurements.kept
        var beside: KeptMarksRestore.Beside
        switch outcome.with(kept, opened: identity, image: image, file: { held }) {
        case .kept(let restore): beside = restore.beside
        case .restored(let file) where file.lineage.isReadOnly: beside = .refused(SessionSave.Refusal.readOnly(file.lineage.fileVersion).reason)
        case .restored(let file):
            let isSame = kept?.restored(on: identity, x: image.x, y: image.y)?.lineageText == file.lineageText
            beside = isSame ? .same(lineage: file.lineageText, source: file.sourceText) : .other
        case .refused(let why): beside = .refused(why)
        case .none, .needsAccess: return false
        }
        // Marks of the picture with its databar, or without it: another file than these go on from, and one to go back to.
        if other, case .refused = beside { beside = .other }
        measurements.take(beside)
        return switch beside { case .same, .other: true; case .nothing, .needsAccess, .refused: false }
    }

    @concurrent
    private static func contents(of sidecar: URL) async -> SessionSidecarFile.Contents? { try? SessionSidecarFile.read(url: sidecar) }
}

extension WorkKeeping {
    /// Keeps the work of every image of `items` with its marks and hand scale, for an app that keeps nothing else: iPad. `flush` as
    /// the app goes to the background, which iPadOS may end without another word. `cameBack` hears of the work kept earlier that is given back.
    package func keepWork(of items: OpenItems, cameBack: @escaping (OpenItem, ImageWork) -> Void = { _, _ in }) {
        items.marksStore = { [weak self] _ in self?.store }
        items.onFirstRead = { [weak self, weak items] item in
            guard let self, let items else { return }
            if item.keepsWork { followWork(of: item, in: items, cameBack: cameBack) }
            followMarks(of: item)
        }
        items.onReread = { [weak self] in self?.followMarksAgain(of: $0) }
        items.onClose = { [weak self] in
            self?.leave(.image($0.id))
            self?.leaveMarks(of: $0)
        }
    }

    /// Keeps the rooms' work on `item`, whose first read has just answered, and gives back what was kept. Also what comes later than the
    /// person's first click is brought back: each room they have begun in keeps theirs.
    package func followWork(of item: OpenItem, in items: OpenItems, cameBack: @escaping (OpenItem, ImageWork) -> Void = { _, _ in }) {
        let restore: (ImageWork, WorkBlobs) -> Task<Void, Never>? = { [weak item, weak items] saved, _ in
            guard let item, let items else { return nil }
            cameBack(item, saved)
            return item.restore(saved, in: items)
        }
        follow(.image(item.id), file: item.url, name: item.session.image?.fileName ?? item.url.lastPathComponent, section: item.workSection,
               read: { [weak item] in item?.work }, complete: restore, restore: restore)
    }

    /// Keeps the marks and the hand scale of `item`, whose first read has just answered. Marks kept earlier that are not this picture's are
    /// left as they are, and those drawn now are then not kept (`keepsMarks`).
    package func followMarks(of item: OpenItem) {
        guard item.keepsWork, item.keptMarksLeft == nil else { return }
        // A record the read did not see (written or changed by another window meanwhile, or out of its reach) is not this window's to change.
        followMarks(of: item) { [weak item] in item?.measurements.wereBroughtBack(from: $0) ?? false || item?.measurements.goesOn(from: $0) ?? false }
    }

    /// The file of `item` was read again. When it was written anew meanwhile, the marks are kept for the file as it is now; those kept for
    /// it already, from another window or another day, are left as they are.
    package func followMarksAgain(of item: OpenItem) {
        guard keeps(.marks(item.id)), !isSameFile(.marks(item.id)) else { return }
        // Marks that do not fit the new picture would stand in the way of its own: they stay with the old contents, and the close asks.
        guard item.measurements.canBeKept(for: item.openedIdentity) else { return leaveMarks(of: item) }
        followMarks(of: item) { [weak item] in item?.measurements.goesOn(from: $0) ?? false }
    }

    /// Whether closing `item` now loses the rooms' work on it, which is written first.
    package func losesWork(of item: OpenItem) -> Bool {
        flush(.image(item.id))
        return workFailure(of: item) != nil
    }

    /// Why the rooms' work on `item` could not be written; nil where none was done, or it was cleared since.
    package func workFailure(of item: OpenItem) -> String? {
        failures[.image(item.id)].flatMap { item.hasWorkToClear ? $0.why : nil }
    }

    private func followMarks(of item: OpenItem, follows: @escaping (KeptMarks) -> Bool) {
        follow(.marks(item.id), file: item.url, name: item.session.image?.fileName ?? item.url.lastPathComponent, section: item.marksSection,
               announces: false, yields: true, follows: follows, read: { [weak item] in item?.measurements.kept },
               joined: { own, saved in follows(saved) ? own : nil }, restore: { _, _ in nil })
    }

    package func leaveMarks(of item: OpenItem) { leave(.marks(item.id)) }

    /// Deletes the marks kept for the file of `item` that do not fit its picture, as the person asked; those drawn on it are kept from then on.
    /// Marks another window has put in the record since are not deleted. Answers why it could not be done; nil when it was.
    @discardableResult
    package func deleteKeptMarks(of item: OpenItem) -> String? {
        guard case .otherPicture(let kept) = item.keptMarksLeft, let store else { return nil }
        let releaseFolder = holdFolder?(item.url)
        defer { releaseFolder?() }
        do {
            let key = try WorkKey(ofFileAt: item.url)
            try store.remove(section: item.marksSection, of: key, order: WorkStore.nextOrder(), claim: WorkClaim(from: kept, yields: true))
        } catch {
            return store.why(error)
        }
        item.keptMarksLeft = nil
        followMarks(of: item)
        return nil
    }

    /// Whether the marks of `item` that are not in its session file come back when the file opens again, as far as is known without a look
    /// at the disk: what the room says. Marks that came back and were not touched since are in their record,
    /// unless another copy of the file has put its own there.
    package func keepsMarks(of item: OpenItem) -> Bool {
        let isKeeping = isKeeping(.marks(item.id))   // read whatever the rest says: a view follows it
        let isInRecord = keeps(.marks(item.id)) && !hasFailed(.marks(item.id)) && item.measurements.isAsItCameBack
        return item.measurements.canBeKept(for: item.openedIdentity) && (isKeeping || isInRecord)
    }

    /// Whether closing `item` now loses marks or a scale set by hand: they are not in its session file, and not in the app's record of the
    /// file either. Writes what is not written yet, and looks at the disk: the file may have been changed, or a second copy of it, open at
    /// the same time, have marks of its own in the record.
    package func losesMarks(of item: OpenItem) -> Bool {
        guard item.measurements.isDirty else { return false }
        flush(.marks(item.id))
        return !keepsMarks(of: item) || !isOnDisk(.marks(item.id))
    }
}
