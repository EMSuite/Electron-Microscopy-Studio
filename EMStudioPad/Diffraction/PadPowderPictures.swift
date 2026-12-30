//
//  PadPowderPictures.swift
//  Role: the Powder step's two pictures: the calculated rings as arcs on the pattern, the crystal's on the right and the compared phase's on the
//        left, so that the recorded rings between them stay to be seen; and the calculated peaks over q or 2θ with the fitted rings above them.
//

import Charts
import ImagoCore
import ShellCanvas
import ShellControls
import ShellPad
import SwiftUI
import TEMCore
import TEMSession

struct PadPowderRings: View {
    let page: PadPatternPage
    let table: PowderTable
    let context: PadPictureContext
    let geometry: CanvasGeometry

    private struct Arc {
        let row: PowderRow
        let radius: CGFloat
        let isSelected: Bool
        /// The middle of the arc, in degrees clockwise from the right.
        var middle: Double { row.phaseIndex == 0 ? 0 : 180 }
    }

    /// Half of an arc's angle.
    private static let half = 50.0

    var body: some View {
        let arcs = arcs
        if let centre = page.analysis.centre {
            let middle = geometry.point(ofPixel: PictureCorner.canvasPoint(ImagePoint(x: centre.column, y: centre.row)))
            Canvas { ctx, _ in
                for arc in arcs {
                    let colour = DiffractionPowderChart.phaseColours[arc.row.phaseIndex % DiffractionPowderChart.phaseColours.count]
                    let path = Path { path in
                        let half = arc.isSelected ? 180 : Self.half
                        path.addArc(center: middle, radius: arc.radius, startAngle: .degrees(arc.middle - half), endAngle: .degrees(arc.middle + half), clockwise: false)
                    }
                    // A weak ring is drawn fainter, never too faint to be found.
                    var layer = ctx
                    layer.opacity = arc.isSelected ? 1 : 0.4 + 0.6 * (arc.row.intensity / 100).squareRoot()
                    layer.strokeOnPicture(path, with: colour, width: arc.isSelected ? PictureLook.selectedMarkWidth : PictureLook.markWidth,
                                          dash: OverlaySignal.powderPhase(arc.row.phaseIndex).dash)
                }
                var taken = context.covered
                for arc in arcs.sorted(by: { ($0.isSelected ? 200 : $0.row.intensity) > ($1.isSelected ? 200 : $1.row.intensity) }) {
                    let word = ctx.resolve(Text(arc.row.hkl).font(PictureLook.labelFont).foregroundStyle(.white))
                    let size = word.measure(in: geometry.pane), angle = Angle.degrees(arc.row.phaseIndex == 0 ? -Self.half : 180 + Self.half).radians
                    let at = CGPoint(x: middle.x + arc.radius * cos(angle), y: middle.y + arc.radius * sin(angle) - size.height / 2 - 3)
                    let plate = CGRect(x: at.x - size.width / 2 - PictureLook.labelPadding, y: at.y - size.height / 2 - 1,
                                       width: size.width + 2 * PictureLook.labelPadding, height: size.height + 2)
                    guard context.clear.contains(plate), !taken.contains(where: { $0.intersects(plate) }) else { continue }
                    taken.append(plate)
                    ctx.fillLabelPlate(plate)
                    ctx.draw(word, at: at)
                }
            }
            .pictureMarks()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private var arcs: [Arc] {
        guard table.settings.kind == .rings, let calibration = page.calibration else { return [] }
        return table.rows.compactMap { row in
            let radius = calibration.radius(q: row.position) * geometry.pointsPerPixel
            return radius.isFinite && radius > 0 ? Arc(row: row, radius: radius, isSelected: row.id == page.powderPeakID) : nil
        }
    }
}

struct PadPowderChart: View {
    let page: PadPatternPage
    let match: PadPowderMatch
    let context: PadPictureContext

    private var table: PowderTable { match.table }
    private var axis: String { table.settings.kind == .xray ? "2θ (°)" : "q (Å⁻¹)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text("Intensity (of 100)").foregroundStyle(.padSecondary)
                Spacer(minLength: 0)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) { legend }
                    VStack(alignment: .leading, spacing: 2) { legend }
                }
            }
            .accessibilityHidden(true)
            chart
            Text(axis).foregroundStyle(.padSecondary).frame(maxWidth: .infinity).accessibilityHidden(true)
        }
        .font(.subheadline)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .placed(at: context.clear)
    }

    @ViewBuilder private var legend: some View {
        ForEach(table.phases.indices, id: \.self) { index in
            HStack(spacing: 6) {
                LegendLine(colour: Self.colour(index), dash: OverlaySignal.powderPhase(index).dash)
                Text(table.phases[index].name).fixedSize()
            }
        }
        if !match.rings.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: "arrowtriangle.down.fill").imageScale(.small)
                Text("Fitted rings").fixedSize()
            }
        }
    }

    private static func colour(_ phase: Int) -> Color { DiffractionPowderChart.phaseColours[phase % DiffractionPowderChart.phaseColours.count] }

    private var chart: some View {
        let range = table.settings.range, selected = table.rows.first { $0.id == page.powderPeakID }
        return Chart {
            ForEach(table.rows) { row in
                RuleMark(x: .value(axis, row.position), yStart: .value("Intensity", 0), yEnd: .value("Intensity", row.intensity))
                    .foregroundStyle(Self.colour(row.phaseIndex))
                    .lineStyle(StrokeStyle(lineWidth: row.id == selected?.id ? 4 : 2, dash: OverlaySignal.powderPhase(row.phaseIndex).dash))
            }
            // Above the strongest peak, so a ring's place is read against the sticks and none is hidden.
            ForEach(match.rings.filter { range.contains($0.q) }) { ring in
                PointMark(x: .value(axis, ring.q), y: .value("Intensity", 108))
                    .symbol { Image(systemName: "arrowtriangle.down.fill").font(.caption2).foregroundStyle(Color.primary) }
                    .annotation(position: .top, spacing: 0) { Text("\(ring.number)").font(.caption).foregroundStyle(Color.primary) }
            }
        }
        .chartXScale(domain: range.lowerBound ... range.upperBound)
        .chartYScale(domain: 0 ... (match.rings.isEmpty ? 100 : 120))
        .chartYAxis {
            AxisMarks(position: .leading, values: [0, 25, 50, 75, 100]) { value in
                AxisGridLine()
                AxisValueLabel { if let number = value.as(Int.self) { Text("\(number)").foregroundStyle(.padSecondary) } }
            }
        }
        .chartXAxis {
            AxisMarks { value in
                AxisTick()
                AxisValueLabel { if let number = value.as(Double.self) { Text(UnitDisplay.number(number)).foregroundStyle(.padSecondary) } }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { area in
                Color.clear.contentShape(.rect).gesture(SpatialTapGesture().onEnded { tap in
                    guard let plot = proxy.plotFrame.map({ area[$0] }) else { return }
                    func distance(_ row: PowderRow) -> CGFloat { proxy.position(forX: row.position).map { abs($0 + plot.minX - tap.location.x) } ?? .infinity }
                    let nearest = table.rows.min { distance($0) < distance($1) }
                    page.selectPowderPeak(nearest.flatMap { distance($0) <= 22 ? $0.id : nil })
                })
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Powder pattern")
        .accessibilityValue(table.phases.indices.map { table.headline(phase: $0, locale: UnitDisplay.reader) }.joined(separator: ". "))
        .accessibilityIdentifier("pad.pattern.powder.chart")
    }
}
