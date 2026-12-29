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

    /// Bad pixels between the columns of an image with dark columns are no columns: neither one that is not a number, nor a dead one next to zero.
    func testBadPixelsAreNoDarkColumns() throws {
        let points = Planted.points(width: 256, height: 224)
        let bright = Planted.pixels(points, width: 256, height: 224)
        var dark = ColumnSettings()
        dark.polarity = .dark
        // Between three columns, where the image is brightest.
        let places = points.filter { $0.x > 40 && $0.x < 200 && $0.y > 40 && $0.y < 180 }.prefix(9).map { 256 * Int($0.y.rounded()) + Int($0.x.rounded()) + 8 }
        for value in [Float.nan, .infinity] {
            for offset in [Float(0), -400] {
                var pixels = bright.map { 100_000 / $0 + offset }
                for i in places { pixels[i] = value }
                XCTAssertEqual(try ColumnCompute.find(Planted.image(pixels, width: 256, height: 224), settings: dark).columns.count, points.count)
            }
        }
        var dead = bright.map { 100_000 / $0 }
        dead[places[4]] = 0.01
        let report = try ColumnCompute.find(Planted.image(dead, width: 256, height: 224), settings: dark)
        XCTAssertEqual(report.contrast, .reversed)
        XCTAssertLessThan(worst(report, points), 0.3)
        XCTAssertLessThanOrEqual(report.columns.count, points.count + 1)
    }

    /// An image with its background taken off may lie anywhere: the same columns are found, weak ones too.
    func testAnImageBelowZeroHasTheSameColumns() throws {
        let points = Planted.points(width: 256, height: 224)
        let pixels = Planted.pixels(points, width: 256, height: 224)
        for offset in [Float(-5000), -700] {
            let report = try ColumnCompute.find(Planted.image(pixels.map { $0 + offset }, width: 256, height: 224), settings: ColumnSettings())
            XCTAssertEqual(report.columns.count, points.count)
            XCTAssertEqual(report.contrast, .raised)
            XCTAssertLessThan(worst(report, points), 0.02)
        }
        var dark = ColumnSettings()
        dark.polarity = .dark
        XCTAssertEqual(try ColumnCompute.find(Planted.image(pixels.map { -$0 - 5000 }, width: 256, height: 224), settings: dark).columns.count, points.count)
    }

    /// One bright spot far out in the vacuum does not stop the search.
    func testASpotFarFromAllColumns() throws {
        let width = 700, height = 160
        var points = Planted.points(width: 160, height: height)
        points.append(ColumnPosition(x: 640, y: 80))
        let report = try ColumnCompute.find(Planted.image(Planted.pixels(points, width: width, height: height), width: width, height: height), settings: ColumnSettings())
        XCTAssertEqual(report.columns.count, points.count)
        XCTAssertLessThan(worst(report, points), 0.05)
    }

    /// Axes that differ in the last digits of the file are square; the words of the kit's own errors are sentences.
    func testAxesThatDifferByRoundingAreSquare() throws {
        let pixels = Planted.pixels(Planted.points(width: 256, height: 224), width: 256, height: 224)
        let report = try ColumnCompute.find(Planted.image(pixels, width: 256, height: 224, yScale: Planted.scale * (1 + 1e-7)), settings: ColumnSettings())
        XCTAssertEqual(report.scale, ParticleScale(perPixel: Planted.scale, unit: "nm"))
        XCTAssertThrowsError(try ColumnCompute.find(Planted.image(pixels, width: 256, height: 224, yScale: Planted.scale * 1.01), settings: ColumnSettings()))
        for error in [ColumnError.circleTooLarge(0), .groupTooLarge(1), .noLattice, .noNeighbour(2), .nonFinitePixel, .nonPositivePixel, .parameter("a"), .invalidColumn(3)] {
            XCTAssertTrue(ColumnFormat.words(error).hasSuffix("."), "\(error)")
        }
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

    /// Deleting means one place: with the false column beside a true one gone, the true one stays, on the columns of another search too.
    func testDeletingSparesTheNeighbour() throws {
        let points = Planted.points(width: 256, height: 224)
        let one = points[points.count / 2], wrong = ColumnPosition(x: one.x + 6, y: one.y + 4)
        let image = Planted.image(Planted.pixels(points + [wrong], width: 256, height: 224), width: 256, height: 224)
        var settings = ColumnSettings()
        settings.separation = 4
        let report = try ColumnCompute.find(image, settings: settings)
        let extra = try XCTUnwrap(report.columns.min { hypot($0.column.x - wrong.x, $0.column.y - wrong.y) < hypot($1.column.x - wrong.x, $1.column.y - wrong.y) }).column
        let edit = ColumnEdit.remove(x: extra.x, y: extra.y)
        let once = try ColumnCompute.edited(report, edits: [edit], image: nil).columns.count
        XCTAssertEqual(once, report.columns.count - 1)
        XCTAssertEqual(try ColumnCompute.edited(report, edits: [edit, edit], image: nil).columns.count, once)
    }

    func testAColumnThatCannotBeAddedSaysWhy() throws {
        // A gap where one column is missing: nothing to fit there.
        let points = Planted.points(width: 256, height: 224)
        let gap = points[points.count / 2]
        let image = Planted.image(Planted.pixels(points.filter { $0 != gap }, width: 256, height: 224), width: 256, height: 224)
        let report = try ColumnCompute.find(image, settings: ColumnSettings())
        XCTAssertEqual(report.columns.count, points.count - 1)
        func failure(_ x: Double, _ y: Double) -> ColumnFailure? {
            do { _ = try ColumnCompute.edited(report, edits: [], adding: .add(x: x, y: y), image: image); return nil } catch { return error as? ColumnFailure }
        }
        XCTAssertEqual(failure(report.columns[3].column.x + 1, report.columns[3].column.y), .alreadyThere)
        XCTAssertEqual(failure(-4, 20), .noFit)
        XCTAssertEqual(failure(gap.x, gap.y), .noFit)
        XCTAssertEqual(failure(1e300, .infinity), .noFit)
        // The number of one that could not be added is not given to the next, so an undo changes no other column's number.
        let gone = report.columns[8].column
        let edits: [ColumnEdit] = [.remove(x: gone.x, y: gone.y), .add(x: gap.x, y: gap.y), .add(x: gone.x, y: gone.y)]
        XCTAssertEqual(try ColumnCompute.edited(report, edits: edits, image: image).columns.last?.id, report.columns.count + 2)
    }

    /// A light column beside a heavy one, tapped where it is: its own top, not the neighbour's flank.
    func testAWeakColumnBesideAStrongOneIsAdded() throws {
        let width = 256, height = 224, points = Planted.points(width: width, height: height), strong = points[points.count / 2]
        let weak = ColumnPosition(x: strong.x + 7.8, y: strong.y + 5)
        var pixels = Planted.pixels([], width: width, height: height)
        for (all, height) in [(points, Float(1)), ([weak], 0.05)] {
            // Narrow columns, a standard deviation of 2 px.
            for p in all {
                for r in max(0, Int(p.y) - 12)...min(223, Int(p.y) + 12) {
                    for c in max(0, Int(p.x) - 12)...min(255, Int(p.x) + 12) {
                        let dx = Double(c) - p.x, dy = Double(r) - p.y
                        pixels[r * width + c] += height * Float(1000 * exp(-(dx * dx + dy * dy) / 8))
                    }
                }
            }
        }
        let image = Planted.image(pixels, width: width, height: height)
        let report = try ColumnCompute.find(image, settings: ColumnSettings())
        XCTAssertEqual(report.columns.count, points.count)
        let added = try XCTUnwrap(ColumnCompute.edited(report, edits: [], adding: .add(x: weak.x + 1, y: weak.y), image: image).columns.last).column
        XCTAssertEqual(added.x, weak.x, accuracy: 0.3)
        XCTAssertEqual(added.y, weak.y, accuracy: 0.3)
    }

    /// Closely sampled and noisy: a column deleted and tapped again comes back where it is.
    func testAColumnAddedWhereTheyAreCloseAndNoisy() throws {
        var random = UInt64(23)
        func uniform() -> Double {
            random = random &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(random >> 40) / Double(1 << 24) - 0.5
        }
        var pixels = (0..<16384).map { _ in Float(100 + 500 * (uniform() + uniform() + uniform())) }
        for r in 0..<128 {
            for c in 0..<128 {
                let x = Double(c) - 10 * (Double(c) / 10).rounded(), y = Double(r) - 10 * (Double(r) / 10).rounded()
                pixels[r * 128 + c] += Float(1000 * exp(-(x * x + y * y) / (2 * 1.6 * 1.6)))
            }
        }
        let image = Planted.image(pixels, width: 128, height: 128)
        var settings = ColumnSettings()
        settings.separation = 6
        settings.weakest = 0.5
        let report = try ColumnCompute.find(image, settings: settings)
        var off: [Double] = []
        for row in 2...10 {
            for column in 2...10 {
                let x = Double(10 * column), y = Double(10 * row), angle = Double(row * 9 + column)
                guard let near = report.columns.min(by: { hypot($0.column.x - x, $0.column.y - y) < hypot($1.column.x - x, $1.column.y - y) }) else { continue }
                let edits: [ColumnEdit] = [.remove(x: near.column.x, y: near.column.y)]
                let made = try? ColumnCompute.edited(report, edits: edits, adding: .add(x: x + 2 * cos(angle), y: y + 2 * sin(angle)), image: image)
                let added = made?.columns.last?.column
                off.append(added.map { hypot($0.x - x, $0.y - y) } ?? .infinity)
            }
        }
        XCTAssertLessThanOrEqual(off.count { $0 > 1 }, 1, "\(off.sorted().suffix(4))")
    }

    /// Closely sampled: a weak column half-way between two strong ones, eight pixels from each other.
    func testAWeakColumnBetweenCloseOnesIsAdded() throws {
        var pixels = [Float](repeating: 100, count: 128 * 128)
        func plant(_ x: Double, _ y: Double, _ height: Double) {
            for r in max(0, Int(y) - 8)...min(127, Int(y) + 8) {
                for c in max(0, Int(x) - 8)...min(127, Int(x) + 8) {
                    let dx = Double(c) - x, dy = Double(r) - y
                    pixels[r * 128 + c] += Float(1000 * height * exp(-(dx * dx + dy * dy) / (2 * 1.12 * 1.12)))
                }
            }
        }
        for row in 1...14 { for column in 1...14 { plant(8 * Double(column), 8 * Double(row), 1) } }
        plant(60, 64, 0.3)
        let image = Planted.image(pixels, width: 128, height: 128)
        var settings = ColumnSettings()
        settings.separation = 5
        settings.weakest = 0.5
        let report = try ColumnCompute.find(image, settings: settings)
        XCTAssertEqual(report.columns.count, 196)
        for (dx, dy) in [(0.0, 0.0), (0.6, 0.4), (-0.6, 0.4), (0, -1)] {
            let made = try? ColumnCompute.edited(report, edits: [], adding: .add(x: 60 + dx, y: 64 + dy), image: image)
            let added = try XCTUnwrap(made?.columns.last, "\(dx) \(dy)")
            XCTAssertEqual(added.column.x, 60, accuracy: 0.5)
            XCTAssertEqual(added.column.y, 64, accuracy: 0.5)
        }
        // On a column: it is there. In the hollow beside it nothing is, and the sentence says no more than that.
        for (x, y, reason) in [(56.4, 64.2, ColumnFailure.alreadyThere), (58, 61, .noFit)] {
            XCTAssertThrowsError(try ColumnCompute.edited(report, edits: [], adding: .add(x: x, y: y), image: image)) { XCTAssertEqual($0 as? ColumnFailure, reason) }
        }
    }

    /// On a noisy image a column added by hand is as good as one found, wherever in it the finger landed.
    func testAColumnAddedInANoisyImage() throws {
        let points = Planted.points(width: 256, height: 224), image = Planted.image(noise: 700)
        let report = try ColumnCompute.find(image, settings: ColumnSettings())
        var off: [Double] = []
        for (k, p) in points.enumerated() where k.isMultiple(of: 5) && p.x > 20 && p.y > 20 && p.x < 236 && p.y < 204 {
            guard let near = report.columns.min(by: { hypot($0.column.x - p.x, $0.column.y - p.y) < hypot($1.column.x - p.x, $1.column.y - p.y) }) else { continue }
            let angle = Double(k), edits: [ColumnEdit] = [.remove(x: near.column.x, y: near.column.y)]
            let made = try? ColumnCompute.edited(report, edits: edits, adding: .add(x: p.x + 3 * cos(angle), y: p.y + 3 * sin(angle)), image: image)
            let added = try XCTUnwrap(made?.columns.last, "\(k)").column
            off.append(hypot(added.x - p.x, added.y - p.y))
        }
        XCTAssertGreaterThan(off.count, 20)
        XCTAssertLessThan(off.sorted()[off.count * 9 / 10], 0.8)
    }

    /// Rows that share columns, as the kit gives them where a search finds columns between the columns: no crash, and no distance of nothing.
    func testRowsThatShareColumnsHaveNoZeroDistances() throws {
        let width = 256, height = 224
        var random = UInt64(3), shared = 0
        for _ in 0..<40 {
            let points = Planted.points(width: width, height: height).flatMap { p -> [ColumnPosition] in
                random = random &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                let u = Double(random >> 48) / 65536, v = Double((random >> 32) & 65535) / 65536
                return u < 0.3 ? [p, ColumnPosition(x: p.x + 4 + 6 * v, y: p.y + 10 * u)] : [p]
            }
            let atoms = points.map { AtomColumn(x: $0.x, y: $0.y) }
            guard let directions = try? ColumnPlanes.directions(of: atoms) else { continue }
            let report = ColumnReport(settings: ColumnSettings(), edits: [], search: ColumnFinder.Search(separation: 4, blur: 0, relativeThreshold: 0.02), contrast: .recorded,
                                      width: width, height: height, scale: ParticleScale(perPixel: 1, unit: "px"),
                                      columns: atoms.enumerated().map { FoundColumn(id: $0 + 1, column: $1, isAdded: false, nearest: nil) },
                                      directions: directions, scatter: nil, found: atoms)
            for (k, direction) in directions.enumerated() {
                let all = direction.planes.flatMap(\.self)
                if Set(all).count < all.count { shared += 1 }
                for link in (try? ColumnCompute.distances(report, kind: .rowToRow, direction: k))?.links ?? [] {
                    XCTAssertGreaterThan(link.length, 0.5)
                    XCTAssertEqual(all.count { $0 == link.column }, 1, "a column in two rows has no one next row")
                }
            }
        }
        XCTAssertGreaterThan(shared, 0, "the case is there")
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
        // Beside the image on any side, with numbers as wild as a file may hold.
        let beside = [PixelCrop(row: 0, col: -60, height: 50, width: 50), PixelCrop(row: -60, col: 0, height: 50, width: 50),
                      PixelCrop(row: 0, col: .min, height: 50, width: 50), PixelCrop(row: .min, col: 0, height: 50, width: .max)]
        for box in beside {
            XCTAssertThrowsError(try ColumnCompute.strain(report, reference: box)) { XCTAssertEqual($0 as? ColumnFailure, .emptyReference) }
        }
        XCTAssertThrowsError(try ColumnCompute.strain(report, reference: PixelCrop(row: 0, col: 900, height: 120, width: 120)), "beside the image") {
            XCTAssertEqual($0 as? ColumnFailure, .emptyReference)
        }
        XCTAssertNil(try ColumnCompute.strain(report, reference: PixelCrop(row: -5, col: 0, height: 400, width: 256)).reference, "all of it")
        // Against the whole image the two halves lie on either side of zero.
        let whole = try ColumnCompute.strain(report, reference: nil)
        XCTAssertNil(whole.reference)
        XCTAssertLessThan(whole.values.map { ColumnStrainMap.value(.exx, of: $0) }.min() ?? 0, -0.005)
    }

    /// A shear: εxy is half of what x gains per y, positive where x grows down the image.
    func testAPlantedShearComesBack() throws {
        let width = 256, height = 256
        let straight = Planted.points(width: width, height: height).filter { $0.y < 118 }
        let sheared = Planted.points(width: width, height: height).filter { $0.y > 138 }.map { ColumnPosition(x: $0.x + 0.04 * ($0.y - 128), y: $0.y) }
            .filter { $0.x < Double(width) - 8 }
        let report = try ColumnCompute.find(Planted.image(Planted.pixels(straight + sheared, width: width, height: height), width: width, height: height), settings: ColumnSettings())
        let map = try ColumnCompute.strain(report, reference: PixelCrop(row: 0, col: 0, height: 118, width: width))
        let below = map.values.filter { report.columns[$0.column].column.y > 160 && $0.neighbours == 4 }
        XCTAssertGreaterThan(below.count, 20)
        for value in below { XCTAssertEqual(ColumnStrainMap.value(.exy, of: value), 0.02, accuracy: 0.003) }
        // The rows of the chart run along the direction asked for.
        let first = try ColumnCompute.strain(report, reference: nil, rows: 0).rows(.exy), second = try ColumnCompute.strain(report, reference: nil, rows: 1).rows(.exy)
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(first.count, report.directions[0].planes.count)
        // In percent and degrees on screen.
        XCTAssertTrue(ColumnFormat.strain(map, .exy, locale: us).title.hasSuffix("+2.0 %"), ColumnFormat.strain(map, .exy, locale: us).title)
        XCTAssertEqual(ColumnFormat.factor(.rotation) * .pi, 180, accuracy: 1e-9)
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

    /// An even lattice with one column in sixteen missing: its rows come in pieces, and all are still the same distance apart.
    func testMissingColumnsMakeNoDistances() throws {
        var random = UInt64(11)
        let points = Planted.points(width: 400, height: 400).filter { _ in
            random = random &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return random >> 60 != 0
        }
        let report = try ColumnCompute.find(Planted.image(Planted.pixels(points, width: 400, height: 400, noise: 300), width: 400, height: 400), settings: ColumnSettings())
        XCTAssertEqual(report.columns.count, points.count)
        for index in 0..<3 {
            let rows = try ColumnCompute.distances(report, kind: .rowToRow, direction: index)
            let spacing = 16 * 14 / report.directions[index].length
            for link in rows.links { XCTAssertEqual(link.length / spacing, (link.length / spacing).rounded(), accuracy: 0.1) }
            XCTAssertEqual(rows.mean, spacing, accuracy: 0.1 * spacing)
            XCTAssertGreaterThan(rows.omitted, 0)
            XCTAssertTrue(ColumnFormat.distances(rows, in: report, locale: us).detail.contains(", where there is no one next row"))
        }
        let detail = ColumnFormat.distances(try ColumnCompute.distances(report, kind: .rowToRow, direction: 0), in: report, locale: us).detail
        XCTAssertTrue(detail.hasPrefix("The means of all rows agree within three times their error"), detail)
    }

    /// What one distance is good to: the scatter along the way it is measured. A lattice whose columns jitter along x only.
    func testTheUncertaintyIsThatOfTheWayMeasured() throws {
        var random = UInt64(5)
        let points = Planted.points(width: 400, height: 400).map { p in
            random = random &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return ColumnPosition(x: p.x + (Double(random >> 40) / Double(1 << 24) - 0.5), y: p.y)
        }
        let report = try ColumnCompute.find(Planted.image(Planted.pixels(points, width: 400, height: 400), width: 400, height: 400), settings: ColumnSettings())
        let along = try XCTUnwrap(report.uncertainty(of: .columnToColumn, direction: 0)), across = try XCTUnwrap(report.uncertainty(of: .rowToRow, direction: 0))
        let spread = try ColumnCompute.distances(report, kind: .columnToColumn, direction: 0).deviation
        XCTAssertEqual(along, spread, accuracy: 0.15 * spread)
        XCTAssertLessThan(across, 0.05)
        let scatter = try XCTUnwrap(report.scatter)
        for kind in ColumnDistances.Kind.allCases {
            let own = kind == .columnToColumn ? scatter.x : scatter.y, made = try ColumnCompute.distances(report, kind: kind, direction: 0)
            for (row, mean) in zip(made.rows.filter { $0.count >= 3 }, ColumnFormat.rowMeans(made, in: report)) {
                XCTAssertGreaterThanOrEqual(mean.error, 0.999 * own * (2 / Double(row.count)).squareRoot(), "a row that agrees by chance is no surer")
            }
        }
    }

    /// Jitter in both directions: the ± of one distance is the spread the distances have. Rows whose columns face each other, and rows half a step apart, where
    /// the end lies between two columns and the ± is a little too large.
    func testTheUncertaintyIsTheSpreadOfTheDistances() throws {
        for shift in [0.0, 8] {
            var random = UInt64(11)
            func jitter() -> Double {
                random = random &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return Double(random >> 40) / Double(1 << 24) - 0.5
            }
            var points: [ColumnPosition] = []
            for row in 1...24 {
                for column in 1...23 {
                    let x = 16 * Double(column) + (row.isMultiple(of: 2) ? shift : 0), y = 16 * Double(row)
                    points.append(ColumnPosition(x: x + jitter(), y: y + jitter()))
                }
            }
            let report = try ColumnCompute.find(Planted.image(Planted.pixels(points, width: 400, height: 400), width: 400, height: 400), settings: ColumnSettings())
            // The first direction along x.
            let direction = try XCTUnwrap(report.directions.firstIndex { abs($0.vector.y) < 1 && $0.length < 17 })
            for kind in ColumnDistances.Kind.allCases {
                let spread = try ColumnCompute.distances(report, kind: kind, direction: direction).deviation
                let said = try XCTUnwrap(report.uncertainty(of: kind, direction: direction))
                XCTAssertGreaterThan(said, 0.88 * spread, "\(shift) \(kind)")
                XCTAssertLessThan(said, 1.35 * spread, "\(shift) \(kind)")
            }
        }
    }

    /// The right half moved along a fault, as at an antiphase boundary: every row is two pieces. The distance is right or refused, never the offset of the pieces.
    func testRowsAcrossAFault() throws {
        var refused = 0
        for (move, jitter) in [(4.0, 0.0), (4, 1), (4, 1.6), (4.4, 0.6), (4.6, 1), (5, 0), (7, 0), (8, 0), (5, 1), (8, 1)] {
            var random = UInt64(17), points: [ColumnPosition] = []
            for row in 1...17 {
                for column in 1...23 {
                    random = random &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                    let u = Double(random >> 48) / 65536 - 0.5, v = Double((random >> 32) & 65535) / 65536 - 0.5
                    points.append(ColumnPosition(x: 16 * Double(column) + jitter * u, y: 16 * Double(row) + (column > 11 ? move : 0) + jitter * v))
                }
            }
            let image = Planted.image(Planted.pixels(points, width: 400, height: 300, noise: 30), width: 400, height: 300)
            let report = try ColumnCompute.find(image, settings: ColumnSettings())
            for direction in report.directions.indices where report.directions[direction].length < 17 {
                do {
                    let rows = try ColumnCompute.distances(report, kind: .rowToRow, direction: direction)
                    XCTAssertEqual(rows.mean, 16, accuracy: 0.3, "\(move) \(jitter) \(direction)")
                } catch {
                    XCTAssertEqual(error as? ColumnFailure, .brokenRows)
                    refused += 1
                }
            }
        }
        XCTAssertGreaterThan(refused, 0, "the case is there")
    }

    /// The range of the rows has as many places as the error beside it.
    func testMeansOfRowsHaveThePlacesOfTheirError() throws {
        let width = 256, height = 224
        // The rows of the lower half are 3 % further apart.
        let points = Planted.points(width: width, height: height).map { ColumnPosition(x: $0.x, y: $0.y > 112 ? 112 + ($0.y - 112) * 1.03 : $0.y) }.filter { $0.y < 215 }
        let report = try ColumnCompute.find(Planted.image(Planted.pixels(points, width: width, height: height, noise: 40), width: width, height: height), settings: ColumnSettings())
        let rows = try ColumnCompute.distances(report, kind: .rowToRow, direction: 0), detail = ColumnFormat.distances(rows, in: report, locale: us).detail
        let found = try XCTUnwrap(detail.firstMatch(of: /from 0\.(\d+) to 0\.(\d+) nm, each ± ([\d.]+) pm/), detail)
        XCTAssertEqual(found.1.count, found.2.count)
        XCTAssertEqual(found.1.count, 3 + (found.3.split(separator: ".").dropFirst().first?.count ?? 0), detail)
        XCTAssertEqual(try XCTUnwrap(Double("0.\(found.1)")), 14 * Planted.scale, accuracy: 0.0005)
        XCTAssertEqual(try XCTUnwrap(Double("0.\(found.2)")), 14.42 * Planted.scale, accuracy: 0.0005)
    }

    // MARK: Words

    func testTheResultLineNamesTheFitAndItsScatter() throws {
        let report = try ColumnCompute.find(Planted.image(noise: 400), settings: ColumnSettings())
        let scatter = try XCTUnwrap(report.scatter)
        let pm = ColumnFormat.uncertainty(scatter.position, scale: report.scale, locale: us)
        XCTAssertTrue(pm.hasSuffix(" pm"), pm)
        XCTAssertEqual(ColumnFormat.headline(report, locale: us), "\(report.columns.count) columns · shortest repeat 0.200 nm · positions good to ± \(pm)")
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

    /// Failed fits are counted, and more than one in twenty is a doubt; a weak column does not get the certainty of the strong ones.
    func testDoubtsAreSaid() throws {
        let report = try ColumnCompute.find(Planted.image(noise: 50), settings: ColumnSettings())
        func with(failed: Int) -> ColumnReport {
            let columns = report.columns.enumerated().map { k, c in
                k < failed ? FoundColumn(id: c.id, column: AtomColumn(x: c.column.x, y: c.column.y, origin: .failedFit), isAdded: false, nearest: c.nearest) : c
            }
            return ColumnReport(settings: report.settings, edits: [], search: report.search, contrast: report.contrast, width: report.width, height: report.height,
                                scale: report.scale, columns: columns, directions: report.directions, scatter: report.scatter, found: columns.map(\.column))
        }
        let few = with(failed: report.columns.count / 20), many = with(failed: report.columns.count / 20 + 1)
        XCTAssertTrue(ColumnFormat.isSound(few))
        XCTAssertFalse(ColumnFormat.isSound(many))
        XCTAssertTrue(ColumnFormat.warnings(few).contains { $0.hasPrefix("\(report.columns.count / 20) of \(report.columns.count) fits failed") })
        XCTAssertTrue(ColumnFormat.column(few.columns[0], in: few, locale: us).detail.hasPrefix("The fit failed"))

        let points = Planted.points(width: 256, height: 224), gap = points[points.count / 2]
        var pixels = Planted.pixels(points.filter { $0 != gap }, width: 256, height: 224)
        for (i, v) in Planted.pixels([gap], width: 256, height: 224).enumerated() { pixels[i] += 0.2 * (v - 100) }
        let weak = try ColumnCompute.find(Planted.image(pixels, width: 256, height: 224), settings: ColumnSettings())
        XCTAssertEqual(weak.columns.count, points.count)
        XCTAssertTrue(ColumnFormat.column(try XCTUnwrap(weak.columns.last), in: weak, locale: us).detail.contains("weak column"))
        XCTAssertTrue(ColumnFormat.column(weak.columns[0], in: weak, locale: us).detail.contains("good to about"))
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

        // Every width, angle and distance under its own name, in its own unit.
        let one = report.columns[7], row = Dictionary(uniqueKeysWithValues: zip(positions.names, positions.rows[7]))
        func value(_ name: String) throws -> Double { try XCTUnwrap(Double(XCTUnwrap(row[name], name)), name) }
        XCTAssertEqual(try value("sigma_major_px"), one.column.majorSigma, accuracy: 1e-9)
        XCTAssertEqual(try value("sigma_minor_px"), one.column.minorSigma, accuracy: 1e-9)
        XCTAssertGreaterThan(one.column.majorSigma, one.column.minorSigma)
        XCTAssertEqual(try value("sigma_major_nm"), one.column.majorSigma * Planted.scale, accuracy: 1e-9)
        XCTAssertEqual(try value("angle_deg"), one.column.majorAxisAngle * 180 / .pi, accuracy: 1e-9)
        XCTAssertEqual(try value("nearest_nm"), try XCTUnwrap(one.nearest) * Planted.scale, accuracy: 1e-9)

        let found = try ColumnCompute.distances(report, kind: .rowToRow, direction: 0), distances = table(ColumnFormat.csv(found, in: report, fileName: "a"))
        XCTAssertEqual(distances.rows.count, found.links.count)
        XCTAssertEqual(try XCTUnwrap(Double(distances.rows[0][6])), found.links[0].length * Planted.scale, accuracy: 1e-9)

        let map = try ColumnCompute.strain(report, reference: nil), strain = table(ColumnFormat.csv(map, in: report, fileName: "a"))
        XCTAssertEqual(strain.names, ["column", "x_px", "y_px", "exx", "eyy", "exy", "rotation_deg", "neighbours"])
        XCTAssertEqual(try XCTUnwrap(Double(strain.rows[3][4])), map.values[3].strainRR, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(Double(strain.rows[3][6])), map.values[3].rotation * 180 / .pi, accuracy: 1e-9)
        XCTAssertTrue(strain.head.contains { $0.contains("reference: Whole image") })

        let place = report.columns[0].column
        let edits: [ColumnEdit] = [.remove(x: place.x, y: place.y), .remove(x: place.x, y: place.y), .add(x: place.x, y: place.y)]
        let changed = table(ColumnFormat.csv(try ColumnCompute.edited(report, edits: edits, image: Planted.image(noise: 100)), fileName: "a"))
        XCTAssertTrue(changed.head.contains("# changed by hand: 1 added, 1 deleted"), changed.head.joined(separator: "\n"))
        XCTAssertEqual(changed.rows.last?[9], "1")
    }

    func testAnImageWithoutAScaleHasPixelsOnly() throws {
        let pixels = Planted.pixels(Planted.points(width: 256, height: 224), width: 256, height: 224)
        let report = try ColumnCompute.find(Planted.image(pixels, width: 256, height: 224, calibrated: false), settings: ColumnSettings())
        XCTAssertTrue(ColumnFormat.headline(report, locale: us).contains("shortest repeat 16.0 px"), ColumnFormat.headline(report, locale: us))
        XCTAssertEqual(ColumnFormat.warnings(report), ["The image has no scale: lengths are in pixels"])
        XCTAssertEqual(table(ColumnFormat.csv(report, fileName: "a")).names.count, 10)
    }
}
