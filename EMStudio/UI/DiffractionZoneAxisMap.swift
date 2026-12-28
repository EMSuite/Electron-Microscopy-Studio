//
//  DiffractionZoneAxisMap.swift
//  Role: the zone-axis map, a pane beside the pattern (plan row R15, #814; a pane since #921, `DiffractionZoneAxisPane`): the stereographic projection around the beam of the indexed
//        crystal, its zone axes to index 3 within 60°, the traces of its three lowest plane families, and with a calibrated axis
//        the holder's reach. A click picks the nearest zone axis, which the Holder section then names with its angle from the
//        beam and the tilts to it. The map is drawn as the pattern is: lab x (down the rows) down, lab y (along the columns)
//        right, the beam at the centre. Presentation only: every position is DiffractoKit's (`ZoneAxisMap`).
//

import ShellLayout
import SwiftUI
import DiffractoGeometry
import TEMCore

struct DiffractionZoneAxisMap: View {
    let plan: TiltPlan
    @Binding var selected: SIMD3<Int>?
    /// The canvas's size, for turning a click back into the map's units.
    @State private var size: CGSize?

    /// The map's edge: 60° from the beam, tan(30°) in projected units.
    private static let edge = tan(30 * Double.pi / 180)
    /// A click or a tap picks the nearest pole within this many points: a target 44 pt across, the touch size (#1351).
    nonisolated static let pickRadius: CGFloat = 22
    /// A pole's dot, and the picked one's.
    private static let dotRadius: (plain: CGFloat, picked: CGFloat) = (4.5, 7)
    /// Poles whose indices are all within this are labelled where the label meets no other; the rest are dots.
    private static let labelledIndex = 1
    /// The plane families' colours, in the kit's order: orange, blue and green of Okabe and Ito's palette, which stay apart for every kind
    /// of colour vision. The map stands on the window, so each has a value for the light and for the dark one, at least 3 to 1 against it,
    /// and with Increase Contrast 4.5 to 1. The legend names them, and each family has its dash as well (`OverlaySignal.zoneAxisFamily`),
    /// so no two are told apart by colour alone.
    nonisolated static func familyInk(_ family: Int, scheme: ColorScheme, increasedContrast: Bool) -> UInt32 {
        let inks: [UInt32] = switch (scheme, increasedContrast) {
        case (.dark, false): [0xE69F00, 0x56B4E9, 0x009E73]
        case (.dark, true): [0xFFB938, 0x8FD0F5, 0x3CCB9F]
        case (_, false): [0xD55E00, 0x0072B2, 0x008560]
        case (_, true): [0xA84600, 0x005A8C, 0x00664A]
        }
        return inks[family % inks.count]
    }

    nonisolated static func familyColour(_ family: Int, scheme: ColorScheme, increasedContrast: Bool) -> Color {
        let ink = familyInk(family, scheme: scheme, increasedContrast: increasedContrast)
        return Color(.sRGB, red: Double(ink >> 16 & 0xFF) / 255, green: Double(ink >> 8 & 0xFF) / 255, blue: Double(ink & 0xFF) / 255)
    }

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    private var increasedContrast: Bool { contrast == .increased }

    /// A family's trace: its dash, one point wide (thicker under Increase Contrast).
    static func traceStyle(_ family: Int, increasedContrast: Bool) -> StrokeStyle {
        StrokeStyle(lineWidth: OverlaySignal.width(1, increasedContrast: increasedContrast), dash: OverlaySignal.zoneAxisFamily(family).dash)
    }

    var body: some View {
        VStack(spacing: 4) {
            canvas
            DiffractionZoneAxisMapLegend(families: DiffractionZoneAxisMapText.families(plan))
        }
    }

    private var canvas: some View {
        Canvas { context, canvasSize in
            let map = Mapping(size: canvasSize, edge: Self.edge)
            draw(into: &context, map: map)
        }
        .aspectRatio(1, contentMode: .fit)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .contentShape(Rectangle())
        .gesture(SpatialTapGesture().onEnded { tap in pick(at: tap.location) })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Zone-axis map")
        .accessibilityValue(DiffractionZoneAxisMapText.spoken(plan, selected: selected))
        .accessibilityAdjustableAction { direction in step(direction) }
        .accessibilityIdentifier("diffraction.holder.map")
    }

    /// Projected (X, Y) to points, for a canvas of `size`: the 60° edge fits the shorter side.
    private struct Mapping {
        let centre: CGPoint
        let scale: CGFloat

        init(size: CGSize, edge: Double) {
            let side = min(size.width, size.height)
            centre = CGPoint(x: size.width / 2, y: size.height / 2)
            scale = (side / 2 - 6) / CGFloat(edge)
        }

