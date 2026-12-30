//
//  PadImagePage.swift
//  Role: one open image on iPad: the shared `OpenItem` (its pixels, scale, marks and display, as on the Mac) with the canvas a finger draws
//        on and the window's undo for it. The marks are the item's; the canvas shows a copy of them, renewed after every step.
//

import CoreGraphics
import Foundation
import ImagoCore
import ShellCanvas
import ShellControls
import ShellUndo
import TEMBase
import TEMCore
import TEMSession

@Observable
final class PadImagePage: Identifiable {
    let item: OpenItem
    @ObservationIgnored private weak var room: PadImages?
    /// The pixel read last with the Value tool, on the picture of that size: the databar's switch moves the pixels under it.
    private var read: (mark: CanvasMark, size: CGSize)?
    /// The place read and the line it was read on.
    private var placeRead: (points: [ImagePoint], at: Double)?
    /// Where on the selected profile the chart is read, from its start (0) to its end (1); nil while it is not. What was read on one line
    /// is not shown on another, nor on the same one moved.
    var profileReading: Double? {
        get { placeRead.flatMap { $0.points == current?.points ? $0.at : nil } }
        set { placeRead = newValue.flatMap { at in current.map { ($0.points, at) } } }
    }
    /// Why the last mark or scale was not taken; nil after a step that was.
    private(set) var refusal: String?
    /// The profiles' widths have their own undo: the values a slider runs through are one step.
    @ObservationIgnored private lazy var widths = UndoRecorder<PadImagePage, ListChange<ProfileWidth>>(
        self, read: { $0.widthsNow() }, write: { page, widths, _ in
            page.knownWidths = widths
            if let image = page.image { return page.put(widths, on: image) }
            // Out of memory: the widths are set as soon as the image is read again.
            _ = page.measurements.whenRead { [weak page] in page?.put(widths, on: $0) }
        })
    /// The width of every profile there was, a deleted one's too: while the image is out of memory, the undo that brings a profile back may
    /// still wait when the undo of its width comes.
    @ObservationIgnored private var knownWidths: [ProfileWidth] = []
    @ObservationIgnored private var held: (size: CGSize, canvas: CanvasModel)?
    @ObservationIgnored private var heldColumns: (size: CGSize, columns: PadColumns)?
    /// The kind the line in hand draws.
    @ObservationIgnored private var tool = PadImageTool.pan
    @ObservationIgnored private let zoom = PaneZoomModel()
    /// The same image in the FFT step.
    @ObservationIgnored private(set) lazy var fft = PadFFTPage(item: item, window: { [weak self] in self?.undoManager }, comeBack: { [weak self] in self?.comeBack(to: .fft) })

    /// The same image in the Particles step, at the place looked at here.
    @ObservationIgnored private(set) lazy var particles = PadParticlesPage(
        item: item, zoom: zoom, window: { [weak self] in self?.undoManager }, comeBack: { [weak self] in self?.comeBack(to: .particles) })

    init(item: OpenItem, room: PadImages) {
        self.item = item
        self.room = room
        widths.onOutcome = { page, _ in page.comeBack(to: .measure) }
    }

    private nonisolated struct ProfileWidth: Identifiable, Equatable {
        let id: ImageMark.ID
        let width: Int
    }

    private func widthsNow() -> [ProfileWidth] {
        guard image != nil else { return knownWidths }
        for mark in measurements.marks where mark.kind == .profile {
            let entry = ProfileWidth(id: mark.id, width: mark.width)
            if let index = knownWidths.firstIndex(where: { $0.id == mark.id }) { knownWidths[index] = entry } else { knownWidths.append(entry) }
        }
        return knownWidths
    }

    private func put(_ widths: [ProfileWidth], on image: CalibratedImage) {
        for entry in widths where measurements.mark(entry.id)?.width != entry.width {
            MarkEdits.setWidth(entry.id, entry.width, on: image, in: measurements)
        }
        // A width the record refused is not the one to go back to.
        _ = widthsNow()
    }

