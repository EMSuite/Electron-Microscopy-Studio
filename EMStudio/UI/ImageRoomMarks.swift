//
//  ImageRoomMarks.swift
//  Role: the Image room's marks on the image:
//        the drawing of every distance, angle and profile of the selected file, and the gestures that make and move
//        them. The marks are the file's (`ImageMeasurements`); the numbers are TEMCore's; this file maps and draws.
//
//  THE MAP (`MarkGeometry`): image coordinates — column x, row y, a pixel's centre at integers, so the image spans
//  −0.5…W − 0.5 — to the pane's points, through the SAME `MetalDisplayTransform` the vertex shader draws the image with
//  (its `uv(atPanePoint:)` is the inverse; `panePoint(of:)` is its forward chain, pinned against it by
//  `MarkGeometryTests`). The marks are drawn in one pane-sized `Canvas` OUTSIDE the zoomed layer, so a stroke keeps its
//  width at any zoom and a mark moves exactly as the image does — both are drawn from the one zoom and offset, so an
//  animated zoom reset cannot slip one from the other.
//
//  THE GESTURES, only with a tool chosen (Pan keeps the pane's drag-to-pan; a pinch zooms in every tool):
//  Distance and Profile — press, drag, release; Angle — drag the first arm from A to the vertex B, then click C, the
//  second arm following the pointer until then. In every tool a press within `handleRadius` of a mark's end drags that
//  end by the drag (never to the pointer); a drag under `minimumDrag` makes and moves nothing. A gesture's live points
//  are this view's `@GestureState` (a gesture value never goes through `@Observable`, and a cancelled drag leaves
//  nothing); a mark is written to the owner once, on release. Escape or a tool switch drops an unfinished angle (so do the
//  VoiceOver twin's Clear points and its Set point that closes it); a frame step keeps it. Escape, Delete and ⌘C are the room's
//  keys (`ImageKeyedRoom`, App/PaneKeys.swift), not this overlay's: it holds no focus.
//
//  THE ONE WAY A MARK IS MADE (`MarkMaking`): the release of a stroke and the click that closes an angle end in its two calls, and
//  so does the VoiceOver twin's Set point (`MarkCursorActions`, UI/MarkCursor.swift), so a mark set from there is the one a drag
//  between the same points makes.
//

import ShellControls
import ShellMetal
import SwiftUI
import TEMCore
import TEMSession

/// Image coordinates ↔ pane points, through the shader's own transform.
nonisolated struct MarkGeometry: Equatable {
    let transform: MetalDisplayTransform
    let imageWidth: Int
    let imageHeight: Int

    /// The image point under pane point `p` (not clamped).
    func imagePoint(atPanePoint p: CGPoint) -> ImagePoint {
        let uv = transform.uv(atPanePoint: p)
        return ImagePoint(x: Double(uv.x) * Double(imageWidth) - 0.5, y: Double(uv.y) * Double(imageHeight) - 0.5)
    }

    /// Where image point `q` is drawn: `MetalDisplayTransform`'s forward chain (no rotation or mirror in this room).
    func panePoint(of q: ImagePoint) -> CGPoint {
        let w = Double(transform.imageBox.width), h = Double(transform.imageBox.height)
        let pcx = (q.x + 0.5) / Double(imageWidth) * w - w / 2
        let pcy = (q.y + 0.5) / Double(imageHeight) * h - h / 2
        let z = Double(transform.zoom)
        return CGPoint(x: pcx * z + Double(transform.offset.width) + Double(transform.paneSize.width) / 2,
                       y: pcy * z + Double(transform.offset.height) + Double(transform.paneSize.height) / 2)
    }

    /// `panePoint(of:)` as one affine map, so a path built once in image coordinates is placed per frame without being rebuilt (#623).
    var imageToPane: CGAffineTransform {
        let w = Double(transform.imageBox.width), h = Double(transform.imageBox.height), z = Double(transform.zoom)
        let kx = w / Double(imageWidth) * z, ky = h / Double(imageHeight) * z
        let tx = (0.5 / Double(imageWidth) * w - w / 2) * z + Double(transform.offset.width) + Double(transform.paneSize.width) / 2
        let ty = (0.5 / Double(imageHeight) * h - h / 2) * z + Double(transform.offset.height) + Double(transform.paneSize.height) / 2
        return CGAffineTransform(a: kx, b: 0, c: 0, d: ky, tx: tx, ty: ty)
    }

    /// `q` held inside the image (−0.5…W − 0.5 on each axis): a mark never ends off the pixels.
    func clamped(_ q: ImagePoint) -> ImagePoint {
        ImagePoint(x: min(max(q.x, -0.5), Double(imageWidth) - 0.5), y: min(max(q.y, -0.5), Double(imageHeight) - 0.5))
    }

    /// Screen points per image pixel along x (the profile band's width).
    var pointsPerPixel: CGFloat { transform.imageBox.width / CGFloat(imageWidth) * transform.zoom }
}