        /// (lab x, lab y) to the canvas: lab x down, lab y right.
        func point(_ p: SIMD2<Double>) -> CGPoint {
            CGPoint(x: centre.x + CGFloat(p.y) * scale, y: centre.y + CGFloat(p.x) * scale)
        }
    }

    private func draw(into context: inout GraphicsContext, map: Mapping) {
        let edge = CGFloat(Self.edge) * map.scale
        let disc = Path(ellipseIn: CGRect(x: map.centre.x - edge, y: map.centre.y - edge, width: 2 * edge, height: 2 * edge))
        context.stroke(disc, with: .style(.separator), lineWidth: 1)
        // The beam.
        var cross = Path()
        cross.move(to: CGPoint(x: map.centre.x - 5, y: map.centre.y)); cross.addLine(to: CGPoint(x: map.centre.x + 5, y: map.centre.y))
        cross.move(to: CGPoint(x: map.centre.x, y: map.centre.y - 5)); cross.addLine(to: CGPoint(x: map.centre.x, y: map.centre.y + 5))
        context.stroke(cross, with: .style(.secondary), lineWidth: 1)
        // The holder's reach.
        if plan.reach.count > 2 {
            var loop = Path()
            loop.addLines(plan.reach.map(map.point))
            loop.closeSubpath()
            context.stroke(loop, with: .style(.tint), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
        // The plane traces, one colour and one dash a family (the kit gives one trace a ±(hkl) pair): solid, dashed, dotted (#923).
        let families = DiffractionZoneAxisMapText.families(plan)
        for trace in plan.traces {
            var path = Path()
            for segment in trace.points where segment.count > 1 { path.addLines(segment.map(map.point)) }
            let i = families.firstIndex(of: trace.family) ?? 0
            context.stroke(path, with: .color(Self.familyColour(i, scheme: scheme, increasedContrast: increasedContrast)),
                           style: Self.traceStyle(i, increasedContrast: increasedContrast))
        }
        // The zone axes.
        for row in plan.rows {
            let p = map.point(row.position)
            let isSelected = row.uvw == selected
            let r = isSelected ? Self.dotRadius.picked : Self.dotRadius.plain
            let dot = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
            context.fill(dot, with: isSelected ? .style(.tint) : .style(.primary))
        }
        // The labels, over every dot: the picked pole's first, then the nearest the beam (the rows' order), each only where it meets none
        // drawn before it.
        let labelled = plan.rows.filter { $0.uvw == selected }
            + plan.rows.filter { $0.uvw != selected && max(abs($0.uvw.x), abs($0.uvw.y), abs($0.uvw.z)) <= Self.labelledIndex }
        var texts: [GraphicsContext.ResolvedText] = []
        var frames: [CGRect] = []
        for row in labelled {
            let p = map.point(row.position)
            let text = context.resolve(Text(row.id).font(.callout.monospacedDigit()).foregroundStyle(row.uvw == selected ? .primary : .secondary))
            let size = text.measure(in: CGSize(width: 200, height: 40))
            texts.append(text)
            frames.append(CGRect(x: p.x + 7, y: p.y - 7 - size.height, width: size.width, height: size.height))
        }
        for i in Self.clear(frames) { context.draw(texts[i], in: frames[i]) }
    }

    /// The frames that are drawn: each one that meets none kept before it, by index. Pure.
    nonisolated static func clear(_ frames: [CGRect]) -> [Int] {
        var kept: [Int] = []
        for i in frames.indices where !kept.contains(where: { frames[$0].intersects(frames[i]) }) { kept.append(i) }
        return kept
    }

    private func pick(at location: CGPoint) {
        // The gesture reports points in the space the canvas draws in.
        guard let size else { return }
        let map = Mapping(size: size, edge: Self.edge)
        let nearest = plan.rows.min { distance(map.point($0.position), location) < distance(map.point($1.position), location) }
        if let nearest, distance(map.point(nearest.position), location) <= Self.pickRadius { selected = nearest.uvw }
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    /// VoiceOver's swipe up and down: the next or the previous zone axis, nearest the beam first.
    private func step(_ direction: AccessibilityAdjustmentDirection) {
        guard !plan.rows.isEmpty else { return }
        let i = plan.rows.firstIndex { $0.uvw == selected }
        switch direction {
        case .increment: selected = plan.rows[min((i ?? -1) + 1, plan.rows.count - 1)].uvw
        case .decrement: selected = plan.rows[max((i ?? 1) - 1, 0)].uvw
        @unknown default: break
        }
    }
}

/// The plane families' names, each beside a short line in its trace's colour and dash, so neither the colour nor the dash is the only
/// way to tell them apart.
private struct DiffractionZoneAxisMapLegend: View {
    let families: [String]
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: 10) {
            ForEach(Array(families.enumerated()), id: \.offset) { i, name in
                Label {
                    Text(name).font(.caption.monospacedDigit())
                } icon: {
                    LegendLine(colour: DiffractionZoneAxisMap.familyColour(i, scheme: scheme, increasedContrast: contrast == .increased),
                               dash: OverlaySignal.zoneAxisFamily(i).dash)
                }
            }
        }
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }
}

/// The zone axes near the beam as a list under the map (#1351), nearest first: each with its angle from the beam and, with a calibrated
/// axis, the tilts that bring it on. A row is picked by a click or a tap anywhere on it, so no dot has to be hit.
struct DiffractionZoneAxisList: View {
    let plan: TiltPlan
    @Binding var selected: SIMD3<Int>?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(DiffractionHolderSection.offered(plan, selected: selected)) { row in
                    let isPicked = row.uvw == selected
                    Button { selected = row.uvw } label: {
                        HStack(spacing: 12) {
                            Text(row.id).fontWeight(isPicked ? .semibold : .regular)
                            Text(DiffractionZoneAxisMapText.angle(row)).foregroundStyle(.secondary)
                            Spacer(minLength: 8)
                            if let tilts = DiffractionZoneAxisMapText.tilts(row) { Text(tilts).foregroundStyle(.secondary) }
                            Image(systemName: "checkmark").opacity(isPicked ? 1 : 0).accessibilityHidden(true)
                        }
                        .monospacedDigit()
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: LayoutPolicy.touchRowHeight)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isPicked ? .isSelected : [])
                    Divider()
                }
            }
        }
        .accessibilityLabel("Zone axes near the beam")
        .accessibilityIdentifier("diffraction.holder.zones")
    }
}

