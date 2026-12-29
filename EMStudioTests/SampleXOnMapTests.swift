//
//  SampleXOnMapTests.swift
//  How the sample's axes lie on the map, and with them the slip traces and the unit cell (#1497). The judge is the metal: a straight twin
//  boundary of a face-centred cubic metal runs along the trace of the {111} plane both grains share. Red before: every map was drawn with X to
//  the right and Y down, a mirror image, 45° off on the Oxford map and 36° on the nickel scan.
//

import DiffractoGeometry
import DiffractoOrientation
import Foundation
import TEMCore
import TEMSEM
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class SampleXOnMapTests: XCTestCase {
    private struct Boundary: Decodable {
        /// Bunge angles in degrees, as the file states them.
        let euler: [Double]
        let plane: [Double]
        /// To the right and down.
        let direction: [Double]
    }

    private static func boundaries(_ map: String) throws -> [Boundary] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/twin-boundaries.json")
        return try XCTUnwrap(JSONDecoder().decode([String: [Boundary]].self, from: Data(contentsOf: url))[map])
    }

    /// The angles between the boundaries of `map` and the shared planes' traces as the room draws them, smallest first.
    private static func misfits(_ map: String, sampleX: SampleXOnMap) throws -> [Double] {
        let systems = try XCTUnwrap(MapAnalysis.slipSystems(.cubicFCC, phase: CrystalPhase(name: "nickel", pointGroup: "m-3m")))
        return try boundaries(map).map { boundary in
            let radians = boundary.euler.map { $0 * Double.pi / 180 }
            let rotation = Rotation.fromEuler(SIMD3(radians[0], radians[1], radians[2]))
            let normal = Vector3.unit(SIMD3(boundary.plane[0], boundary.plane[1], boundary.plane[2]))
            let group = try XCTUnwrap(systems.groups.firstIndex { abs(Vector3.dot($0[0].plane, normal)) > 0.999 })
            let trace = SlipTraceAnalysis.traces(orientation: rotation, systems: systems)[group]
            let drawn = MapsRoomFormat.traceDirection(trace.angle, sampleX: sampleX)
            let along = abs(drawn.x * boundary.direction[0] + drawn.y * boundary.direction[1])
            return acos(min(along, 1)) * 180 / Double.pi
        }.sorted()
    }

    /// Each map as it opens: nine of ten boundaries within 10° of the drawn trace, half of them within 3°. Mutation: any other axis.
    func testTheTracesRunAlongTheTwinBoundaries() throws {
        let oxford = OrientationMapSession.usualSampleX(format: ".ctf (Oxford or Bruker)")
        let kikuchipy = OrientationMapSession.usualSampleX(format: "kikuchipy h5ebsd")
        for (map, sampleX) in [("oxford_ctf", oxford), ("kikuchipy", kikuchipy)] {
            let misfits = try Self.misfits(map, sampleX: sampleX)
            XCTAssertGreaterThan(misfits.count, 15, map)
            XCTAssertLessThan(misfits[misfits.count / 2], 3, map)
            XCTAssertLessThan(misfits[misfits.count * 9 / 10], 10, map)
        }
        XCTAssertGreaterThan(try Self.misfits("oxford_ctf", sampleX: .up)[4], 60, "a quarter turn off")
    }

    /// The line over the slip table says where a trace angle starts: the words for a trace of 0° name the way that trace is drawn (#1505).
    func testTheWordsForATraceAngleSayWhereItStarts() {
        let words = ["to the left": SIMD2(-1.0, 0), "to the right": SIMD2(1.0, 0), "up": SIMD2(0, -1.0), "down": SIMD2(0, 1.0)]
        for direction in SampleXOnMap.allCases {
            let line = MapsRoomFormat.traceOrigin(direction), start = MapsRoomFormat.traceDirection(0, sampleX: direction)
            let named = words.filter { line.contains("points \($0.key) on the map") }
            XCTAssertEqual(named.count, 1, line)
            XCTAssertLessThan(named.first.map { abs($0.value.x - start.x) + abs($0.value.y - start.y) } ?? 9, 1e-12, line)
        }
    }

    /// Who wrote the map says how the sample usually lies on it.
    func testAMapOpensAsItsMakerUsuallyHasIt() {
        for format in [".ang (EDAX TSL)", ".ang (EMsoft)", ".ang (orix)", ".h5 (EDAX OIM)", ".h5 (orix)", "kikuchipy h5ebsd", "EDAX h5ebsd",
                       "Indexing room · Hough"] {
            XCTAssertEqual(OrientationMapSession.usualSampleX(format: format), .up, format)
        }
        for format in [".ctf (Oxford or Bruker)", ".ang (NanoMegas ASTAR)", ".h5oina (Oxford Instruments)", ".h5 (Bruker Esprit)", "Oxford H5OINA",
                       "Bruker h5ebsd"] {
            XCTAssertEqual(OrientationMapSession.usualSampleX(format: format), .left, format)
        }
    }

    /// The Indexing room's `.ctf` holds the run's angles, in EDAX's frame, not Oxford's. Its `Author` line tells it from Oxford's own.
    func testTheAppsOwnCTFLiesAsTheRunItCameFrom() {
        for author in ["Electron Microscopy Studio 2.6.1 (57)", "Electron Microscopy Studio", "macEM 2.1.0 (42)"] {
            let format = OrientationMapSession.ctfFormat(.oxfordOrBruker, header: ["Channel Text File", "Prj\tni", "Author\t" + author])
            XCTAssertEqual(OrientationMapSession.usualSampleX(format: format), .up, author)
        }
        for author in ["[Unknown]", "macEMission", ""] {
            let format = OrientationMapSession.ctfFormat(.oxfordOrBruker, header: ["Channel Text File", "Prj\tni", "Author\t" + author])
            XCTAssertEqual(OrientationMapSession.usualSampleX(format: format), .left, author)
        }
    }

    /// The same from the file on: an Oxford file opens with X to the left, and with this app as its author with X up.
    func testTheFilesAuthorDecidesHowItOpens() async throws {
        let oxford = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/sem/oxford/bruker.ctf")
        let text = try String(contentsOf: oxford, encoding: .utf8)
        XCTAssertTrue(text.contains("Author\t[Unknown]"))
        let own = FileManager.default.temporaryDirectory.appendingPathComponent("own-\(UUID().uuidString).ctf")
        defer { try? FileManager.default.removeItem(at: own) }
        try text.replacingOccurrences(of: "Author\t[Unknown]", with: "Author\t\(AppName.writer) 2.6.1 (57)").write(to: own, atomically: true, encoding: .utf8)
        let asOxford = try await OrientationMapSession.read(oxford)
        XCTAssertEqual(asOxford.sampleX, .left)
        let asOwn = try await OrientationMapSession.read(own)
        XCTAssertEqual(asOwn.sampleX, .up)
        XCTAssertEqual(asOwn.format, ".ctf (Electron Microscopy Studio)")
    }

    /// The picture is only ever turned, never mirrored: X points where it says, Y a quarter turn counter-clockwise, Z at the reader.
    func testTheFrameIsTurnedNeverMirrored() {
        let places: [SampleXOnMap: SIMD3<Double>] = [.up: SIMD3(0, -1, 0), .left: SIMD3(-1, 0, 0), .down: SIMD3(0, 1, 0), .right: SIMD3(1, 0, 0)]
        for direction in SampleXOnMap.allCases {
            let x = direction.onPicture(Vector3.x), y = direction.onPicture(Vector3.y), z = direction.onPicture(Vector3.z)
            XCTAssertEqual(x, places[direction], direction.rawValue)
            XCTAssertEqual(z, SIMD3(0, 0, 1), direction.rawValue)
            // Right, down, towards the reader is a left-handed set of axes, so a right-handed frame has the determinant -1 in it.
            XCTAssertEqual(Vector3.dot(Vector3.cross(x, y), z), -1, accuracy: 1e-12, direction.rawValue)
        }
    }

    /// The unit cell lies in the map as the traces do: turned about X by 30°, the cube's c edges lean away from Y, and the edges nearest the
    /// reader come last. Mutation: the cell drawn with y down and z away.
    func testTheUnitCellLiesInTheMap() {
        let phase = CrystalPhase(name: "nickel", pointGroup: "m-3m", lattice: [3.52, 3.52, 3.52, 90, 90, 90])
        // Sample to crystal by 30° about X, so the crystal's c axis stands at 30° from Z towards -Y or Y, as the rotation has it.
        let rotation = Rotation.fromAxisAngle(Vector3.x, Double.pi / 6)
        let c = rotation.inverse * Vector3.z
        for direction in SampleXOnMap.allCases {
            let edges = MapsRoomFormat.unitCellOnMap(phase: phase, rotation: rotation.q, sampleX: direction)
            XCTAssertEqual(edges.count, 12)
            let expected = direction.onPicture(c)
            let alongC = edges.filter { abs(Vector3.dot(Vector3.unit($0.1 - $0.0), expected)) > 0.999 }
            XCTAssertEqual(alongC.count, 4, direction.rawValue)
            let depths = edges.map { $0.0.z + $0.1.z }
            XCTAssertEqual(depths, depths.sorted(), direction.rawValue)
        }
    }

    /// The person's choice stays with the map while the room holds it.
    @MainActor func testTheChoiceStaysWithTheMap() async throws {
        let session = OrientationMapSession()
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/ebsd-sdss-ferrite-austenite.ang")
        await session.open(url: url).value
        XCTAssertEqual(session.document?.sampleX, .up)
        session.setSampleX(.down)
        XCTAssertEqual(session.document?.sampleX, .down)
        XCTAssertEqual(session.sources.map(\.sampleX), [.down])
    }
}
