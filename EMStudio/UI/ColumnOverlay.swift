//
//  ColumnOverlay.swift
//  Role: the Atom Columns step on the picture: the points a search starts from, the fitted columns, the distances and the strain as coloured
//        marks over the dimmed image, the column selected and the reference, and the presses that select, add and draw. What is drawn and in
//        which colour is `ColumnPicture` (TEMCore); this file maps it through the pane's own transform (`MarkGeometry`), so a mark keeps its
//        stroke at any zoom and cannot slip from the image.
//

import ImagoCore
import ShellControls
import ShellMetal
import SwiftUI
import TEMCore
import TEMSession

struct ColumnOverlay: View {
    let analysis: ColumnAnalysis
    let geometry: MarkGeometry
    /// The image's (`ColumnImage.generation`): another image has other points under the same settings.
    let generation: Int
    @Environment(\.undoManager) private var undoManager
    @State private var memo = ColumnPathMemo()
    @State private var presses = RepeatedPress()

    private struct PreviewKey: Equatable { var settings: ColumnSettings; var generation: Int; var drops: Int }

    var body: some View {
        ZStack {
            marks
            reference
            hand
        }
        // Here and not in the inspector, which may be closed. A moving slider asks once it rests; the first look needs no wait.
        .task(id: PreviewKey(settings: analysis.settings, generation: generation, drops: analysis.previewDrops)) {
            if analysis.preview != nil { try? await Task.sleep(for: .milliseconds(120)) }
            if !Task.isCancelled { analysis.updatePreview() }
        }
        .pictureMarks()
        .accessibilityHidden(true)   // the table lists every column, and the line above the picture says the result
    }

