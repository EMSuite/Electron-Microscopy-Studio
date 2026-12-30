//
//  PadColumnsPicture.swift
//  Role: the Atom Columns step's picture on iPad: the image's pixels with the search's points, the fitted columns, the distances or the strain
//        over them, the touches that select, add and draw, and above it the switch between the three views and the colours' key. What is drawn
//        and in which colour is `ColumnPicture` (TEMCore), as on the Mac.
//

import ImagoCore
import ShellCanvas
import ShellControls
import ShellMetal
import ShellPad
import SwiftUI
import TEMCore
import TEMSession

/// `pixels` draws the image at the canvas's place; the room has it for its Measure step too.
struct PadColumnsPicture<Pixels: View>: View {
    let page: PadColumns
    let context: PadPictureContext
    /// Counts up for another frame or a recomputed image of the same size.
    let generation: Int
    @ViewBuilder let pixels: (CanvasGeometry) -> Pixels

    /// Another image has other points under the same settings; a new scale drops the ones there were.
    private struct PreviewKey: Equatable { var settings: ColumnSettings; var generation: Int; var drops: Int }

    var body: some View {
        let canvas = page.canvas
        PictureCanvas(canvas, fit: context.fit, clear: context.clear, covered: context.covered, label: spoken) { geometry in
            ZStack {
                pixels(geometry)
                PadColumnsMarks(analysis: page.analysis, geometry: geometry)
            }
        } actions: { mark in
            if mark.shape == .spot { PadColumnDelete(page: page) }
        }
        .onChange(of: page.shown, initial: true) { page.refresh() }
        .background { PadColumnsCrowding(page: page) }
        // The Pencil's double tap or squeeze put another tool in hand.
        .onChange(of: canvas.tool) { page.follow($1) }
        // Here and not in the settings, which may be closed. A moving slider asks once it rests; the first look needs no wait.
        .task(id: PreviewKey(settings: page.analysis.settings, generation: generation, drops: page.analysis.previewDrops)) {
            if page.analysis.preview != nil { try? await Task.sleep(for: .milliseconds(120)) }
            if !Task.isCancelled { page.analysis.updatePreview() }
        }
        .onChange(of: canvas.selection) { _, selection in
            // A touch beside the column lets go of it, when the canvas had it; the reference is always in hand.
            if selection == nil, !canvas.marks.isEmpty, page.selected != nil { page.analysis.select(nil) }
            page.refresh()
        }
    }

    private func spoken(_ mark: CanvasMark) -> String {
        mark.shape == .rectangle ? "Reference for the strain" : page.selected.map { "Column \($0.id)" } ?? "Column"
    }
}

/// Tells the step when a zoom has made its columns too close to touch one by one, or far enough again. A view of its own, so that a pinch does not
/// make the picture's body anew.
private struct PadColumnsCrowding: View {
    let page: PadColumns

    var body: some View {
        Color.clear.onChange(of: page.isCrowded) { page.refresh() }
    }
}

private struct PadColumnDelete: View {
    let page: PadColumns

    var body: some View {
        Button("Delete Column", systemImage: "trash", role: .destructive) { page.canvas.removeSelection() }
            .labelStyle(.iconOnly)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .hoverEffect(.highlight)
            .glassEffect(.regular, in: .capsule)
            .accessibilityIdentifier("pad.columns.delete")
    }
}

/// The marks, drawn once per geometry; the loupe draws them again at its own.
private struct PadColumnsMarks: View {
    let analysis: ColumnAnalysis
    let geometry: CanvasGeometry
    @State private var memo = PadColumnPaths()

    var body: some View {
        let paths = analysis.picture.map { memo.paths($0) }
        let selected = analysis.showsPreview || analysis.show != .columns ? nil : analysis.selected.flatMap { analysis.report?.column($0) }
        // The columns of settings that moved on since: still there, and quiet.
        let opacity = analysis.showsPreview || analysis.isCurrent ? 1.0 : 0.4
        let geometry = geometry
        let reference = analysis.show == .strain && analysis.report != nil && analysis.reference != nil ? analysis.reference : nil
        let unit = analysis.component == .rotation ? "\u{00B0}" : " %"
        Canvas { context, _ in
            guard let paths else { return }
            paths.draw(in: &context, geometry: geometry, opacity: opacity)
            if let selected { Self.draw(selected, in: &context, geometry: geometry) }
            if let reference { Self.label("Reference, 0" + unit, in: &context, at: reference, geometry: geometry) }
        }
        .frame(width: geometry.pane.width, height: geometry.pane.height)
        .pictureMarks()
        .allowsHitTesting(false)
    }

    /// The selected column's ellipse, no smaller than a ring one can see. Its middle is the canvas's own mark.
    private static func draw(_ column: FoundColumn, in context: inout GraphicsContext, geometry: CanvasGeometry) {
        let least = 9 / Double(geometry.pointsPerPixel)
        let ellipse = ColumnPicture.ellipse(column.column)
        let major = column.isFitted ? max(ellipse.major, least) : least, minor = column.isFitted ? max(ellipse.minor, least) : least
        let shown = ColumnPicture.Ellipse(centre: ellipse.centre, major: major, minor: minor, angle: column.isFitted ? ellipse.angle : 0)
        var outline = Path()
        PadColumnPaths.add(shown, to: &outline)
        context.strokeOnPicture(outline.applying(geometry.fromImage), with: MarkInk.measure.color, width: PictureLook.selectedMarkWidth)
    }

