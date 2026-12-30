//
//  PadScanTests.swift
//  A scan with patterns in the EBSD room on iPad: a run stopped and continued has the numbers of one that was not, a changed setting goes back with
//  undo, and the result goes to Maps with the point that was picked.
//

#if os(iOS)
import Foundation
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class PadScanTests: XCTestCase {
    @MainActor private func opened() async throws -> PadMaps {
        let room = PadMaps(workStore: nil)
        try await room.open(try XCTUnwrap(DemoDocuments.Shipped.nickelEBSD.url))
        try await waitUntil("the scan's passes to end", seconds: 60) { !room.patterns.isMapping && !room.patterns.isComputingMean }
        XCTAssertEqual(room.step, .patterns)
        return room
    }

    /// Stops a run as soon as it has rows, goes on with it and answers with its result as a file.
    @MainActor private func interrupted(_ room: PadMaps) async throws -> String {
        let indexing = room.indexing
        let first = indexing.index()
        try await waitUntil("the first rows", seconds: 120) { (indexing.result?.rowsDone ?? 0) > 0 || !indexing.isIndexing }
        indexing.stop()
        await first.value
        let reached = try XCTUnwrap(indexing.result?.rowsDone)
        XCTAssertGreaterThan(reached, 0)
        XCTAssertLessThan(reached, 55, "the run was over before it could be stopped")
        XCTAssertTrue(indexing.canContinue)
        let second = indexing.continueIndexing()
        XCTAssertGreaterThanOrEqual(indexing.result?.rowsDone ?? 0, reached, "the rows before Stop are gone")
        await second.value
        let run = try XCTUnwrap(indexing.shownRun)
        XCTAssertTrue(run.result.isComplete)
        XCTAssertFalse(run.endedEarly)
        XCTAssertNotNil(run.seconds)
        XCTAssertFalse(indexing.canContinue)
        return try XCTUnwrap(indexing.result).csv(stepX: 1, stepY: 1)
    }

    /// Red under: a run that starts over, skips or repeats a row, or lands one in another's place.
    @MainActor func testAContinuedHoughRunHasTheNumbersOfAnUnbrokenOne() async throws {
        let room = try await opened()
        await room.indexing.index().value
        let whole = try XCTUnwrap(room.indexing.result).csv(stepX: 1, stepY: 1)
        let broken = try await interrupted(room)
        XCTAssertEqual(broken, whole)
    }

    /// Red under: a block of rows matched twice, or dropped because the run began in its middle.
    @MainActor func testAContinuedDictionaryRunHasTheNumbersOfAnUnbrokenOne() async throws {
        let room = try await opened(), indexing = room.indexing
        try await waitUntil("the master pattern", seconds: 60) { !indexing.masterPatterns.isEmpty }
        indexing.setMethod(.dictionary)
        indexing.editDictionarySettings { $0.resolution = 10 }
        await indexing.index().value
        let whole = try XCTUnwrap(indexing.result)
        XCTAssertTrue(whole.isComplete)
        // A scan this small is one block, so the run that ended early is made of the whole one's first rows and comes back as kept work does.
        let rows = 20, matches = try XCTUnwrap(whole.dictionary), points = rows * whole.scanColumns, kept = points * matches.keepN
        var part = IndexingResult(scanRows: whole.scanRows, scanColumns: whole.scanColumns, phases: whole.phases, metric: whole.metric)
        part.land(DictionaryIndexing.Result(navigationShape: [rows, whole.scanColumns], keepN: matches.keepN, isInData: Array(matches.isInData.prefix(points)),
                                            scores: Array(matches.scores.prefix(kept)), simulationIndices: Array(matches.simulationIndices.prefix(kept)),
                                            rotations: Array(matches.rotations.prefix(kept))), rows: 0..<rows)
        XCTAssertEqual(part.rowsDone, rows)
        var saved = try XCTUnwrap(indexing.work)
        saved.runs[0].wasStopped = true
        let bytes = try part.archived()
        let other = try await opened()
        try await waitUntil("the master pattern", seconds: 60) { !other.indexing.masterPatterns.isEmpty }
        await other.indexing.restore(saved, from: { _ in bytes }).value
        XCTAssertEqual(other.indexing.result?.rowsDone, rows)
        XCTAssertTrue(other.indexing.canContinue)
        await other.indexing.continueIndexing().value
        let result = try XCTUnwrap(other.indexing.result)
        XCTAssertTrue(result.isComplete)
        XCTAssertEqual(result.csv(stepX: 1, stepY: 1), whole.csv(stepX: 1, stepY: 1))
        XCTAssertNil(other.indexing.shownRun?.seconds, "how long the first part took is not known")
    }

    /// Red under: a step for the settings a file opens with, a setting without one, or an undo that is taken for a change.
    @MainActor func testAChangedSettingGoesBackWithUndo() async throws {
        let room = try await opened(), manager = UndoManager()
        manager.groupsByEvent = false
        room.undoManager = manager
        room.followChoices()
        XCTAssertFalse(manager.canUndo)
        let before = room.indexing.choices
        manager.beginUndoGrouping()
        room.patterns.editPipeline { $0.dynamicStage.isOn.toggle() }
        room.followChoices()
        manager.endUndoGrouping()
        XCTAssertTrue(manager.canUndo)
        room.step = .index
        manager.undo()
        XCTAssertEqual(room.indexing.choices, before)
        room.followChoices()
        XCTAssertTrue(manager.canRedo, "the undo was taken for a change")
    }

    @MainActor private func isRun(_ room: PadMaps) -> Bool {
        if case .indexing? = room.session.document?.source { true } else { false }
    }

    /// Red under: Maps with the file's own map after a run, at another point, or a run's map in place of the one chosen since.
    @MainActor func testTheResultGoesToMapsWithItsPoint() async throws {
        let room = try await opened()
        room.pickOnScan(EBSDPosition(row: 12, column: 40))
        XCTAssertNotNil(room.session.document, "the file's own map")
        await room.indexing.index().value
        room.step = .index
        room.step = .maps
        try await waitUntil("the run's map", seconds: 60) { isRun(room) && !room.isAnalysing && room.facts != nil }
        XCTAssertEqual(room.session.pinned, EBSDPosition(row: 12, column: 40))
        let run = room.session.document?.id
        room.show(source: try XCTUnwrap(room.session.sources.first { $0.id != run }).id)
        room.step = .index
        room.step = .maps
        XCTAssertNotEqual(room.session.document?.id, run)
        // A point picked in Maps is the one of the patterns.
        room.pick(row: 3, column: 4)
        XCTAssertEqual(room.patterns.pinned, EBSDPosition(row: 3, column: 4))
    }
}
#endif
