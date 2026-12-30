//
//  PadColumnsResults.swift
//  Role: the Atom Columns step's tray on iPad: the curve the smallest distance is read from (before a search), the table of columns, or the mean
//        of each row across the image (distances and strain). The points and rows are `ColumnChart` and `ColumnRow` (TEMCore).
//

import Charts
import ShellPad
import SwiftUI
import TEMCore
import TEMSession

struct PadColumnsResults: View {
    let page: PadColumns
    let scale: ParticleScale

    var body: some View {
        let analysis = page.analysis
        if analysis.report != nil, analysis.show == .columns, !analysis.showsPreview {
            PadColumnTable(analysis: analysis, scale: scale)
        } else if let chart = analysis.chart {
            VStack(alignment: .leading, spacing: 6) {
                ColumnChartView(chart: chart, isCurve: analysis.showsPreview)
                if !chart.note.isEmpty {
                    Text(chart.note).font(.footnote).foregroundStyle(.padSecondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// The columns found. A row selected is the column selected on the picture. In a narrow window the first column says the place and the distance.
private struct PadColumnTable: View {
    let analysis: ColumnAnalysis
    let scale: ParticleScale
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        let titles = ColumnTableFormat.titles(unit: scale.unit)
        ScrollViewReader { proxy in
            Table(analysis.rows, selection: Binding(get: { analysis.selected }, set: { analysis.select($0) })) {
                TableColumn(titles[0]) { row in
                    if width == .compact { narrow(row) } else { number("\(row.id)") }
                }
                TableColumn(titles[1]) { number(ColumnTableFormat.length($0.x, scale)) }
                TableColumn(titles[2]) { number(ColumnTableFormat.length($0.y, scale)) }
                TableColumn(titles[3]) { number(ColumnTableFormat.length($0.major, scale)) }
                TableColumn(titles[4]) { number(ColumnTableFormat.length($0.minor, scale)) }
                TableColumn(titles[5]) { number(ColumnTableFormat.length($0.nearest, scale)) }
                TableColumn(titles[6]) { Text($0.note).foregroundStyle(.padSecondary) }
            }
            // A column touched on the picture comes into sight here.
            .onChange(of: analysis.selected) { _, id in if let id { proxy.scrollTo(id) } }
        }
        .accessibilityIdentifier("pad.columns.table")
    }

    private func number(_ text: String) -> some View { Text(verbatim: text).monospacedDigit() }

    private func narrow(_ row: ColumnRow) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: "Column \(row.id)" + (row.nearest.map { ", nearest \(ColumnTableFormat.length($0, scale)) \(scale.unit)" } ?? ""))
            Text(verbatim: "x \(ColumnTableFormat.length(row.x, scale)), y \(ColumnTableFormat.length(row.y, scale)) \(scale.unit)")
                .font(.subheadline)
                .foregroundStyle(.padSecondary)
        }
        .monospacedDigit()
    }
}

private struct ColumnChartView: View {
    let chart: ColumnChart
    /// The curve of a search's settings: a line without points.
    let isCurve: Bool

    private func numbers(_ axis: ColumnChart.Axis) -> some AxisContent {
        AxisMarks(values: axis.ticks) { value in
            AxisGridLine()
            AxisTick()
            AxisValueLabel {
                if let number = value.as(Double.self) { Text(axis.text(number)).foregroundStyle(.padSecondary) }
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
        .accessibilityIdentifier("pad.columns.chart")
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
