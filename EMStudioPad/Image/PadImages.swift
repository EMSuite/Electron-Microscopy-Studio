//
//  PadImages.swift
//  Role: the Image room's state on iPad: the open images (the shared `OpenItems` with the Mac app's reader), the tool in hand, Set Scale
//        while it is open, and why a file did not open.
//

import Foundation
import ImagoCore
import Observation
import ShellCanvas
import ShellControls
import ShellLibrary
import ShellUndo
import SwiftUI
import TEMBase
import TEMCore
import TEMImages
import TEMSession

@Observable
final class PadImages {
    /// Keeps the marks and the hand scale of each image (#1378).
    let work: WorkKeeping
    let items = OpenItems(frameReader: ImageFileReading.readFrame(_:_:), reader: ImageFileReading.read(_:))
    var tool = PadImageTool.pan {
        didSet {
            page?.hold(tool)
            if oldValue != tool { page?.goOn() }
            if oldValue != tool { lastTools.removeAll { $0 == oldValue }; lastTools.insert(oldValue, at: 0) }
        }
    }
    /// Set Scale while it is open: the known length as typed.
    var scaleEntry: ScaleEntry?
    /// The window's undo manager, handed in by the room's view.
    @ObservationIgnored weak var undoManager: UndoManager?
    let undo = UndoAvailability()
    /// Why an image that was open could not be shown again.
    var failure: Failure?

    struct Failure: Equatable {
        let title: String
        var reason: String?

        /// A reader's sentence that starts with the file's name says it once: the title has it.
        init(file: String, _ error: any Error) {
            let words = ErrorDetail.text(error), named = "\(file) is not read: "
            title = "\(file) did not open"
            reason = words.hasPrefix(named) ? String(words.dropFirst(named.count)) : words
        }

        init(_ title: String) { self.title = title }
    }

    /// The tools before the one in hand, the latest first.
    @ObservationIgnored private var lastTools: [PadImageTool] = []
    @ObservationIgnored private var opening: URL?
    @ObservationIgnored private var refusal: (any Error)?
    @ObservationIgnored private var accesses: [OpenItem.ID: LibraryAccess] = [:]
    @ObservationIgnored private var pages: [OpenItem.ID: PadImagePage] = [:]
    @ObservationIgnored private var patterns: [OpenItem.ID: PadPatternPage] = [:]
    /// What the person said a file is, where the file does not say it itself.
    private var saidPattern: [OpenItem.ID: Bool] = [:]

    init(workStore: WorkStore? = .standard()) {
        work = WorkKeeping(store: workStore)
        work.keepMarks(of: items)
        keepPatterns()
        items.onReadFailure = { [weak self] url, error in
            guard let self else { return }
            // The library says what is wrong with a file it opens, in the file's row; an open image that could not be read again has none.
            if url == opening { refusal = error } else { failure = Failure(file: url.lastPathComponent, error) }
        }
        items.onFrameFailure = { [weak self] in self?.failure = Failure($0) }
    }

    // MARK: Diffraction patterns

    /// The rings, spots, centre and scale of a pattern are kept with its file as the Mac keeps them.
    private func keepPatterns() {
        let followMarks = items.onFirstRead, leaveMarks = items.onClose
        items.onFirstRead = { [weak self] item in
            followMarks?(item)
            guard let self, item.keepsWork else { return }
            let restore: (ImageWork, WorkBlobs) -> Task<Void, Never>? = { [weak self, weak item] saved, _ in
                guard let self, let item else { return nil }
                // Work on a pattern was kept with the file: it is one, whatever is deleted from here on.
                if saved.diffraction != nil, saidPattern[item.id] == nil { saidPattern[item.id] = true }
                return item.restore(saved, in: items)
            }
            work.follow(.image(item.id), file: item.url, name: item.session.image?.fileName ?? item.url.lastPathComponent, section: item.workSection,
                        read: { [weak item] in item?.work }, complete: restore, restore: restore)
        }
        items.onClose = { [weak self] item in
            self?.work.leave(.image(item.id))
            leaveMarks?(item)
        }
        items.onDiffractionStep = { [weak self] item, _, _ in
            self?.show(item.id, asPattern: true)
            self?.patterns[item.id]?.stepped()
        }
    }

    /// Whether the file is a diffraction pattern: as the person or the work kept with it said, else as the file says.
    func isPattern(_ item: OpenItem) -> Bool {
        if let said = saidPattern[item.id] { return said }
        guard let image = item.session.image else { return false }
        return DiffractionPatternFile.isPattern(image, metadata: item.session.metadata)
    }

    func setPattern(_ isPattern: Bool, _ item: OpenItem) {
        failure = nil
        scaleEntry = nil
        saidPattern[item.id] = isPattern
    }

    /// The pattern on screen; nil while an image is, or nothing.
    var pattern: PadPatternPage? {
        guard let item = items.selected, isPattern(item), let image = item.session.image else { return nil }
        if let page = patterns[item.id], page.size == CGSize(width: image.width, height: image.height) { return page }
        // The databar's switch has changed the picture's size: the ring in hand starts again on it.
        patterns[item.id]?.forgetSteps()
        let page = PadPatternPage(item: item, image: image, room: self)
        patterns[item.id] = page
        return page
    }

    /// Whether any image has come on screen: until then the window shows the library, with the row of the file on its way.
    var hasPicture: Bool { items.items.contains { $0.presentation.canvas != nil } }

    /// The image on screen; nil before one is open or while the first is read.
    var page: PadImagePage? {
        guard let item = items.selected, item.presentation.canvas != nil else { return nil }
        if let page = pages[item.id] { return page }
        let page = PadImagePage(item: item, room: self)
        page.hold(tool)
        pages[item.id] = page
        return page
    }

