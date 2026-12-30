//
//  ColumnPictureTests.swift
//  What the Atom Columns step draws, on planted lattices: every mark at its place and in the colour of its value, the ends of the colour
//  scale, the chart's points and the table's rows.
//

import Foundation
import ImagoColumns
import ImagoCore
import TEMBase
import TEMCore
import XCTest

nonisolated final class ColumnPictureTests: XCTestCase {
    private func report(stretch: Double = 0, edits: [ColumnEdit] = []) throws -> (CalibratedImage, ColumnReport) {
        let image = PlantedColumns.image(stretch: stretch)
        return (image, try ColumnCompute.find(image, settings: ColumnSettings(), edits: edits))
    }

    func testTheFittedColumnsAreDotsWithEllipses() throws {
        let (_, report) = try report()
        let picture = ColumnPicture(report)
        XCTAssertEqual(picture.dots.count, report.columns.count)
        XCTAssertEqual(picture.ellipses.count, report.columns.count)
        XCTAssertTrue(picture.failed.isEmpty)
        XCTAssertTrue(picture.groups.isEmpty)
        XCTAssertNil(picture.range)
        for (ellipse, column) in zip(picture.ellipses, report.columns) {
            XCTAssertEqual(ellipse.centre, ImagePoint(x: column.column.x, y: column.column.y))
            XCTAssertEqual(ellipse.major, 2 * column.column.majorSigma)
            XCTAssertEqual(ellipse.minor, 2 * column.column.minorSigma)
        }
        XCTAssertEqual(picture.spacing, 16, accuracy: 0.3)
    }

    func testAnEllipseTurnsCounterClockwiseAsTheImageIsSeen() {
        let column = AtomColumn(x: 10, y: 20, sigmaX: 2, sigmaY: 5, rotation: 0.3, volume: 1, origin: .gaussian)
        let ellipse = ColumnPicture.ellipse(column)
        XCTAssertEqual(ellipse.centre, ImagePoint(x: 10, y: 20))
        XCTAssertEqual(ellipse.major, 10)
        XCTAssertEqual(ellipse.minor, 4)
        XCTAssertEqual(ellipse.angle, 0.3 + .pi / 2, accuracy: 1e-12)
    }

    func testAFailedFitIsMarkedApart() {
        let good = FoundColumn(id: 1, column: AtomColumn(x: 10, y: 20, sigmaX: 2, sigmaY: 2, volume: 1, origin: .gaussian), isAdded: false, nearest: 5)
        let failed = FoundColumn(id: 2, column: AtomColumn(x: 15, y: 20, volume: 0, origin: .failedFit), isAdded: true, nearest: nil)
        let scale = ParticleScale(perPixel: 0.5, unit: "nm")
        let row = ColumnRow(failed, scale: scale)
        XCTAssertNil(row.major)
        XCTAssertNil(row.minor)
        XCTAssertNil(row.nearest)
        XCTAssertEqual(row.note, "added, fit failed")
        XCTAssertLessThan(row.majorOrder, ColumnRow(good, scale: scale).majorOrder)
        let other = ColumnRow(good, scale: scale)
        XCTAssertEqual(other.x, 5)
        XCTAssertEqual(other.y, 10)
        XCTAssertEqual(other.major, 1)
        XCTAssertEqual(other.nearest, 2.5)
        XCTAssertEqual(other.note, "")
    }

    /// The right half is stretched by 4 %: its distances are red, the left half's blue, and no line touches the next.
    func testDistancesAreColouredAroundTheirMean() throws {
        let (_, report) = try report(stretch: 0.04)
        let along = try XCTUnwrap(report.directions.firstIndex { abs(ColumnFormat.angle($0)) < 5 })
        let distances = try ColumnCompute.distances(report, kind: .columnToColumn, direction: along)
        let picture = ColumnPicture(distances, in: report)
        let range = try XCTUnwrap(picture.range)
        XCTAssertEqual(range.unit, "nm")
        XCTAssertEqual(range.middle, distances.mean * PlantedColumns.scale, accuracy: range.reach / 100, "to the digits a colour key has room for")
        XCTAssertGreaterThanOrEqual(range.reach, 2 * distances.deviation * PlantedColumns.scale * (1 - 1e-9))
        XCTAssertEqual(picture.groups.map(\.lines.count).reduce(0, +), distances.links.count)
        XCTAssertEqual(picture.groups.map(\.shade), picture.groups.map(\.shade).sorted())
        for group in picture.groups {
            for line in group.lines {
                let x = (line.from.x + line.to.x) / 2
                if x < 100 { XCTAssertLessThan(group.shade, ColumnPicture.shades / 2) }
                if x > 156 { XCTAssertGreaterThan(group.shade, ColumnPicture.shades / 2) }
                XCTAssertEqual(hypot(line.to.x - line.from.x, line.to.y - line.from.y), 0.56 * 16.3, accuracy: 0.4)
            }
        }
    }

    func testStrainIsADiscOnEveryColumnAndWhiteInTheReference() throws {
        let (image, report) = try report(stretch: 0.03)
        let left = PixelCrop(row: 0, col: 0, height: image.height, width: 110)
        let map = try ColumnCompute.strain(report, reference: left)
        let picture = ColumnPicture(map, .exx, in: report)
        let range = try XCTUnwrap(picture.range)
        XCTAssertEqual(range.middle, 0)
        XCTAssertEqual(range.unit, "%")
        XCTAssertGreaterThanOrEqual(range.reach, 3)
        XCTAssertLessThanOrEqual(range.reach, 5)
        XCTAssertEqual(picture.groups.map(\.lines.count).reduce(0, +), map.values.count)
        let middle = ColumnPicture.shades / 2
        for group in picture.groups {
            for line in group.lines {
                XCTAssertEqual(line.from, line.to)
                if line.from.x < 100 { XCTAssertEqual(group.shade, middle, accuracy: 1) }
                if line.from.x > 156 { XCTAssertGreaterThan(group.shade, middle + 10) }
            }
        }
        XCTAssertEqual(ColumnPicture(map, .rotation, in: report).range?.unit, "°")
    }

    func testAValueBeyondTheScaleHasItsEnd() {
        let range = ColumnRange(middle: 0, reach: 2, unit: "%")
        XCTAssertEqual(ColumnPicture.shade(-9, range), 0)
        XCTAssertEqual(ColumnPicture.shade(-2, range), 0)
        XCTAssertEqual(ColumnPicture.shade(0, range), 32)
        XCTAssertEqual(ColumnPicture.shade(2, range), 64)
        XCTAssertEqual(ColumnPicture.shade(1e300, range), 64)
        XCTAssertEqual(ColumnPicture.shade(.nan, range), 32)
    }

    func testMarksGrowWithTheImageWithinTheirLimits() throws {
        let (_, report) = try report()
        let columns = ColumnPicture(report)
        XCTAssertFalse(columns.showsEllipses(pointsPerPixel: 1))
        XCTAssertTrue(columns.showsEllipses(pointsPerPixel: 4))
        let bars = ColumnPicture(try ColumnCompute.distances(report, kind: .rowToRow, direction: 0), in: report)
        XCTAssertFalse(bars.showsEllipses(pointsPerPixel: 100))
        XCTAssertEqual(bars.width(pointsPerPixel: 0.01), 2.5)
        XCTAssertEqual(bars.width(pointsPerPixel: 2), 2 * bars.markWidth, accuracy: 1e-12)
        XCTAssertEqual(bars.width(pointsPerPixel: 1000), 24)
    }

    func testTheEndsOfAScaleAreReadable() {
        let wanted: [(Double, Double)] = [(1, 1), (1.01, 1.5), (0.0031, 0.005), (2, 2), (7.6, 10), (0.03, 0.03), (55, 75), (0, 1), (.nan, 1)]
        for (value, end) in wanted { XCTAssertEqual(ColumnRange.readable(value), end, accuracy: 1e-9 * end, "\(value)") }
        // Mutation: the mean as it comes, whose five digits do not fit the colour key.
        XCTAssertEqual(ColumnRange.readable(middle: 0.275013, reach: 0.02), 0.275, accuracy: 1e-12)
        XCTAssertEqual(ColumnRange.readable(middle: 22.1347, reach: 1.5), 22.13, accuracy: 1e-12)
    }

    func testTheCurveBeforeTheSearchShowsWhatIsChosen() throws {
        let image = PlantedColumns.image()
        let preview = try ColumnCompute.preview(image, settings: ColumnSettings())
        let chart = ColumnChart(preview, scale: ParticleScale(perPixel: PlantedColumns.scale, unit: "nm"))
        let search = try XCTUnwrap(preview.search)
        XCTAssertEqual(chart.points.count, preview.reading.counts.count)
        XCTAssertEqual(try XCTUnwrap(chart.chosen), Double(search.separation) * PlantedColumns.scale, accuracy: 1e-12)
        let point = try XCTUnwrap(chart.points.first { abs($0.x - (chart.chosen ?? 0)) < 1e-9 })
        // Counted away from the edges, so fewer than the image has: the axis says so.
        XCTAssertGreaterThan(point.y, 0)
        XCTAssertLessThan(point.y, Double(preview.points.count))
        XCTAssertEqual(chart.yTitle, "Columns away from the edges")
        XCTAssertEqual(chart.xTitle, "Smallest distance (nm)")
        XCTAssertEqual(ColumnPicture(preview).dots.count, preview.points.count)
    }

    func testTheChartHasTheMeansOfTheRowsWithTheirErrors() throws {
        let (_, report) = try report()
        let distances = try ColumnCompute.distances(report, kind: .rowToRow, direction: 0)
        let chart = ColumnChart(distances, in: report)
        let rows = ColumnFormat.rowMeans(distances, in: report)
        XCTAssertEqual(chart.points.count, rows.count)
        for (point, row) in zip(chart.points, rows) {
            XCTAssertEqual(point.y, row.mean * PlantedColumns.scale, accuracy: 1e-12)
            XCTAssertGreaterThan(try XCTUnwrap(point.error), 0)
        }
        XCTAssertFalse(chart.marksZero)
        let map = try ColumnCompute.strain(report, reference: nil)
        let strain = ColumnChart(map, .eyy, in: report)
        XCTAssertTrue(strain.marksZero)
        XCTAssertFalse(strain.points.isEmpty)
        XCTAssertEqual(strain.yTitle, "εyy (%), mean of each row")
    }

    /// The right half is wider. Whichever way the rows run, what is on the right of the image is on the right of the chart, or, for flat rows, what is
    /// at the top is on the left.
    func testAChartRunsAsTheImageDoes() throws {
        let (_, report) = try report(stretch: 0.03)
        let left = PixelCrop(row: 0, col: 0, height: 224, width: 110)
        var steep = 0
        for index in report.directions.indices {
            let v = report.directions[index].vector, map = try ColumnCompute.strain(report, reference: left, rows: index)
            let chart = ColumnChart(map, .exx, in: report)
            XCTAssertEqual(chart.points.map(\.x), chart.points.map(\.x).sorted())
            let isSteep = abs(v.y) > abs(v.x)
            XCTAssertEqual(chart.xTitle, "Across the rows, from the \(isSteep ? "left" : "top") (nm)")
            if isSteep, abs(v.y) > 3 * abs(v.x) {
                steep += 1
                XCTAssertLessThan(try XCTUnwrap(chart.points.first).y, 0.5, "the left is the reference")
                XCTAssertGreaterThan(try XCTUnwrap(chart.points.last).y, 2.5, "the right is stretched")
            }
        }
        XCTAssertGreaterThan(steep, 0, "a steep direction was looked at")
    }

    /// Flat rows on a lattice whose lower part is stretched downwards.
    func testAFlatChartRunsFromTheTop() throws {
        var points: [ColumnPosition] = []
        for row in 0..<16 {
            let y = row < 8 ? 12 + 14 * Double(row) : 12 + 14 * 7 + 14.7 * Double(row - 7)
            for column in 0..<15 where 12 + 16 * column < 245 { points.append(ColumnPosition(x: 12.3 + 16 * Double(column), y: y)) }
        }
        let image = PlantedColumns.image(PlantedColumns.pixels(points, width: 256, height: 250), width: 256, height: 250)
        let report = try ColumnCompute.find(image, settings: ColumnSettings())
        let flat = try XCTUnwrap(report.directions.firstIndex { abs(ColumnFormat.angle($0)) < 5 })
        let chart = ColumnChart(try ColumnCompute.distances(report, kind: .rowToRow, direction: flat), in: report)
        XCTAssertEqual(try XCTUnwrap(chart.points.first).y, 14 * PlantedColumns.scale, accuracy: 0.05 * PlantedColumns.scale)
        XCTAssertEqual(try XCTUnwrap(chart.points.last).y, 14.7 * PlantedColumns.scale, accuracy: 0.05 * PlantedColumns.scale)
    }

    /// A column that is in no row, as a label beside the lattice makes one, does not move the chart.
    func testAChartStartsAtItsFirstRow() throws {
        for turn in [0, 0.5, 1.4, 2.2, 3] {
            var points = PlantedColumns.points(width: 256, height: 224, turn: turn).filter { $0.x > 70 && $0.y > 60 }
            points.append(ColumnPosition(x: 20, y: 20))
            let image = PlantedColumns.image(PlantedColumns.pixels(points, width: 256, height: 224), width: 256, height: 224)
            let report = try ColumnCompute.find(image, settings: ColumnSettings())
            for index in report.directions.indices.prefix(2) {
                let chart = ColumnChart(try ColumnCompute.distances(report, kind: .columnToColumn, direction: index), in: report)
                let v = report.directions[index].vector, gap = 16 * 14 / hypot(v.x, v.y) * PlantedColumns.scale
                let first = try XCTUnwrap(chart.points.first).x
                // The first row may hold too few columns for a mean: then it begins a row or two later, never before zero.
                XCTAssertGreaterThan(first, -0.01, "turn \(turn), direction \(index)")
                XCTAssertLessThan(first, 3.5 * gap, "turn \(turn), direction \(index)")
            }
        }
    }

    /// The point of a distance between two rows stands between them.
    func testADistanceBetweenRowsStandsInTheirGap() throws {
        let (_, report) = try report()
        let flat = try XCTUnwrap(report.directions.firstIndex { abs(ColumnFormat.angle($0)) < 5 })
        let chart = ColumnChart(try ColumnCompute.distances(report, kind: .rowToRow, direction: flat), in: report)
        XCTAssertEqual(try XCTUnwrap(chart.points.first).x, 7 * PlantedColumns.scale, accuracy: 0.01)
        XCTAssertEqual(chart.points[1].x - chart.points[0].x, 14 * PlantedColumns.scale, accuracy: 0.001)
    }

    func testAnAxisHasReadableNumbersOfOneLength() {
        let here = Locale(identifier: "en_US")
        func axis(_ y: [Double], zero: Bool) -> ColumnChart.Axis { ColumnChart.Axis(zero ? y + [0] : y, isWhole: true) }
        let rows = axis([0.2181, 0.2349], zero: false)
        XCTAssertEqual(rows.ticks.map { rows.text($0, locale: here) }, ["0.215", "0.220", "0.225", "0.230", "0.235"])
        let strain = axis([-1.4, 1.5], zero: true)
        XCTAssertEqual(strain.ticks.map { strain.text($0, locale: here) }, ["−2", "−1", "0", "1", "2"])
        let small = axis([3.0, 3.02], zero: true)
        XCTAssertEqual(small.domain, 0...4)
        let counts = axis([140, 3120], zero: true)
        XCTAssertEqual(counts.ticks, [0, 1000, 2000, 3000, 4000])
        for values in [[], [5], [0, 0], [-3]] as [[Double]] {
            let one = ColumnChart.Axis(values, isWhole: true)
            XCTAssertLessThan(one.domain.lowerBound, one.domain.upperBound)
            XCTAssertGreaterThan(one.ticks.count, 1)
        }
        let across = ColumnChart.Axis([0.1, 9.7], isWhole: false)
        XCTAssertEqual(across.domain, 0.1...9.7)
        XCTAssertEqual(across.ticks, [2, 4, 6, 8])
    }

    func testRowsAreSortedByTheirNumbers() {
        let scale = ParticleScale(perPixel: 1, unit: "px")
        let rows = [3.0, 1, 2, 1].enumerated().map { index, x in
            ColumnRow(FoundColumn(id: index + 1, column: AtomColumn(x: x, y: 0, volume: 1, origin: .gaussian), isAdded: false, nearest: nil), scale: scale)
        }
        XCTAssertEqual(ColumnRow.sorted(rows, by: \.x, descending: false).map(\.id), [2, 4, 3, 1])
        XCTAssertEqual(ColumnRow.sorted(rows, by: \.x, descending: true).map(\.id), [1, 3, 2, 4])
    }

    func testTheTableShowsATenthOfAPixelAndADashWhereThereIsNone() {
        let scale = ParticleScale(perPixel: 0.0124, unit: "nm"), here = Locale(identifier: "en_US")
        XCTAssertEqual(ColumnTableFormat.places(scale), 3)
        XCTAssertEqual(ColumnTableFormat.places(ParticleScale(perPixel: 1, unit: "px")), 1)
        XCTAssertEqual(ColumnTableFormat.places(ParticleScale(perPixel: 124, unit: "pm")), 0)
        XCTAssertEqual(ColumnTableFormat.length(1.23456, scale, locale: here), "1.235")
        XCTAssertEqual(ColumnTableFormat.length(1.23456, scale, locale: Locale(identifier: "de_DE")), "1,235")
        let failed = FoundColumn(id: 7, column: AtomColumn(x: 100, y: 200, volume: 0, origin: .failedFit), isAdded: false, nearest: 20)
        let cells = ColumnTableFormat.cells(ColumnRow(failed, scale: scale), scale, locale: here)
        XCTAssertEqual(cells, ["7", "1.240", "2.480", UnitDisplay.noValue, UnitDisplay.noValue, "0.248", "fit failed"])
        XCTAssertEqual(cells.count, ColumnTableFormat.titles(unit: "nm").count)
    }
}
