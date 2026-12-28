//
//  ColumnComputeTests.swift
//  The Atom Columns step on planted lattices, whose positions, distances and strain are known: what is found, the changes made by hand,
//  the words and the files. The numbers against Atomap are ImagoKit's own tests.
//

import Foundation
import ImagoColumns
import ImagoCore
import TEMCore
import XCTest

/// A lattice of Gaussian columns. Rows run along x; every second row is shifted by half a step.
nonisolated enum PlantedColumns {
    static let step = 16.0, rowGap = 14.0, scale = 0.0125

    /// `stretch` lengthens x by that part right of the image's middle; `turn` turns everything, radians clockwise as seen.
    static func points(width: Int, height: Int, stretch: Double = 0, turn: Double = 0) -> [ColumnPosition] {
        let middle = Double(width) / 2, centre = Double(height) / 2
        var out: [ColumnPosition] = []
        for row in -40...40 {
            for column in -40...40 {
                var x = Double(column) * step + (row.isMultiple(of: 2) ? 0 : step / 2) + 3.3
                let y = Double(row) * rowGap + 2.6
                if x > 0 { x *= 1 + stretch }
                let px = middle + x * cos(turn) - y * sin(turn), py = centre + x * sin(turn) + y * cos(turn)
                if px > 7, py > 7, px < Double(width) - 8, py < Double(height) - 8 { out.append(ColumnPosition(x: px, y: py)) }
            }
        }
        return out
    }

    static func pixels(_ points: [ColumnPosition], width: Int, height: Int, noise: Float = 0) -> [Float] {
        var out = [Float](repeating: 100, count: width * height)
        var seed: UInt64 = 7
        if noise > 0 {
            for i in out.indices {
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                out[i] += noise * (Float(seed >> 40) / Float(1 << 24) - 0.5)
            }
        }
        for p in points {
            let c0 = max(0, Int(p.x) - 14), c1 = min(width - 1, Int(p.x) + 15), r0 = max(0, Int(p.y) - 14), r1 = min(height - 1, Int(p.y) + 15)
            for r in r0...r1 {
                for c in c0...c1 {
                    let dx = Double(c) - p.x, dy = Double(r) - p.y
                    out[r * width + c] += Float(1000 * exp(-(dx * dx + dy * dy) / 18))
                }
            }
        }
        return out
    }

    static func image(_ pixels: [Float], width: Int, height: Int, calibrated: Bool = true, yScale: Double = scale, notes: [String] = []) -> CalibratedImage {
        CalibratedImage(width: width, height: height, pixels: pixels, x: calibrated ? AxisCalibration(scale: scale, unit: "nm") : nil,
                        y: calibrated ? AxisCalibration(scale: yScale, unit: "nm") : nil, fileName: "lattice.dm4", source: "", voltage: 200_000, notes: notes)
    }

    static func image(width: Int = 256, height: Int = 224, stretch: Double = 0, turn: Double = 0, noise: Float = 0) -> CalibratedImage {
        image(pixels(points(width: width, height: height, stretch: stretch, turn: turn), width: width, height: height, noise: noise), width: width, height: height)
    }
}

