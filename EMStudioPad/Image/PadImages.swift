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
    /// Keeps the work on each image, its marks and its hand scale (#1378).
    let work: WorkKeeping
    let items = OpenItems(frameReader: ImageFileReading.readFrame(_:_:), reader: ImageFileReading.read(_:))
    var tool = PadImageTool.pan {
        didSet {
            page?.hold(tool)
            if oldValue != tool { page?.goOn() }
            if oldValue != tool { lastTools.removeAll { $0 == oldValue }; lastTools.insert(oldValue, at: 0) }
        }
    }
    /// What is done with the image on screen.
    var step = PadImageStep.measure {
        didSet {
            guard oldValue != step else { return }
            // The scale is set from a line, which the Measure step draws. Whoever goes elsewhere goes on without it.
            stepBeforeScale = nil
            if step != .measure, scaleEntry != nil { scaleEntry = nil }
            page?.goOn()
            if oldValue == .columns { page?.columns.putDown() }
        }
    }
    /// Set Scale while it is open: the known length as typed.
    var scaleEntry: ScaleEntry? {
        didSet {
            guard scaleEntry == nil, let before = stepBeforeScale else { return }
            step = before
        }
    }
    /// Where Set Scale was asked for, when that was not in the Measure step.
    @ObservationIgnored private var stepBeforeScale: PadImageStep?
    /// The window's undo manager, handed in by the room's view.
    @ObservationIgnored weak var undoManager: UndoManager?
    let undo = UndoAvailability()
    /// Set by the window: brings this room on screen.
    @ObservationIgnored var comeForward: () -> Void = {}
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
    @ObservationIgnored var patterns: [OpenItem.ID: PadPatternPage] = [:]
    /// What the person said a file is, a diffraction pattern or not, where the file does not say it itself.
    var saidPattern: [OpenItem.ID: Bool] = [:]

    init(workStore: WorkStore? = .standard()) {
        work = WorkKeeping(store: workStore)
        // Work on a pattern was kept with the file: it is one, whatever is deleted from here on.
        work.keepWork(of: items) { [weak self] item, saved in
            guard let self, saved.isOnPattern, saidPattern[item.id] == nil else { return }
            saidPattern[item.id] = true
        }
        items.onReadFailure = { [weak self] url, error in
            guard let self else { return }
            // The library says what is wrong with a file it opens, in the file's row; an open image that could not be read again has none.
            if url == opening { refusal = error } else { failure = Failure(file: url.lastPathComponent, error) }
        }
        items.onFrameFailure = { [weak self] in self?.failure = Failure($0) }
        // The window has one undo for all its images and steps: what it changes comes on screen.
        items.onStep = { [weak self] item, model, outcome in
            guard let self else { return }
            let patternStep: PadPatternStep?
            switch model {
            case .diffraction: patternStep = nil
            case .holder: patternStep = .tiltPlan
            case .powder: patternStep = .powder
            case .columns:
                guard outcome.ran else { return }
                show(item.id, asPattern: false)
                comeForward()
                step = .columns
                return
            default: return
            }
            show(item.id, asPattern: true)
            comeForward()
            patterns[item.id]?.stepped(outcome, in: patternStep)
        }
    }

    /// Whether any image has been read: until then the window shows the library, with the row of the file on its way. One whose pixels were given
    /// up for memory still counts: it is read again when it is shown.
    var hasPicture: Bool { items.items.contains { $0.summary != nil } }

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

    func show(_ id: OpenItem.ID?) {
        guard let id, id != items.selectedID, items.item(id) != nil else { return }
        scaleEntry = nil
        items.select(id)
        items.restoreSelected()
        page?.hold(tool)
    }

    /// Deletes the marks kept for the file of `item` that do not fit its picture.
    func deleteKeptMarks(of item: OpenItem) {
        failure = nil
        guard let why = work.deleteKeptMarks(of: item) else { return }
        failure = Failure("The marks kept for \(item.url.lastPathComponent) could not be deleted")
        failure?.reason = why
    }

    /// Closes the image: its pixels, its marks, its undo and the access to its file go.
    func close(_ item: OpenItem) {
        failure = nil
        scaleEntry = nil
        pages.removeValue(forKey: item.id)?.forgetSteps()
        item.fft.steps.forget()
        item.particles.steps.forget()
        forgetPattern(item)
        undo.refresh()
        items.close(item.id)
        items.restoreSelected()
        accesses.removeValue(forKey: item.id)?.release()
        page?.hold(tool)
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
        let before = step
        step = .measure
        stepBeforeScale = before == .measure ? nil : before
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

/// The Image room's steps, in the Mac's order.
nonisolated enum PadImageStep: String, CaseIterable {
    case measure = "Measure", particles = "Particles", columns = "Atom Columns", fft = "FFT"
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