    /// Opens the image at `url` and returns once it is on screen; an image that is open already comes back with its marks and its undo.
    /// `access` is kept as long as the image is open: a stack's frames are read long after the opening. After a refusal or Stop the image
    /// that was on screen is there again.
    @discardableResult
    func open(_ url: URL, access: LibraryAccess? = nil) async throws -> OpenItem {
        failure = nil
        scaleEntry = nil
        opening = url
        defer { opening = nil; refusal = nil }
        let before = items.selectedID
        let outcome = items.open(urls: [url])
        guard let id = outcome.opened.first ?? outcome.alreadyOpen.first else { throw CocoaError(.fileReadUnknown) }
        let isNew = !outcome.opened.isEmpty
        await withTaskCancellationHandler {
            await items.settled()
        } onCancel: {
            // Stop in the library: an image still on its way is closed. One that was open stays, and is not read again.
            Task { @MainActor [weak self] in
                if isNew { self?.items.close(id) } else { self?.show(before) }
            }
        }
        if Task.isCancelled || refusal != nil { show(before) }
        try Task.checkCancellation()
        if let refusal { throw refusal }
        guard let item = items.item(id) else { throw CocoaError(.fileReadUnknown) }
        if let access { accesses[id] = access }
        // An image that was open comes back with the tool it was left with.
        page?.hold(tool)
        return item
    }

    /// Brings an open file on screen, in the room a step was undone in: unseen, an undo looks like none.
    func show(_ id: OpenItem.ID?, asPattern: Bool) {
        show(id)
        if let item = items.item(id ?? UUID()), isPattern(item) != asPattern { setPattern(asPattern, item) }
    }

    func show(_ id: OpenItem.ID?) {
        guard let id, id != items.selectedID, items.item(id) != nil else { return }
        scaleEntry = nil
        items.select(id)
        items.restoreSelected()
        page?.hold(tool)
    }

    /// Closes the image: its pixels, its marks, its undo and the access to its file go.
    func close(_ item: OpenItem) {
        failure = nil
        scaleEntry = nil
        pages.removeValue(forKey: item.id)?.forgetSteps()
        patterns.removeValue(forKey: item.id)?.forgetSteps()
        saidPattern[item.id] = nil
        undo.refresh()
        items.close(item.id)
        items.restoreSelected()
        accesses.removeValue(forKey: item.id)?.release()
        page?.hold(tool)
    }

    /// What closing the file loses, in words: it could not be written. Nil where all is kept. Asks the disk.
    func lostWork(of item: OpenItem) -> String? {
        let losesMarks = item.hasWork && work.losesMarks(of: item)
        var losesPattern = false
        if item.keepsWork, item.diffraction.work != nil {
            work.flush(.image(item.id))
            losesPattern = !work.isKeeping(.image(item.id)) || !work.isOnDisk(.image(item.id))
        }
        return switch (losesMarks, losesPattern) {
        case (true, true): "Its marks, rings, spots and scales could not be kept and are lost."
        case (true, false): "Its marks and the scale set by hand could not be kept and are lost."
        case (false, true): "Its rings, spots, centre and scale could not be kept and are lost."
        case (false, false): nil
        }
    }

    /// The canvas has put another tool in the Pencil's hand (its double tap or squeeze): the room takes it over. The canvas knows shapes
    /// only, and Distance and Profile are both a line, so the one used last is meant.
    func followCanvas(_ shape: CanvasShape?) {
        guard page != nil, shape != tool.shape else { return }
        tool = shape == nil ? .pan : lastTools.first { $0.shape == shape } ?? PadImageTool.allCases.first { $0.shape == shape } ?? .pan
    }

    // MARK: Set Scale

    func beginSettingScale() {
        guard let page else { return }
        page.goOn()
        scaleEntry = ScaleEntry(imageUnit: page.image?.x?.unit)
        tool = .distance
        // A distance drawn already is selected, so the line that counts is the one marked on the picture.
        let measurements = page.measurements
        if measurements.mark(measurements.selection)?.kind != .distance, let line = measurements.marks.last(where: { $0.kind == .distance }) {
            measurements.selection = line.id
            page.refresh()
        }
    }

    /// The scale the line and the typed length give; nil while one of them is missing.
    var typedScale: HandScale? {
        guard let scaleEntry, let page else { return nil }
        return SetScaleFormat.scale(pixels: SetScaleFormat.linePixels(page.measurements), entry: scaleEntry)
    }

    func applyScale() {
        guard let page, let scale = typedScale, page.set(scale) else { return }
        UserDefaults.standard.set(scale.unit, forKey: ScaleEntry.unitKey)
        scaleEntry = nil
    }
}

extension PadImageTool {
    var pictureTool: PictureTool<PadImageTool> {
        let (title, image, key, instruction): (String, String, KeyEquivalent, String) = switch self {
        case .pan: ("Pan", "hand.raised", "1", "Drag to move the picture. Two fingers always zoom.")
        case .distance: ("Distance", "ruler", "2", "Drag from one end to the other.")
        case .angle: ("Angle", "angle", "3", "Drag the first arm, then drag the second from its end.")
        case .profile: ("Profile", "chart.xyaxis.line", "4", "Drag a line to see the values along it.")
        case .value: ("Value", "scope", "5", "Touch the picture to read a pixel.")
        }
        return PictureTool(id: self, title: title, systemImage: image, instruction: instruction, shortcut: KeyboardShortcut(key, modifiers: [.command, .control]))
    }
}
