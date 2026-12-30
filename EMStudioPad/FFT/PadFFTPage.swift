//
//  PadFFTPage.swift
//  Role: the FFT step of one open image on iPad: the shared `FFTAnalysis` (the Mac's region, transform and spots) with the two canvases a
//        finger works on. The region and the spots are the analysis's; the canvases only show them and say what a touch did. The steps go to
//        the window's undo through the analysis's own recorder.
//

import CoreGraphics
import Foundation
import ImagoCore
import ShellCanvas
import ShellControls
import ShellUndo
import TEMCore
import TEMSession

@Observable
final class PadFFTPage: PadRegionOwner {
    typealias Gesture = FFTBoxGesture

    let item: OpenItem
    var tool = PadFFTTool.adjust {
        didSet {
            guard tool != oldValue else { return }
            goOn()
            refresh()
        }
    }
    /// Why an undo changed nothing; nil once the person goes on.
    private(set) var notice: String?

    /// Find Spots waits for the transform of a box that was typed last.
    private(set) var findsNext = false
    @ObservationIgnored private let window: () -> UndoManager?
    @ObservationIgnored private let transformZoom = PaneZoomModel()
    /// The region as the one box over the image.
    @ObservationIgnored private let box = PadRegionBox<PadFFTPage>(zoom: PaneZoomModel(), isSquare: true)
    @ObservationIgnored private var transformHeld: CanvasModel?
    /// - Parameters:
    ///   - window: The undo manager of the window the step stands in.
    ///   - comeBack: Brings the image and this step on screen: an undo from elsewhere would happen unseen.
    init(item: OpenItem, window: @escaping () -> UndoManager?, comeBack: @escaping () -> Void) {
        self.item = item
        self.window = window
        analysis.steps.onOutcome = { [weak self] _, outcome in
            comeBack()
            self?.notice = outcome.ran ? nil : outcome.sentence
            self?.findsNext = false
            self?.refresh()
        }
    }

    var analysis: FFTAnalysis { item.fft }
    var image: CalibratedImage? { item.session.image }
    var undoManager: UndoManager? { window() }

    // MARK: On screen

    /// What the analysis has to work on; another one when the image is read again, or its databar's switch or its scale changes.
    var shown: FFTAnalysis.Shown? {
        guard let image, let canvas = item.presentation.canvas else { return nil }
        return FFTAnalysis.Shown(image, contentVersion: canvas.contentVersion)
    }

    /// The step is on screen, with these pixels.
    func show() {
        guard let image, let version = shown?.contentVersion else { return }
        analysis.findsSpotsOnOpen = true
        analysis.show(image, contentVersion: version)
        refresh()
    }

    /// The step left the screen: its pictures go, its region and its spots stay.
    func leave() {
        box.letGo()
        findsNext = false
        analysis.release()
    }

    // MARK: The canvases

    /// The canvas over the image, with the region as its one box.
    var imageCanvas: CanvasModel {
        box.canvas(size: CGSize(width: item.presentation.canvas?.width ?? 1, height: item.presentation.canvas?.height ?? 1), of: self)
    }

    /// The canvas over the transform. It holds no marks: the spots are drawn by `PadFFTSpotMarks`, and the tray's list speaks for them.
    var transformCanvas: CanvasModel {
        let size = transform?.size ?? CGSize(width: FFTSpectrumPicture.side, height: FFTSpectrumPicture.side)
        if let transformHeld, transformHeld.image == size { return transformHeld }
        let canvas = CanvasModel(image: size, tool: spotTool, zoom: transformZoom)
        canvas.onChange = { [weak self] in self?.touched($0) }
        transformHeld = canvas
        return canvas
    }

    /// The transform on screen as a picture; nil before the first one.
    var transform: FFTSpectrumPicture? { analysis.spectrum.map(FFTSpectrumPicture.init) }

    private var spotTool: CanvasShape? { tool == .adjust ? .spot : nil }

