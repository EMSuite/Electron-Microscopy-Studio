//
//  ImageRoomSeries.swift
//  Role: an image series' drift-corrected sum in the Image room (#1382): the Series section of the inspector (how the frames are added and
//        which are left out; how the drift is measured is behind More Settings) and the Drift tab under the picture (where the specimen
//        went, frame by frame, as a chart and a table that leaves frames out). Align and Sum is the toolbar's verb in Measure, its line
//        above the picture (`RoomPrimaryAction`, `ResultHeader.sum`). Presentation only: the numbers are `DriftSum`'s, the words
//        `SeriesWords`'.
//

import Charts
import ShellControls
import ShellInspector
import ShellLayout
import SwiftUI
import TEMCore
import TEMSession

// MARK: - The inspector

/// How the frames are added.
struct ImageRoomSeriesSection: View {
    @Environment(AppState.self) private var appState
    let item: OpenItem

    var body: some View {
        if let series = item.series {
            InspectorSection("Series") { rows(series) }
                .disabled(series.isRunning)
        }
    }

    @ViewBuilder private func rows(_ series: DriftSumModel) -> some View {
        let sum = series.sumSettings
        let doubted = series.doubted.map(\.index).filter { !sum.leftOut.contains($0) }
        Group {
            SegmentedPicker(label: "Add as", items: [(DriftSum.SumSettings.Value.sum, .title("Sum")), (.mean, .title("Mean"))],
                            selection: Binding(get: { sum.value }, set: { new in series.changeSum { $0.value = new } }))
                .accessibilityIdentifier("image.series.value")
            SegmentedPicker(label: "Area", items: [(DriftSum.SumSettings.Area.common, .title("Shared Area")), (.whole, .title("Whole Area"))],
                            selection: Binding(get: { sum.area }, set: { new in series.changeSum { $0.area = new } }))
                .help("Shared Area keeps what every frame shows. Whole Area keeps the first frame's size, with fewer frames at the edges.")
                .accessibilityIdentifier("image.series.area")
            if !sum.leftOut.isEmpty { InspectorValueRow("Left out", SeriesWords.names(sum.leftOut.sorted())) }
            if !sum.leftOut.isEmpty || !doubted.isEmpty {
                InspectorActionRow {
                    if !doubted.isEmpty {
                        Button("Leave Out Doubted") { series.leaveOutDoubted() }
                            .disabled(!series.canLeaveOut(doubted))
                            .help("\(SeriesWords.names(doubted)): the Drift tab says why")
                            .accessibilityIdentifier("image.series.leaveOutDoubted")
                    }
                    if !sum.leftOut.isEmpty {
                        Button("Add All") { series.changeSum { $0.leftOut = [] } }
                            .accessibilityIdentifier("image.series.addAll")
                    }
                }
            }
            if !doubted.isEmpty, !series.canLeaveOut(doubted) { InspectorNote("Too few frames are left without the doubted ones. \(SeriesWords.twoStay)") }
            if series.isCurrent {
                InspectorActionRow {
                    Button("Show Sum") { Task { await appState.showSum(of: item) } }
                        .disabled(appState.isMaking(from: item))
                        .accessibilityIdentifier("image.series.showSum")
                }
            }
            if series.isCurrent, appState.sumHasOldScale(item) { InspectorWarning(SeriesWords.oldScale) }
            if series.result == nil {
                InspectorNote(SeriesWords.intro)
            } else if !series.isCurrent, !series.isRunning {
                InspectorWarning(SeriesWords.settingsChanged, systemImage: "arrow.triangle.2.circlepath")
            }
        }
    }
}

/// How the drift is measured, behind More Settings: the defaults fit most series.
struct ImageRoomSeriesDetailsSection: View {
    let item: OpenItem

    var body: some View {
        if let series = item.series {
            InspectorSection("Alignment") { rows(series) }
                .disabled(series.isRunning)
        }
    }

    @ViewBuilder private func rows(_ series: DriftSumModel) -> some View {
        let measure = series.measureSettings
        Group {
            InspectorRow("Compare with") {
                Picker("Compare with", selection: Binding(get: { measure.reference }, set: { new in series.changeMeasure { $0.reference = new } })) {
                    ForEach(DriftSum.Reference.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .help("The frame before suits a specimen that changes, with frames that are not noisy")
                .accessibilityIdentifier("image.series.reference")
            }
            InspectorSwitchRow("Second pass", isOn: Binding(get: { measure.refines }, set: { new in series.changeMeasure { $0.refines = new } }))
                .help("Compares every frame once more with the mean of all the others")
                .accessibilityIdentifier("image.series.refines")
            InspectorRow("Smoothing σ") {
                OptionalNumericField(title: "Smoothing sigma", value: measure.smoothing,
                                     format: FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...3)), unit: "px", prompt: "2") { new in
                    series.changeMeasure { $0.smoothing = min(max(new, 0), DriftSum.largestSmoothing) }
                }
                .help("Only for finding the drift, from 0 to \(Int(DriftSum.largestSmoothing)) px. The sum is not smoothed.")
                .accessibilityIdentifier("image.series.smoothing")
            }
            InspectorSwitchRow("Shift by parts of a pixel", isOn: Binding(
                get: { series.sumSettings.step == .partPixels }, set: { new in series.changeSum { $0.step = new ? .partPixels : .wholePixels } }))
                .help("Off, every frame moves by whole pixels and its counts stay as recorded. On, values between pixels are computed.")
                .accessibilityIdentifier("image.series.partPixels")
            InspectorNote(SeriesWords.jumpNote)
        }
    }
}

