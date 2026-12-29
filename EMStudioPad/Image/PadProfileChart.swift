//
//  PadProfileChart.swift
//  Role: the values along the profile, in the tray: the raw values, never the display window. A finger on the chart reads one.
//

import Charts
import ImagoCore
import ShellCanvas
import ShellPad
import SwiftUI
import TEMBase
import TEMCore
import TEMSession

struct PadProfileChart: View {
    let page: PadImagePage
    /// The topmost number stands half above the chart.
    @ScaledMetric(relativeTo: .caption) private var numberGap = 12.0
    /// The last number stands half beside the chart, further than the tray's margin at the large text sizes.
    @ScaledMetric(relativeTo: .caption) private var endGap = 6.0

    private struct Sample: Identifiable {
        let id: Int
        let position: Double
        let value: Double
    }

    /// A number centred under its tick, which the chart's own label is not: it stands beside it.
    @AxisMarkBuilder private func place(_ number: Double, isEnd: Bool = false) -> some AxisMark {
        AxisTick(length: 4)
        // At the chart's end a label that begins there is not drawn either.
        AxisValueLabel(anchor: isEnd ? .topTrailing : .topLeading, collisionResolution: .disabled, horizontalSpacing: 0, verticalSpacing: 6) {
            // A label without a width is not drawn.
            Text(UnitDisplay.number(number, digits: 3)).foregroundStyle(.padSecondary).fixedSize().frame(width: 1)
        }
    }

    var body: some View {
        if let profile = page.profile, let mark = page.current, let image = page.image, !profile.samples.isEmpty {
            let shown = MarkFormat.chartPositions(profile, x: image.x, y: image.y)
            // A line across a picture of 19,000 px has as many samples; the chart is drawn anew with every move of the finger.
            let samples = MarkFormat.chartedSamples(profile.samples, columns: 600).map { Sample(id: $0, position: shown.positions[$0], value: profile.samples[$0]) }
            let last = Double(max(shown.positions.count - 1, 1))
            let reading = page.profileReading.map { at in
                let index = min(max(Int((at * last).rounded()), 0), shown.positions.count - 1)
                return Sample(id: index, position: shown.positions[index], value: profile.samples[index])
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Intensity").foregroundStyle(.padSecondary).accessibilityHidden(true)
                    Spacer()
                    if let reading {
                        Text("\(MarkFormat.position(reading.position, along: mark, x: image.x, y: image.y)) \(shown.unit) \u{00B7} \(UnitDisplay.number(reading.value, digits: 5))")
                            .monospacedDigit()
                            .accessibilityHidden(true)
                    }
                    if page.measurements.marks.count > 1 { back }
                }
                .font(.subheadline)
                VStack(spacing: 4) {
                    Chart {
                        ForEach(samples) { sample in
                            LineMark(x: .value("Position", sample.position), y: .value("Intensity", sample.value))
                        }
                        if let reading {
                            RuleMark(x: .value("Position", reading.position)).foregroundStyle(.secondary).lineStyle(StrokeStyle(lineWidth: 1))
                            PointMark(x: .value("Position", reading.position), y: .value("Intensity", reading.value))
                        }
                    }
                    .padding(.top, numberGap + 2)
                    .padding(.trailing, endGap)
                    .foregroundStyle(.blue)
                    .chartXScale(domain: 0...max(shown.positions.last ?? 1, .leastNonzeroMagnitude))
                    .chartYScale(domain: .automatic(includesZero: false))
                    // What was read stays when the finger lifts, here and as a point on the line, until the line changes.
                    .chartXSelection(value: Binding(get: { reading?.position }, set: { at in
                        guard let at, let nearest = shown.positions.indices.min(by: { abs(shown.positions[$0] - at) < abs(shown.positions[$1] - at) }) else { return }
                        page.profileReading = Double(nearest) / last
                    }))
                    .chartXAxis {
                        let end = shown.positions.last ?? 1
                        AxisMarks { value in
                            // The line's own end is named; a round number close to it would run into it.
                            if let number = value.as(Double.self), number < end * 0.92 { place(number) }
                        }
                        AxisMarks(values: [end]) { _ in place(end, isEnd: true) }
                    }
                    .chartYAxis {
                        AxisMarks(position: .leading) { value in
                            AxisGridLine()
                            AxisValueLabel { if let number = value.as(Double.self) { Text(UnitDisplay.number(number)).foregroundStyle(.padSecondary) } }
                        }
                    }
                    Text("Position (\(shown.unit))")
                        .font(.subheadline)
                        .foregroundStyle(.padSecondary)
                        .frame(maxWidth: .infinity)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Line profile")
                .accessibilityValue(MarkFormat.profileSummary(profile, of: mark, x: image.x, y: image.y))
                .accessibilityIdentifier("pad.image.profile")
            }
        }
    }

    /// The way back to the table, for a finger that finds no free ground beside the line.
    private var back: some View {
        Button { page.canvas.selection = nil } label: {
            // At the large text sizes the reading has the room.
            ViewThatFits(in: .horizontal) {
                Label("All Measurements", systemImage: "list.bullet").fixedSize()
                Image(systemName: "list.bullet").accessibilityLabel("All Measurements")
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
        .hoverEffect(.highlight)
        // As high as a finger needs, without the height of the plot.
        .padding(.vertical, -10)
        .accessibilityIdentifier("pad.image.marks.all")
    }
}
