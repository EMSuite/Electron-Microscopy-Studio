//
//  EBSDPassGenerationTests.swift
//  The Patterns room's passes land on their own terms (`EBSDSession`): a new virtual-image grid restarts only the virtual-image pass,
//  so the scan's mean, Process and the quality pass that were running when the grid changed still land. On the generated demo, which
//  carries no static background, so binding it starts the scan's mean.
//  Red while one count guarded every pass: the new grid dropped their landings, the mean never came, and Process and Indexing stayed
//  refused ("Computing the scan's mean pattern…") until the file was opened again.
//

import XCTest
import TEMCore
import TEMSession
@testable import EMStudio

nonisolated final class EBSDPassGenerationTests: XCTestCase {

    /// A new grid before the scan's mean lands: the mean still lands and Process can run. The test does not suspend between the bind
    /// and the new grid, so the detached mean cannot land before the grid changes.
    @MainActor func testANewGridDuringTheMeanPassKeepsTheMean() async throws {
        let session = EBSDSession()
        let firstPattern = session.bind(try DemoDocuments.ebsd())
        XCTAssertTrue(session.isComputingMean, "the generated demo carries no static background")
        session.setVirtualGrid(VirtualBSEGrid(3))
        await firstPattern.value
        XCTAssertEqual(session.patternPosition, EBSDPosition.origin, "the first pattern still lands")
        try await waitUntil("the mean and map passes to end", seconds: 30) { !session.isComputingMean && !session.isMapping }
        XCTAssertFalse(session.isComputingMean)
        XCTAssertNotNil(session.scanMeanBackground)
        XCTAssertNil(session.processingRefusal)
        XCTAssertTrue(session.canProcess)
        XCTAssertEqual(session.virtualImages?.count, 10, "the virtual-image pass ran again on the 3 x 3 grid")
    }

    /// A second scan opened over the first: the first's map is off the pane (and out of Map PNG, which needs a canvas) from the
    /// bind on, not left there under the new file's name until the new pass lands (#1244). Mutation: the canvas kept through bind.
    @MainActor func testASecondScanDoesNotKeepTheFirstsMap() async throws {
        let session = EBSDSession()
        await session.bind(try DemoDocuments.ebsd()).value
        try await waitUntil("the map pass to end", seconds: 30) { !session.isMapping }
        XCTAssertNotNil(session.mapPresentation.canvas)
        let second = session.bind(try DemoDocuments.ebsd())
        XCTAssertNil(session.mapPresentation.canvas, "the scan before's map is gone before this scan's pass lands")
        await second.value
        try await waitUntil("the second map pass to end", seconds: 30) { !session.isMapping }
        XCTAssertEqual(session.mapPresentation.canvas, session.meanCanvas)
    }

    /// A Pattern PNG's record names what the pattern on screen went through (#1248): nothing as read; the stages without NLPAR for
    /// the one-pattern preview, which cannot show it; all of them once the scan's run is shown. Mutation: the record built from the
    /// rows' settings (NLPAR listed for a picture without it).
    @MainActor func testTheShownPatternKnowsWhatItWentThrough() async throws {
        let session = EBSDSession()
        await session.bind(try DemoDocuments.ebsd()).value
        try await waitUntil("the mean and map passes to end", seconds: 30) { !session.isComputingMean && !session.isMapping }
        XCTAssertNil(session.shownPatternPipeline)
        XCTAssertEqual(PatternsRoomState.patternWord(shown: nil, set: session.pipeline), "Raw")
        session.editPipeline { $0.nlpar.isOn = true }
        session.setPatternDisplay(.processed)
        try await waitUntil("the preview to land", seconds: 20) { session.patternIsProcessed }
        let preview = try XCTUnwrap(session.shownPatternPipeline)
        XCTAssertFalse(preview.nlpar.isOn)
        XCTAssertFalse(SEMSessionLedger.processingMethods(preview).contains(.nlpar))
        XCTAssertEqual(PatternsRoomState.patternWord(shown: preview, set: session.pipeline), "Processed, one-pattern preview (without NLPAR)")
        await session.process().value
        try await waitUntil("the run's pattern to land", seconds: 30) { session.shownPatternPipeline?.nlpar.isOn == true }
        let run = try XCTUnwrap(session.shownPatternPipeline)
        XCTAssertTrue(SEMSessionLedger.processingMethods(run).contains(.nlpar))
        XCTAssertEqual(PatternsRoomState.patternWord(shown: run, set: session.pipeline), "Processed")
    }

    /// A new grid while Process runs: the run lands and the room is no longer busy.
    @MainActor func testANewGridDuringProcessKeepsTheRun() async throws {
        let session = EBSDSession()
        await session.bind(try DemoDocuments.ebsd()).value
        try await waitUntil("the mean and map passes to end", seconds: 30) { !session.isComputingMean && !session.isMapping }
        XCTAssertTrue(session.canProcess)
        let run = session.process()
        XCTAssertTrue(session.isProcessing)
        session.setVirtualGrid(VirtualBSEGrid(3))
        await run.value
        XCTAssertFalse(session.isProcessing)
        XCTAssertNotNil(session.processed)
        XCTAssertEqual(session.processedWith, session.pipeline)
    }

    /// A new grid while the quality pass runs: both quality maps land and the pass ends.
    @MainActor func testANewGridDuringTheQualityPassKeepsTheQualityMaps() async throws {
        let session = EBSDSession()
        await session.bind(try DemoDocuments.ebsd()).value
        session.showMap(.imageQuality)
        XCTAssertTrue(session.isQualityMapping)
        session.setVirtualGrid(VirtualBSEGrid(3))
        try await waitUntil("!session.isQualityMapping", seconds: 30) { !session.isQualityMapping }
        XCTAssertFalse(session.isQualityMapping)
        XCTAssertEqual(session.imageQualityMap?.count, DemoDocuments.Truth.ebsdScanRows * DemoDocuments.Truth.ebsdScanColumns)
        XCTAssertNotNil(session.dotProductMap)
    }
}
