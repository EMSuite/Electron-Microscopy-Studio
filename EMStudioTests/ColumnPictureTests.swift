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
        XCTAssertEqual(range.middle, distances.mean * PlantedColumns.scale, accuracy: 1e-12)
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
        XCTAssertEqual(chart.points.first?.x, 0)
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
