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
final class PadFFTPage {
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
    @ObservationIgnored private let imageZoom = PaneZoomModel()
    @ObservationIgnored private let transformZoom = PaneZoomModel()
    @ObservationIgnored private var imageHeld: CanvasModel?
    @ObservationIgnored private var transformHeld: CanvasModel?
    /// The box keeps its identity while it changes its place, so the canvas keeps it in hand.
    @ObservationIgnored private var boxID = UUID()
    /// What the finger does to the box, from its first change to the lift, and which finger or Pencil it is.
    @ObservationIgnored private var gesture: FFTBoxGesture?
    @ObservationIgnored private var hand: Int?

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
        letGo()
        findsNext = false
        analysis.release()
    }

    // MARK: The canvases

    /// The canvas over the image, with the region as its one box.
    var imageCanvas: CanvasModel {
        let size = CGSize(width: item.presentation.canvas?.width ?? 1, height: item.presentation.canvas?.height ?? 1)
        if let imageHeld, imageHeld.image == size { return imageHeld }
        let canvas = CanvasModel(image: size, zoom: imageZoom)
        canvas.boxesAreSquare = true
        canvas.onChange = { [weak self] in self?.take($0) }
        imageHeld = canvas
        gesture = nil
        showBox(on: canvas)
        return canvas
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

    /// With a region there, a drag beside it moves the picture as on the Mac; without one it draws it.
    private var boxTool: CanvasShape? { tool == .adjust && analysis.region == nil ? .rectangle : nil }
    private var spotTool: CanvasShape? { tool == .adjust ? .spot : nil }

    /// The canvases show the analysis again. Not while a finger has the box: the canvas is ahead then.
    func refresh() {
        if let imageHeld { showBox(on: imageHeld) }
        if let transformHeld, transformHeld.tool != spotTool { transformHeld.tool = spotTool }
    }

    private func showBox(on canvas: CanvasModel) {
        guard gesture == nil else { return }
        let marks = analysis.region.map { [CanvasMark(id: boxID, shape: .rectangle, points: FFTBoxGesture.box(of: $0))] } ?? []
        if canvas.marks != marks { canvas.marks = marks }
        // Its corners can always be taken hold of.
        if canvas.selection != marks.first?.id { canvas.selection = marks.first?.id }
        if canvas.boxesMoveByInside != (tool == .adjust) { canvas.boxesMoveByInside = tool == .adjust }
        if canvas.tool != boxTool { canvas.tool = boxTool }
    }

    /// The Pencil's double tap or squeeze put the canvas's tool down or took it up: the step's tools are two, so it is the other one.
    func followCanvas() {
        guard let imageHeld, let transformHeld, imageHeld.tool != boxTool || transformHeld.tool != spotTool else { return }
        tool = tool == .adjust ? .pan : .adjust
    }

    func goOn() { notice = nil }

    // MARK: The box

    /// The box under the finger, at each of its places; nil once there is none.
    func follow(_ live: CanvasMark?) {
        guard let live else {
            // Lifted, and `take` has it already; or the system or a second finger took the touch away, and nothing of it stays.
            if gesture != nil { letGo() }
            return
        }
        guard let canvas = imageHeld else { return }
        // The Pencil took the box out of a palm's hold: what the palm did is no step, and the Pencil begins anew.
        if canvas.touch.contact?.id != hand { letGo() }
        hand = canvas.touch.contact?.id
        if gesture == nil {
            let before = canvas.marks.first { $0.id == live.id }
            // A touch that rests has drawn no box yet, and has moved none.
            guard before.map({ $0.bounds != live.bounds }) ?? (live.bounds.width * canvas.geometry.pointsPerPixel >= Self.leastBox) else { return }
            goOn()
            findsNext = false
            gesture = FFTBoxGesture(start: before == nil ? nil : analysis.region, box: live.points)
        }
        propose(live)
    }

    /// In points on screen, as the canvas tells a drag from a tap.
    private static let leastBox: CGFloat = 4

    private func propose(_ box: CanvasMark) {
        guard let gesture, let image, let region = gesture.region(of: box.points, width: image.width, height: image.height),
              region != analysis.region else { return }
        analysis.dragRegion(to: region, undoManager: undoManager)
    }

    private func letGo() {
        guard gesture != nil else { return }
        gesture = nil
        analysis.steps.cancelDrag()
        // The rest of a cancelled drag is ignored until its end, and there is no rest.
        analysis.steps.endDrag()
        refresh()
    }

    /// The canvas has changed the box: a finger lifted, or a key or VoiceOver moved it.
    private func take(_ change: CanvasChange) {
        goOn()
        findsNext = false
        switch change {
        case .added(let box):
            finish(box) { analysis.commitRegion($0, .drawRegion, undoManager: undoManager) }
            boxID = box.id
        case .changed(let old, let box):
            finish(box) { region in
                // A held key is one step.
                if old.bounds.width == box.bounds.width { analysis.nudgeRegion(to: region, undoManager: undoManager) } else {
                    analysis.commitRegion(region, .resizeRegion, undoManager: undoManager)
                }
            }
        case .removed:
            gesture = nil
            analysis.commitRegion(nil, .clearRegion, undoManager: undoManager)
        }
        refresh()
    }

    /// Ends the drag with the box as it was left, or makes the change at once where no drag was seen.
    private func finish(_ box: CanvasMark, commit: (PixelCrop) -> Void) {
        if gesture != nil {
            propose(box)
            gesture = nil
            analysis.steps.endDrag()
        } else if let image, let region = FFTBoxGesture(start: analysis.region, box: box.points).region(of: box.points, width: image.width, height: image.height),
                  region != analysis.region {
            commit(region)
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
