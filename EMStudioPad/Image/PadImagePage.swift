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
import TEMBase
import TEMCore
import TEMSession

@Observable
final class PadImagePage: Identifiable {
    let item: OpenItem
    @ObservationIgnored let undoManager = UndoManager()
    /// The pixel read last with the Value tool.
    private(set) var probe: CanvasMark?
    /// Why the last mark or scale was not taken; nil after a step that was.
    private(set) var refusal: String?
    /// Counts the steps, so the views that read the undo manager follow it.
    private var steps = 0
    /// The profile before the last step, when that step was its width: the next width replaces the step, so a drag is one undo.
    @ObservationIgnored private var widthBefore: (step: Int, mark: ImageMark)?
    @ObservationIgnored private var held: (size: CGSize, canvas: CanvasModel)?
    /// The kind the line in hand draws.
    @ObservationIgnored private var tool = PadImageTool.pan
    @ObservationIgnored private let zoom = PaneZoomModel()

    init(item: OpenItem) { self.item = item }

    nonisolated var id: UUID { item.id }

    var measurements: ImageMeasurements { item.measurements }
    var image: CalibratedImage? { item.session.image }

    // MARK: The canvas

    /// The canvas of the picture shown; another one, with the same zoom, when the picture has changed its size (the databar's switch).
    var canvas: CanvasModel {
        let size = CGSize(width: item.presentation.canvas?.width ?? 1, height: item.presentation.canvas?.height ?? 1)
        if let held, held.size == size { return held.canvas }
        let canvas = CanvasModel(image: size, tool: tool.shape, zoom: zoom)
        canvas.onChange = { [weak self] in self?.take($0) }
        held = (size, canvas)
        show(on: canvas)
        return canvas
    }

    func hold(_ tool: PadImageTool) {
        self.tool = tool
        canvas.tool = tool.shape
        if tool != .value, probe != nil { probe = nil; show(on: canvas) }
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
        if measurements.selection != id { measurements.selection = id }
    }

    // MARK: Steps, each with its undo

    private func take(_ change: CanvasChange) {
        let session = item.session
        switch change {
        case .added(let mark) where mark.shape == .spot:
            probe = mark
        case .added(let mark):
            guard let drawn = Self.imageMark(mark, kind: tool.kind) else { break }
            probe = nil
            refusal = MarkUndo.add(drawn, in: measurements, session: session, undoManager: undoManager).map { "Not measured: \($0.reason)" }
        case .changed(_, let mark) where mark.id == probe?.id:
            probe = mark
        case .changed(_, let mark):
            guard let before = measurements.mark(mark.id), let moved = Self.imageMark(mark, kind: before.kind, width: before.width) else { break }
            self.change(to: moved)
        case .removed(let mark) where mark.id == probe?.id:
            probe = nil
        case .removed(let mark):
            remove(mark.id)
        }
        done()
    }

    func change(to mark: ImageMark) {
        let isTaken = MarkUndo.change(to: mark, in: measurements, session: item.session, undoManager: undoManager)
        refusal = isTaken ? nil : "Not changed: the image's record takes no more steps."
        done()
    }

    /// Gives a profile its width. One width after the other is one step of undo.
    func setWidth(_ width: Int, of id: ImageMark.ID) {
        guard var mark = measurements.mark(id), mark.width != width else { return }
        let follows = widthBefore.map { $0.step == steps && $0.mark.id == id } ?? false
        let before = follows ? widthBefore?.mark ?? mark : mark
        if follows { undoManager.undo() }
        mark.width = width
        change(to: mark)
        if refusal != nil, follows { undoManager.redo(); refresh() }
        // Back at the width it began with: there is no step of its own left that the next one could replace.
        widthBefore = before.width == width ? nil : (steps, before)
    }

    func remove(_ id: ImageMark.ID) {
        MarkUndo.remove([id], in: measurements, session: item.session, undoManager: undoManager)
        done()
    }

    func removeAll() {
        MarkUndo.remove(measurements.marks.map(\.id), in: measurements, session: item.session, undoManager: undoManager)
        done()
    }

    /// Sets the scale by hand; nil takes the file's again. True when it was taken.
    @discardableResult
    func set(_ scale: HandScale?) -> Bool {
        let refused = ScaleUndo.set(scale, on: item, undoManager: undoManager) { _ in }
        refusal = refused.map { "The scale was not set: \($0.reason)" }
        done()
        return refused == nil
    }

    private func done() {
        steps += 1
        refresh()
    }

    var canUndo: Bool { _ = steps; return undoManager.canUndo }
    var canRedo: Bool { _ = steps; return undoManager.canRedo }
    var undoName: String? { _ = steps; return undoManager.canUndo ? undoManager.undoActionName : nil }
    var redoName: String? { _ = steps; return undoManager.canRedo ? undoManager.redoActionName : nil }
    func undo() { undoManager.undo(); refusal = nil; done() }
    func redo() { undoManager.redo(); refusal = nil; done() }

    // MARK: What is read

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
        return ImageReadout.text(image, at: Self.pixel(point, of: image))
    }

    /// The value beside a mark on the picture.
    func value(of mark: CanvasMark) -> String? {
        if mark.shape == .spot {
            return image.flatMap { ImageReadout.text($0, at: Self.pixel(mark.points[0], of: $0))?.components(separatedBy: " \u{00B7} ").last }
        }
        return words(mark) { MarkFormat.short($0, x: $1.x, y: $1.y) }
    }

    /// A mark as VoiceOver says it.
    func spoken(_ mark: CanvasMark) -> String {
        if mark.shape == .spot { return "Value, " + (image.flatMap { ImageReadout.text($0, at: Self.pixel(mark.points[0], of: $0)) } ?? "") }
        return words(mark) { MarkFormat.spoken($0, x: $1.x, y: $1.y) } ?? "Mark"
    }

    private func words(_ mark: CanvasMark, _ words: (ImageMark, CalibratedImage) -> String) -> String? {
        guard let image, let measured = Self.imageMark(mark, kind: measurements.mark(mark.id)?.kind ?? tool.kind) else { return nil }
        return words(measured, image)
    }

    // MARK: Canvas and image points

    // The canvas counts from the first pixel's corner, the image from its centre: half a pixel lies between them.
    private static func imagePoint(_ point: CGPoint) -> ImagePoint { ImagePoint(x: point.x - 0.5, y: point.y - 0.5) }

    /// The pixel a touch reads. On the picture's own edge, where a finger dragged past it is held, that is the last one.
    private static func pixel(_ point: CGPoint, of image: CalibratedImage) -> ImagePoint {
        let point = imagePoint(point)
        return ImagePoint(x: min(max(point.x, 0), Double(image.width - 1)), y: min(max(point.y, 0), Double(image.height - 1)))
    }

    private static func canvasMark(_ mark: ImageMark) -> CanvasMark {
        CanvasMark(id: mark.id, shape: mark.kind == .angle ? .angle : .line, points: mark.points.map { CGPoint(x: $0.x + 0.5, y: $0.y + 0.5) })
    }

    /// Nil for an angle that has only one arm yet.
    private static func imageMark(_ mark: CanvasMark, kind: ImageMark.Kind?, width: Int = 1) -> ImageMark? {
        guard let kind, mark.points.count == kind.pointCount else { return nil }
        return ImageMark(id: mark.id, kind: kind, points: mark.points.map(imagePoint), width: width)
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
