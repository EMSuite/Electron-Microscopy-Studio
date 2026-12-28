//
//  IndexStretchTests.swift
//  Index on a pattern the detector stretched (#1393): the projector's elliptical distortion is measured on the spots and named, the
//  simulated spots are drawn with it, and an answer that needs it (or a looser match) reads "possible", never "found". Red before: Index
//  allowed one common scale of ±3 %, so a pattern stretched by 5 % explained a third of its spots.
//
//  The spots are planted with the kit's own `SpotPatternSimulator` and stretched by a plain 2 x 2 map written here, at 0.0267 Å⁻¹ per
//  pixel (a small detector frame, where the window's floor counts).
//

import XCTest
import DiffractoCore
import DiffractoGeometry
import DiffractoOrientation
import DiffractoScattering
import TEMCore

nonisolated final class IndexStretchTests: XCTestCase {

    private static let deltaQ = 0.0267
    private static let centre = DiffractionCentre(row: 56, column: 56, source: .typed)
    private static let calibration = DiffractionCalibration(source: .typed, deltaQ: deltaQ, ring: nil)

    /// The strongest 40 spots of `crystal` at `zone`, tilted and turned, the pattern stretched to `ratio` along `axis` (radians, from down the
    /// rows toward along the columns).
    private func marks(_ crystal: Crystal, zone: SIMD3<Int>, ratio: Double = 1, axis: Double = 0.6) throws -> [PatternIndexing.Mark] {
        let truth = try CrystalOrientation(zoneAxis: zone, inPlaneAngle: 0.4, cell: crystal.structure.cell).tilted(by: SIMD2(1.6, -1.0) * .pi / 180)
        let spots = try SpotPatternSimulator(structure: crystal.structure, kMax: 1.4).pattern(orientation: truth, volts: 200_000).spots
            .sorted { $0.intensity > $1.intensity }.prefix(40)
        let long = ratio.squareRoot(), c = cos(axis), s = sin(axis)
        return spots.map { spot in
            let along = (spot.position.x * c + spot.position.y * s) * long, across = (spot.position.y * c - spot.position.x * s) / long
            return PatternIndexing.Mark(id: UUID(), row: Self.centre.row + (along * c - across * s) / Self.deltaQ,
                                        column: Self.centre.column + (along * s + across * c) / Self.deltaQ, intensity: spot.intensity)
        }
    }

    private struct Crystal { let name: String; let structure: CrystalStructure }
    private static let gold = Crystal(name: "Au", structure: CrystalPresets.gold)
    private static let silicon = Crystal(name: "Si", structure: CrystalPresets.silicon)
    /// Rock-salt MgO (a 4.2117 Å), 3 % wider than gold, and bcc iron.
    private static func cubic(_ name: String, a: Double, _ sites: [(Int, SIMD3<Double>)]) -> Crystal {
        Crystal(name: name, structure: CrystalStructure.detectingSymmetry(
            cell: UnitCell(a: a, b: a, c: a, alphaDeg: 90, betaDeg: 90, gammaDeg: 90),
            sites: sites.map { AtomSite(z: $0.0, fractional: $0.1) }, conventional: false))
    }
    private static let corners = [SIMD3(0.0, 0, 0), SIMD3(0, 0.5, 0.5), SIMD3(0.5, 0, 0.5), SIMD3(0.5, 0.5, 0)]
    private static let magnesia = cubic("MgO", a: 4.2117, corners.map { (12, $0) } + corners.map { (8, SIMD3(($0.x + 0.5).truncatingRemainder(dividingBy: 1), $0.y, $0.z)) })
    private static let iron = cubic("Fe", a: 2.8665, [(26, SIMD3(0, 0, 0)), (26, SIMD3(0.5, 0.5, 0.5))])

    private func indexer(_ crystal: Crystal, floorPixels: Double) throws -> PatternOrientation {
        try PatternOrientation(structure: crystal.structure, volts: 200_000, kMax: PatternIndexing.reach,
                               solverSettings: PatternIndexing.solverSettings(fitScale: true, deltaQ: Self.deltaQ, floorPixels: floorPixels))
    }

    /// Index as the room runs it: the strict match, and the one with more room when it is asked for.
    private func index(_ marks: [PatternIndexing.Mark], as crystal: Crystal, ellipse: RingEllipse? = nil,
                       withRoom: Bool = true) throws -> PatternIndexing.Outcome {
        PatternIndexing.index(marks: marks, centre: Self.centre, calibration: Self.calibration,
                              indexer: try indexer(crystal, floorPixels: PatternIndexing.floorPixels), phase: crystal.name, ellipse: ellipse,
                              roomier: withRoom ? { try self.indexer(crystal, floorPixels: PatternIndexing.roomyFloor(discRadius: nil)) } : nil)
    }

    func testAStretchedPatternIsIndexedAndItsStretchNamed() throws {
        let marks = try self.marks(Self.gold, zone: SIMD3(0, 1, 1), ratio: 1.05)
        XCTAssertLessThan(try index(marks, as: Self.gold, withRoom: false).explained, marks.count / 2, "no common scale explains it")
        let o = try index(marks, as: Self.gold)
        let line = PatternIndexing.header(o)
        XCTAssertEqual(o.explained, o.indexed, line)
        XCTAssertEqual(try XCTUnwrap(o.stretch, line).ratio, 1.05, accuracy: 0.005)
        XCTAssertEqual(try XCTUnwrap(o.stretch).axisRad, 0.6, accuracy: 0.05)
        XCTAssertEqual(o.verdict, .possible, "a stretch alone never makes a find: \(line)")
        XCTAssertTrue(o.needsRoom)
        XCTAssertTrue(line.contains("Au"), line)
        XCTAssertTrue(line.contains(" · possible · "), line)
        XCTAssertTrue(line.contains(" · stretched 5.0 %: calibrate on a ring standard"), line)

        // The simulated spots are drawn through the stretch, onto the marks; without it the outer ones miss them.
        var settings = ZoneAxisOverlay.Settings()
        settings.indexed = o.orientation
        settings.scale = o.scale ?? 1
        func farthest() throws -> Double {
            let drawn = try ZoneAxisOverlay.spots(simulator: SpotPatternSimulator(structure: Self.gold.structure, kMax: 1.4), settings: settings, volts: 200_000,
                                                  calibration: Self.calibration, centre: Self.centre, width: 113, height: 113)
            return marks.map { m in drawn.map { hypot($0.row - m.row, $0.column - m.column) }.min() ?? .infinity }.max() ?? .infinity
        }
        XCTAssertGreaterThan(try farthest(), 0.8)
        settings.stretch = o.stretch
        XCTAssertLessThan(try farthest(), 0.25)
    }

    /// A ring standard's ellipse is taken out first, and the same stretch is not taken out twice: the answer is a plain find.
    func testARingsEllipseTakesTheStretchOutOnce() throws {
        let marks = try self.marks(Self.gold, zone: SIMD3(0, 1, 1), ratio: 1.05)
        // The ring of a circle of 30 px under the same stretch; `theta` runs from down the rows toward along the columns, as `axis`.
        let ring = RingEllipse(x: 56, y: 56, a: 30 * 1.05.squareRoot(), b: 30 / 1.05.squareRoot(), theta: 0.6)
        let o = try index(marks, as: Self.gold, ellipse: ring)
        XCTAssertNil(o.stretch)
        XCTAssertFalse(o.needsRoom)
        XCTAssertEqual(o.verdict, .found, PatternIndexing.header(o))
        XCTAssertEqual(o.explained, o.indexed)
        // What a ring leaves is not measured on the spots a second time: the ring is the standard.
        let more = try index(try self.marks(Self.gold, zone: SIMD3(0, 1, 1), ratio: 1.11), as: Self.gold, ellipse: ring)
        XCTAssertNil(more.stretch, PatternIndexing.header(more))
    }

    /// A pattern the strict match explains is answered as before, to the last bit; a find that the room only adds spots to stays a find.
    func testAPlainPatternIsAnsweredAsBefore() throws {
        let plain = try marks(Self.gold, zone: SIMD3(0, 1, 1))
        XCTAssertEqual(try index(plain, as: Self.gold), try index(plain, as: Self.gold, withRoom: false))
        XCTAssertEqual(try index(plain, as: Self.gold).verdict, .found)

        let slight = try marks(Self.gold, zone: SIMD3(0, 1, 1), ratio: 1.02)
        let before = try index(slight, as: Self.gold, withRoom: false), after = try index(slight, as: Self.gold)
        XCTAssertEqual(before.verdict, .found, PatternIndexing.header(before))
        XCTAssertEqual(after.verdict, .found, PatternIndexing.header(after))
        XCTAssertGreaterThan(after.explained, before.explained)
        XCTAssertFalse(after.needsRoom)
    }

    /// Another crystal never reads "found" because of the room: MgO's lattice is 3 % off gold's, and a stretch makes up the rest.
    func testAnotherCrystalIsNeverFoundByTheRoom() throws {
        for other in [Self.magnesia, Self.iron, Self.silicon] {
            for ratio in [1.0, 1.05] {
                let marks = try self.marks(Self.gold, zone: SIMD3(0, 1, 1), ratio: ratio)
                let before = try index(marks, as: other, withRoom: false), after = try index(marks, as: other)
                if before.verdict != .found { XCTAssertNotEqual(after.verdict, .found, PatternIndexing.header(after)) }
            }
        }
    }

    /// Orientations that share a few spots of many explain nothing equally well. Red before: "tied: 2 orientations explain the pattern equally ·
    /// 2 of 30 spots explained", and Index's step had its tick.
    func testATieThatExplainsLittleIsPoor() throws {
        for zone in [SIMD3(0, 0, 1), SIMD3(0, 1, 1), SIMD3(1, 1, 1), SIMD3(1, 1, 2)] {
            for other in [Self.magnesia, Self.iron, Self.silicon] {
                let o = try index(try marks(Self.gold, zone: zone), as: other, withRoom: false)
                if case .tied = o.verdict { XCTAssertGreaterThanOrEqual(try XCTUnwrap(o.agreement), 0.7, PatternIndexing.header(o)) }
            }
        }
    }

    /// The window's floor with more room: a pixel, more on wide discs.
    func testTheRoomFollowsTheDiscs() {
        XCTAssertEqual(PatternIndexing.roomyFloor(discRadius: nil), 1)
        XCTAssertEqual(PatternIndexing.roomyFloor(discRadius: 6), 1)
        XCTAssertEqual(PatternIndexing.roomyFloor(discRadius: 20), 3)
        XCTAssertEqual(PatternIndexing.solverSettings(fitScale: true, deltaQ: 0.0267).floor, 0.01335, accuracy: 1e-12)
        XCTAssertEqual(PatternIndexing.solverSettings(fitScale: true, deltaQ: 0.0267, floorPixels: 1).floor, 0.0267, accuracy: 1e-12)
        XCTAssertEqual(PatternIndexing.solverSettings(fitScale: true, deltaQ: 0.001, floorPixels: 1).floor, PatternIndexing.kitFloor, "a fine scale has no more room")
    }
}