    /// The canvases show the analysis again. Not while a finger has the box: the canvas is ahead then.
    func refresh() {
        box.show()
        if let transformHeld, transformHeld.tool != spotTool { transformHeld.tool = spotTool }
    }

    /// The Pencil's double tap or squeeze put the canvas's tool down or took it up: the step's tools are two, so it is the other one.
    func followCanvas() {
        guard let canvas = box.canvas, let transformHeld, canvas.tool != box.tool || transformHeld.tool != spotTool else { return }
        tool = tool == .adjust ? .pan : .adjust
    }

    func goOn() { notice = nil }

    // MARK: The box

    var region: PixelCrop? { analysis.region }
    var adjustsBox: Bool { tool == .adjust }
    /// Its corners can always be taken hold of.
    var holdsBox: Bool { true }

    func follow(_ live: CanvasMark?) { box.follow(live) }

    /// A new place for the box: spots waited for were those of the old one.
    func takesBox() {
        goOn()
        findsNext = false
    }

    func drag(to region: PixelCrop) { analysis.dragRegion(to: region, undoManager: undoManager) }

    func endDrag() { analysis.steps.endDrag() }

    func cancelDrag() { analysis.steps.cancelDrag() }

    func commit(_ region: PixelCrop?, _ change: PadRegionChange) {
        switch change {
        case .draw: analysis.commitRegion(region, .drawRegion, undoManager: undoManager)
        case .resize: analysis.commitRegion(region, .resizeRegion, undoManager: undoManager)
        case .clear: analysis.commitRegion(nil, .clearRegion, undoManager: undoManager)
        case .nudge: if let region { analysis.nudgeRegion(to: region, undoManager: undoManager) }
        }
    }

    /// Sets the region from the settings; nil is the whole image.
    func set(_ region: PixelCrop?, _ name: UndoName) {
        goOn()
        findsNext = false
        guard region != analysis.region else { return }
        analysis.commitRegion(region, name, undoManager: undoManager)
        refresh()
    }

    // MARK: Spots

    var spots: [FFTSpot] { analysis.shownSpots }

    var selected: FFTSpot? { spots.first { $0.id == analysis.selection } }

    /// How near a touch selects a spot instead of measuring beside it, in points.
    private static let reach: CGFloat = 14

    private func touched(_ change: CanvasChange) {
        guard case .added(let mark) = change, let canvas = transformHeld else { return }
        canvas.marks = []
        goOn()
        guard let transform, let point = mark.points.first else { return }
        guard analysis.isSpectrumCurrent else {
            notice = "The transform was not ready. Touch the spot again."
            return
        }
        switch transform.touch(at: point, spots: spots, reach: Self.reach / max(canvas.geometry.pointsPerPixel, .leastNonzeroMagnitude)) {
        case .select(let id): analysis.selection = id
        case .measure(let row, let col): analysis.measureSpot(row: row, col: col, undoManager: undoManager)
        }
    }

    func select(_ spot: FFTSpot) {
        goOn()
        analysis.selection = spot.id
    }

    func remove(_ ids: [FFTSpot.ID]) {
        goOn()
        analysis.remove(ids, undoManager: undoManager)
    }

    func findSpots() {
        // A box still being typed is the one to look in, once it is transformed.
        PendingEdits.commitAll()
        goOn()
        findsNext = !analysis.isSpectrumCurrent
        if !findsNext { analysis.findSpots(undoManager: undoManager) }
    }

    /// The transform on screen is the box's again.
    func transformed() {
        guard findsNext else { return }
        findsNext = false
        // Not `findSpots()`: a number begun since then is not finished.
        analysis.findSpots(undoManager: undoManager)
    }
}

/// The step's two tools: with one the finger works on the box and the spots, with the other it moves the pictures.
nonisolated enum PadFFTTool: String, CaseIterable, Identifiable {
    case adjust, pan

    var id: String { rawValue }
}