/// Draws the selected file's marks and takes the gestures that make and move them.
struct ImageMarksOverlay: View {
    /// The item whose image the marks are on, read at the gesture's end (`image`), never stored: a stored image kept its pixels alive
    /// in this overlay's hover closure after the tab closed (see `ImagePane.image`).
    let item: OpenItem
    private var image: CalibratedImage { item.session.image ?? ImagePane.blankImage }
    let geometry: MarkGeometry
    let measurements: ImageMeasurements
    /// An angle whose first arm is drawn, waiting for the click on its third point; outlives the drag on purpose. The room
    /// owns it (`ImagePane`), so Escape, which is the room's key (`ImageKeyedRoom`), can drop it.
    @Binding var angleArm: AngleArm?
    let tool: ImageRoomTools.Tool
    /// The text drawn beside a mark ("12.43 nm"); the Measure section's formatter, also what ⌘C copies.
    let label: (ImageMark) -> String
    /// The length alone of a profile ("25.1 nm"), at its end while it is selected.
    let length: (ImageMark) -> String
    /// Where a refused mark, move or width is said (`MarkRefusalText`): never a silent no-op.
    @Environment(AppState.self) private var appState
    /// A press here gives the room's keyed container the keyboard (`ImageKeyedRoom`), for the mark cursor's keys and Escape.
    @Environment(\.imageRoomFocus) private var roomFocus
    /// Increase Contrast thickens the marks (#799).
    @Environment(\.colorSchemeContrast) private var contrast

    /// A press this close to a mark's end, in points, drags that end.
    static let handleRadius: CGFloat = 6
    /// A drag shorter than this, in points, makes no mark and moves no end (a click is not a measurement).
    static let minimumDrag: CGFloat = 2

    /// What the drag in progress shows. A `@GestureState`, so a drag the system cancels leaves nothing behind (an
    /// `onEnded` that never comes cannot strand a half-drawn mark); `onEnded` decides from the gesture's own values.
    private enum Live: Equatable {
        case none
        /// A segment (or an angle's first arm) being drawn.
        case drawing(ImageMark.Kind, start: ImagePoint, current: ImagePoint)
        /// A mark's end being dragged: where it would land.
        case moving(ImageMark.ID, index: Int, to: ImagePoint)
    }

    @GestureState private var live = Live.none
    /// The pointer, tracked only while an angle waits for its third point.
    @State private var hover: CGPoint?

    var body: some View {
        // Read here, not only inside the Canvas closure, so the overlay is told when the marks or the selection change.
        let marks = measurements.marks
        let selection = measurements.selection
        ZStack {
            Canvas { context, size in draw(in: &context, size: size, marks: marks, selection: selection) }
                .allowsHitTesting(false)
            Color.clear
                .contentShape(hitShape(marks))
                .gesture(drag(marks))
                .onContinuousHover { [arm = $angleArm, pointer = $hover] phase in
                    guard arm.wrappedValue != nil else { return }
                    if case .active(let p) = phase { pointer.wrappedValue = p } else { pointer.wrappedValue = nil }
                }
                .pointerStyle(tool == .pan ? .grabIdle : .rectSelection)
        }
        // The Measure section lists every mark and its value, and removes and copies them; the gestures' twin is an element of its
        // own (`MarkCursorAccessibility`).
        .accessibilityHidden(true)
        .onChange(of: tool) { angleArm = nil }
        // The second arm's preview follows the pointer only while an arm waits. An arm that goes another way than the closing click
        // (Escape, a tool switch, the twin's Set point or Clear points) leaves no old pointer place for the next arm, which the
        // twin's Set point can make without the pointer: that arm shows no second arm until the pointer moves over the pane.
        .onChange(of: angleArm) { if angleArm == nil, hover != nil { hover = nil } }
    }

