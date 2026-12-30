//
//  PadColumns.swift
//  Role: the Atom Columns step on iPad for one open image: the tool in hand, the canvas a finger works on, what the bottom line says and its verb.
//        The columns, distances and strain are `ColumnAnalysis` (TEMSession), the same as on the Mac.
//

import CoreGraphics
import Foundation
import ImagoCore
import ShellCanvas
import ShellControls
import ShellPad
import TEMCore
import TEMSession

@Observable
final class PadColumns {
    let analysis: ColumnAnalysis
    let canvas: CanvasModel
    /// The window's undo manager, handed in by the room.
    @ObservationIgnored var undoManager: () -> UndoManager? = { nil }
    private let size: (width: Int, height: Int)
    /// The canvas's own names for what it can take hold of: the column selected and the reference.
    @ObservationIgnored private let spot = UUID()
    @ObservationIgnored private let box = UUID()
    private var isPanning = false

    /// `zoom`: the image's, so the picture stays where it is from step to step.
    init(analysis: ColumnAnalysis, width: Int, height: Int, zoom: PaneZoomModel) {
        self.analysis = analysis
        size = (width, height)
        canvas = CanvasModel(image: CGSize(width: width, height: height), zoom: zoom)
        canvas.onChange = { [weak self] in self?.take($0) }
        refresh()
    }

    // MARK: Tools

    /// The tools the view shown has a use for; none where a finger can only move the picture.
    var tools: [PadColumnTool] {
        guard analysis.report != nil, !analysis.showsPreview else { return [] }
        return switch analysis.show {
        case .columns: [.select, .add, .pan]
        case .distances: []
        case .strain: [.reference, .pan]
        }
    }

    var tool: PadColumnTool {
        get {
            guard tools.contains(.pan), !isPanning else { return .pan }
            return switch analysis.tool {
            case .select: analysis.show == .strain ? .pan : .select
            case .add: .add
            case .reference: .reference
            }
        }
        set {
            // Over the strain Pan is what is left when no reference is drawn: it is not kept for the columns.
            isPanning = newValue == .pan && analysis.show == .columns
            switch newValue {
            case .select, .pan: analysis.setTool(.select)
            case .add: analysis.setTool(.add)
            case .reference: analysis.setTool(.reference)
            }
            refresh()
        }
    }

    /// The canvas has changed its tool by itself. It knows shapes only, and Select and Add are both a touch: Select is the one that changes nothing.
    func follow(_ shape: CanvasShape?) {
        guard shape != Self.shape(of: tool) else { return }
        let wanted: PadColumnTool = switch shape {
        case .rectangle: .reference
        case .spot: .select
        default: .pan
        }
        if tools.contains(wanted) { tool = wanted } else { refresh() }
    }

    /// The step is left: a tool that draws or adds is put down.
    func putDown() {
        isPanning = false
        analysis.setTool(.select)
        refresh()
    }

    private static func shape(of tool: PadColumnTool) -> CanvasShape? {
        switch tool {
        case .select, .add: .spot
        case .reference: .rectangle
        case .pan: nil
        }
    }

    // MARK: The canvas

    /// What the canvas holds has to follow the step: the view calls it when one of these changes.
    var shown: Shown { Shown(tool: tool, selected: selected?.id, reference: analysis.reference, show: analysis.show, columns: analysis.report.map(ObjectIdentifier.init)) }

    struct Shown: Equatable {
        let tool: PadColumnTool
        let selected: Int?
        let reference: PixelCrop?
        let show: ColumnAnalysis.Show
        let columns: ObjectIdentifier?
    }

    func refresh() {
        let shape = Self.shape(of: tool)
        if canvas.tool != shape { canvas.tool = shape }
        var marks: [CanvasMark] = []
        if let column = selected {
            // The canvas keeps a finger's reach around its own mark. While that would take the touch meant for a neighbour, or for a column
            // to be added there, it holds none: the ring on the picture says which column is selected, and Settings has Delete.
            guard tool != .add, !isCrowded else { return show([]) }
            let place = ColumnPicture.ellipse(column.column).centre
            marks = [CanvasMark(id: spot, shape: .spot, points: [Self.canvasPoint(x: place.x, y: place.y)])]
        } else if analysis.report != nil, analysis.show == .strain,
                  let region = ParticleRegion.clamped(analysis.reference, width: size.width, height: size.height) {
            let near = CGPoint(x: region.col, y: region.row), far = CGPoint(x: region.col + region.width, y: region.row + region.height)
            marks = [CanvasMark(id: box, shape: .rectangle, points: [near, far])]
        }
        show(marks)
    }

    private func show(_ marks: [CanvasMark]) {
        if canvas.marks != marks { canvas.marks = marks }
        // The reference shows its handles at once: a tap that finds them first would be one more thing to know.
        if canvas.selection != marks.first?.id { canvas.selection = marks.first?.id }
    }

    /// Two columns stand nearer to each other on screen than two fingertips.
    var isCrowded: Bool { (analysis.picture?.spacing ?? 0) * Double(canvas.geometry.pointsPerPixel) < 44 }

    /// The column selected, while the columns are what is shown.
    var selected: FoundColumn? {
        guard analysis.show == .columns, !analysis.showsPreview else { return nil }
        return analysis.selected.flatMap { analysis.report?.column($0) }
    }

