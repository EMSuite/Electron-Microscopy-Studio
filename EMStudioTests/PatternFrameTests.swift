//
//  PatternFrameTests.swift
//  The orientations of an Oxford pattern file on the detector and in Compare (#1526). The judge is the steel: six real patterns, whose bands
//  are bright where the crystal's planes cut the screen. Red before: Oxford's angles were used as kikuchipy's, 90° off about the normal.
//

import DiffractoGeometry
import DiffractoOrientation
import FormatoCore
import Foundation
import TEMCore
import TEMSEM
@testable import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class PatternFrameTests: XCTestCase {
    private struct Scan: Decodable {
        struct Pattern: Decodable {
            let euler: [Double]
            let centre: [Double]
            let pixels: Data
        }
        let rows: Int
        let columns: Int
        let sampleTilt: Double
        let tilt: Double
        let patterns: [Pattern]
    }

    private static func scan() throws -> Scan {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/oxford-patterns.json")
        return try JSONDecoder().decode(Scan.self, from: Data(contentsOf: url))
    }

    private static func dataset(_ scan: Scan, _ pattern: Scan.Pattern, format: EBSDFileFormat, side: Int = 1) -> EBSDDataset {
        let centre = SIMD3(pattern.centre[0], pattern.centre[1], pattern.centre[2])
        let detector = EBSDDetectorGeometry(rows: scan.rows, columns: scan.columns, tilt: scan.tilt, sampleTilt: scan.sampleTilt, projectionCenters: [centre])
        return EBSDDataset(format: format, manufacturer: "test", version: "", scanGroup: "s", scanGroups: ["s"], scanRows: side, scanColumns: side,
                           patternRows: scan.rows, patternColumns: scan.columns, dataType: .uint8, stepY: 1, stepX: 1, detector: detector,
                           patterns: EBSDPatternSource(url: URL(fileURLWithPath: "/none"), datasetPath: "", fileShape: [side * side, scan.rows, scan.columns], dataType: .uint8))
    }

    private static func iron() -> CrystalPhase {
        CrystalPhase(name: "iron", spaceGroup: 229, pointGroup: "m-3m", lattice: [2.866, 2.866, 2.866, 90, 90, 90], latticeUnit: .angstrom)
    }

    /// The mean of the pattern along the simulated band lines, in standard deviations from the pattern's mean.
    private static func brightness(_ scan: Scan, _ pattern: Scan.Pattern, format: EBSDFileFormat) throws -> Double {
        let phase = iron(), file = dataset(scan, pattern, format: format)
        let euler = SIMD3(pattern.euler[0], pattern.euler[1], pattern.euler[2]) * (Double.pi / 180)
        let map = try CrystalMap(euler: [euler], phaseIDs: [1], x: [0], y: [0], phaseList: PhaseList([(id: 1, phase: phase)]))
        let drawn = KikuchiOverlay.pattern(file, crystalMap: map, at: EBSDPosition(row: 0, column: 0), maxR: KikuchiOverlay.scanMaxR(file)) { _, phase in
            KikuchiOverlay.bands(for: phase, minDSpacing: 1.1)
        }
        let lines = try drawn.get().simulation.lines
        let pixels = pattern.pixels.map { Double($0) }
        let mean = pixels.reduce(0, +) / Double(pixels.count)
        let variance = pixels.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(pixels.count)
        var sum = 0.0, count = 0.0
        for line in lines {
            for step in 0...300 {
                let t = Double(step) / 300
                let x = line.pixel.x + (line.pixel.z - line.pixel.x) * t, y = line.pixel.y + (line.pixel.w - line.pixel.y) * t
                let column = Int(x.rounded()), row = Int(y.rounded())
                guard row > 1, column > 1, row < scan.rows - 2, column < scan.columns - 2 else { continue }
                sum += pixels[row * scan.columns + column] - mean
                count += 1
            }
        }
        XCTAssertGreaterThan(count, 300)
        return sum / count / variance.squareRoot()
    }

    /// Mutation: the angles taken as kikuchipy's, as before: no pattern is brighter on the lines than off them by a quarter of a deviation.
    func testTheBandsOfAnOxfordFileLieOnItsPatterns() throws {
        let scan = try Self.scan()
        XCTAssertEqual(scan.patterns.count, 6)
        for (k, pattern) in scan.patterns.enumerated() {
            XCTAssertGreaterThan(try Self.brightness(scan, pattern, format: .oxfordH5OINA), 0.35, "pattern \(k)")
            XCTAssertLessThan(try Self.brightness(scan, pattern, format: .kikuchipyH5EBSD), 0.25, "pattern \(k), not turned")
        }
    }

    /// One point and the whole map are turned alike, in the sample and in a hexagonal cell; the files that lie as kikuchipy's stay as they are.
    func testAMapAndItsPointsAreTurnedAlike() throws {
        let magnesium = CrystalPhase(name: "magnesium", pointGroup: "6/mmm", lattice: [3.2, 3.2, 5.2, 90, 90, 120])
        let euler = SIMD3(0.4, 0.8, 1.2)
        let map = try CrystalMap(euler: [euler, euler], phaseIDs: [1, 2], x: [0, 1], y: [0, 0],
                                 phaseList: PhaseList([(id: 1, phase: Self.iron()), (id: 2, phase: magnesium)]))
        for (format, turn, cell) in [(EBSDFileFormat.oxfordH5OINA, 90.0, 30.0), (.oxfordBinary, 90, 30), (.brukerH5EBSD, 90, 0), (.kikuchipyH5EBSD, 0, 0),
                                     (.edaxH5EBSD, 0, 0)] {
            let turned = PatternFrame.map(map, format: format)
            for (k, phase) in [Self.iron(), magnesium].enumerated() {
                let one = PatternFrame.rotation(map.rotations[k], phase: phase, format: format)
                let want = Rotation.fromEuler(SIMD3(euler.x + turn * Double.pi / 180, euler.y, euler.z - (k == 1 ? cell : 0) * Double.pi / 180)).q
                for q in [one, turned.rotations[k]] {
                    let same = abs(q.x * want.x + q.y * want.y + q.z * want.z + q.w * want.w)
                    XCTAssertEqual(same, 1, accuracy: 1e-12, "\(format) \(phase.name)")
                }
            }
        }
    }

    /// Compare takes an Oxford file's map with its format, and turns it into a run's frame off the main actor: the same crystals from a file
    /// that lies as a run does have no disorientation to it and the same IPF-X picture. Mutation: the file's map compared as it is.
    @MainActor func testCompareTurnsTheFileIntoARunsFrame() async throws {
        let scan = try Self.scan()
        let first = try XCTUnwrap(scan.patterns.first)
        var dataset = Self.dataset(scan, first, format: .oxfordH5OINA, side: 2)
        dataset.map = EBSDMapColumns(euler: Array(repeating: SIMD3(0.4, 0.8, 1.2), count: 4), phaseIDs: [1, 1, 1, 1], x: [0, 1, 0, 1], y: [0, 0, 1, 1],
                                     phaseHeaders: [EBSDPhaseHeader(id: 1, name: "iron", spaceGroup: 229, pointGroup: "m-3m")])
        let access = try EBSDMemoryPatterns(dataset: dataset, bytes: first.pixels + first.pixels + first.pixels + first.pixels)
        let patterns = EBSDSession()
        let indexing = IndexingSession(patterns: patterns)
        patterns.onBind = { indexing.bind($0) }
        await patterns.bind(EBSDSession.Document(fileName: "planted.h5oina", url: URL(fileURLWithPath: "/none/planted.h5oina"), dataset: dataset, access: access)).value
        defer { patterns.close() }
        let map = try XCTUnwrap(indexing.fileIndexing)
        XCTAssertEqual(map.euler[0].x, 0.4, accuracy: 1e-9, "held as the file has it")
        let file = try XCTUnwrap(indexing.compareInput(.file))
        let turned = try CrystalMap(euler: Array(repeating: SIMD3(0.4 + Double.pi / 2, 0.8, 1.2), count: 4), phaseIDs: [1, 1, 1, 1], x: map.x, y: map.y,
                                    phaseList: map.phases)
        let made = try await IndexingSession.compared(file, .file(turned, .kikuchipyH5EBSD), rows: 2, columns: 2, layer: .ipfX, backdrop: nil)
        XCTAssertEqual(try XCTUnwrap(made.comparison.degrees(at: 0)), 0, accuracy: 1e-4)
        XCTAssertEqual(made.a, made.b)
        XCTAssertTrue(made.comparison.a.isTurned)
        XCTAssertFalse(made.comparison.b.isTurned)

        // The angles on screen are not the file's then, and the words say so.
        let us = Locale(identifier: "en_US_POSIX")
        let line = try XCTUnwrap(IndexingCompareFormat.readout(made.comparison, a: .file, b: .hough, at: .origin, columns: 2, locale: us))
        XCTAssertTrue(line.hasPrefix("row 0 · col 0 · File (turned) iron φ₁ 112.9° "), line)
        XCTAssertTrue(line.contains(" · Hough iron φ₁ 112.9° "), line)
        XCTAssertTrue(IndexingCompareFormat.footer(made.comparison, a: .file, b: .hough, locale: us).hasSuffix(" · file's angles turned to match a run's"))
    }
}