    // MARK: Hit testing

    /// Where a press is ours: anywhere with a tool chosen; only on a mark's ends with Pan (elsewhere the pane pans).
    private func hitShape(_ marks: [ImageMark]) -> MarkHitShape {
        MarkHitShape(points: tool == .pan ? marks.flatMap { $0.points.map(geometry.panePoint(of:)) } : nil,
                     radius: Self.handleRadius)
    }

    /// The mark end nearest `p` within `handleRadius`, and where it is drawn.
    private func handle(near p: CGPoint, in marks: [ImageMark]) -> (id: ImageMark.ID, index: Int, at: CGPoint)? {
        var best: (ImageMark.ID, Int, CGPoint, CGFloat)?
        for mark in marks {
            for (i, q) in mark.points.enumerated() {
                let s = geometry.panePoint(of: q)
                let d = hypot(s.x - p.x, s.y - p.y)
                if d <= Self.handleRadius, d < (best?.3 ?? .infinity) { best = (mark.id, i, s, d) }
            }
        }
        return best.map { ($0.0, $0.1, $0.2) }
    }

    // MARK: Gestures

    /// Where a grabbed end lands: its own place moved by the drag, never jumped to the pointer (the grab is up to
    /// `handleRadius` off the end, which at a fitted 2k image is about 13 px).
    private func landing(of end: CGPoint, _ value: DragGesture.Value) -> ImagePoint {
        geometry.clamped(geometry.imagePoint(atPanePoint: CGPoint(x: end.x + value.translation.width,
                                                                  y: end.y + value.translation.height)))
    }

    private func isClick(_ value: DragGesture.Value) -> Bool {
        hypot(value.translation.width, value.translation.height) < Self.minimumDrag
    }