    private func take(_ change: CanvasChange) {
        switch change {
        case .added(let mark) where mark.shape == .spot: touch(mark.points[0], adds: tool == .add)
        // Dragged from one column to another: that one is meant.
        case .changed(_, let mark) where mark.shape == .spot: touch(mark.points[0], adds: false)
        case .removed(let mark) where mark.shape == .spot:
            if let id = analysis.selected { analysis.delete(id, undoIn: undoManager()) }
        case .added(let mark), .changed(_, let mark):
            guard mark.shape == .rectangle, mark.points.count == 2 else { break }
            if let region = Self.region(mark.points[0], mark.points[1]) { analysis.setReference(region) }
            tool = .pan
        case .removed(let mark):
            if mark.shape == .rectangle { analysis.setReference(nil) }
        }
        refresh()
    }

    /// The pixels between two corners as the canvas counts them: a box moved by nothing stays the same box. Nil under two pixels either way.
    static func region(_ a: CGPoint, _ b: CGPoint) -> PixelCrop? {
        let left = Int(min(a.x, b.x).rounded()), right = Int(max(a.x, b.x).rounded()), top = Int(min(a.y, b.y).rounded()), bottom = Int(max(a.y, b.y).rounded())
        guard right - left >= 2, bottom - top >= 2 else { return nil }
        return PixelCrop(row: top, col: left, height: bottom - top, width: right - left)
    }

    private func touch(_ point: CGPoint, adds: Bool) {
        let x = point.x - 0.5, y = point.y - 0.5
        guard adds else {
            // Half a finger's target.
            let reach = 22 / max(canvas.geometry.pointsPerPixel, .leastNonzeroMagnitude)
            return analysis.select(analysis.column(near: x, y, within: reach))
        }
        // A touch on a column that is there means that one.
        if let there = analysis.column(near: x, y, within: (analysis.picture?.spacing ?? 0) / 4) { return analysis.select(there) }
        analysis.add(x: x, y: y, undoIn: undoManager())
    }

    /// The canvas counts from the first pixel's corner, the columns from its middle.
    static func canvasPoint(x: Double, y: Double) -> CGPoint { CGPoint(x: x + 0.5, y: y + 0.5) }

    // MARK: The bottom line

    /// What the person did last: the bottom line's word on an export is over then.
    var occasion: Occasion {
        Occasion(settings: analysis.settings, show: analysis.show, kind: analysis.distanceKind, direction: analysis.direction, component: analysis.component,
                 reference: analysis.reference, selected: analysis.selected, edits: analysis.edits, isComputing: analysis.isComputing, tool: tool)
    }

    struct Occasion: Equatable {
        let settings: ColumnSettings
        let show: ColumnAnalysis.Show
        let kind: ColumnDistances.Kind
        let direction: Int
        let component: ColumnStrainMap.Component
        let reference: PixelCrop?
        let selected: Int?
        let edits: [ColumnEdit]
        let isComputing: Bool
        let tool: PadColumnTool
    }

    /// The step's verb; nil while its result is on screen and still that of the settings.
    var verb: PadVerb? {
        if analysis.isComputing { return PadVerb("Stop", isQuiet: true) { [analysis] in analysis.stop() } }
        guard analysis.report == nil || !analysis.isCurrent else { return nil }
        let isUnread = analysis.settings.separation == nil && analysis.preview != nil && analysis.preview?.search == nil
        return PadVerb("Find Columns", disabledReason: isUnread ? "Set the smallest distance first." : nil) { [analysis] in analysis.find() }
    }

    var sentence: PadSentence {
        if analysis.isComputing { return PadSentence(.working(nil), analysis.report == nil ? "Finding the columns\u{2026}" : "Fitting\u{2026}") }
        if let failure = analysis.changeFailure ?? analysis.failure ?? analysis.viewFailure { return .check(failure) }
        guard let report = analysis.report, !analysis.showsPreview else {
            if let words = analysis.words() { return PadSentence(.empty, words.title, detail: words.detail) }
            guard analysis.preview != nil else { return PadSentence(.working(nil), "Reading the image\u{2026}") }
            return PadSentence(.check, "No smallest distance found", detail: "The number of columns is steady at none. Set it in Settings.")
        }
        guard let words = analysis.words() else { return PadSentence(.working(nil), "Measuring\u{2026}") }
        if tool == .add || tool == .reference { return PadSentence(.empty, words.title, detail: tool.pictureTool.instruction) }
        if !analysis.isCurrent { return PadSentence(.check, words.title, detail: "The settings changed since: Find Columns again.") }
        // Every warning is in Settings; here stands the one of a result that needs a look before it is used.
        let needsLook = !ColumnFormat.isSound(report) || !report.scale.isCalibrated
        guard needsLook, let doubt = ColumnFormat.warnings(report).first else {
            return PadSentence(.result, words.title, detail: words.detail.isEmpty ? nil : words.detail)
        }
        return PadSentence(.check, words.title, detail: doubt)
    }

    /// The tray holds a chart or a table: both take its whole height.
    var results: PadResults { analysis.report != nil || analysis.chart != nil ? .filling : .none }
    /// The switch between the three views, and the colours' key, stand over the picture once there are columns.
    var hasSwitch: Bool { analysis.report != nil }
}

nonisolated enum PadColumnTool: String, CaseIterable, Identifiable {
    case select, add, reference, pan

    var id: String { rawValue }

    @MainActor var pictureTool: PictureTool<PadColumnTool> {
        let (title, image, instruction): (String, String, String) = switch self {
        case .select: ("Select", "hand.point.up.left", "Touch a column to select it. Two fingers move the picture.")
        case .add: ("Add", "plus.circle", "Touch a column that was missed: it is fitted there.")
        case .reference: ("Reference", "rectangle.dashed", "Drag a box over a part of the image that is not strained.")
        case .pan: ("Pan", "hand.raised", "Drag to move the picture. Two fingers always zoom.")
        }
        return PictureTool(id: self, title: title, systemImage: image, instruction: instruction, accessibilityIdentifier: "pad.columns.tool.\(rawValue)")
    }
}