    private var marks: some View {
        let paths = analysis.picture.map { memo.paths($0) }
        let selected = analysis.showsPreview || analysis.show != .columns ? nil : analysis.selected.flatMap { analysis.report?.column($0) }
        // The columns of settings that moved on since: still there, and quiet.
        let opacity = analysis.showsPreview || analysis.isCurrent ? 1.0 : 0.4
        let geometry = geometry
        return Canvas { context, _ in
            guard let paths else { return }
            Self.draw(paths, in: &context, geometry: geometry, opacity: opacity)
            if let selected { Self.draw(selected, in: &context, geometry: geometry) }
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder private var reference: some View {
        if analysis.show == .strain, analysis.report != nil,
           let region = ParticleRegion.clamped(analysis.reference, width: geometry.imageWidth, height: geometry.imageHeight) {
            let box = ParticleRegionOverlay.rect(of: region, in: geometry)
            Canvas { context, _ in
                context.strokeOnPicture(Path(box), with: MarkInk.measure.color, width: PictureLook.selectedMarkWidth)
            }
            .allowsHitTesting(false)
            .overlay(alignment: .topLeading) {
                // In the part of the box that is in sight, where that has room: elsewhere the words would name columns that are not in it.
                let seen = box.intersection(CGRect(origin: .zero, size: geometry.transform.paneSize))
                if seen.width > 130, seen.height > 32 {
                    Text(verbatim: "Reference, 0" + (analysis.component == .rotation ? "°" : " %")).foregroundStyle(MarkInk.measure.color)
                        .pictureLabelPlate()
                        .fixedSize()
                        .offset(x: seen.minX + 6, y: seen.minY + 6)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    /// The presses. With Select in hand a drag goes on to the pane, which moves the picture.
    @ViewBuilder private var hand: some View {
        switch analysis.tool {
        case .select:
            if analysis.report != nil, analysis.show == .columns, !analysis.showsPreview {
                Color.clear.contentShape(Rectangle())
                    .simultaneousGesture(SpatialTapGesture().onEnded { select(at: $0.location) })
            }
        case .add:
            Color.clear.contentShape(Rectangle())
                .simultaneousGesture(SpatialTapGesture().onEnded { add(at: $0.location) })
                .pointerStyle(.rectSelection)
        case .reference:
            ColumnReferenceDrag(analysis: analysis, geometry: geometry)
        }
    }

    private func select(at place: CGPoint) {
        let point = geometry.imagePoint(atPanePoint: place)
        analysis.select(analysis.column(near: point.x, point.y, within: ColumnPicture.reach / Double(geometry.pointsPerPixel)))
    }

    private func add(at place: CGPoint) {
        if presses.isRepeat(x: place.x, y: place.y) { return }
        let point = geometry.imagePoint(atPanePoint: place)
        // A press on a column that is there means that one.
        if let there = analysis.column(near: point.x, point.y, within: (analysis.picture?.spacing ?? 0) / 4) { return analysis.select(there) }
        analysis.add(x: point.x, y: point.y, undoIn: undoManager)
    }

    // MARK: Drawing

    /// The shades of the diverging map, as `Colorbar` shows them.
    private static let shades: [Color] = {
        let table = Colormaps.lutRGBA(.rdbu, count: ColumnPicture.shades)
        return (0..<ColumnPicture.shades).map { index in
            let red = Double(table[4 * index]) / 255, green = Double(table[4 * index + 1]) / 255, blue = Double(table[4 * index + 2]) / 255
            return Color(.sRGB, red: red, green: green, blue: blue)
        }
    }()

    static func draw(_ paths: ColumnPathMemo.Paths, in context: inout GraphicsContext, geometry: MarkGeometry, opacity: Double) {
        let toPane = geometry.imageToPane, scale = Double(geometry.pointsPerPixel)
        context.opacity = opacity
        if !paths.shaded.isEmpty {
            let corner = geometry.panePoint(of: ImagePoint(x: -0.5, y: -0.5))
            let far = geometry.panePoint(of: ImagePoint(x: Double(geometry.imageWidth) - 0.5, y: Double(geometry.imageHeight) - 0.5))
            let image = CGRect(x: corner.x, y: corner.y, width: far.x - corner.x, height: far.y - corner.y)
            context.fill(Path(image), with: .color(.black.opacity(ColumnPicture.dimming)))
            context.clip(to: Path(image))
            let width = paths.picture.width(pointsPerPixel: scale)
            let placed = paths.shaded.map { (shade: $0.shade, path: $0.path.applying(toPane)) }
            // All edges first, so that no mark's edge lies on its neighbour.
            for mark in placed {
                context.stroke(mark.path, with: .color(.black.opacity(0.5)), style: StrokeStyle(lineWidth: width + 2 * PictureLook.edge, lineCap: .round))
            }
            for mark in placed {
                context.stroke(mark.path, with: .color(shades[mark.shade]), style: StrokeStyle(lineWidth: width, lineCap: .round))
            }
        }
        if paths.picture.showsEllipses(pointsPerPixel: scale) { context.strokeOnPicture(paths.ellipses.applying(toPane), with: MarkInk.spot.color) }
        let dots = paths.dots.applying(toPane), dot = 2 * SpotMark.dotRadius
        context.stroke(dots, with: .color(.black.opacity(PictureLook.edgeOpacity)), style: StrokeStyle(lineWidth: dot + 2 * PictureLook.edge, lineCap: .round))
        context.stroke(dots, with: .color(MarkInk.spot.color), style: StrokeStyle(lineWidth: dot, lineCap: .round))
        let failed = paths.picture.failed.map(geometry.panePoint(of:))
        context.drawSpots(.unexplained, at: failed)
        context.opacity = 1
    }

    /// The column selected: its ellipse, no smaller than a ring one can see, and its middle.
    static func draw(_ column: FoundColumn, in context: inout GraphicsContext, geometry: MarkGeometry) {
        let least = 9 / Double(geometry.pointsPerPixel)
        var ellipse = ColumnPicture.ellipse(column.column)
        if !column.isFitted { ellipse = ColumnPicture.Ellipse(centre: ellipse.centre, major: least, minor: least, angle: 0) }
        let shown = ColumnPicture.Ellipse(centre: ellipse.centre, major: max(ellipse.major, least), minor: max(ellipse.minor, least), angle: ellipse.angle)
        var outline = Path()
        ColumnPathMemo.add(shown, to: &outline)
        context.strokeOnPicture(outline.applying(geometry.imageToPane), with: MarkInk.measure.color, width: PictureLook.selectedMarkWidth)
        let middle = geometry.panePoint(of: ellipse.centre)
        context.fill(Path(ellipseIn: CGRect(x: middle.x - 2.5, y: middle.y - 2.5, width: 5, height: 5)), with: .color(MarkInk.measure.color))
    }
}

/// The drag that draws the reference. A view of its own, so a move of the pointer redraws the box and not the marks.
private struct ColumnReferenceDrag: View {
    let analysis: ColumnAnalysis
    let geometry: MarkGeometry
    /// Gone with a cancelled drag.
    @GestureState private var drawn: PixelCrop?

    var body: some View {
        let box = drawn.map { ParticleRegionOverlay.rect(of: $0, in: geometry) }
        Canvas { context, _ in
            if let box { context.strokeOnPicture(Path(box), with: MarkInk.measure.color, dash: [6, 4]) }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 2)
            .updating($drawn) { value, drawn, _ in drawn = crop(value) }
            .onEnded { value in
                // Once, at the end: each new reference is another calculation.
                if let region = crop(value) { analysis.setReference(region) }
                analysis.setTool(.select)
            })
        .pointerStyle(.rectSelection)
    }

    private func crop(_ value: DragGesture.Value) -> PixelCrop? {
        ParticleRegion.drawn(from: geometry.imagePoint(atPanePoint: value.startLocation), to: geometry.imagePoint(atPanePoint: value.location),
                             width: geometry.imageWidth, height: geometry.imageHeight)
    }
}

/// The tools beside the Image room's picture: the measuring tools, or the Atom Columns step's own while its presses count (`columns`).
struct ImagePaneTools: ViewModifier {
    @Binding var measuring: ImageRoomTools.Tool
    let columns: ColumnAnalysis?

    private struct Hand: Hashable {
        var measuring: ImageRoomTools.Tool?
        var column: ColumnAnalysis.Tool?
    }

    // One strip for both, so the picture beside it keeps its identity (its zoom, its texture) when the step changes. The measuring tools' keys are
    // the Image menu's, so the strip answers none.
    func body(content: Content) -> some View {
        content.pictureTools(tools, selection: Binding(get: { hand }, set: { take($0) }), answersShortcuts: false)
    }

    private var hand: Hand { columns.map { Hand(column: $0.tool) } ?? Hand(measuring: measuring) }

    private var tools: [PictureTool<Hand>] {
        guard let columns else { return ImageRoomTools.Tool.allCases.map { tool in tool.pictureTool.with(id: Hand(measuring: tool)) } }
        // All three in every view, so the strip keeps its width and the picture its place.
        return ColumnAnalysis.Tool.allCases.map { tool in tool.pictureTool(refusal: columns.refusal(of: tool)).with(id: Hand(column: tool)) }
    }

    private func take(_ new: Hand) {
        if let tool = new.measuring { measuring = tool }
        if let tool = new.column { columns?.setTool(tool) }
    }
}

private extension PictureTool {
    func with<New: Hashable>(id: New) -> PictureTool<New> {
        PictureTool<New>(id: id, title: title, systemImage: systemImage, name: name, instruction: instruction, shortcut: shortcut,
                         disabledReason: disabledReason, accessibilityIdentifier: accessibilityIdentifier)
    }
}

extension ColumnAnalysis.Tool {
    /// The tool as the strip beside the picture draws it and as the line above the picture names it.
    func pictureTool(refusal: String? = nil) -> PictureTool<Self> {
        let (title, image, instruction): (String, String, String) = switch self {
        case .select: ("Select", "hand.point.up.left", "Click a column to select it; drag to pan.")
        case .add: ("Add", "plus.circle", "Click a column that was missed: it is fitted there.")
        case .reference: ("Reference", "rectangle.dashed", "Drag a rectangle over a part of the image that is not strained.")
        }
        return PictureTool(id: self, title: title, systemImage: image, instruction: instruction, disabledReason: refusal,
                           accessibilityIdentifier: "columns.tool.\(rawValue)")
    }
}

/// The colours' key over the picture's corner: the distances' or the strain's scale.
struct ColumnColourKey: View {
    let analysis: ColumnAnalysis

    var body: some View {
        if let range = analysis.picture?.range {
            Colorbar(colormap: .rdbu, low: range.low, high: range.high, unitLabel: range.unit, marksZero: analysis.show == .strain)
                .allowsHitTesting(false)
                .accessibilityIdentifier("columns.colourKey")
        }
    }
}

/// The marks as paths in image coordinates, made once per picture and placed per frame by one affine map. Held in `@State`; not observed.
final class ColumnPathMemo {
    struct Paths {
        let picture: ColumnPicture
        var dots = Path()
        var ellipses = Path()
        var shaded: [(shade: Int, path: Path)] = []
    }

    private var made: Paths?
    /// How many times the paths were built: a test pins that panning builds none.
    private(set) var builds = 0

    func paths(_ picture: ColumnPicture) -> Paths {
        if let made, made.picture === picture { return made }
        var paths = Paths(picture: picture)
        for dot in picture.dots { Self.add(ColumnPicture.Line(from: dot, to: dot), to: &paths.dots) }
        for ellipse in picture.ellipses { Self.add(ellipse, to: &paths.ellipses) }
        for group in picture.groups {
            var path = Path()
            for line in group.lines { Self.add(line, to: &path) }
            paths.shaded.append((group.shade, path))
        }
        made = paths
        builds += 1
        return paths
    }

    /// A line; one with both ends at one place gets a length no eye sees, because a path of no length is not drawn.
    private static func add(_ line: ColumnPicture.Line, to path: inout Path) {
        path.move(to: CGPoint(x: line.from.x, y: line.from.y))
        path.addLine(to: CGPoint(x: line.from == line.to ? line.to.x + 0.02 : line.to.x, y: line.to.y))
    }

    static func add(_ ellipse: ColumnPicture.Ellipse, to path: inout Path) {
        // The angle counts counter-clockwise as the image is seen, and y runs down.
        let turn = CGAffineTransform(translationX: ellipse.centre.x, y: ellipse.centre.y).rotated(by: -ellipse.angle)
        path.addEllipse(in: CGRect(x: -ellipse.major, y: -ellipse.minor, width: 2 * ellipse.major, height: 2 * ellipse.minor), transform: turn)
    }
}