    nonisolated var id: UUID { item.id }

    var measurements: ImageMeasurements { item.measurements }
    var image: CalibratedImage? { item.session.image }

    // MARK: The canvas

    /// The canvas of the picture shown; another one, with the same zoom, when the picture has changed its size (the databar's switch).
    var canvas: CanvasModel {
        let size = self.size
        if let held, held.size == size { return held.canvas }
        let canvas = CanvasModel(image: size, tool: tool.shape, zoom: zoom)
        canvas.onChange = { [weak self] in self?.take($0) }
        held = (size, canvas)
        show(on: canvas)
        return canvas
    }

    /// The Atom Columns step of the picture shown, at the same zoom; another one when the picture has changed its size.
    var columns: PadColumns {
        let size = self.size
        if let heldColumns, heldColumns.size == size { return heldColumns.columns }
        let columns = PadColumns(analysis: item.columns, width: Int(size.width), height: Int(size.height), zoom: zoom)
        columns.undoManager = { [weak self] in self?.undoManager }
        heldColumns = (size, columns)
        return columns
    }

    private var size: CGSize { CGSize(width: item.presentation.canvas?.width ?? 1, height: item.presentation.canvas?.height ?? 1) }

    private var probe: CanvasMark? {
        get { read.flatMap { $0.size == size ? $0.mark : nil } }
        set { read = newValue.map { ($0, size) } }
    }

    func hold(_ tool: PadImageTool) {
        if self.tool != tool { refusal = nil }
        self.tool = tool
        canvas.tool = tool.shape
        if tool != .value, read != nil { read = nil; show(on: canvas) }
    }

    /// The canvas shows the item's marks and its selection again.
    func refresh() { show(on: canvas) }

    private func show(on canvas: CanvasModel) {
        let marks = measurements.marks.map(Self.canvasMark) + (probe.map { [$0] } ?? [])
        if canvas.marks != marks { canvas.marks = marks }
        let selection = measurements.selection ?? probe?.id
        if canvas.selection != selection { canvas.selection = selection }
    }

    /// A touch on the canvas selected another mark, or none.
    func select(_ id: ImageMark.ID?) {
        let id = measurements.mark(id)?.id
        guard measurements.selection != id else { return }
        measurements.selection = id
        goOn()
    }

    /// The person goes on: what the last step or undo said about marks is answered.
    func goOn() {
        refusal = nil
        measurements.noteNotBroughtBack(0)
    }

    // MARK: Steps, each with its undo

    // All steps go to the window's undo manager, so the button, Command Z, three fingers and the menu work on one list. The list holds the
    // steps of every open image; an undo on another one brings that image on screen, or it would happen unseen.
    private var undoManager: UndoManager? { room?.undoManager }

    /// Runs a step that `MarkUndo` or `ScaleUndo` registers.
    private func step(_ body: () -> Void) {
        let marks = measurements.marks, scale = measurements.handScale
        refusal = nil
        body()
        // A mark shows in the Measure step alone, a scale in all of them.
        if measurements.marks != marks { comeBackOnUndo(to: .measure) } else if measurements.handScale != scale { comeBackOnUndo(to: nil) }
        refresh()
    }

    /// Joins the undo of the step just registered.
    private func comeBackOnUndo(to step: PadImageStep?) {
        undoManager?.registerUndo(withTarget: self) { page in
            MainActor.assumeIsolated {
                page.comeBack(to: step)
                page.comeBackOnUndo(to: step)
            }
        }
    }

    /// `step` nil: whichever is in front shows it.
    private func comeBack(to step: PadImageStep?) {
        refusal = nil
        room?.show(id, asPattern: false)
        room?.comeForward()
        if let step { room?.step = step }
        refresh()
    }