    private func drag(_ marks: [ImageMark]) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($live) { value, live, _ in
                if let grab = handle(near: value.startLocation, in: marks) {
                    live = isClick(value) ? .none : .moving(grab.id, index: grab.index, to: landing(of: grab.at, value))
                } else if angleArm == nil, let kind = tool.markKind, !isClick(value) {
                    let start = geometry.clamped(geometry.imagePoint(atPanePoint: value.startLocation))
                    live = .drawing(kind, start: start,
                                    current: geometry.clamped(geometry.imagePoint(atPanePoint: value.location)))
                }
            }
            .onChanged { _ in roomFocus.take() }
            .onEnded { value in
                let here = geometry.clamped(geometry.imagePoint(atPanePoint: value.location))
                if let grab = handle(near: value.startLocation, in: marks) {
                    measurements.selection = grab.id
                    if !isClick(value),
                       MarkEdits.move(grab.id, point: grab.index, to: landing(of: grab.at, value), on: image, in: measurements) {
                        SessionPanels.markRefused(nil, .moved, appState: appState)
                    }
                } else if let arm = angleArm {
                    SessionPanels.markRefused(MarkMaking.angle(arm, third: here, on: image, in: measurements),
                                              .added, appState: appState)
                    angleArm = nil
                    hover = nil
                } else if let kind = tool.markKind, !isClick(value) {
                    let start = geometry.clamped(geometry.imagePoint(atPanePoint: value.startLocation))
                    // A Distance or a Profile is added; an Angle's first arm is held in `angleArm`, the second arm following
                    // the pointer from here.
                    SessionPanels.markRefused(MarkMaking.stroke(kind, from: start, to: here, arm: &angleArm, on: image, in: measurements),
                                              .added, appState: appState)
                    if kind == .angle { hover = value.location }
                }
            }
    }

    // MARK: Drawing

    private struct Shown {
        let kind: ImageMark.Kind
        let points: [ImagePoint]
        let width: Int
        let isSelected: Bool
        /// The value beside it, live while it is drawn or moved; nil while only a first arm exists.
        let text: String?
        /// A profile's length alone, for the label at its end.
        var length: String?
    }

    /// The marks as they are, with the one being drawn or moved in its live place and its value live too.
    private func shownMarks(_ marks: [ImageMark], selection: ImageMark.ID?) -> [Shown] {
        var out = marks.map { mark -> Shown in
            var shown = mark
            if case .moving(let id, let index, let to) = live, id == mark.id { shown.points[index] = to }
            return Shown(kind: mark.kind, points: shown.points, width: mark.width, isSelected: mark.id == selection,
                         text: label(shown), length: length(shown))
        }
        switch live {
        case .drawing(let kind, let start, let current):
            let segment = kind == .angle ? ImageMark.Kind.distance : kind
            let mark = ImageMark(kind: kind, points: [start, current])
            out.append(Shown(kind: segment, points: [start, current], width: 1, isSelected: true,
                             text: kind == .angle ? nil : label(mark), length: kind == .profile ? length(mark) : nil))
        default:
            break
        }
        if let arm = angleArm {
            let c = hover.map { geometry.clamped(geometry.imagePoint(atPanePoint: $0)) } ?? arm.vertex
            let mark = ImageMark(kind: .angle, points: [arm.a, arm.vertex, c])
            out.append(Shown(kind: .angle, points: mark.points, width: 1, isSelected: true,
                             text: c == arm.vertex ? nil : label(mark)))
        }
        return out
    }

    /// The selected mark's ink, the light blue of a drawn selection: with the width and the knobs, never the only difference.
    private static let selectedInk = MarkInk.region.color
    /// The knob on each end of the selected mark; a press within `handleRadius` drags it.
    private static let knobRadius: CGFloat = 5

    private func draw(in context: inout GraphicsContext, size: CGSize, marks: [ImageMark], selection: ImageMark.ID?) {
        let shown = shownMarks(marks, selection: selection)
        // The selected mark last: no other line crosses its knobs.
        for mark in shown.filter({ !$0.isSelected }) + shown.filter(\.isSelected) { draw(mark, in: &context, size: size) }
    }

    private func draw(_ shown: Shown, in context: inout GraphicsContext, size: CGSize) {
        let ink = shown.isSelected ? Self.selectedInk : MarkInk.measure.color
        let screen = shown.points.map(geometry.panePoint(of:))
        if shown.kind == .profile, shown.width > 1, screen.count == 2 {
            band(context: &context, screen[0], screen[1], width: CGFloat(shown.width) * geometry.pointsPerPixel, colour: ink)
        }
        var path = Path()
        path.addLines(screen)
        // A distance and a profile end in a tick, the selected mark in knobs, an angle in its arms.
        if screen.count == 2, !shown.isSelected {
            for (from, to) in MarkDrawing.ticks(from: screen[0], to: screen[1], length: MarkDrawing.tick) {
                path.move(to: from)
                path.addLine(to: to)
            }
        }
        context.strokeOnPicture(path, with: ink, width: OverlaySignal.width(shown.isSelected ? PictureLook.selectedMarkWidth : PictureLook.markWidth,
                                                                            increasedContrast: contrast == .increased))
        if shown.isSelected { screen.forEach { context.knobOnPicture(at: $0, radius: Self.knobRadius, ink: ink) } }
        drawLabels(of: shown, at: screen, in: &context, size: size)
    }

    /// The value beside the mark. The selected profile has it at its end and a 0 at its start, as the curve under the picture runs, while
    /// both ends are in the pane and the two have room (`labelsEnds`); else its length stands at the middle, as an unselected one's.
    private func drawLabels(of shown: Shown, at screen: [CGPoint], in context: inout GraphicsContext, size: CGSize) {
        guard let words = shown.text, !words.isEmpty, let middle = MarkDrawing.labelAnchor(screen) else { return }
        let gap = shown.isSelected ? Self.knobRadius + 4 : MarkDrawing.labelGap
        func label(_ words: String, at anchor: CGPoint) -> (text: GraphicsContext.ResolvedText, box: CGRect, isInPane: Bool) {
            let text = context.resolve(Text(words).font(PictureLook.labelFont).foregroundStyle(.white))
            let measured = text.measure(in: CGSize(width: 400, height: 40))
            let box = MarkDrawing.labelBox(of: CGSize(width: measured.width + 2 * PictureLook.labelPadding, height: measured.height + 2),
                                           at: anchor, away: middle.away, gap: gap, margin: 2, in: size)
            // A label only where its anchor is on the pane: one pinned to the edge for a mark out of view would name a line the reader
            // cannot see (the 2026-10-13 drive, at ×4).
            return (text, box, CGRect(origin: .zero, size: size).contains(anchor))
        }
        var labels = [label(words, at: middle.at)]
        if shown.kind == .profile, shown.isSelected, screen.count == 2 {
            let start = label("0", at: screen[0]), end = label(shown.length ?? words, at: screen[1])
            if Self.labelsEnds(start: start.box, end: end.box, bothInPane: start.isInPane && end.isInPane) { labels = [start, end] }
        }
        for label in labels where label.isInPane {
            context.fillLabelPlate(label.box)
            context.draw(label.text, at: CGPoint(x: label.box.midX, y: label.box.midY))
        }
    }

    /// Whether a selected profile's two labels stand at its ends. Zoomed in on one end, a 0 alone names no length, and with both ends out
    /// of view the profile had no label at all.
    static func labelsEnds(start: CGRect, end: CGRect, bothInPane: Bool) -> Bool {
        bothInPane && !start.insetBy(dx: -4, dy: -4).intersects(end)
    }

    /// The strip a profile averages over, `width` points across, as a translucent band.
    private func band(context: inout GraphicsContext, _ a: CGPoint, _ b: CGPoint, width: CGFloat, colour: Color) {
        let dx = b.x - a.x, dy = b.y - a.y
        let length = hypot(dx, dy)
        guard length > 0 else { return }
        let nx = -dy / length * width / 2, ny = dx / length * width / 2
        var strip = Path()
        strip.addLines([CGPoint(x: a.x + nx, y: a.y + ny), CGPoint(x: b.x + nx, y: b.y + ny),
                        CGPoint(x: b.x - nx, y: b.y - ny), CGPoint(x: a.x - nx, y: a.y - ny)])
        strip.closeSubpath()
        context.fill(strip, with: .color(colour.opacity(0.18)))
    }
}

