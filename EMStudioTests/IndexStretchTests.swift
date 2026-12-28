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

    /// The strongest `count` spots of `crystal` at `zone`, tilted (degrees) and turned, the pattern stretched to `ratio` along `axis` (radians, from down the
    /// rows toward along the columns).
    private func marks(_ crystal: Crystal, zone: SIMD3<Int>, ratio: Double = 1, axis: Double = 0.6, count: Int = 40,
                       tilt: SIMD2<Double> = SIMD2(1.6, -1.0)) throws -> [PatternIndexing.Mark] {
        let truth = try CrystalOrientation(zoneAxis: zone, inPlaneAngle: 0.4, cell: crystal.structure.cell).tilted(by: tilt * .pi / 180)
        let spots = try SpotPatternSimulator(structure: crystal.structure, kMax: 1.4).pattern(orientation: truth, volts: 200_000).spots
            .sorted { $0.intensity > $1.intensity }.prefix(count)
        let long = ratio.squareRoot(), c = cos(axis), s = sin(axis)
        return spots.map { spot in
            let along = (spot.position.x * c + spot.position.y * s) * long, across = (spot.position.y * c - spot.position.x * s) / long
            return PatternIndexing.Mark(id: UUID(), row: Self.centre.row + (along * c - across * s) / Self.deltaQ,
                                        column: Self.centre.column + (along * s + across * c) / Self.deltaQ, intensity: spot.intensity)
        }
    }

    /// The tilt of the patterns of few spots, degrees.
    private static let slightly = SIMD2(1.2, -0.6)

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

    private static let bariumTitanate = Crystal(name: "BaTiO3", structure: CrystalStructure.detectingSymmetry(
        cell: UnitCell(a: 3.9945, b: 3.9945, c: 4.0335, alphaDeg: 90, betaDeg: 90, gammaDeg: 90),
        sites: [AtomSite(z: 56, fractional: SIMD3(0, 0, 0)), AtomSite(z: 22, fractional: SIMD3(0.5, 0.5, 0.5)), AtomSite(z: 8, fractional: SIMD3(0.5, 0.5, 0)),
                AtomSite(z: 8, fractional: SIMD3(0.5, 0, 0.5)), AtomSite(z: 8, fractional: SIMD3(0, 0.5, 0.5))], conventional: false))

    private static let strontiumTitanate = Crystal(name: "SrTiO3", structure: CrystalStructure.detectingSymmetry(
        cell: UnitCell(a: 3.905, b: 3.905, c: 3.905, alphaDeg: 90, betaDeg: 90, gammaDeg: 90),
        sites: [AtomSite(z: 38, fractional: SIMD3(0, 0, 0)), AtomSite(z: 22, fractional: SIMD3(0.5, 0.5, 0.5)), AtomSite(z: 8, fractional: SIMD3(0.5, 0.5, 0)),
                AtomSite(z: 8, fractional: SIMD3(0.5, 0, 0.5)), AtomSite(z: 8, fractional: SIMD3(0, 0.5, 0.5))], conventional: false))

    private func indexer(_ crystal: Crystal, floorPixels: Double, deltaQ: Double = IndexStretchTests.deltaQ) throws -> PatternOrientation {
        try PatternOrientation(structure: crystal.structure, volts: 200_000, kMax: PatternIndexing.reach,
                               solverSettings: PatternIndexing.solverSettings(fitScale: true, deltaQ: deltaQ, floorPixels: floorPixels))
    }

    /// Index as the room runs it: the strict match, and the one with more room when it is asked for.
    private func index(_ marks: [PatternIndexing.Mark], as crystal: Crystal, ellipse: RingEllipse? = nil,
                       calibration: DiffractionCalibration = IndexStretchTests.calibration, withRoom: Bool = true) throws -> PatternIndexing.Outcome {
        let deltaQ = calibration.deltaQ
        return PatternIndexing.index(marks: marks, centre: Self.centre, calibration: calibration,
                                     indexer: try indexer(crystal, floorPixels: PatternIndexing.floorPixels, deltaQ: deltaQ), phase: crystal.name,
                                     ellipse: ellipse, roomier: withRoom ? {
                                         try self.indexer(crystal, floorPixels: PatternIndexing.roomyFloor(discRadius: nil), deltaQ: deltaQ)
                                     } : nil)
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
        XCTAssertTrue(line.contains(" · stretched 5.0 %, so d is off by up to 2.5 %"), line)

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
                XCTAssertNotEqual(before.verdict, .found, PatternIndexing.header(before))
                XCTAssertNotEqual(after.verdict, .found, PatternIndexing.header(after))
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

    /// What only more room gives is said as such: "possible" on enough spots, poor on few, a tie that says the spots fit loosely. Red before:
    /// each explained a third of its spots.
    func testWhatOnlyTheRoomGivesIsSaidAsSuch() throws {
        let few = try index(try marks(Self.gold, zone: SIMD3(0, 0, 1), ratio: 1.05, count: 10, tilt: Self.slightly), as: Self.gold)
        XCTAssertEqual(few.explained, 10, PatternIndexing.header(few))
        XCTAssertEqual(few.verdict, .poor, "ten spots under a stretch are no answer: \(PatternIndexing.header(few))")
        XCTAssertTrue(few.needsRoom)
        XCTAssertNil(PatternIndexing.roomText(few), "the verdict says enough")

        let loose = try index(try marks(Self.gold, zone: SIMD3(1, 1, 1), ratio: 1.03, count: 10, tilt: Self.slightly), as: Self.gold)
        XCTAssertEqual(loose.verdict, .tied(count: 2), PatternIndexing.header(loose))
        XCTAssertTrue(loose.needsRoom)
        XCTAssertTrue(PatternIndexing.header(loose).contains(" · the spots fit only loosely"), PatternIndexing.header(loose))
    }

    /// The strict match's own tie stands when the room adds spots to it, whichever of the equal orientations comes first; a find that
    /// the room, reading more spots, cannot tell from another is a tie.
    func testATieStandsAndAFindTheRoomDoubtsIsATie() throws {
        let marks = try self.marks(Self.gold, zone: SIMD3(1, 1, 1), ratio: 1.02, count: 10, tilt: Self.slightly)
        let before = try index(marks, as: Self.gold, withRoom: false), after = try index(marks, as: Self.gold)
        XCTAssertEqual(before.verdict, .tied(count: 2), PatternIndexing.header(before))
        XCTAssertEqual(after.verdict, .tied(count: 2), PatternIndexing.header(after))
        XCTAssertGreaterThan(after.explained, before.explained)
        XCTAssertFalse(after.needsRoom, PatternIndexing.header(after))
        let solver = try indexer(Self.gold, floorPixels: 1).solver
        XCTAssertEqual(after.alternatives.count, 1)
        XCTAssertGreaterThan(solver.angle(between: try XCTUnwrap(after.orientation), and: after.alternatives[0], includingHalfTurn: false),
                             PatternIndexing.sameOrientation, "the other one is listed, not the one shown again")

        let doubted = try self.marks(Self.gold, zone: SIMD3(0, 0, 1), ratio: 1.05, count: 6, tilt: Self.slightly)
        let find = try index(doubted, as: Self.gold, withRoom: false), tie = try index(doubted, as: Self.gold)
        XCTAssertEqual(find.verdict, .found, PatternIndexing.header(find))
        XCTAssertEqual(tie.verdict, .tied(count: 2), PatternIndexing.header(tie))
        XCTAssertTrue(tie.needsRoom)
    }

    /// The room shows the find's own orientation, with others beside it that read the added spots as well: a tie, not a find. Tetragonal BaTiO3 (c/a 1.01),
    /// whose look-alikes a stretch brings together.
    func testAFindTheRoomConfirmsBesideOthersIsATie() throws {
        let marks = try self.marks(Self.bariumTitanate, zone: SIMD3(1, 1, 2), ratio: 1.035, count: 16, tilt: Self.slightly)
        let find = try index(marks, as: Self.bariumTitanate, withRoom: false), tie = try index(marks, as: Self.bariumTitanate)
        XCTAssertEqual(find.verdict, .found, PatternIndexing.header(find))
        XCTAssertGreaterThan(tie.explained, find.explained)
        let solver = try indexer(Self.bariumTitanate, floorPixels: 1).solver
        XCTAssertLessThanOrEqual(solver.angle(between: try XCTUnwrap(tie.orientation), and: try XCTUnwrap(find.orientation), includingHalfTurn: false),
                                 PatternIndexing.sameOrientation)
        guard case .tied(let count) = tie.verdict else { return XCTFail(PatternIndexing.header(tie)) }
        XCTAssertEqual(tie.alternatives.count, count - 1)
        XCTAssertTrue(tie.needsRoom)
    }

    /// The room prefers another orientation than the find's: both are listed, the find first among the others, where the stepper and the door show it.
    func testAFindTheRoomDisagreesWithIsListedFirst() throws {
        let marks = try self.marks(Self.bariumTitanate, zone: SIMD3(1, 0, 0), ratio: 1.045, count: 24, tilt: Self.slightly)
        let find = try index(marks, as: Self.bariumTitanate, withRoom: false), tie = try index(marks, as: Self.bariumTitanate)
        XCTAssertEqual(find.verdict, .found, PatternIndexing.header(find))
        guard case .tied(let count) = tie.verdict else { return XCTFail(PatternIndexing.header(tie)) }
        XCTAssertGreaterThan(count, 2)
        let solver = try indexer(Self.bariumTitanate, floorPixels: 1).solver, own = try XCTUnwrap(find.orientation)
        XCTAssertGreaterThan(solver.angle(between: try XCTUnwrap(tie.orientation), and: own, includingHalfTurn: false), PatternIndexing.sameOrientation)
        XCTAssertLessThanOrEqual(solver.angle(between: try XCTUnwrap(tie.alternatives.first), and: own, includingHalfTurn: false), PatternIndexing.sameOrientation)
    }

    /// What the room finds itself unsure of (an uncertain tilt on 9 spots; a scale at its limit) leaves the find as it was.
    func testAnUnsureRoomLeavesTheFindAsItWas() throws {
        for (zone, scale) in [(SIMD3(1, 1, 0), 1.0), (SIMD3(1, 1, 2), 1.027)] {
            let marks = try self.marks(Self.strontiumTitanate, zone: zone, ratio: 1.03, count: 9, tilt: Self.slightly)
            let calibration = DiffractionCalibration(source: .typed, deltaQ: Self.deltaQ * scale, ring: nil)
            let find = try index(marks, as: Self.strontiumTitanate, calibration: calibration, withRoom: false)
            XCTAssertEqual(find.verdict, .found, PatternIndexing.header(find))
            XCTAssertEqual(try index(marks, as: Self.strontiumTitanate, calibration: calibration), find)
        }
    }

    /// Index about the spots' own centre keeps its rules (`indexRefining`): a find about the first centre that the room doubts does not come back
    /// as a find, and one the room does not doubt is kept only where the strict match about the spots' own centre explains too little.
    func testTheOtherCentreBringsNoDoubtedFindBack() throws {
        func refining(_ crystal: Crystal, zone: SIMD3<Int> = SIMD3(0, 0, 1), ratio: Double = 1.035, count: Int) throws
            -> (first: PatternIndexing.Outcome, start: DiffractionCentre, answer: PatternIndexing.Outcome, centre: DiffractionCentre) {
            let marks = try self.marks(crystal, zone: zone, ratio: ratio, count: count, tilt: Self.slightly)
            let start = DiffractionCentre(row: Self.centre.row + 0.3, column: Self.centre.column + 0.1, source: .beam)
            let strict = try indexer(crystal, floorPixels: PatternIndexing.floorPixels)
            let first = PatternIndexing.index(marks: marks, centre: start, calibration: Self.calibration, indexer: strict, phase: crystal.name)
            let r = PatternIndexing.indexRefining(marks: marks, centre: start, calibration: Self.calibration, indexer: strict, phase: crystal.name,
                                                  roomier: { try self.indexer(crystal, floorPixels: PatternIndexing.roomyFloor(discRadius: nil)) })
            return (first, start, r.outcome, r.centre)
        }
        for (crystal, count) in [(Self.bariumTitanate, 20), (Self.iron, 14)] {
            let doubted = try refining(crystal, count: count)
            XCTAssertEqual(doubted.first.verdict, .found, PatternIndexing.header(doubted.first))
            guard case .tied = doubted.answer.verdict else { XCTFail("\(crystal.name): \(PatternIndexing.header(doubted.answer))"); continue }
            XCTAssertEqual(doubted.answer.explained, doubted.answer.indexed)
            XCTAssertEqual(doubted.centre.source, .spots)
        }
        // The strict match about the spots' own centre explains too little here, but the room doubts the find about the first one.
        let neither = try refining(Self.silicon, zone: SIMD3(1, 0, 1), ratio: 1.04, count: 16)
        XCTAssertEqual(neither.first.verdict, .found, PatternIndexing.header(neither.first))
        XCTAssertEqual(neither.answer.verdict, .possible, PatternIndexing.header(neither.answer))
        let kept = try refining(Self.silicon, count: 14)
        XCTAssertEqual(kept.answer.verdict, .found, PatternIndexing.header(kept.answer))
        XCTAssertEqual(kept.centre, kept.start)
    }

    /// A scale off by two is named, not hidden by a looser match; a scale 3 % off is at the window's limit before it is anything else.
    func testAScaleToCheckComesFirst() throws {
        // Stretched a little, so that a looser match at the wrong scale does explain two spots more.
        let marks = try self.marks(Self.gold, zone: SIMD3(0, 0, 1), ratio: 1.02, tilt: Self.slightly)
        let half = DiffractionCalibration(source: .typed, deltaQ: Self.deltaQ / 2, ring: nil)
        let o = try index(marks, as: Self.gold, calibration: half)
        XCTAssertEqual(try XCTUnwrap(o.scaleHint, PatternIndexing.header(o)).factor, 2)
        XCTAssertFalse(o.needsRoom, PatternIndexing.header(o))
        XCTAssertEqual(o, try index(marks, as: Self.gold, calibration: half, withRoom: false))

        let wide = DiffractionCalibration(source: .typed, deltaQ: Self.deltaQ * 1.035, ring: nil)
        let limit = try index(try self.marks(Self.gold, zone: SIMD3(0, 0, 1)), as: Self.gold, calibration: wide)
        XCTAssertEqual(limit.verdict, .scaleAtLimit, PatternIndexing.header(limit))
    }

    /// The Spots table names a spot of double diffraction where the stretched pattern shows it. Red before: it was looked for where an
    /// unstretched one has it, and the overlay's ring stood on a spot the table called unexplained.
    func testTheSpotsTableFindsAnAddedSpotUnderTheStretch() throws {
        let o = try index(try marks(Self.silicon, zone: SIMD3(0, 1, 1), ratio: 1.05), as: Self.silicon)
        let stretch = try XCTUnwrap(o.stretch, PatternIndexing.header(o)), orientation = try XCTUnwrap(o.orientation), scale = try XCTUnwrap(o.scale)
        let added = try PatternIndexing.addedSpots(structure: Self.silicon.structure, orientation: orientation, volts: 200_000, sigma: 0.02)
        let farthest = try XCTUnwrap(added.max { hypot($0.q.x, $0.q.y) < hypot($1.q.x, $1.q.y) })
        // The same symmetric map as in `marks`, written out: √ratio along the axis, 1/√ratio across it.
        let long = stretch.ratio.squareRoot(), c = cos(stretch.axisRad), s = sin(stretch.axisRad)
        let along = (farthest.q.x * c + farthest.q.y * s) * long * scale, across = (farthest.q.y * c - farthest.q.x * s) / long * scale
        let spot = PatternIndexing.Spot(id: UUID(), row: 0, column: 0, intensity: 1, radiusPx: 40,
                                        q: SIMD2(along * c - across * s, along * s + across * c), hkl: nil, dListed: nil)
        let outcome = PatternIndexing.Outcome(phase: "Si", verdict: .possible, spots: [spot], explained: 0, indexed: 1, orientation: orientation,
                                              alternatives: [], zoneAxis: SIMD3(0, 1, 1), zoneAxisAngle: 0, scale: scale, misfitPercent: nil,
                                              stretch: stretch, needsRoom: true)
        let rows = PatternIndexing.rows(outcome, numbers: [spot.id: 1], added: added, cell: Self.silicon.structure.cell)
        XCTAssertEqual(rows.first?.hkl, farthest.hkl)
    }

    /// The window's floor with more room: a pixel, more on wide discs.
    func testTheRoomFollowsTheDiscs() {
        XCTAssertEqual(PatternIndexing.roomyFloor(discRadius: nil), 1)
        XCTAssertEqual(PatternIndexing.roomyFloor(discRadius: 6), 1)
        XCTAssertEqual(PatternIndexing.roomyFloor(discRadius: 20), 3)
        XCTAssertEqual(PatternIndexing.roomyFloor(discRadius: 10.8), 1.5, "a quarter pixel's steps, so patterns share an indexer")
        XCTAssertEqual(PatternIndexing.solverSettings(fitScale: true, deltaQ: 0.0267).floor, 0.01335, accuracy: 1e-12)
        XCTAssertEqual(PatternIndexing.solverSettings(fitScale: true, deltaQ: 0.0267, floorPixels: 1).floor, 0.0267, accuracy: 1e-12)
        XCTAssertEqual(PatternIndexing.solverSettings(fitScale: true, deltaQ: 0.001, floorPixels: 1).floor, PatternIndexing.kitFloor, "a fine scale has no more room")
    }
}
