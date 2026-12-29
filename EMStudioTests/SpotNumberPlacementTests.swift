//
//  SpotNumberPlacementTests.swift
//  Role: the rings and numbers of the spots on a transform (`SpotNumberPlacement`): spots a few points apart keep rings that can be told
//        apart, and every number can be matched with its own ring. Each test names the mutation that turns it red.
//

import Foundation
import TEMCore
import XCTest

nonisolated final class SpotNumberPlacementTests: XCTestCase {

    private let plate = SIMD2(13.0, 15.0)

    private func length(_ v: SIMD2<Double>) -> Double { (v * v).sum().squareRoot() }

    private func distance(_ p: SIMD2<Double>, to box: SpotNumberPlacement.Placed) -> Double {
        length(pointwiseMin(pointwiseMax(p, box.low), box.high) - p)
    }

    private func meet(_ a: SpotNumberPlacement.Placed, _ b: SpotNumberPlacement.Placed) -> Bool {
        a.high.x > b.low.x && b.high.x > a.low.x && a.high.y > b.low.y && b.high.y > a.low.y
    }

    private func cross(_ a: SpotNumberPlacement.Line, _ b: SpotNumberPlacement.Line) -> Bool {
        func side(_ p: SIMD2<Double>, _ q: SIMD2<Double>, _ r: SIMD2<Double>) -> Double { (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x) }
        return side(a.from, a.to, b.from) * side(a.from, a.to, b.to) < 0 && side(b.from, b.to, a.from) * side(b.from, b.to, a.to) < 0
    }

    /// What makes a number belong to its ring: it stands nearer to it than to any other by 3 points, or a line runs from its ring's edge to
    /// its plate and crosses no other line; no plate covers another or a ring; all stand inside the picture.
    private func check(_ points: [SIMD2<Double>], centre: SIMD2<Double>, in bounds: SIMD2<Double>, _ what: String) throws -> [SpotNumberPlacement.Placed] {
        let radii = SpotNumberPlacement.radii(points)
        // Two digits are 7 points wider than one.
        let sizes: [SIMD2<Double>] = points.indices.map { $0 < 9 ? plate : plate + SIMD2(7, 0) }
        let placed = try SpotNumberPlacement.place(points, radii: radii, sizes: sizes, centre: centre, in: bounds)
            .map { try XCTUnwrap($0, what) }
        for (i, own) in placed.enumerated() {
            let name = "\(what), number \(i + 1)"
            XCTAssertTrue(own.low.x >= 0 && own.low.y >= 0 && own.high.x <= bounds.x && own.high.y <= bounds.y, "\(name) is inside")
            XCTAssertLessThan(length(own.high - own.low - sizes[i]), 1e-6, name)
            let reach = distance(points[i], to: own) - radii[i]
            if let line = own.line {
                XCTAssertEqual(length(line.from - points[i]), radii[i], accuracy: 1e-6, "\(name): its line starts at its ring")
                XCTAssertEqual(distance(line.to, to: own), 0, accuracy: 1e-6, "\(name): and ends at its plate")
                XCTAssertGreaterThan(length(line.to - line.from), 7, "\(name): a line long enough to be seen")
            }
            for j in points.indices where j != i {
                XCTAssertFalse(meet(own, placed[j]), "\(name) and \(j + 1) overlap")
                let other = distance(points[j], to: own) - radii[j]
                XCTAssertGreaterThan(other, 0, "\(name) covers ring \(j + 1)")
                if own.line == nil { XCTAssertGreaterThanOrEqual(other, reach + 3 - 1e-6, "\(name) could be ring \(j + 1)'s") }
                if let a = own.line, let b = placed[j].line { XCTAssertFalse(cross(a, b), "\(name): its line crosses \(j + 1)'s") }
            }
        }
        return placed
    }

    /// Half the way to the nearest neighbour, 7 points at most and 4 at least. Red under: one radius for all (rings lying over each other),
    /// the distance not halved, a ring of the closest spots shrunk to a dot.
    func testARingReachesHalfTheWayToItsNeighbour() {
        XCTAssertEqual(SpotNumberPlacement.radii([SIMD2(50, 50)]), [7])
        XCTAssertEqual(SpotNumberPlacement.radii([SIMD2(50, 50), SIMD2(62, 50), SIMD2(200, 50)]), [6, 6, 7])
        XCTAssertEqual(SpotNumberPlacement.radii([SIMD2(50, 50), SIMD2(55, 50)]), [4, 4])
        XCTAssertEqual(SpotNumberPlacement.radii([]), [])
    }

    /// The four spots of a real transform, about 5 points apart on a line right of the centre (picture of 28 Dec 2026), with two single ones:
    /// their numbers stood in a row 30 to 60 points off, and none could be matched with its ring. Red under: numbers pushed out along the
    /// ray from the centre, a number without a line between two rings, a line longer than it has to be.
    func testFourSpotsInARowKeepTheirNumbers() throws {
        let centre = SIMD2(208.0, 208.0)
        let row = [SIMD2(42.0, 11), SIMD2(45, 14.5), SIMD2(47.5, 18.6), SIMD2(50, 23)].map { $0 + centre }
        let placed = try check(row + [SIMD2(163, 240), SIMD2(203, 249)], centre: centre, in: SIMD2(416, 416), "the row")
        for (i, own) in placed.prefix(4).enumerated() {
            XCTAssertLessThan(distance(row[i], to: own), 26, "number \(i + 1) is near its ring")
        }
        XCTAssertNil(placed[4].line, "a spot with room has its number beside its ring")
        XCTAssertLessThan(placed[4].high.x, 163, "on the side away from the centre")
        XCTAssertNil(placed[5].line)
        XCTAssertGreaterThan(placed[5].low.y, 249)
    }

    /// The fourteen spots of a real transform (picture of 29 Dec 2026), three of them within three points beside the row above: number 13
    /// stood 76 points off, at the end of a line across the picture. Red under: a far place that passes every ring taken before a near one
    /// whose line crosses a neighbour's.
    func testSpotsAlmostOnOnePointKeepShortLines() throws {
        let centre = SIMD2(208.0, 207.0)
        let points = [SIMD2(41.9, 11.6), SIMD2(-45, 31), SIMD2(-5, 41), SIMD2(49.5, 23.1), SIMD2(46.9, 19.5), SIMD2(44.5, 16.1), SIMD2(-170, 174),
                      SIMD2(-143, 170), SIMD2(-122, 182), SIMD2(-171, -175), SIMD2(-143, -170), SIMD2(24.75, 7.75), SIMD2(26, 8.5), SIMD2(28, 7.75)]
            .map { $0 + centre }
        let placed = try check(points, centre: centre, in: SIMD2(415, 414), "the group")
        for (i, own) in placed.enumerated() {
            XCTAssertLessThan(distance(points[i], to: own), 40, "number \(i + 1) is near its ring")
        }
    }

    /// A single spot's number stands beside its ring and inside the picture wherever the ring is, at an edge and in a corner too; a ring
    /// wholly off the picture has none. Red under: a plate past the edge, a number dropped near it.
    func testANumberIsInsideThePictureWhereverItsRingIs() throws {
        let bounds = SIMD2(453.0, 300.0), centre = bounds / 2
        for x in stride(from: -6.5, through: 459, by: 11.6) {
            for y in stride(from: -6.5, through: 306, by: 9.7) {
                let placed = try check([SIMD2(x, y)], centre: centre, in: bounds, "(\(x), \(y))")
                if x >= 0, y >= 0, x <= bounds.x, y <= bounds.y { XCTAssertNil(placed[0].line, "(\(x), \(y))") }
            }
        }
        for off in [SIMD2(-7.5, 100), SIMD2(460.5, 100), SIMD2(100, -7.5), SIMD2(100, 307.5), SIMD2(.nan, 100)] {
            XCTAssertEqual(SpotNumberPlacement.place([off], radii: [7], sizes: [plate], centre: centre, in: bounds), [nil], "\(off)")
        }
        let tiny = SpotNumberPlacement.place([SIMD2(10, 8)], radii: [7], sizes: [plate], centre: SIMD2(10, 8), in: SIMD2(20, 16))
        let own = try XCTUnwrap(tiny[0], "a picture smaller than ring and number still has it")
        XCTAssertTrue(own.low.x >= 0 && own.low.y >= 0 && own.high.x <= 20 && own.high.y <= 16)
    }

    /// Six spots thrown into 60 × 60 points, sixty times: every number still belongs to its ring. Red under: a line across another, a plate on
    /// a ring or on a line's way, the order of the list in place of the freest first.
    func testGroupsOfSpotsKeepTheirNumbersApart() throws {
        var state: UInt64 = 28
        func random() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(state >> 40) / Double(1 << 24)
        }
        for round in 0..<60 {
            let points: [SIMD2<Double>] = (0..<6).map { _ -> SIMD2<Double> in
                let x = 200 + 60 * random(), y = 150 + 60 * random()
                return SIMD2<Double>(x, y)
            }
            _ = try check(points, centre: SIMD2(200, 200), in: SIMD2(400, 400), "round \(round)")
        }
    }

    /// Eighty spots in a square of 90 points have no room for eighty numbers: each still has one, inside the picture.
    /// Red under: a number left out.
    func testACrowdedNetStillNumbersEverySpot() {
        let points: [SIMD2<Double>] = (0..<80).map { spot -> SIMD2<Double> in
            let x = 150 + 10 * Double(spot % 10), y = 150 + 10 * Double(spot / 10)
            return SIMD2<Double>(x, y)
        }
        let placed = SpotNumberPlacement.place(points, radii: SpotNumberPlacement.radii(points), sizes: points.map { _ in plate },
                                               centre: SIMD2(200, 200), in: SIMD2(400, 400))
        XCTAssertEqual(placed.compactMap { $0 }.count, 80)
        for number in placed.compactMap({ $0 }) {
            XCTAssertGreaterThanOrEqual(number.low.min(), 0)
            XCTAssertLessThanOrEqual(number.high.max(), 400)
        }
    }

    /// No number and no line of one lies under the scale bar, which is drawn over them. Red before: the numbers of the spots above the bar.
    func testNoNumberUnderTheScaleBar() throws {
        let bounds = SIMD2(300.0, 300.0), bar = (low: SIMD2(8.0, 256.0), high: SIMD2(96.0, 292.0))
        func isCovered(_ number: SpotNumberPlacement.Placed) -> Bool {
            number.high.x > bar.low.x && number.low.x < bar.high.x && number.high.y > bar.low.y && number.low.y < bar.high.y
        }
        var covered = 0
        for x in stride(from: 12.0, through: 120, by: 6) {
            for y in stride(from: 232.0, through: 292, by: 6) {
                let spot = [SIMD2(x, y)], what = "a spot at \(x), \(y)"
                func number(_ taken: [(low: SIMD2<Double>, high: SIMD2<Double>)]) throws -> SpotNumberPlacement.Placed {
                    try XCTUnwrap(SpotNumberPlacement.place(spot, radii: [7], sizes: [plate], centre: bounds / 2, in: bounds, taken: taken)[0], what)
                }
                if isCovered(try number([])) { covered += 1 }
                XCTAssertFalse(isCovered(try number([bar])), what)
            }
        }
        XCTAssertGreaterThan(covered, 20, "without the bar's plate they do stand there")
    }
}