    /// The marks and the scale of the session file beside the image in place of those here. Their steps go too: an undo would put marks back
    /// into another record.
    func goBackToSessionFile() async {
        refusal = nil
        let (wentBack, outcome) = await item.goBackToSessionFile()
        guard wentBack else {
            refusal = switch outcome {
            case .none, .needsAccess: "The session file beside the image could not be read. The marks here are unchanged."
            case .restored(let file) where !file.lineage.isReadOnly:
                "The picture or its marks changed while the session file was read. Go back again."
            case .refused, .restored, .kept: "The marks of the session file could not be shown on this picture. The marks here are unchanged."
            }
            return
        }
        forgetSteps()
        knownWidths = []
        room?.undo.refresh()
        refresh()
    }

    /// Takes the steps of the image and its marks off the window's list; those of the FFT and of the particles stay.
    func forgetSteps() {
        widths.forget()
        undoManager?.removeAllActions(withTarget: measurements)
        undoManager?.removeAllActions(withTarget: item)
        undoManager?.removeAllActions(withTarget: self)
    }

    private func take(_ change: CanvasChange) {
        let session = item.session
        switch change {
        case .added(let mark) where mark.shape == .spot:
            goOn()
            probe = mark
        case .added(let mark):
            guard let drawn = Self.imageMark(mark, kind: tool.kind) else { break }
            probe = nil
            step {
                refusal = MarkUndo.add(drawn, in: measurements, session: session, undoManager: undoManager)
                    .map { MarkRefusalText.refused($0, .added) }
            }
        case .changed(_, let mark) where mark.id == probe?.id:
            goOn()
            probe = mark
        case .changed(_, let mark):
            guard let before = measurements.mark(mark.id), let moved = Self.imageMark(mark, kind: before.kind, width: before.width) else { break }
            self.change(to: moved)
        case .removed(let mark) where mark.id == probe?.id:
            probe = nil
        case .removed(let mark):
            remove(mark.id)
        }
        refresh()
    }

    func change(to mark: ImageMark) {
        step {
            let isTaken = MarkUndo.change(to: mark, in: measurements, session: item.session, undoManager: undoManager)
            if !isTaken { refusal = MarkRefusalText.refused(nil, .moved) }
        }
    }

    /// Gives a profile its width. Widths that follow one another within a second are one step of undo.
    func setWidth(_ width: Int, of id: ImageMark.ID) {
        guard let image, let mark = measurements.mark(id), mark.width != width else { return }
        widths.nudge(UndoName("Change Width"), in: undoManager) { page in
            page.refusal = MarkEdits.setWidth(id, width, on: image, in: page.measurements) ? MarkRefusalText.refused(nil, .widthChanged) : nil
        }
        refresh()
    }

    func remove(_ id: ImageMark.ID) { remove([id]) }

    func remove(_ ids: [ImageMark.ID]) {
        step { MarkUndo.remove(ids, in: measurements, session: item.session, undoManager: undoManager) }
    }

    func removeAll() { remove(measurements.marks.map(\.id)) }

    /// Sets the scale by hand; nil takes the file's again. True when it was taken.
    @discardableResult
    func set(_ scale: HandScale?) -> Bool {
        step {
            refusal = ScaleUndo.set(scale, on: item, undoManager: undoManager) { _ in }.map { MarkRefusalText.refused($0, .scaleSet) }
        }
        return refusal == nil
    }

    // MARK: What is read

    /// What to do about a session file with marks or a scale beside the image that are not shown; nil without one.
    var leftOutMarks: String? {
        if item.sidecarNeedsAccess { return "Close the image, then open it from its folder in the library." }
        if case .refused = measurements.sidecar { return "Their session file could not be used. The settings say why." }
        return nil
    }

    /// The profile's ends as the canvas counts them, its start first, while it is selected or drawn.
    var profileEnds: (start: CGPoint, end: CGPoint)? {
        guard let mark = current, mark.kind == .profile, mark.points.count == 2 else { return nil }
        return (PictureCorner.canvasPoint(mark.points[0]), PictureCorner.canvasPoint(mark.points[1]))
    }

