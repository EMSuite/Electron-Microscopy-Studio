//
//  PadZoneAxisMap.swift
//  Role: the zone axes around the beam on iPad, drawn as the pattern lies: the beam in the middle, 60° at the edge. Every position is the
//        plan's (`TiltPlan`), the families' colours and dashes are the Mac's map's. A name stands clear of every dot, or is left out.
//

import ShellControls
import ShellPad
import SwiftUI
import TEMCore
import TEMSession

struct PadZoneAxisMap: View {
    let page: PadPatternPage
    let context: PadPictureContext
    @State private var size = CGSize.zero
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Group {
            if let plan = page.tiltPlan {
                VStack(spacing: 8) {
                    canvas(plan)
                    PadZoneAxisLegend(plan: plan)
                }
            }
        }
        .placed(at: context.clear)
    }

    /// The plan's stereographic positions to points: its first coordinate runs down the pattern's rows, its second along its columns.
    private nonisolated struct Mapping {
        /// 60° from the beam, in projected units.
        static let edge = tan(30 * Double.pi / 180)
        let centre: CGPoint
        let radius: CGFloat

        init(_ size: CGSize) {
            centre = CGPoint(x: size.width / 2, y: size.height / 2)
            radius = max(0, min(size.width, size.height) / 2 - 8)
        }

        func point(_ p: SIMD2<Double>) -> CGPoint {
            CGPoint(x: centre.x + CGFloat(p.y / Self.edge) * radius, y: centre.y + CGFloat(p.x / Self.edge) * radius)
        }
    }

    private func canvas(_ plan: TiltPlan) -> some View {
        Canvas { ctx, size in draw(plan, into: &ctx, size: size) }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .contentShape(.rect)
            .gesture(SpatialTapGesture().onEnded { tap in
                let map = Mapping(size)
                func distance(_ row: TiltListRow) -> CGFloat { hypot(map.point(row.position).x - tap.location.x, map.point(row.position).y - tap.location.y) }
                let nearest = plan.rows.min { distance($0) < distance($1) }.flatMap { distance($0) <= DiffractionZoneAxisMap.pickRadius ? $0 : nil }
                page.selectZoneAxis(nearest?.uvw)
            })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Zone-axis map")
            .accessibilityValue(DiffractionZoneAxisMapText.spoken(plan, selected: page.holder.selected))
            .accessibilityAdjustableAction { direction in
                guard !plan.rows.isEmpty else { return }
                let now = plan.rows.firstIndex { $0.uvw == page.holder.selected }
                switch direction {
                case .increment: page.selectZoneAxis(plan.rows[min((now ?? -1) + 1, plan.rows.count - 1)].uvw)
                case .decrement: page.selectZoneAxis(plan.rows[max((now ?? 1) - 1, 0)].uvw)
                @unknown default: break
                }
            }
            .accessibilityIdentifier("pad.pattern.tilt.map")
    }

    private func draw(_ plan: TiltPlan, into ctx: inout GraphicsContext, size: CGSize) {
        let map = Mapping(size), isHigh = contrast == .increased, selected = page.holder.selected
        let disc = Path(ellipseIn: CGRect(x: map.centre.x - map.radius, y: map.centre.y - map.radius, width: 2 * map.radius, height: 2 * map.radius))
        ctx.stroke(disc, with: .style(.secondary), lineWidth: 1)
        ctx.stroke(Path { path in
            path.move(to: CGPoint(x: map.centre.x - 6, y: map.centre.y)); path.addLine(to: CGPoint(x: map.centre.x + 6, y: map.centre.y))
            path.move(to: CGPoint(x: map.centre.x, y: map.centre.y - 6)); path.addLine(to: CGPoint(x: map.centre.x, y: map.centre.y + 6))
        }, with: .style(.secondary), lineWidth: 1)
        var inside = ctx
        inside.clip(to: disc)
        if plan.reach.count > 2 {
            var range = Path()
            range.addLines(plan.reach.map(map.point))
            range.closeSubpath()
            inside.fill(range, with: .style(.tint.opacity(0.12)))
            inside.stroke(range, with: .style(.tint), style: StrokeStyle(lineWidth: 1.5, dash: PadZoneAxisLegend.rangeDash))
        }
        let families = DiffractionZoneAxisMapText.families(plan)
        for trace in plan.traces {
            let family = families.firstIndex(of: trace.family) ?? 0
            var path = Path()
            for segment in trace.points where segment.count > 1 { path.addLines(segment.map(map.point)) }
            inside.stroke(path, with: .color(DiffractionZoneAxisMap.familyColour(family, scheme: scheme, increasedContrast: isHigh)),
                          style: DiffractionZoneAxisMap.traceStyle(family, increasedContrast: isHigh))
        }

        let ground = PictureStage.color(in: scheme)
        var dots: [CGRect] = []
        for row in plan.rows {
            let at = map.point(row.position), isSelected = row.uvw == selected, radius: CGFloat = isSelected ? 7 : 4.5
            let dot = CGRect(x: at.x - radius, y: at.y - radius, width: 2 * radius, height: 2 * radius)
            dots.append(dot)
            // Hollow: the holder does not get there.
            if row.reachable == false {
                ctx.fill(Path(ellipseIn: dot), with: .color(ground))
                ctx.stroke(Path(ellipseIn: dot.insetBy(dx: 0.75, dy: 0.75)), with: isSelected ? .style(.tint) : .style(.primary), lineWidth: 1.5)
            } else {
                ctx.fill(Path(ellipseIn: dot), with: isSelected ? .style(.tint) : .style(.primary))
            }
        }
        let named = plan.rows.filter { $0.uvw == selected } + plan.rows.filter { $0.uvw != selected && max(abs($0.uvw.x), abs($0.uvw.y), abs($0.uvw.z)) <= 1 }
        var taken = dots
        for row in named {
            let isSelected = row.uvw == selected
            let word = ctx.resolve(Text(row.id).font(.callout.monospacedDigit().weight(isSelected ? .semibold : .regular)).foregroundStyle(.primary))
            guard let place = Self.place(for: word.measure(in: size), beside: map.point(row.position), gap: isSelected ? 10 : 8, in: CGRect(origin: .zero, size: size), off: taken)
            else { continue }
            taken.append(place)
            // The traces stay off the word.
            ctx.fill(Path(roundedRect: place, cornerRadius: 4), with: .color(ground.opacity(0.85)))
            ctx.draw(word, in: place)
        }
    }

    /// Where a name of `size` stands beside its dot without touching another dot or name: right, left, above, below, then the corners.
    nonisolated static func place(for size: CGSize, beside dot: CGPoint, gap: CGFloat, in area: CGRect, off taken: [CGRect]) -> CGRect? {
        let sides: [(x: CGFloat, y: CGFloat)] = [(1, 0), (-1, 0), (0, -1), (0, 1), (1, -1), (-1, -1), (1, 1), (-1, 1)]
        return sides.lazy.map { side in
            CGRect(x: dot.x + side.x * (gap + size.width / 2) - size.width / 2, y: dot.y + side.y * (gap + size.height / 2) - size.height / 2,
                   width: size.width, height: size.height)
        }
        .first { place in area.contains(place) && !taken.contains { $0.intersects(place) } }
    }
}

/// What the lines are, in words beside each colour and dash.
private struct PadZoneAxisLegend: View {
    let plan: TiltPlan
    static let rangeDash: [CGFloat] = [6, 4]
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { entries }
            VStack(alignment: .leading, spacing: 2) { entries }
        }
        .font(.subheadline.monospacedDigit())
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var entries: some View {
        ForEach(Array(DiffractionZoneAxisMapText.families(plan).enumerated()), id: \.offset) { index, name in
            entry(name, DiffractionZoneAxisMap.familyColour(index, scheme: scheme, increasedContrast: contrast == .increased), OverlaySignal.zoneAxisFamily(index).dash)
        }
        if plan.reach.count > 2 { entry("Holder\u{2019}s range", .accentColor, Self.rangeDash) }
    }

    private func entry(_ name: String, _ colour: Color, _ dash: [CGFloat]) -> some View {
        HStack(spacing: 6) {
            LegendLine(colour: colour, dash: dash)
            Text(name).fixedSize()
        }
    }
}