extension GraphicsContext {
    /// A round handle on a picture, where a press takes hold of the selected mark's end or of a region's corner: `ink` in a white
    /// ring, `radius` points from the middle to its rim, on the dark edge every mark has.
    func knobOnPicture(at p: CGPoint, radius: CGFloat, ink: Color) {
        func disc(_ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)) }
        fill(disc(radius + PictureLook.edge), with: .color(.black.opacity(PictureLook.edgeOpacity)))
        fill(disc(radius), with: .color(.white))
        fill(disc(max(radius - 1.5, 0)), with: .color(ink))
    }
}

/// The overlay's hit area: the whole pane, or (with Pan) only discs around the marks' ends.
nonisolated struct MarkHitShape: Shape {
    /// nil: the whole rectangle.
    let points: [CGPoint]?
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        guard let points else { return Path(rect) }
        var path = Path()
        for p in points { path.addEllipse(in: CGRect(x: p.x - radius, y: p.y - radius, width: 2 * radius, height: 2 * radius)) }
        return path
    }
}

/// Where a mark's points become a mark: the drag's release, the click that closes an angle, and the cursor's Set point
/// (`MarkCursorActions`) all end in these two calls, so the points reach the owner in one order whoever placed them.
@MainActor
enum MarkMaking {
    /// A stroke from `start` to `end` in the tool that draws `kind`: a Distance or a Profile is added through the owner (which
    /// clamps it, records it and selects it); an Angle's first arm, A to the vertex, is held in `arm`, waiting for C. The owner's
    /// refusal of an add, or nil.
    static func stroke(_ kind: ImageMark.Kind, from start: ImagePoint, to end: ImagePoint, arm: inout AngleArm?,
                       on image: CalibratedImage, in measurements: ImageMeasurements) -> SessionLineage.Refusal? {
        if kind == .angle {
            arm = AngleArm(a: start, vertex: end)
            return nil
        }
        return measurements.add(ImageMark(kind: kind, points: [start, end]), on: image)
    }

    /// The held angle closed at `c`: A, the vertex, C, added through the owner. The owner's refusal, or nil.
    static func angle(_ arm: AngleArm, third c: ImagePoint, on image: CalibratedImage,
                      in measurements: ImageMeasurements) -> SessionLineage.Refusal? {
        measurements.add(ImageMark(kind: .angle, points: [arm.a, arm.vertex, c]), on: image)
    }
}