/// The map's words. Pure.
nonisolated enum DiffractionZoneAxisMapText {
    /// The plane families of the traces, each once, in the kit's order.
    static func families(_ plan: TiltPlan) -> [String] {
        var seen: Set<String> = []
        return plan.traces.map(\.family).filter { seen.insert($0).inserted }
    }

    /// A row's angle from the beam: "45.0°".
    static func angle(_ row: TiltListRow, locale: Locale = .autoupdatingCurrent) -> String {
        "\(Num.fixed(row.angleFromBeamDeg, 1, locale: locale))°"
    }

    /// The tilts that bring a row's zone axis onto the beam: "α 24.1°, β -26.6°", with "out of range" where the holder does not reach
    /// them; nil while the tilt axis is not calibrated.
    static func tilts(_ row: TiltListRow, locale: Locale = .autoupdatingCurrent) -> String? {
        guard let target = row.target, let reachable = row.reachable else { return nil }
        let text = "α \(Num.fixed(target.alpha, 1, locale: locale))°, β \(Num.fixed(target.beta, 1, locale: locale))°"
        return reachable ? text : text + ", out of range"
    }

    /// "24 zone axes and 3 plane families ({1 1 1}, {2 0 0}, {2 2 0}); [1 1 0] picked, 12.4° from the beam".
    static func spoken(_ plan: TiltPlan, selected: SIMD3<Int>?) -> String {
        let names = Self.families(plan)
        var text = "\(plan.rows.count) zone \(plan.rows.count == 1 ? "axis" : "axes") and \(names.count) plane "
            + (names.count == 1 ? "family" : "families")
        if !names.isEmpty { text += " (\(names.joined(separator: ", ")))" }
        if let uvw = selected, let row = plan.row(uvw) {
            text += "; \(row.id) picked, \(Num.fixed(row.angleFromBeamDeg, 1))° from the beam"
        }
        return text
    }
}

/// A legend's short line in a series' colour and dash (#923): the key of a chart or a map whose series differ by both.
struct LegendLine: View {
    let colour: Color
    var dash: [CGFloat] = []

    var body: some View {
        Canvas { context, size in
            var line = Path()
            line.move(to: CGPoint(x: 0, y: size.height / 2))
            line.addLine(to: CGPoint(x: size.width, y: size.height / 2))
            context.stroke(line, with: .color(colour), style: StrokeStyle(lineWidth: 2, dash: dash))
        }
        .frame(width: LayoutPolicy.zoneAxisLegendLine.width, height: LayoutPolicy.zoneAxisLegendLine.height)
        .accessibilityHidden(true)
    }
}