    /// The mark in words now: the one under the finger while it is drawn or moved, else the selected one.
    var current: ImageMark? {
        if let live = canvas.touch.live, live.shape != .spot {
            let before = measurements.mark(live.id)
            return Self.imageMark(live, kind: before?.kind ?? tool.kind, width: before?.width ?? 1)
        }
        return measurements.mark(measurements.selection)
    }

    /// The samples along the profile in hand or selected.
    var profile: LineProfile? {
        guard let mark = current, mark.kind == .profile, let image else { return nil }
        return canvas.touch.live == nil ? measurements.profiles[mark.id] : ImageMeasurements.profile(of: mark, on: image)
    }

    /// "x 96, y 412 · 9744": the pixel under the finger, the Pencil or the pointer, or the one read last.
    var reading: String? {
        guard let image, let point = (canvas.touch.isActive ? canvas.focus : nil) ?? probe?.points.first ?? canvas.focus else { return nil }
        return ImageReadout.text(image, at: PictureCorner.pixel(at: point, of: image))
    }

    /// The value beside a mark on the picture.
    func value(of mark: CanvasMark) -> String? {
        if mark.shape == .spot {
            return image.flatMap { ImageReadout.text($0, at: PictureCorner.pixel(at: mark.points[0], of: $0))?.components(separatedBy: " \u{00B7} ").last }
        }
        return words(mark) { MarkFormat.short($0, x: $1.x, y: $1.y) }
    }

    /// What Copy puts on the clipboard.
    func copied(_ mark: CanvasMark) -> String? {
        mark.shape == .spot ? value(of: mark) : words(mark) { MarkFormat.alone($0, x: $1.x, y: $1.y) }
    }

    /// A mark as VoiceOver says it.
    func spoken(_ mark: CanvasMark) -> String {
        if mark.shape == .spot { return "Value, " + (image.flatMap { ImageReadout.text($0, at: PictureCorner.pixel(at: mark.points[0], of: $0)) } ?? "") }
        return words(mark) { MarkFormat.spoken($0, x: $1.x, y: $1.y) } ?? "Mark"
    }

    private func words(_ mark: CanvasMark, _ words: (ImageMark, CalibratedImage) -> String) -> String? {
        guard let image, let measured = Self.imageMark(mark, kind: measurements.mark(mark.id)?.kind ?? tool.kind) else { return nil }
        return words(measured, image)
    }

    // MARK: Canvas marks and image marks

    /// A wide profile shows the strip it averages over.
    private static func canvasMark(_ mark: ImageMark) -> CanvasMark {
        CanvasMark(id: mark.id, shape: mark.kind == .angle ? .angle : .line, points: mark.points.map(PictureCorner.canvasPoint),
                   width: mark.kind == .profile && mark.width > 1 ? CGFloat(mark.width) : nil)
    }

    /// Nil for an angle that has only one arm yet.
    private static func imageMark(_ mark: CanvasMark, kind: ImageMark.Kind?, width: Int = 1) -> ImageMark? {
        guard let kind, mark.points.count == kind.pointCount else { return nil }
        return ImageMark(id: mark.id, kind: kind, points: mark.points.map(PictureCorner.imagePoint), width: width)
    }
}

/// The tools beside the picture.
nonisolated enum PadImageTool: String, CaseIterable, Identifiable {
    case pan, distance, angle, profile, value

    var id: String { rawValue }

    var kind: ImageMark.Kind? {
        switch self {
        case .distance: .distance
        case .angle: .angle
        case .profile: .profile
        case .pan, .value: nil
        }
    }

    var shape: CanvasShape? {
        switch self {
        case .pan: nil
        case .distance, .profile: .line
        case .angle: .angle
        case .value: .spot
        }
    }
}
