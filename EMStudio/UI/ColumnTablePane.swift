//
//  ColumnTablePane.swift
//  Role: the Atom Columns tab under the image: the result in words with what to know about it, and below it the curve the smallest distance
//        is read from (before a search), the table of columns, or the mean of each row across the image (distances and strain). ⌘C copies the
//        row selected as the table shows it. The points and rows are `ColumnChart` and `ColumnRow` (TEMCore); the words are `ColumnFormat`'s.
//

import Charts
import SwiftUI
import TEMBase
import TEMCore
import TEMSession

struct ColumnTablePane: View {
    let analysis: ColumnAnalysis
    let image: ColumnImage
    /// The image's own notes, which say when it is a render.
    let notes: [String]
    /// The result as the line above the picture says it with its warnings; nil while it says something else.
    let line: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ColumnResultWords(analysis: analysis, notes: notes, line: line)
            if let report = analysis.report, analysis.show == .columns, !analysis.showsPreview {
                ColumnTable(analysis: analysis, report: report, scale: image.scale)
            } else if let chart = analysis.chart {
                ColumnChartView(chart: chart, isCurve: analysis.showsPreview)
                if !chart.note.isEmpty {
                    Text(chart.note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Spacer(minLength: 0)
            }
        }
        .padding(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// The result as one sentence and its detail, then the warnings; what the line above the picture says is not said again.
private struct ColumnResultWords: View {
    let analysis: ColumnAnalysis
    let notes: [String]
    let line: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let words = analysis.words() {
                if words.title != line { Text(words.title).accessibilityIdentifier("columns.result") }
                if !words.detail.isEmpty { Text(words.detail).foregroundStyle(.secondary) }
            }
            if let failure = analysis.viewFailure, failure != line {
                Label { Text(failure) } icon: { Image(systemName: "xmark.octagon.fill").foregroundStyle(.orange) }
            }
            if line == nil, let report = analysis.report, !analysis.showsPreview {
                ForEach(ColumnFormat.warnings(report, notes: notes), id: \.self) { warning in
                    Label { Text(warning) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                }
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .help(ColumnFormat.notes.joined(separator: "\n\n"))
    }
}

// MARK: - The table

private struct ColumnTable: View {
    let analysis: ColumnAnalysis
    let report: ColumnReport
    let scale: ParticleScale
    @State private var sortOrder = [KeyPathComparator(\ColumnRow.id)]
    @State private var memo = ColumnRowsMemo()

    var body: some View {
        let rows = memo.rows(analysis.rows, of: report, sortOrder: sortOrder)
        // Read here, so Edit > Copy is offered and dimmed as the selection comes and goes.
        let selected = analysis.selected
        let titles = ColumnTableFormat.titles(unit: scale.unit)
        Table(rows, selection: Binding(get: { analysis.selected }, set: { analysis.select($0) }), sortOrder: $sortOrder) {
            TableColumn(titles[0], value: \.id) { Text(verbatim: "\($0.id)").monospacedDigit() }.width(50)
            TableColumn(titles[1], value: \.x) { Text(ColumnTableFormat.length($0.x, scale)).monospacedDigit() }
            TableColumn(titles[2], value: \.y) { Text(ColumnTableFormat.length($0.y, scale)).monospacedDigit() }
            TableColumn(titles[3], value: \.majorOrder) { Text(ColumnTableFormat.length($0.major, scale)).monospacedDigit() }
            TableColumn(titles[4], value: \.minorOrder) { Text(ColumnTableFormat.length($0.minor, scale)).monospacedDigit() }
            TableColumn(titles[5], value: \.nearestOrder) { Text(ColumnTableFormat.length($0.nearest, scale)).monospacedDigit() }
            TableColumn(titles[6]) { Text($0.note).foregroundStyle(.secondary) }
        }
        .onCopyCommand(perform: selected == nil ? nil : { copied(rows, selected: selected) })
        .accessibilityIdentifier("columns.tableView")
    }

    private func copied(_ rows: [ColumnRow], selected: Int?) -> [NSItemProvider] {
        let picked = rows.filter { $0.id == selected }
        guard !picked.isEmpty else { return [] }
        let text = TableCopyText.text(titles: ColumnTableFormat.titles(unit: scale.unit), rows: picked.map { ColumnTableFormat.cells($0, scale) })
        return [NSItemProvider(object: text as NSString)]
    }
}

/// The rows in the order asked for, sorted again only for another result or order, not on every selection. Held in `@State`; not observed.
final class ColumnRowsMemo {
    private var report: ColumnReport?
    private var order: [KeyPathComparator<ColumnRow>] = []
    private var made: [ColumnRow] = []
    /// How many times the rows were sorted: a test pins that a selection sorts none.
    private(set) var builds = 0

    func rows(_ rows: @autoclosure () -> [ColumnRow], of report: ColumnReport, sortOrder: [KeyPathComparator<ColumnRow>]) -> [ColumnRow] {
        if self.report === report, order == sortOrder { return made }
        made = Self.sorted(rows(), sortOrder)
        self.report = report
        order = sortOrder
        builds += 1
        return made
    }

    private static func sorted(_ rows: [ColumnRow], _ order: [KeyPathComparator<ColumnRow>]) -> [ColumnRow] {
        let numbers: [(path: PartialKeyPath<ColumnRow>, value: (ColumnRow) -> Double)] = [
            (\ColumnRow.id, { Double($0.id) }), (\ColumnRow.x, { $0.x }), (\ColumnRow.y, { $0.y }), (\ColumnRow.majorOrder, { $0.majorOrder }),
            (\ColumnRow.minorOrder, { $0.minorOrder }), (\ColumnRow.nearestOrder, { $0.nearestOrder }),
        ]
        // The last asked for decides, the ones before it among equals.
        return order.reversed().reduce(rows) { sorted, comparator in
            guard let number = numbers.first(where: { $0.path == comparator.keyPath }) else { return sorted.sorted(using: comparator) }
            return ColumnRow.sorted(sorted, by: number.value, descending: comparator.order == .reverse)
        }
    }
}

// MARK: - The chart

private struct ColumnChartView: View {
    let chart: ColumnChart
    /// The curve of a search's settings: a line without points.
    let isCurve: Bool

    private func numbers(_ axis: ColumnChart.Axis) -> some AxisContent {
        AxisMarks(values: axis.ticks) { value in
            AxisGridLine()
            AxisTick()
            AxisValueLabel {
                if let number = value.as(Double.self) { Text(axis.text(number)) }
            }
        }
    }

    var body: some View {
        // Strings, not interpolated literals: those take the LocalizedStringKey overload, which traps Charts' layout now and then.
        let xTitle = chart.xTitle, yTitle = chart.yTitle, x = chart.xAxis, y = chart.yAxis
        Chart {
            if chart.marksZero { zeroLine }
            errors(xTitle, yTitle)
            line(xTitle, yTitle)
            if !isCurve { places(xTitle, yTitle) }
            if let chosen = chart.chosen { choice(chosen, xTitle) }
        }
        .chartXScale(domain: x.domain, range: .plotDimension(padding: 8))
        .chartYScale(domain: y.domain)
        .chartXAxis { numbers(x) }
        .chartYAxis { numbers(y) }
        .chartXAxisLabel(xTitle, alignment: .center)
        .chartYAxisLabel(yTitle)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityLabel(yTitle)
        .accessibilityIdentifier("columns.chart")
    }

    private var zeroLine: some ChartContent {
        RuleMark(y: .value("Zero", 0.0)).foregroundStyle(Color.secondary).lineStyle(StrokeStyle(lineWidth: 1))
    }

    private func line(_ xTitle: String, _ yTitle: String) -> some ChartContent {
        ForEach(chart.points) { point in
            LineMark(x: .value(xTitle, point.x), y: .value(yTitle, point.y))
        }
    }

    private func places(_ xTitle: String, _ yTitle: String) -> some ChartContent {
        ForEach(chart.points) { point in
            PointMark(x: .value(xTitle, point.x), y: .value(yTitle, point.y)).symbolSize(24)
        }
    }

    private func errors(_ xTitle: String, _ yTitle: String) -> some ChartContent {
        ForEach(chart.points.filter { $0.error != nil }) { point in
            let error = point.error ?? 0
            RuleMark(x: .value(xTitle, point.x), yStart: .value(yTitle, point.y - error), yEnd: .value(yTitle, point.y + error))
                .foregroundStyle(Color.secondary)
                .lineStyle(StrokeStyle(lineWidth: 1))
        }
    }

    private func choice(_ x: Double, _ xTitle: String) -> some ChartContent {
        RuleMark(x: .value(xTitle, x)).foregroundStyle(Color.orange).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
    }
}