nonisolated final class ColumnComputeTests: XCTestCase {
    private let us = Locale(identifier: "en_US")
    private typealias Planted = PlantedColumns

    /// The largest distance from a planted point to the nearest column found.
    private func worst(_ report: ColumnReport, _ points: [ColumnPosition]) -> Double {
        points.map { p in report.columns.map { hypot($0.column.x - p.x, $0.column.y - p.y) }.min() ?? .infinity }.max() ?? .infinity
    }

    // MARK: Finding

    func testEveryPlantedColumnIsFoundWhereItIs() throws {
        let points = Planted.points(width: 256, height: 224)
        let report = try ColumnCompute.find(Planted.image(), settings: ColumnSettings())
        XCTAssertEqual(report.columns.count, points.count)
        XCTAssertLessThan(worst(report, points), 0.02)
        XCTAssertEqual(report.columns.map(\.id), Array(1...points.count))
        XCTAssertEqual(report.failedFits, 0)
        XCTAssertEqual(report.directions[0].length, 16, accuracy: 0.01)
        XCTAssertEqual(report.directions[1].length, hypot(8, 14), accuracy: 0.2)
        XCTAssertEqual(report.scale, ParticleScale(perPixel: Planted.scale, unit: "nm"))
        XCTAssertEqual(try XCTUnwrap(report.scatter).position, 0, accuracy: 0.02)
        XCTAssertTrue(ColumnFormat.isSound(report))
        XCTAssertEqual(ColumnFormat.warnings(report), [])
    }

    /// Dark columns: 1 / intensity where every pixel is above zero, else the reversed image, and the report says which.
    func testDarkColumnsAreFoundInEitherKindOfImage() throws {
        let points = Planted.points(width: 256, height: 224)
        let bright = Planted.pixels(points, width: 256, height: 224)
        var dark = ColumnSettings()
        dark.polarity = .dark
        let positive = Planted.image(bright.map { 100_000 / $0 }, width: 256, height: 224)
        let one = try ColumnCompute.find(positive, settings: dark)
        XCTAssertEqual(one.contrast, .reciprocal)
        XCTAssertEqual(one.columns.count, points.count)
        XCTAssertLessThan(worst(one, points), 0.02, "1 / intensity gives the planted Gaussians back")
        let two = try ColumnCompute.find(Planted.image(bright.map { 500 - $0 }, width: 256, height: 224), settings: dark)
        XCTAssertEqual(two.contrast, .reversed)
        XCTAssertLessThan(worst(two, points), 0.02)
        XCTAssertTrue(ColumnFormat.warnings(two).contains { $0.contains("reversed") })
    }

    func testAPixelThatIsNotANumberCostsNoColumn() throws {
        let points = Planted.points(width: 256, height: 224)
        var pixels = Planted.pixels(points, width: 256, height: 224)
        pixels[5] = .nan; pixels[300] = .infinity; pixels[256 * 224 - 1] = -.infinity
        let report = try ColumnCompute.find(Planted.image(pixels, width: 256, height: 224), settings: ColumnSettings())
        XCTAssertEqual(report.columns.count, points.count)
        XCTAssertLessThan(worst(report, points), 0.05)
    }

    func testWhatHasNoColumnsSaysSo() {
        func failure(_ image: CalibratedImage, _ settings: ColumnSettings = ColumnSettings()) -> ColumnFailure? {
            do { _ = try ColumnCompute.find(image, settings: settings); return nil } catch { return error as? ColumnFailure }
        }
        let flat = [Float](repeating: 3, count: 64 * 64)
        XCTAssertEqual(failure(Planted.image(flat, width: 64, height: 64)), .noSeparation)
        var set = ColumnSettings()
        set.separation = 8
        XCTAssertEqual(failure(Planted.image(flat, width: 64, height: 64), set), .noColumns)
        XCTAssertEqual(failure(Planted.image(flat.map { _ in Float.nan }, width: 64, height: 64)), .noFiniteValues)
        let oblong = Planted.image(Planted.pixels(Planted.points(width: 256, height: 224), width: 256, height: 224), width: 256, height: 224, yScale: 0.02)
        XCTAssertEqual(failure(oblong), .unequalPixels)
    }

    /// Moving Smallest Distance uses the reading there is; another Weakest or polarity reads the image again.
    func testAPreviewReadsTheImageOnce() throws {
        let image = Planted.image()
        let first = try ColumnCompute.preview(image, settings: ColumnSettings())
        XCTAssertEqual(first.points.count, Planted.points(width: 256, height: 224).count)
        XCTAssertNotNil(first.reading.steady)
        var settings = ColumnSettings()
        settings.separation = 9
        // An earlier preview with a reading of its own shows whether it was used.
        let small = try ColumnCompute.preview(Planted.image(width: 64, height: 64), settings: ColumnSettings())
        XCTAssertNotEqual(small.reading.counts, first.reading.counts)
        XCTAssertEqual(try ColumnCompute.preview(image, settings: settings, earlier: small).reading.counts, small.reading.counts)
        XCTAssertEqual(try ColumnCompute.preview(image, settings: settings, earlier: small).search?.separation, 9)
        settings.weakest = 0.3
        let again = try ColumnCompute.preview(image, settings: settings, earlier: small)
        XCTAssertNotEqual(again.reading.counts, small.reading.counts)
        XCTAssertEqual(again.search?.relativeThreshold, 0.3)
    }

    // MARK: Changes by hand

    func testAColumnIsDeletedAndAddedAndTheOthersKeepTheirNumbers() throws {
        let image = Planted.image()
        let report = try ColumnCompute.find(image, settings: ColumnSettings())
        let gone = report.columns[40].column, n = report.columns.count
        let without = try ColumnCompute.edited(report, edits: [.remove(x: gone.x + 1, y: gone.y)], image: image)
        XCTAssertEqual(without.columns.count, n - 1)
        XCTAssertNil(without.column(41))
        XCTAssertEqual(without.column(42)?.column, report.column(42)?.column)

        let edits: [ColumnEdit] = [.remove(x: gone.x, y: gone.y), .add(x: gone.x + 2, y: gone.y - 2)]
        let back = try ColumnCompute.edited(without, edits: edits, image: image)
        XCTAssertEqual(back.columns.count, n)
        let added = try XCTUnwrap(back.column(n + 1))
        XCTAssertTrue(added.isAdded)
        XCTAssertEqual(added.column.x, gone.x, accuracy: 0.02)
        XCTAssertEqual(added.column.y, gone.y, accuracy: 0.02)

        // The same changes on the columns of another search, and none of them on the way back.
        var other = ColumnSettings()
        other.separation = 9
        XCTAssertEqual(try ColumnCompute.find(image, settings: other, edits: edits).columns.count, n)
        XCTAssertEqual(try ColumnCompute.edited(back, edits: [], image: image).columns, report.columns)
    }

    func testAColumnThatCannotBeAddedSaysWhy() throws {
        // A gap where one column is missing: nothing to fit there.
        let points = Planted.points(width: 256, height: 224)
        let gap = points[points.count / 2]
        let image = Planted.image(Planted.pixels(points.filter { $0 != gap }, width: 256, height: 224), width: 256, height: 224)
        let report = try ColumnCompute.find(image, settings: ColumnSettings())
        XCTAssertEqual(report.columns.count, points.count - 1)
        func failure(_ x: Double, _ y: Double) -> ColumnFailure? {
            do { _ = try ColumnCompute.edited(report, edits: [.add(x: x, y: y)], image: image); return nil } catch { return error as? ColumnFailure }
        }
        XCTAssertEqual(failure(report.columns[3].column.x + 1, report.columns[3].column.y), .alreadyThere)
        XCTAssertEqual(failure(-4, 20), .noFit)
        XCTAssertEqual(failure(gap.x, gap.y), .noFit)
        XCTAssertEqual(failure(1e300, .infinity), .noFit)
    }

    // MARK: Distances and strain

    func testDistancesAlongTheRowsAndFromRowToRow() throws {
        let report = try ColumnCompute.find(Planted.image(), settings: ColumnSettings())
        let along = try ColumnCompute.distances(report, kind: .columnToColumn, direction: 0)
        XCTAssertEqual(along.mean, 16, accuracy: 0.01)
        XCTAssertLessThan(along.deviation, 0.02)
        let across = try ColumnCompute.distances(report, kind: .rowToRow, direction: 0)
        XCTAssertEqual(across.mean, 14, accuracy: 0.01)
        XCTAssertEqual(across.rows.count, Set(Planted.points(width: 256, height: 224).map(\.y)).count - 1)
        for link in along.links {
            XCTAssertEqual(hypot(link.to.x - link.from.x, link.to.y - link.from.y), link.length, accuracy: 1e-6)
            XCTAssertEqual(link.from, report.columns[link.column].column.position)
            XCTAssertTrue(report.columns.contains { hypot($0.column.x - link.to.x, $0.column.y - link.to.y) < 1e-6 }, "both ends are columns")
        }
        for link in across.links { XCTAssertEqual(abs(link.to.y - link.from.y), 14, accuracy: 0.05) }
        XCTAssertThrowsError(try ColumnCompute.distances(report, kind: .rowToRow, direction: 9))
    }

    /// The right half is 3 % longer along x: εxx is 3 % there and 0 in the reference, and nothing else changes.
    func testAPlantedStrainComesBackAgainstTheReference() throws {
        let report = try ColumnCompute.find(Planted.image(stretch: 0.03), settings: ColumnSettings())
        let left = PixelCrop(row: 0, col: 0, height: 224, width: 110)
        let map = try ColumnCompute.strain(report, reference: left)
        XCTAssertEqual(map.reference, left)
        for value in map.values {
            let x = report.columns[value.column].column.x
            if x > 150 { XCTAssertEqual(ColumnStrainMap.value(.exx, of: value), 0.03, accuracy: 0.003) }
            if x < 105 { XCTAssertEqual(ColumnStrainMap.value(.exx, of: value), 0, accuracy: 0.003) }
            if x < 105 || x > 150 { XCTAssertEqual(ColumnStrainMap.value(.eyy, of: value), 0, accuracy: 0.003) }
        }
        XCTAssertLessThan(try XCTUnwrap(map.scatter(.exx)), 0.002)
        XCTAssertThrowsError(try ColumnCompute.strain(report, reference: PixelCrop(row: 0, col: 0, height: 12, width: 12))) {
            XCTAssertEqual($0 as? ColumnFailure, .emptyReference)
        }
        // Against the whole image the two halves lie on either side of zero.
        let whole = try ColumnCompute.strain(report, reference: nil)
        XCTAssertNil(whole.reference)
        XCTAssertLessThan(whole.values.map { ColumnStrainMap.value(.exx, of: $0) }.min() ?? 0, -0.005)
    }

    /// The FFT room's sign: positive is clockwise as the image is seen.
    func testATurnClockwiseIsPositive() throws {
        // Columns of the lower half are turned about the middle of the image.
        let width = 256, height = 256
        let turned = Planted.points(width: width, height: height, turn: 0.03).filter { $0.y > 138 }
        let straight = Planted.points(width: width, height: height).filter { $0.y < 118 }
        let image = Planted.image(Planted.pixels(straight + turned, width: width, height: height), width: width, height: height)
        let report = try ColumnCompute.find(image, settings: ColumnSettings())
        let map = try ColumnCompute.strain(report, reference: PixelCrop(row: 0, col: 0, height: 118, width: width))
        let below = map.values.filter { report.columns[$0.column].column.y > 160 && $0.neighbours == 4 }
        XCTAssertGreaterThan(below.count, 20)
        for value in below { XCTAssertEqual(ColumnStrainMap.value(.rotation, of: value), 0.03, accuracy: 0.004) }
    }

    /// Columns in no order have no rows and no strain, and the step says so and is not sound.
    func testColumnsThatRepeatInNoDirection() throws {
        let points = [(20.0, 22.0), (61.0, 30.0), (33.0, 71.0), (90.0, 64.0), (74.0, 100.0), (22.0, 108.0), (106.0, 20.0)].map { ColumnPosition(x: $0.0, y: $0.1) }
        var settings = ColumnSettings()
        settings.separation = 10
        let report = try ColumnCompute.find(Planted.image(Planted.pixels(points, width: 128, height: 128), width: 128, height: 128), settings: settings)
        XCTAssertEqual(report.columns.count, 7)
        XCTAssertTrue(report.directions.isEmpty)
        XCTAssertNil(report.scatter)
        XCTAssertFalse(ColumnFormat.isSound(report))
        XCTAssertThrowsError(try ColumnCompute.strain(report, reference: nil)) { XCTAssertEqual($0 as? ColumnFailure, .noLattice) }
        XCTAssertTrue(ColumnFormat.warnings(report).contains { $0.contains("repeat in no direction") })
        XCTAssertEqual(ColumnFormat.headline(report, locale: us), "7 columns")
    }

    /// Rows with columns missing come in pieces, which lie on one line: their distance of nearly nothing is no row spacing.
    func testABrokenRowIsNotTwoRows() throws {
        var points = Planted.points(width: 256, height: 224)
        points.removeAll { abs($0.x - 130) < 26 && abs($0.y - 112) < 60 && Int($0.y / 14).isMultiple(of: 2) }
        // The pieces to the right stand a little lower, as noise would have them.
        points = points.map { $0.x > 130 ? ColumnPosition(x: $0.x, y: $0.y + 0.6) : $0 }
        let report = try ColumnCompute.find(Planted.image(Planted.pixels(points, width: 256, height: 224), width: 256, height: 224), settings: ColumnSettings())
        let rows = try ColumnCompute.distances(report, kind: .rowToRow, direction: 0)
        XCTAssertGreaterThan(rows.links.map(\.length).min() ?? 0, 10)
        XCTAssertGreaterThan(rows.omitted, 0)
        XCTAssertTrue(ColumnFormat.distances(rows, in: report, locale: us).detail.contains("pieces of one broken row"))
    }

    /// A mean has as many places as its error.
    func testMeansOfRowsHaveThePlacesOfTheirError() throws {
        let report = try ColumnCompute.find(Planted.image(noise: 400), settings: ColumnSettings())
        let detail = ColumnFormat.distances(try ColumnCompute.distances(report, kind: .columnToColumn, direction: 0), in: report, locale: us).detail
        let found = try XCTUnwrap(detail.firstMatch(of: /from 0\.(\d+) to 0\.(\d+) nm, each ± ([\d.]+) pm/), detail)
        XCTAssertEqual(found.1.count, found.2.count)
        XCTAssertEqual(found.1.count, 3 + (found.3.split(separator: ".").dropFirst().first?.count ?? 0), detail)
    }

    // MARK: Words

    func testTheResultLineNamesTheFitAndItsScatter() throws {
        let report = try ColumnCompute.find(Planted.image(noise: 400), settings: ColumnSettings())
        let scatter = try XCTUnwrap(report.scatter)
        let pm = ColumnFormat.uncertainty(scatter.position, scale: report.scale, locale: us)
        XCTAssertTrue(pm.hasSuffix(" pm"), pm)
        XCTAssertEqual(ColumnFormat.headline(report, locale: us), "\(report.columns.count) columns · nearest 0.200 nm · positions repeat to ± \(pm)")
        XCTAssertEqual(ColumnFormat.column(report.columns[0], in: report, locale: us).detail, "Position from a fit, good to about ± \(pm)")
        let rows = ColumnFormat.distances(try ColumnCompute.distances(report, kind: .rowToRow, direction: 0), in: report, locale: us)
        XCTAssertTrue(rows.title.hasPrefix("Rows 0.17"), rows.title)
        XCTAssertTrue(rows.detail.contains("One distance alone: ± "), rows.detail)
        let strain = ColumnFormat.strain(try ColumnCompute.strain(report, reference: nil), .eyy, locale: us)
        XCTAssertTrue(strain.title.hasPrefix("εyy from "), strain.title)
        XCTAssertTrue(strain.detail.contains("real differences included"), strain.detail)
        let box = try ColumnCompute.strain(report, reference: PixelCrop(row: 0, col: 0, height: 200, width: 150))
        XCTAssertTrue(ColumnFormat.strain(box, .rotation, locale: us).detail.contains("One column alone: ± "))
        XCTAssertTrue(ColumnFormat.strain(box, .rotation, locale: us).title.hasSuffix("°"))
    }

    func testAnUncertaintyHasOneDigitOrTwoAfterAOne() {
        let nm = ParticleScale(perPixel: 0.01, unit: "nm")
        XCTAssertEqual(ColumnFormat.uncertainty(0.561, scale: nm, locale: us), "6 pm")
        XCTAssertEqual(ColumnFormat.uncertainty(0.142, scale: nm, locale: us), "1.4 pm")
        XCTAssertEqual(ColumnFormat.uncertainty(0.096, scale: nm, locale: us), "1 pm")
        XCTAssertEqual(ColumnFormat.uncertainty(0.45, scale: ParticleScale(perPixel: 1, unit: "px"), locale: us), "0.5 px")
        XCTAssertEqual(ColumnFormat.uncertainty(1e-5, scale: ParticleScale(perPixel: 1, unit: "px"), locale: us), "0.01 px", "no fit is better")
    }

    func testAnAngleIsCounterClockwiseAsSeen() {
        XCTAssertEqual(ColumnFormat.angle(ColumnPosition(x: 1, y: -1)), 45, accuracy: 1e-9)
        XCTAssertEqual(ColumnFormat.angle(ColumnPosition(x: -1, y: -1)), -45, accuracy: 1e-9)
        XCTAssertEqual(ColumnFormat.angle(ColumnPosition(x: -3, y: 0)), 0, accuracy: 1e-9)
        XCTAssertEqual(ColumnFormat.angle(ColumnPosition(x: 0, y: 3)), 90, accuracy: 1e-9)
    }

    // MARK: Files

    private func table(_ csv: String) -> (head: [String], names: [String], rows: [[String]]) {
        let lines = csv.split(separator: "\n").map(String.init), head = lines.filter { $0.hasPrefix("#") }
        let cells = lines.dropFirst(head.count).map { $0.split(separator: ",", omittingEmptySubsequences: false).map(String.init) }
        return (head, cells[0], Array(cells.dropFirst()))
    }

    func testTheTablesHoldEveryDigitAndTheirSettings() throws {
        let report = try ColumnCompute.find(Planted.image(noise: 100), settings: ColumnSettings())
        let positions = table(ColumnFormat.csv(report, fileName: "a, b.dm4"))
        XCTAssertEqual(positions.rows.count, report.columns.count)
        XCTAssertEqual(positions.names.count, 15)
        XCTAssertTrue(positions.rows.allSatisfy { $0.count == 15 })
        XCTAssertEqual(try XCTUnwrap(Double(positions.rows[7][1])), report.columns[7].column.x, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(Double(positions.rows[7][10])), report.columns[7].column.x * Planted.scale, accuracy: 1e-9)
        XCTAssertTrue(positions.head.contains { $0.hasPrefix("# pixel size: 0.0125") && $0.hasSuffix(" nm") }, positions.head.joined(separator: "\n"))
        XCTAssertTrue(positions.head.contains { $0.contains("read from the image") })

        let found = try ColumnCompute.distances(report, kind: .rowToRow, direction: 0), distances = table(ColumnFormat.csv(found, in: report, fileName: "a"))
        XCTAssertEqual(distances.rows.count, found.links.count)
        XCTAssertEqual(try XCTUnwrap(Double(distances.rows[0][6])), found.links[0].length * Planted.scale, accuracy: 1e-9)

        let map = try ColumnCompute.strain(report, reference: nil), strain = table(ColumnFormat.csv(map, in: report, fileName: "a"))
        XCTAssertEqual(strain.names, ["column", "x_px", "y_px", "exx", "eyy", "exy", "rotation_deg", "neighbours"])
        XCTAssertEqual(try XCTUnwrap(Double(strain.rows[3][4])), map.values[3].strainRR, accuracy: 1e-9)
        XCTAssertTrue(strain.head.contains { $0.contains("reference: Whole image") })
    }

    func testAnImageWithoutAScaleHasPixelsOnly() throws {
        let pixels = Planted.pixels(Planted.points(width: 256, height: 224), width: 256, height: 224)
        let report = try ColumnCompute.find(Planted.image(pixels, width: 256, height: 224, calibrated: false), settings: ColumnSettings())
        XCTAssertTrue(ColumnFormat.headline(report, locale: us).contains("nearest 16.0 px"), ColumnFormat.headline(report, locale: us))
        XCTAssertEqual(ColumnFormat.warnings(report), ["The image has no scale: lengths are in pixels"])
        XCTAssertEqual(table(ColumnFormat.csv(report, fileName: "a")).names.count, 10)
    }

    /// The saved work: what an app of today writes is read back as it was.
    func testSettingsAndChangesAreCodable() throws {
        var settings = ColumnSettings()
        settings.polarity = .dark; settings.separation = 12
        XCTAssertEqual(try JSONDecoder().decode(ColumnSettings.self, from: JSONEncoder().encode(settings)), settings)
        let edits: [ColumnEdit] = [.add(x: 1.5, y: 2), .remove(x: 3, y: 4.25)]
        XCTAssertEqual(try JSONDecoder().decode([ColumnEdit].self, from: JSONEncoder().encode(edits)), edits)
    }
}
