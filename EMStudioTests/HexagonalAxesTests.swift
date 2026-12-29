//
//  HexagonalAxesTests.swift
//  Which way a file's angles take a hexagonal cell (#1505). The judge is the metal: magnesium's common twin turns the lattice by 86.3° about
//  a = <11-20>, so the axis of a twin pair says where the file has a. Red before: Oxford's angles were read as EDAX's, [10-10] for
//  [2-1-10], and the slip systems were taken in Oxford's axes for every file.
//

import DiffractoGeometry
import DiffractoOrientation
import Foundation
import TEMCore
import TEMSEM
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class HexagonalAxesTests: XCTestCase {
    private static let oxford = ".ctf (Oxford or Bruker)"
    private static let edax = ".ang (EDAX TSL)"

    private static func length(_ v: SIMD3<Double>) -> Double { Vector3.dot(v, v).squareRoot() }

    private static func phase(_ group: String) -> CrystalPhase {
        CrystalPhase(name: "planted", pointGroup: group, lattice: [3.2, 3.2, 5.2, 90, 90, 120])
    }

    /// The angles between the axis of each twin pair in the fixture and the nearest a, once the pair is read as a file of `format`.
    private static func misfits(_ map: String, format: String) throws -> [Double] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/hexagonal-twins.json")
        let rows = try XCTUnwrap(JSONDecoder().decode([String: [[Double]]].self, from: Data(contentsOf: url))[map])
        let magnesium = phase("6/mmm"), axes = OrientationMapSession.hexagonalAxes(format: format)
        let turns = try XCTUnwrap(PointGroup.named("622")).elements
        return try rows.map { row in
            let r = row.map { $0 * Double.pi / 180 }
            let one = Rotation(axes.alongA(Rotation.fromEuler(SIMD3(r[0], r[1], r[2])).q, phase: magnesium))
            let other = Rotation(axes.alongA(Rotation.fromEuler(SIMD3(r[3], r[4], r[5])).q, phase: magnesium))
            let between = one * other.inverse
            let least = try XCTUnwrap(turns.map { ($0 * between).q }.max { abs($0.x) < abs($1.x) })
            let azimuth: Double = atan2(least.z, least.y) * 180 / Double.pi
            return abs(remainder(azimuth, 60))
        }.sorted()
    }

    /// Every file as it opens: half of the axes within 2° of an a, eight of ten within 5°. Mutation: the other maker's axes, 30° off.
    func testTheTwinAxisIsAnA() throws {
        for (map, format, other) in [("oxford_crc", Self.oxford, Self.edax), ("edax_ang", Self.edax, Self.oxford)] {
            let misfits = try Self.misfits(map, format: format)
            XCTAssertEqual(misfits.count, 60, map)
            XCTAssertLessThan(misfits[30], 2, map)
            XCTAssertLessThan(misfits[48], 5, map)
            XCTAssertGreaterThan(try Self.misfits(map, format: other)[30], 28, map)
        }
    }

    /// Oxford's x is a*, which lies 30° from a towards b: the cell's a, b and c point the same way in the sample however the angles say it.
    /// A trigonal crystal tells the two senses of the turn apart, the twins above do not.
    func testTheCellKeepsItsPlaceInTheSample() {
        let angles = SIMD3(0.7, 1.1, 2.3)
        let inFile = Rotation.fromEuler(angles).inverse
        for group in ["6/mmm", "-3m", "3"] {
            let turned = Rotation(HexagonalAxes.xAlongAStar.alongA(Rotation.fromEuler(angles).q, phase: Self.phase(group))).inverse
            let a = inFile * SIMD3(cos(Double.pi / 6), -0.5, 0), b = inFile * Vector3.y
            XCTAssertLessThan(Self.length(turned * Vector3.x - a), 1e-12, group)
            XCTAssertLessThan(Self.length(turned * SIMD3(-0.5, sin(Double.pi / 3), 0) - b), 1e-12, group)
            XCTAssertLessThan(Self.length(turned * Vector3.z - inFile * Vector3.z), 1e-12, group)
        }
        let cubic = CrystalPhase(name: "nickel", pointGroup: "m-3m", lattice: [3.52, 3.52, 3.52, 90, 90, 90])
        let rhombohedral = CrystalPhase(name: "cell of its own", pointGroup: "-3m", lattice: [4.7, 4.7, 4.7, 57, 57, 57])
        for phase in [cubic, rhombohedral] {
            XCTAssertEqual(HexagonalAxes.xAlongAStar.alongA(Rotation.fromEuler(angles).q, phase: phase), Rotation.fromEuler(angles).q, phase.name)
        }
    }

    /// Four grains of `group` in quarters of an 8 × 8 map, in EDAX's angles, or with `oxford` the same crystals in Oxford's.
    private static func planted(_ group: String, oxford: Bool) throws -> CrystalMap {
        let degrees: [SIMD3<Double>] = [SIMD3(12, 34, 40), SIMD3(203, 38, 71), SIMD3(75, 88, 100), SIMD3(310, 5, 200)]
        let grains = degrees.map { $0 * (Double.pi / 180) }
        let at = CrystalMap.coordinates(shape: (rows: 8, columns: 8))
        let turn = SIMD3<Double>(0, 0, oxford ? Double.pi / 6 : 0)
        let euler: [SIMD3<Double>] = (0..<64).map { (i: Int) -> SIMD3<Double> in
            let quarter = (i / 32) * 2 + (i % 8) / 4
            return grains[quarter] + turn
        }
        return try CrystalMap(euler: euler, phaseIDs: Array(repeating: 1, count: 64), x: at.x, y: at.y,
                              phaseList: PhaseList([(id: 1, phase: phase(group))]), scanUnit: "um")
    }

    private static func document(_ map: CrystalMap, format: String) -> OrientationMapSession.Document {
        OrientationMapSession.Document(fileName: "planted", url: nil, map: map, source: .mapFile, format: format)
    }

    /// The same crystals written both ways: the same colours, and the same slip as DefDAP's systems give in Oxford's axes. Both sides were
    /// wrong before: the colours of the Oxford map, the slip of the EDAX map. Mutation: a turn the other way (red in -3m's colours).
    func testTheSameCrystalsLookAndSlipTheSame() throws {
        for group in ["6/mmm", "-3m"] {
            let edax = Self.document(try Self.planted(group, oxford: false), format: Self.edax)
            let oxford = Self.document(try Self.planted(group, oxford: true), format: Self.oxford)
            for direction in [SampleDirection.x, .y, .z] {
                let one = try XCTUnwrap(OrientationMaps.raster(.ipf(direction), of: edax.oriented).rgb)
                let other = try XCTUnwrap(OrientationMaps.raster(.ipf(direction), of: oxford.oriented).rgb)
                let raw = try XCTUnwrap(OrientationMaps.raster(.ipf(direction), of: oxford.map).rgb)
                for (a, b) in zip(one, other) { XCTAssertLessThan(Self.length(a - b), 1e-6, group) }
                XCTAssertGreaterThan(zip(one, raw).map { Self.length($0.0 - $0.1) }.max() ?? 0, 0.1, "the turn shows, \(group)")
            }
            // DefDAP has slip systems for 6/mmm and m-3m only.
            guard group == "6/mmm" else { continue }
            let files = [1: SlipSystemFile.hexagonalWithCA]
            let settings = MapAnalysisSettings(minimumSize: 1)
            let analysis = try MapAnalysis.run(oxford.map, settings: settings)
            let a = try MapAnalysis.run(edax.map, settings: settings).slip(load: Vector3.x, files: files, phases: edax.map.phases, axes: edax.axes)
            let b = analysis.slip(load: Vector3.x, files: files, phases: oxford.map.phases, axes: oxford.axes)
            let kit = analysis.slip(load: Vector3.x, files: files, phases: oxford.map.phases)
            XCTAssertEqual(a.count, 4, group)
            XCTAssertEqual(b.map(\.grain), kit.map(\.grain))
            for ((one, other), reference) in zip(zip(a, b), kit) {
                XCTAssertEqual(one.planes.map(\.label), other.planes.map(\.label))
                XCTAssertEqual(other.planes.map(\.schmid), reference.planes.map(\.schmid), "an Oxford map's slip is DiffractoKit's, unchanged")
                XCTAssertEqual(other.planes.map(\.traceAngle), reference.planes.map(\.traceAngle))
                for (p, q) in zip(one.planes, other.planes) {
                    XCTAssertEqual(p.schmid, q.schmid, accuracy: 1e-9)
                    XCTAssertEqual(remainder(p.traceAngle - q.traceAngle, Double.pi), 0, accuracy: 1e-9)
                    XCTAssertEqual(p.inclination, q.inclination, accuracy: 1e-9)
                }
            }
        }
    }

    /// From the file on: an Oxford `.ctf` is turned, the app's own is not, and the angles on screen are the file's in both.
    func testTheFileDecidesAndKeepsItsAngles() async throws {
        let map = try Self.planted("6/mmm", oxford: true)
        for (author, axes) in [("[Unknown]", HexagonalAxes.xAlongAStar), ("\(AppName.writer) 2.6.1 (57)", .xAlongA)] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("hexagonal-\(UUID().uuidString).ctf")
            defer { try? FileManager.default.removeItem(at: url) }
            try CTFWriter.text(of: map, author: author).write(to: url, atomically: true, encoding: .utf8)
            let document = try await OrientationMapSession.read(url)
            XCTAssertEqual(document.axes, axes, author)
            XCTAssertEqual(document.oriented == document.map, axes == .xAlongA, author)
            let row = try XCTUnwrap(MapAnalysis.run(document.map, settings: MapAnalysisSettings(minimumSize: 1)).table.first)
            XCTAssertEqual(document.map.euler[0].z * 180 / Double.pi, 70, accuracy: 1e-3, author)
            XCTAssertEqual(remainder(row.euler.z - 70, 60), 0, accuracy: 1e-3, author)
        }
    }

    /// Whose angles have x along a*.
    func testWhoWritesWhichAxes() {
        for format in [Self.oxford, ".ctf (MTEX)", ".h5oina (Oxford Instruments)", "Oxford H5OINA", "Oxford ebsp"] {
            XCTAssertEqual(OrientationMapSession.hexagonalAxes(format: format), .xAlongAStar, format)
        }
        for format in [Self.edax, ".ang (EMsoft)", ".ang (orix)", ".h5 (EDAX OIM)", ".h5 (orix)", "kikuchipy h5ebsd", "EDAX h5ebsd",
                       ".ctf (Electron Microscopy Studio)", ".ctf (NanoMegas ASTAR)", ".h5 (Bruker Esprit)", "Indexing room · Hough"] {
            XCTAssertEqual(OrientationMapSession.hexagonalAxes(format: format), .xAlongA, format)
        }
        // EMsoft takes 30° off φ₂ in a hexagonal phase and leaves a trigonal one as it is.
        let emsoft = OrientationMapSession.hexagonalAxes(format: ".ctf (EMsoft)")
        for (group, turned) in [("6/mmm", true), ("6/m", true), ("-3m", false), ("-3", false)] {
            let q = Rotation.fromEuler(SIMD3(0.7, 1.1, 2.3)).q, oxford = HexagonalAxes.xAlongAStar.alongA(q, phase: Self.phase(group))
            XCTAssertEqual(emsoft.alongA(q, phase: Self.phase(group)), turned ? oxford : q, group)
        }
    }
}
