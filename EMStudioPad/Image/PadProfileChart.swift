//
//  PadProfileChart.swift
//  Role: the values along the profile, in the tray: the raw values, never the display window. A finger on the chart reads one.
//

import Charts
import ImagoCore
import ShellPad
import SwiftUI
import TEMBase
import TEMCore
import TEMSession

struct PadProfileChart: View {
    let page: PadImagePage
    /// The position a finger reads, in the shown unit.
    @State private var read: Double?
    /// The topmost number stands half above the chart.
    @ScaledMetric(relativeTo: .caption) private var numberGap = 12.0

    private struct Sample: Identifiable {
        let id: Int
        let position: Double
        let value: Double
    }

    var body: some View {
        if let profile = page.profile, let mark = page.current, let image = page.image, !profile.samples.isEmpty {
            let shown = MarkFormat.chartPositions(profile, x: image.x, y: image.y)
            // A line across a picture of 19,000 px has as many samples; the chart is drawn anew with every move of the finger.
            let samples = MarkFormat.chartedSamples(profile.samples, columns: 600).map { Sample(id: $0, position: shown.positions[$0], value: profile.samples[$0]) }
            let reading = read.flatMap { at in
                shown.positions.indices.min { abs(shown.positions[$0] - at) < abs(shown.positions[$1] - at) }
                    .map { Sample(id: $0, position: shown.positions[$0], value: profile.samples[$0]) }
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Intensity").foregroundStyle(.padSecondary)
                    Spacer()
                    if let reading {
                        Text("\(MarkFormat.position(reading.position, along: mark, x: image.x, y: image.y)) \(shown.unit) \u{00B7} \(UnitDisplay.number(reading.value, digits: 5))")
                            .monospacedDigit()
                    }
                }
                .font(.subheadline)
                Chart {
                    ForEach(samples) { sample in
                        LineMark(x: .value("Position", sample.position), y: .value("Intensity", sample.value))
                    }
                    if let reading {
                        RuleMark(x: .value("Position", reading.position)).foregroundStyle(.secondary).lineStyle(StrokeStyle(lineWidth: 1))
                        PointMark(x: .value("Position", reading.position), y: .value("Intensity", reading.value))
                    }
                }
                .padding(.top, numberGap - 4)
                .foregroundStyle(.blue)
                .chartXScale(domain: 0...max(shown.positions.last ?? 1, .leastNonzeroMagnitude))
                .chartYScale(domain: .automatic(includesZero: false))
                .chartXSelection(value: $read)
                .chartXAxis {
                    AxisMarks { value in
                        AxisTick()
                        AxisValueLabel { if let number = value.as(Double.self) { Text(UnitDisplay.number(number)).foregroundStyle(.padSecondary) } }
                    }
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