    /// In the part of the box that is in sight, where that has room.
    private static func label(_ words: String, in context: inout GraphicsContext, at region: PixelCrop, geometry: CanvasGeometry) {
        let near = geometry.point(ofPixel: CGPoint(x: region.col, y: region.row))
        let far = geometry.point(ofPixel: CGPoint(x: region.col + region.width, y: region.row + region.height))
        let seen = CGRect(x: near.x, y: near.y, width: far.x - near.x, height: far.y - near.y).intersection(geometry.clear)
        let text = context.resolve(Text(verbatim: words).font(PictureLook.labelFont).foregroundStyle(MarkInk.measure.color))
        let size = text.measure(in: CGSize(width: 400, height: 100))
        guard seen.width > size.width + 40, seen.height > size.height + 24 else { return }
        // Clear of the handle on the box's corner.
        let plate = CGRect(x: seen.minX + 14, y: seen.minY + 14, width: size.width + 2 * PictureLook.labelPadding, height: size.height + 2)
        context.fillLabelPlate(plate)
        context.draw(text, at: CGPoint(x: plate.midX, y: plate.midY), anchor: .center)
    }
}

private extension CanvasGeometry {
    /// From the image's coordinates, which count from the first pixel's middle, to this view's points.
    var fromImage: CGAffineTransform {
        let origin = point(ofPixel: CGPoint(x: 0.5, y: 0.5))
        return CGAffineTransform(a: pointsPerPixel, b: 0, c: 0, d: pointsPerPixel, tx: origin.x, ty: origin.y)
    }
}

/// The marks as paths in image coordinates, made once per picture and placed by one affine map. Held in `@State`; not observed.
private final class PadColumnPaths {
    struct Paths {
        let picture: ColumnPicture
        var dots = Path()
        var ellipses = Path()
        var shaded: [(shade: Int, path: Path)] = []
    }

    private var made: Paths?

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

private extension PadColumnPaths.Paths {
    /// The shades of the diverging map, as `Colorbar` shows them.
    static let shades: [Color] = {
        let table = Colormaps.lutRGBA(.rdbu, count: ColumnPicture.shades)
        return (0..<ColumnPicture.shades).map { index in
            let red = Double(table[4 * index]) / 255, green = Double(table[4 * index + 1]) / 255, blue = Double(table[4 * index + 2]) / 255
            return Color(.sRGB, red: red, green: green, blue: blue)
        }
    }()

    func draw(in context: inout GraphicsContext, geometry: CanvasGeometry, opacity: Double) {
        let toView = geometry.fromImage, scale = Double(geometry.pointsPerPixel)
        context.opacity = opacity
        if !shaded.isEmpty {
            let corner = geometry.point(ofPixel: .zero), far = geometry.point(ofPixel: CGPoint(x: geometry.image.width, y: geometry.image.height))
            let image = Path(CGRect(x: corner.x, y: corner.y, width: far.x - corner.x, height: far.y - corner.y))
            context.fill(image, with: .color(.black.opacity(ColumnPicture.dimming)))
            var clipped = context
            clipped.clip(to: image)
            let width = picture.width(pointsPerPixel: scale)
            let placed = shaded.map { (shade: $0.shade, path: $0.path.applying(toView)) }
            // All edges first, so that no mark's edge lies on its neighbour.
            for mark in placed {
                clipped.stroke(mark.path, with: .color(.black.opacity(0.5)), style: StrokeStyle(lineWidth: width + 2 * PictureLook.edge, lineCap: .round))
            }
            for mark in placed {
                clipped.stroke(mark.path, with: .color(Self.shades[mark.shade]), style: StrokeStyle(lineWidth: width, lineCap: .round))
            }
        }
        if picture.showsEllipses(pointsPerPixel: scale) { context.strokeOnPicture(ellipses.applying(toView), with: MarkInk.spot.color) }
        let placed = dots.applying(toView), dot = 2 * SpotMark.dotRadius
        context.stroke(placed, with: .color(.black.opacity(PictureLook.edgeOpacity)), style: StrokeStyle(lineWidth: dot + 2 * PictureLook.edge, lineCap: .round))
        context.stroke(placed, with: .color(MarkInk.spot.color), style: StrokeStyle(lineWidth: dot, lineCap: .round))
        context.drawSpots(.unexplained, at: picture.failed.map { geometry.point(ofPixel: PadColumns.canvasPoint(x: $0.x, y: $0.y)) })
        context.opacity = 1
    }
}

/// Above the picture: which of the three views is on it, and the colours' key at its right edge.
struct PadColumnsKey: View {
    let page: PadColumns

    var body: some View {
        let analysis = page.analysis
        HStack(spacing: 12) {
            SegmentedPicker(label: "Show", items: ColumnAnalysis.Show.allCases.map { ($0, .title($0.title)) },
                            selection: Binding(get: { analysis.show }, set: { analysis.setShow($0) }))
                .fixedSize()
                .accessibilityIdentifier("pad.columns.show")
            Spacer(minLength: 0)
            if let range = analysis.picture?.range {
                Colorbar(colormap: .rdbu, low: range.low, high: range.high, unitLabel: range.unit, marksZero: analysis.show == .strain)
                    .accessibilityIdentifier("pad.columns.colourKey")
            }
        }
    }
}
