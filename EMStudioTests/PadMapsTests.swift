//
//  PadMapsTests.swift
//  The EBSD room on iPad: it finds the Mac's grains in the demo map, its boundary angles are those of the boundaries it draws, its pole figures lie as
//  the map lies, a setting goes back with undo, and its exports hold what is on screen.
//

#if os(iOS)
import DiffractoOrientation
import Foundation
import ShellOrientation
import ShellUndo
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class PadMapsTests: XCTestCase {
    @MainActor private func opened() async throws -> PadMaps {
        let room = PadMaps()
        try await room.open(try XCTUnwrap(DemoDocuments.Shipped.duplexSteelMap.url))
        try await settle(room)
        return room
    }

    /// The grains and the figures of the settings as they are now.
    @MainActor private func settle(_ room: PadMaps) async throws {
        for _ in 0..<600 {
            if room.facts != nil, !room.isAnalysing, !room.session.analysisIsStale, !room.texture.isWorking { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("The grains or the pole figures did not come")
    }

    /// Red under: other settings than the Mac's at the start, a boundary counted twice, or one to a point without an orientation.
    @MainActor func testTheGrainsAreTheMacsAndEveryBoundaryIsCountedOnce() async throws {
        let room = try await opened()
        let map = try XCTUnwrap(room.session.map), alone = try MapAnalysis.run(map)
        let analysis = try XCTUnwrap(room.session.analysis), facts = try XCTUnwrap(room.facts)
        XCTAssertEqual(analysis.table, alone.table)
        XCTAssertFalse(analysis.table.isEmpty)
        XCTAssertNil(room.session.selectedGrain, "nobody touched the map yet")
        let phase = analysis.grainMap.phase, columns = analysis.columns
        let indexed = room.session.grainBoundaryEdges.filter { a, b in
            let isRight = a.x == b.x
            let row = Int((isRight ? (a.y + b.y) / 2 : a.y - 0.5).rounded()), column = Int((isRight ? a.x - 0.5 : (a.x + b.x) / 2).rounded())
            return phase[row * columns + column] > 0
        }
        XCTAssertEqual(facts.angles.count, indexed.count)
        XCTAssertEqual(facts.histogram.total, facts.angles.count)
        XCTAssertGreaterThan(try XCTUnwrap(facts.angles.min()), 5)
        XCTAssertLessThan(try XCTUnwrap(facts.angles.max()), 62.81, "the largest angle between two cubic crystals")
        XCTAssertNotNil(facts.histogram.random)
        let corner = try XCTUnwrap(analysis.table.first { $0.id == analysis.grain(atRow: 0, column: 0) } ?? analysis.table.first)
        XCTAssertEqual(facts.cut.contains(corner.id), analysis.grains.segmentation.grains[corner.id - 1].points.contains {
            $0 < columns || $0 >= columns * (analysis.rows - 1) || $0 % columns == 0 || $0 % columns == columns - 1
        })
    }

    /// Red under: the turn taken the other way round, or on the crystal's side.
    @MainActor func testAPoleFigureLiesAsTheMap() {
        let orientations = Orientations.fromEuler([SIMD3(0.4, 0.9, 1.3), SIMD3(2.1, 0.3, 5.0)], symmetry: PointGroup.c1)
        let poles = [SIMD3(0.0, 0, 1), SIMD3(0.6, 0, 0.8)], inSample = PoleFigures.sampleDirections(orientations, poles: poles)
        for sampleX in SampleXOnMap.allCases {
            let onMap = PoleFigures.sampleDirections(PadTextureFrame.turned(orientations, sampleX: sampleX), poles: poles)
            for (found, direction) in zip(onMap, inSample) {
                // The picture counts down, the figure up.
                let picture = sampleX.onPicture(direction)
                XCTAssertEqual(found.x, picture.x, accuracy: 1e-9, "\(sampleX)")
                XCTAssertEqual(found.y, -picture.y, accuracy: 1e-9, "\(sampleX)")
                XCTAssertEqual(found.z, picture.z, accuracy: 1e-9, "\(sampleX)")
            }
            let axes = ["X": SIMD3(1.0, 0, 0), "\u{2212}X": SIMD3(-1, 0, 0), "Y": SIMD3(0, 1, 0), "\u{2212}Y": SIMD3(0, -1, 0)], names = PadTextureFrame.names(sampleX)
            XCTAssertEqual(axes[names.right].map(sampleX.onPicture)?.x, 1, "\(sampleX)")
            XCTAssertEqual(axes[names.up].map(sampleX.onPicture)?.y, -1, "\(sampleX)")
        }
    }

    /// Red under: a setting that leaves the old grains standing, or an undo that brings the number back and not the grains.
    @MainActor func testAnUndoBringsTheGrainsBack() async throws {
        let room = try await opened(), manager = UndoManager()
        manager.groupsByEvent = false
        room.undoManager = manager
        let before = try XCTUnwrap(room.session.analysis).table
        room.set(.change(.init("Smallest Grain"))) { $0.analysis.minimumSize = 200 }
        try await settle(room)
        XCTAssertLessThan(try XCTUnwrap(room.session.analysis).table.count, before.count)
        XCTAssertTrue(try XCTUnwrap(room.session.analysis).table.allSatisfy { $0.points >= 200 })
        manager.undo()
        try await settle(room)
        XCTAssertEqual(room.session.analysis?.table, before)
        XCTAssertEqual(room.session.analysisSettings.minimumSize, 10)
    }

    /// Red under: a search for grains that lands although its setting was taken back meanwhile.
    @MainActor func testGrainsOfASettingTakenBackDoNotLand() async throws {
        let room = try await opened(), before = try XCTUnwrap(room.session.analysis).table
        room.set(.change(.init("Smallest Grain"))) { $0.analysis.minimumSize = 200 }
        while !room.isAnalysing, room.session.analysisIsStale { await Task.yield() }
        room.set(.change(.init("Smallest Grain"))) { $0.analysis.minimumSize = 10 }
        let isSettled = await room.settled()
        XCTAssertTrue(isSettled)
        XCTAssertEqual(room.session.analysis?.table, before)
        XCTAssertFalse(room.session.analysisIsStale)
    }

    /// Red under: the grain table under another name than Files is given, or another text than the Mac's.
    @MainActor func testTheExportsHoldTheMacsTableAndTheMap() async throws {
        let room = try await opened()
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let table = folder.appending(path: "a.csv")
        try await PadMapsExport.write(to: table) { await PadMapsExport.grains(of: room.session, into: $0) }
        let analysis = try XCTUnwrap(room.session.analysis), text = try String(contentsOf: table, encoding: .utf8)
        let csv = MapsRoomFormat.grainsCSV(analysis, slip: room.session.slip, loadDirection: room.session.loadDirection)
        XCTAssertTrue(text.contains(csv.trimmingCharacters(in: .newlines)))
        try FileManager.default.removeItem(at: table)
        let figure = folder.appending(path: "b.pdf")
        try await PadMapsExport.figures(room.texture.figures, title: "Steel", software: "Test", to: figure)
        XCTAssertEqual(try Data(contentsOf: figure).prefix(4), Data("%PDF".utf8))
        XCTAssertEqual(room.texture.figures.count, 4)
    }
}
#endif
