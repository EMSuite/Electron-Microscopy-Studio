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

    /// Body-centred tetragonal, c/a 1.52: a face-centred cell 8 % off a cube.
    private static let indium = Crystal(name: "In", structure: CrystalStructure.detectingSymmetry(
        cell: UnitCell(a: 3.2523, b: 3.2523, c: 4.9461, alphaDeg: 90, betaDeg: 90, gammaDeg: 90),
        sites: [AtomSite(z: 49, fractional: SIMD3(0, 0, 0)), AtomSite(z: 49, fractional: SIMD3(0.5, 0.5, 0.5))], conventional: false))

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
        XCTAssertGreaterThanOrEqual(after.explained, before.explained)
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

    /// A crystal whose match is slow already is matched once: the room takes three to seven times the strict match.
    func testALargeCellIsMatchedOnce() throws {
        func cell(_ a: Double, _ b: Double, _ c: Double, alpha: Double = 90, beta: Double, gamma: Double = 90) -> CrystalStructure {
            CrystalStructure.detectingSymmetry(cell: UnitCell(a: a, b: b, c: c, alphaDeg: alpha, betaDeg: beta, gammaDeg: gamma),
                                               sites: [AtomSite(z: 13, fractional: SIMD3(0, 0, 0))], conventional: false)
        }
        XCTAssertTrue(PatternIndexing.hasRoom(Self.gold.structure))
        let primitive = cell(4.5, 4.5, 4.9, beta: 95)
        XCTAssertGreaterThan(primitive.cell.volume, 24 * Double(primitive.laueGroup.order), "just under the limit")
        XCTAssertTrue(PatternIndexing.hasRoom(primitive))
        XCTAssertFalse(PatternIndexing.hasRoom(cell(5.15, 5.21, 5.32, beta: 99.2)), "monoclinic ZrO2's cell")
        XCTAssertFalse(PatternIndexing.hasRoom(cell(15.16, 4.05, 6.74, beta: 105.3)), "β″'s cell")
        let large = Crystal(name: "large", structure: cell(5.1, 5.3, 5.6, alpha: 82, beta: 95, gamma: 101))
        XCTAssertFalse(PatternIndexing.hasRoom(large.structure))
        var asked = false
        let marks = try self.marks(Self.gold, zone: SIMD3(0, 1, 1), count: 16)
        let o = PatternIndexing.index(marks: marks, centre: Self.centre, calibration: Self.calibration, indexer: try indexer(large, floorPixels: 0.5),
                                      phase: large.name, roomier: { asked = true; return try self.indexer(large, floorPixels: 1) })
        XCTAssertLessThan(o.explained, o.indexed, "there is a spot left for a second match")
        XCTAssertFalse(asked)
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

    /// Patterns under a small stretch with few spots, where the strict match often has an answer and the room reads more: whatever the kit makes of each,
    /// the room makes no find of its own, and an answer it does not change stays the same to the last bit.
    func testTheRoomMakesNoFindOfItsOwn() throws {
        for (crystal, zone, ratio, count) in [(Self.gold, SIMD3(1, 1, 1), 1.02, 10), (Self.gold, SIMD3(0, 0, 1), 1.05, 6), (Self.bariumTitanate, SIMD3(1, 1, 2), 1.035, 16),
                                              (Self.bariumTitanate, SIMD3(1, 0, 0), 1.045, 24), (Self.iron, SIMD3(0, 0, 1), 1.035, 14)] {
            let marks = try self.marks(crystal, zone: zone, ratio: ratio, count: count, tilt: Self.slightly)
            let before = try index(marks, as: crystal, withRoom: false), after = try index(marks, as: crystal)
            let words = "\(PatternIndexing.header(before)) | \(PatternIndexing.header(after))"
            XCTAssertGreaterThanOrEqual(after.explained, before.explained, words)
            if after.explained == before.explained { XCTAssertEqual(after, before, words) }
            if after.verdict == .found {
                XCTAssertEqual(before.verdict, .found, words)
                XCTAssertFalse(after.needsRoom, words)
                let solver = try indexer(crystal, floorPixels: 1).solver
                XCTAssertLessThanOrEqual(solver.angle(between: try XCTUnwrap(after.orientation), and: try XCTUnwrap(before.orientation), includingHalfTurn: false),
                                         PatternIndexing.sameOrientation, words)
            }
            if case .tied(let count) = after.verdict { XCTAssertEqual(after.alternatives.count, count - 1, words) }
        }
    }

    /// Where the strict match has a find and the room, reading more spots, another orientation, Index says so and lists both. Mutations: any answer of
    /// the room confirms the find; no second match from an agreement of 0.7.
    func testTwoMatchesThatDisagreeAreUnsure() throws {
        var disagreements = 0
        for (crystal, zone, tilt) in [(Self.indium, SIMD3(1, 0, 0), SIMD2(1.6, -1.0)), (Self.indium, SIMD3(1, 0, 0), Self.slightly),
                                      (Self.gold, SIMD3(0, 1, 1), Self.slightly), (Self.silicon, SIMD3(0, 1, 1), Self.slightly)] {
            let marks = try self.marks(crystal, zone: zone, ratio: 1.034, count: 21, tilt: tilt)
            let before = try index(marks, as: crystal, withRoom: false), after = try index(marks, as: crystal)
            let words = "\(crystal.name): \(PatternIndexing.header(before)) | \(PatternIndexing.header(after))"
            let solver = try indexer(crystal, floorPixels: 1).solver, find = try XCTUnwrap(before.orientation, words)
            func isFind(_ o: CrystalOrientation) -> Bool { solver.angle(between: o, and: find, includingHalfTurn: false) <= PatternIndexing.sameOrientation }
            guard before.verdict == .found, after.explained > before.explained, !isFind(try XCTUnwrap(after.orientation, words)) else { continue }
            disagreements += 1
            XCTAssertNotEqual(after.verdict, .found, words)
            XCTAssertTrue(after.needsRoom, words)
            XCTAssertEqual(after.alternatives.count { isFind($0.orientation) }, 1, words)
            XCTAssertTrue(PatternIndexing.header(after).contains(" · unsure between \(after.alternatives.count + 1) orientations: "), words)
        }
        XCTAssertGreaterThanOrEqual(disagreements, 2, "the patterns are to have such cases")
    }

    /// The room stands only where it explains more spots: iron explains 8 of gold's 16 with it and without it. Mutation: it stands with as many.
    func testARoomThatExplainsNoMoreChangesNothing() throws {
        let marks = try self.marks(Self.gold, zone: SIMD3(0, 1, 1), count: 16)
        let before = try index(marks, as: Self.iron, withRoom: false)
        XCTAssertLessThan(before.explained, before.indexed)
        XCTAssertNil(before.scaleHint, "the second match is tried")
        XCTAssertEqual(try index(marks, as: Self.iron), before, PatternIndexing.header(before))
    }

    /// Each orientation listed is drawn with the stretch it explains the spots at. Red before: all were drawn with the first one's, and the second of an
    /// indium pattern met 6 of its 29 spots though it was said to explain them equally.
    func testEverySolutionIsDrawnOntoTheSpots() throws {
        var fewest = 1.0
        for (zone, count, tilt) in [(SIMD3(1, 0, 0), 29, Self.slightly), (SIMD3(1, 0, 0), 40, SIMD2(1.6, -1.0)), (SIMD3(1, 1, 1), 21, SIMD2(1.6, -1.0))] {
            let marks = try self.marks(Self.indium, zone: zone, ratio: 1.058, count: count, tilt: tilt)
            let o = try index(marks, as: Self.indium), solutions = PatternIndexing.solutions(o)
            XCTAssertGreaterThan(solutions.count, 1, PatternIndexing.header(o))
            func share(_ solution: PatternIndexing.Solution, stretch: PatternStretch?) throws -> Double {
                var settings = ZoneAxisOverlay.Settings()
                settings.indexed = solution.orientation
                settings.scale = solution.scale
                settings.stretch = stretch
                let drawn = try ZoneAxisOverlay.spots(simulator: SpotPatternSimulator(structure: Self.indium.structure, kMax: 1.4), settings: settings, volts: 200_000,
                                                      calibration: Self.calibration, centre: Self.centre, width: 113, height: 113)
                return Double(marks.count { m in drawn.contains { hypot($0.row - m.row, $0.column - m.column) < 1 } }) / Double(marks.count)
            }
            for (n, solution) in solutions.enumerated() {
                XCTAssertGreaterThan(try share(solution, stretch: solution.stretch), 0.85, "solution \(n + 1) of \(PatternIndexing.header(o))")
                fewest = min(fewest, try share(solution, stretch: o.stretch))
            }
        }
        XCTAssertLessThan(fewest, 0.5, "the patterns are to have an orientation that needs a stretch of its own")
    }

    // MARK: The rule by itself (`settled`, `chosen`), on answers written here

    /// Orientations far from each other, told apart by their number.
    private static let orientations: [CrystalOrientation] = [SIMD3(0, 0, 1), SIMD3(0, 1, 1), SIMD3(1, 1, 1), SIMD3(1, 1, 2)].map {
        try! CrystalOrientation(zoneAxis: $0, inPlaneAngle: 0.3, cell: gold.structure.cell)
    }

    /// `placed`: the scale each solution carries, to tell the strict match's from the room's.
    private func match(_ shown: Int, others: [Int] = [], _ verdict: PatternIndexing.Verdict, explained: Int = 20, placed: Double = 1) -> PatternIndexing.Match {
        func solution(_ n: Int) -> PatternIndexing.Solution { PatternIndexing.Solution(orientation: Self.orientations[n], scale: placed) }
        return PatternIndexing.Match(shown: solution(shown), others: others.map(solution), verdict: verdict, explained: explained)
    }

    /// Whether the room's answer is shown, the verdict, the numbers of the others listed and whether it needs the room.
    private func settled(_ strict: PatternIndexing.Match?, _ roomy: PatternIndexing.Match?) throws
        -> (showsRoomy: Bool, verdict: PatternIndexing.Verdict, others: [Int], needsRoom: Bool) {
        let s = try XCTUnwrap(PatternIndexing.settled(strict: strict, roomy: roomy) { $0 == $1 ? 0 : 1 })
        return (s.showsRoomy, s.verdict, try s.alternatives.map { o in try XCTUnwrap(Self.orientations.firstIndex(of: o.orientation)) }, s.needsRoom)
    }

    func testAFindTheRoomConfirmsStaysAFind() throws {
        XCTAssertTrue(try settled(match(0, .found, explained: 14), match(0, .found)) == (true, .found, [], false))
        XCTAssertTrue(try settled(match(0, .found), nil) == (false, .found, [], false), "no room was needed")
        XCTAssertNil(PatternIndexing.settled(strict: nil, roomy: nil) { $0 == $1 ? 0 : 1 })
    }

    /// The room reads more spots. What it cannot tell from the find makes a tie; where it prefers another orientation and does not list the find, the
    /// two do not explain the pattern equally, and the answer is unsure. The find is always among those listed.
    func testAFindTheRoomDoubtsIsNoFind() throws {
        XCTAssertTrue(try settled(match(0, .found), match(0, others: [1, 2], .tied(count: 3))) == (true, .tied(count: 3), [1, 2], true), "the find among others")
        XCTAssertTrue(try settled(match(0, .found), match(1, others: [2, 0, 3], .tied(count: 4))) == (true, .tied(count: 4), [0, 2, 3], true),
                      "the find comes first among the others, once")
        XCTAssertTrue(try settled(match(0, .found), match(1, .found)) == (true, .unsure(count: 2), [0], true), "another one alone")
        XCTAssertTrue(try settled(match(0, .found), match(1, others: [2], .tied(count: 2))) == (true, .unsure(count: 3), [0, 2], true))
    }

    /// What the room finds itself unsure of (little explained, a scale at its limit) leaves a find or a tie as it was. Red before: a tie gave way to it.
    func testAnUnsureRoomChangesNothing() throws {
        for unsure in [PatternIndexing.Verdict.poor, .scaleAtLimit] {
            for shown in [0, 1, 3] {
                XCTAssertTrue(try settled(match(0, .found), match(shown, unsure)) == (false, .found, [], false))
                XCTAssertTrue(try settled(match(0, others: [1], .tied(count: 2)), match(shown, unsure)) == (false, .tied(count: 2), [1], false))
            }
        }
    }

    /// The strict match's own tie stands when the room adds spots to it, whichever of the equal orientations comes first: the others are listed, not
    /// the one shown again. A room that shows none of them leaves them listed.
    func testATieStandsWhicheverComesFirst() throws {
        let tie = match(0, others: [1, 2], .tied(count: 3))
        XCTAssertTrue(try settled(tie, match(0, .found)) == (true, .tied(count: 3), [1, 2], false))
        XCTAssertTrue(try settled(tie, match(1, others: [0], .tied(count: 2))) == (true, .tied(count: 3), [0, 2], false))
        XCTAssertTrue(try settled(tie, match(1, others: [3], .tied(count: 2))) == (true, .tied(count: 4), [0, 2, 3], true), "one more that only the room knows")
        XCTAssertTrue(try settled(tie, match(3, .found)) == (true, .unsure(count: 4), [0, 1, 2], true))
        XCTAssertTrue(try settled(tie, match(3, others: [1], .tied(count: 2))) == (true, .tied(count: 4), [0, 1, 2], true))
    }

    /// A match can list two orientations closer than the angle within which one of each match are one answer, tilted to either side of a zone axis. Each
    /// stays in the list, once. Red before: both of the strict match's took the place of the room's nearer one, and the room's other was left out.
    func testTwoNearOrientationsStayTwo() throws {
        let axis = Self.orientations[0]
        // Along one line, in degrees: the angle between two is the difference.
        func at(_ degrees: Double, _ scale: Double) -> PatternIndexing.Solution { .init(orientation: axis.tilted(by: SIMD2(degrees * .pi / 180, 0)), scale: scale) }
        func answer(_ solutions: [PatternIndexing.Solution]) -> PatternIndexing.Match {
            PatternIndexing.Match(shown: solutions[0], others: Array(solutions.dropFirst()), verdict: solutions.count == 1 ? .found : .tied(count: solutions.count), explained: 20)
        }
        let solver = try indexer(Self.gold, floorPixels: 1).solver
        func settled(_ strict: [Double], _ roomy: [Double]) throws -> (verdict: PatternIndexing.Verdict, others: [Double], needsRoom: Bool) {
            let s = try XCTUnwrap(PatternIndexing.settled(strict: answer(strict.map { at($0, 1) }), roomy: answer(roomy.map { at($0, 0.99) })) {
                solver.angle(between: $0, and: $1, includingHalfTurn: false)
            })
            let known = Set(strict + roomy)
            return (s.verdict, try s.alternatives.map { o in
                try XCTUnwrap(known.first { solver.angle(between: at($0, 1).orientation, and: o.orientation, includingHalfTurn: false) < 1e-6 })
            }, s.needsRoom)
        }
        XCTAssertTrue(try settled([-0.6, 0.6], [-0.7, 0.7]) == (.tied(count: 2), [0.7], false), "one for one")
        XCTAssertTrue(try settled([-0.6, 0.6], [0.7, -0.7]) == (.tied(count: 2), [-0.7], false))
        XCTAssertTrue(try settled([-0.6, 0.6], [0.7]) == (.tied(count: 2), [-0.6], false), "the one shown is not listed again, and the other stays")
        XCTAssertTrue(try settled([-0.6, 0.6], [0.7, -0.7, 5]) == (.tied(count: 3), [-0.7, 5], true))
        XCTAssertTrue(try settled([0.6], [0.7]) == (.found, [], false))
        XCTAssertTrue(try settled([0.6], [0.7, -0.7]) == (.tied(count: 2), [-0.7], true), "the room knows another one, however near")
        XCTAssertTrue(try settled([0.6], [-0.7, 0.7]) == (.tied(count: 2), [0.7], true))
    }

    /// The same on planted patterns: no orientation is listed twice.
    func testNoOrientationIsListedTwice() throws {
        for (crystal, zone, ratio, count) in [(Self.silicon, SIMD3(1, 1, 1), 1.03, 10), (Self.gold, SIMD3(0, 1, 1), 1.04, 10), (Self.indium, SIMD3(1, 1, 1), 1.04, 16),
                                              (Self.silicon, SIMD3(0, 1, 1), 1.03, 16)] {
            let solver = try indexer(crystal, floorPixels: 1).solver
            for tilt in [SIMD2(0.5, -0.3), Self.slightly] {
                let o = try index(try marks(crystal, zone: zone, ratio: ratio, count: count, tilt: tilt), as: crystal)
                let all = [try XCTUnwrap(o.orientation)] + o.alternatives.map(\.orientation)
                for i in all.indices {
                    for j in all.indices.dropFirst(i + 1) {
                        XCTAssertGreaterThan(solver.angle(between: all[i], and: all[j], includingHalfTurn: false) * 180 / .pi, 0.3,
                                             "\(i + 1) and \(j + 1) of \(PatternIndexing.header(o))")
                    }
                }
            }
        }
    }

    /// Each orientation listed keeps the scale and stretch it explains the spots at: the room's where the room lists it, else the strict match's.
    func testEachSolutionIsPlacedByTheMatchThatGaveIt() throws {
        let s = try XCTUnwrap(PatternIndexing.settled(strict: match(0, others: [1], .tied(count: 2), placed: 1.01),
                                                      roomy: match(3, others: [1, 2], .tied(count: 3), placed: 0.99)) { $0 == $1 ? 0 : 1 })
        XCTAssertEqual(s.alternatives.map(\.orientation), [0, 1, 2].map { Self.orientations[$0] })
        XCTAssertEqual(s.alternatives.map(\.scale), [1.01, 0.99, 0.99])
    }

    /// What only the room gives is never "found": "possible" on enough spots, poor on few, and its own words where it has doubts itself.
    func testTheRoomAloneIsNeverAFind() throws {
        for strict in [nil, match(0, .poor), match(1, .poor), match(0, .scaleAtLimit)] {
            XCTAssertTrue(try settled(strict, match(0, .found, explained: PatternIndexing.sureSpots)) == (true, .possible, [], true))
            XCTAssertTrue(try settled(strict, match(0, .found, explained: PatternIndexing.sureSpots - 1)) == (true, .poor, [], true))
            XCTAssertTrue(try settled(strict, match(0, others: [1], .tied(count: 2))) == (true, .tied(count: 2), [1], true))
            XCTAssertTrue(try settled(strict, match(0, .scaleAtLimit)) == (true, .scaleAtLimit, [], true))
        }
    }

    /// Index about the spots' own centre keeps its rules (`indexRefining`): a find about the first centre that the room doubts does not come back
    /// as a find, and one the room does not doubt is kept only where the strict match about the spots' own centre explains too little.
    func testTheOtherCentreBringsNoDoubtedFindBack() throws {
        func outcome(_ verdict: PatternIndexing.Verdict, agreement: Double, explained: Int = 14, needsRoom: Bool = false) -> PatternIndexing.Outcome {
            PatternIndexing.Outcome(phase: "Au", verdict: verdict, spots: [], explained: explained, indexed: 20, orientation: Self.orientations[0], alternatives: [],
                                    zoneAxis: nil, zoneAxisAngle: nil, scale: 1, misfitPercent: nil, agreement: agreement, needsRoom: needsRoom)
        }
        let given = DiffractionCentre(row: 56.3, column: 56.1, source: .beam), own = DiffractionCentre(row: 56, column: 56, source: .spots)
        let find = outcome(.found, agreement: 0.8), doubted = outcome(.tied(count: 2), agreement: 0.9, needsRoom: true)
        let possible = outcome(.possible, agreement: 0.95, explained: 20, needsRoom: true), poor = outcome(.poor, agreement: 0.4, explained: 6)
        func chosen(given atGiven: PatternIndexing.Outcome, own atOwn: PatternIndexing.Outcome, ownStrict: PatternIndexing.Outcome) -> DiffractionCentre {
            let r = PatternIndexing.chosen(given, own, least: 0.7) { centre, withRoom in
                // The strict match about the given centre knows nothing of the room's doubt.
                if centre == given { return withRoom || !atGiven.needsRoom ? atGiven : find }
                return withRoom ? atOwn : ownStrict
            }
            XCTAssertEqual(r.outcome, r.centre == given ? atGiven : atOwn)
            return r.centre
        }
        XCTAssertEqual(chosen(given: find, own: possible, ownStrict: poor), given, "a find the room does not doubt, where only the room explains the other centre")
        XCTAssertEqual(chosen(given: outcome(.tied(count: 2), agreement: 0.8), own: possible, ownStrict: poor), given, "a tie of the strict match is kept as a find is")
        XCTAssertEqual(chosen(given: doubted, own: possible, ownStrict: poor), own, "the room doubts the find")
        XCTAssertEqual(chosen(given: find, own: possible, ownStrict: outcome(.tied(count: 2), agreement: 0.8)), own, "the strict match explains the other centre")
        XCTAssertEqual(chosen(given: poor, own: find, ownStrict: find), own)
        XCTAssertEqual(chosen(given: find, own: poor, ownStrict: poor), given)
        XCTAssertEqual(chosen(given: poor, own: outcome(.poor, agreement: 0.5, explained: 9), ownStrict: poor), own, "neither explains it: the one with more spots")
        XCTAssertEqual(chosen(given: poor, own: poor, ownStrict: poor), given)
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