// MARK: - The Drift tab

/// One frame in the Drift tab.
nonisolated struct DriftRow: Identifiable, Hashable, Sendable {
    /// From 0.
    let id: Int
    /// Where the specimen went since the first frame, in pixels: right and down are positive.
    let right: Double
    let down: Double
    let distance: String
    let match: Double?
    let note: String
    let isAdded: Bool
    let isDoubted: Bool

    static func rows(_ drift: OpenItem.ShownDrift, locale: Locale = UnitDisplay.reader) -> [DriftRow] {
        let loose = Set(drift.measurement.loose.map(\.index))
        return drift.measurement.frames.map { frame in
            DriftRow(id: frame.index, right: frame.drift.x, down: frame.drift.y,
                     distance: SeriesWords.length(frame.drift, x: drift.x, y: drift.y, locale: locale), match: frame.match,
                     note: SeriesWords.note(frame, isLoose: loose.contains(frame.index)), isAdded: !drift.sum.leftOut.contains(frame.index),
                     isDoubted: frame.doubt != nil)
        }
    }
}

/// Where the specimen went: the chart, and a row a frame. In a series a row shows its frame, and its switch leaves the frame out of the next
/// sum; beside a sum both only say what the sum is made of.
struct ImageDriftPane: View {
    @Environment(AppState.self) private var appState
    let item: OpenItem

    var body: some View {
        if let drift = item.shownDrift {
            let rows = DriftRow.rows(drift)
            HStack(spacing: 16) {
                DriftChart(rows: rows)
                    .frame(minWidth: LayoutPolicy.driftChartWidth.min, idealWidth: LayoutPolicy.driftChartWidth.ideal,
                           maxWidth: LayoutPolicy.driftChartWidth.max)
                DriftTable(rows: rows, item: item, items: appState.openItems)
            }
            .padding(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
        } else {
            ImageTableEmpty(text: ImageTableWords.noDrift)
        }
    }
}

private struct DriftChart: View {
    let rows: [DriftRow]

    /// Strings, not interpolated literals: a LocalizedStringKey title traps Charts' layout now and then (`MeasureProfileChart`).
    private static let frameTitle = "Frame", driftTitle = "Drift (px)", directionTitle = "Direction"
    private static let right = "Right", down = "Down"

    var body: some View {
        Chart {
            ForEach(rows) { row in
                LineMark(x: .value(Self.frameTitle, row.id + 1), y: .value(Self.driftTitle, row.right), series: .value(Self.directionTitle, Self.right))
                    .foregroundStyle(by: .value(Self.directionTitle, Self.right))
                LineMark(x: .value(Self.frameTitle, row.id + 1), y: .value(Self.driftTitle, row.down), series: .value(Self.directionTitle, Self.down))
                    .foregroundStyle(by: .value(Self.directionTitle, Self.down))
                    .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 3]))
            }
        }
        .chartXAxisLabel(Self.frameTitle, alignment: .center)
        .chartYAxisLabel(Self.driftTitle)
        .accessibilityLabel("Drift of the frames")
        .accessibilityIdentifier("image.series.chart")
    }
}

private struct DriftTable: View {
    let rows: [DriftRow]
    let item: OpenItem
    let items: OpenItems

    var body: some View {
        // The sum's own rows are a record; the series' choose what the next sum is made of.
        let series = item.made == nil ? item.series : nil
        Table(rows, selection: Binding(get: { series == nil ? nil : item.requestedFrame }, set: { if series != nil, let frame = $0 { items.showFrame(item, to: frame) } })) {
            TableColumn("Frame") { row in Text(verbatim: "\(row.id + 1)").monospacedDigit() }.width(50)
            TableColumn("In the sum") { row in
                if let series {
                    Toggle("Frame \(row.id + 1) in the sum", isOn: Binding(get: { row.isAdded }, set: { series.setLeftOut(row.id, !$0) }))
                        .labelsHidden()
                        .disabled(series.isRunning || (row.isAdded && !series.canLeaveOut([row.id])))
                        .help(row.isAdded && !series.canLeaveOut([row.id]) ? SeriesWords.twoStay : "")
                        .accessibilityIdentifier("image.series.frame.\(row.id + 1)")
                } else {
                    Text(row.isAdded ? "Yes" : "Left out")
                }
            }.width(80)
            TableColumn("Drift") { row in Text(row.distance).monospacedDigit() }
            TableColumn("Match") { row in Text(row.match.map { UnitDisplay.fixed($0, places: 2) } ?? "").monospacedDigit() }.width(60)
            TableColumn("Note") { row in Text(row.note).foregroundStyle(row.isDoubted ? Color.orange : Color.secondary).help(row.note) }
        }
        .accessibilityIdentifier("image.series.table")
    }
}
