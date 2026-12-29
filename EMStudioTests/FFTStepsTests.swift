//
//  FFTStepsTests.swift
//  Edit > Undo for every change in the FFT room (#1408; TEMSession/FFTSteps.swift): each control is one named step back and forth, a finished
//  filter run and finished strain maps come back without another run, and an undo ends a run only when what it reads changes. `FFTSpotUndoTests`
//  has the removals and the region (#325, #1223).
//  Red before: a click on the transform, In Mask, the preprocess, the finder, the mask, the filter's parameters and the strain reference
//  registered nothing, and the undo of a region change ran the filter and the strain maps again.
//

import Foundation
import ShellUndo
import TEMCore
import TEMSession
import ImagoCore
import ImagoFFT
import ImagoFilters
import XCTest

nonisolated final class FFTStepsTests: XCTestCase {
    /// Counts the runs, and holds the filter's and the finder's while closed.
    private actor Runs {
        private(set) var filters = 0
        private(set) var strains = 0
        private var isHeld = false
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func hold() { isHeld = true }

        func letGo() {
            isHeld = false
            waiting.forEach { $0.resume() }
            waiting = []
        }

        func filter() async {
            filters += 1
            await pass()
        }

        func pass() async {
            if isHeld { await withCheckedContinuation { waiting.append($0) } }
        }

        func strain() { strains += 1 }
    }

    @MainActor private struct Room {
        let analysis: FFTAnalysis
        let runs: Runs
        let undo: UndoManager

        /// One press of a control, as the menu groups it.
        func act(_ body: () -> Void) {
            undo.beginUndoGrouping()
            body()
            undo.endUndoGrouping()
        }

        func waitForAnswers() async throws {
            try await waitUntil("the spectrum", seconds: 5) { analysis.isSpectrumCurrent }
            try await waitUntil("the spots are answered", seconds: 5) {
                analysis.spots.allSatisfy { if case .measuring = $0.outcome { false } else { true } }
            }
        }

        /// Filter, until its pictures are there.
        func filter() async throws {
            analysis.runFilter()
            try await waitUntil("the filter", seconds: 5) { analysis.filtered != nil }
        }

        func mapStrain() async throws {
            analysis.runStrain()
            try await waitUntil("the strain maps", seconds: 5) { analysis.strain != nil }
        }
    }

    /// The room on region A, its transform there, with the two lattices' spots measured.
    /// A spot on `slowRow` is measured when `runs` lets go.
    @MainActor private func room(slowRow: Int? = nil) async throws -> Room {
        let runs = Runs()
        let analysis = FFTAnalysis(compute: FFTCompute(
            spectrum: { _, key in FFTAnalysisTests.fakeSpectrum(key) },
            spot: { _, _, row, col in
                if row == slowRow { await runs.filter() }
                do { return .measured(try FFTAnalysisTests.measured(row: row, col: col)) } catch let error as SpotMeasurementError {
                    return .refused(error)
                } catch { return .measuring }
            },
            maskedInverse: { _, key in FFTMaskedInverseProduct(key: key, canvas: FFTAnalysisTests.fakeCanvas(), imaginaryMax: 0) },
            filter: { _, key in
                await runs.filter()
                return FFTFilterProduct(key: key, absf: FFTAnalysisTests.fakeCanvas(), wiener: FFTAnalysisTests.fakeCanvas(), n: 64,
                                        passes: 3, finalDelta: 4.5)
            }), strain: { _, key in
                await runs.strain()
                let map = FFTAnalysisTests.fakeCanvas()
                return FFTStrainProduct(key: key, exx: map, eyy: map, exy: map, rotation: map, unmeasured: 0)
            })
        analysis.setRegion(FFTAnalysisTests.regionA, committed: true)
        analysis.show(FFTAnalysisTests.plant(), contentVersion: 1)
        let undo = UndoManager()
        undo.groupsByEvent = false
        let room = Room(analysis: analysis, runs: runs, undo: undo)
        try await room.waitForAnswers()
        analysis.measureSpot(row: 37, col: 40)
        analysis.measureSpot(row: 29, col: 44)
        try await room.waitForAnswers()
        XCTAssertNotNil(analysis.strainReflections)
        return room
    }

    /// A room whose finder waits while `runs` holds it: on a small picture it is done in 0.2 ms, too fast for a test to act meanwhile.
    @MainActor private func openingRoom(_ runs: Runs) -> FFTAnalysis {
        var compute = FFTCompute.live
        let find = compute.find
        compute.find = { image, transform, settings in
            await runs.pass()
            return try await find(image, transform, settings)
        }
        let analysis = FFTAnalysis(compute: compute)
        analysis.findsSpotsOnOpen = true
        return analysis
    }

    @MainActor private func changeOrder(_ analysis: FFTAnalysis, _ undo: UndoManager) {
        analysis.steps.perform(.changeFilterParameters, in: undo) {
            var parameters = $0.filterParameters
            parameters.order += 1
            $0.setFilterParameters(parameters)
        }
    }

    // MARK: Every control

    @MainActor func testEverySettingIsOneNamedStepBackAndForth() async throws {
        let room = try await room(), analysis = room.analysis, undo = room.undo
        func check<Value: Equatable>(_ name: String, _ path: KeyPath<FFTAnalysis, Value>, line: UInt = #line, _ change: @escaping () -> Void) {
            let before = analysis[keyPath: path]
            room.act(change)
            let after = analysis[keyPath: path]
            XCTAssertNotEqual(before, after, "\(name) changed nothing", line: line)
            XCTAssertEqual(undo.undoActionName, name, line: line)
            undo.undo()
            XCTAssertEqual(analysis[keyPath: path], before, "undo \(name)", line: line)
            XCTAssertEqual(undo.redoActionName, name, line: line)
            undo.redo()
            XCTAssertEqual(analysis[keyPath: path], after, "redo \(name)", line: line)
            undo.undo()
        }
        check("Change Mask Radius", \.maskRadius) { analysis.setMaskRadius(5, undoManager: undo) }
        check("Change Mask Edge", \.maskEdge) { analysis.setMaskEdge(4, undoManager: undo) }
        check("Change Strain Reference", \.strainReference) {
            analysis.steps.perform(.changeStrainReference, in: undo) { $0.setStrainReference(.centredQuarter) }
        }
        check("Change Filter Parameters", \.filterParameters) { self.changeOrder(analysis, undo) }
        check("Change Spot Finder", \.spotFinder.count) { analysis.steps.perform(.changeSpotFinder, in: undo) { $0.setSpotFinder(count: 3) } }
        let first = try XCTUnwrap(analysis.spots.first?.id)
        check("Take Spot out of Mask", \.spots.first?.inMask) { analysis.setInMask(first, false, undoManager: undo) }
        check("Change Window", \.preprocess) { analysis.setPreprocess(FFTPreprocess(window: .hann), .changeWindow, undoManager: undo) }
        check("Use Centred Square", \.region) { analysis.commitRegion(FFTAnalysisTests.regionB, .useCentredSquare, undoManager: undo) }
        XCTAssertFalse(undo.canUndo)
    }

    /// A click adds a spot: the undo takes it away and the one selected before is selected again; the redo has its answer, not measured again.
    @MainActor func testAClickOnTheTransformIsOneStep() async throws {
        let room = try await room(), analysis = room.analysis, undo = room.undo
        let two = analysis.spots.map(\.id), selected = analysis.selection
        room.act { analysis.measureSpot(row: 31, col: 33, undoManager: undo) }
        XCTAssertEqual(undo.undoActionName, "Add Spot")
        // Undone before its answer: the answer that comes later changes nothing.
        undo.undo()
        XCTAssertEqual(analysis.spots.map(\.id), two)
        XCTAssertEqual(analysis.selection, selected)
        undo.redo()
        try await room.waitForAnswers()
        let third = try XCTUnwrap(analysis.spots.last)
        XCTAssertEqual(third.number, 3)
        undo.undo()
        undo.redo()
        guard case .measuring = try XCTUnwrap(analysis.spots.last).outcome else { return XCTAssertEqual(analysis.spots.last?.id, third.id) }
        XCTFail("the answer came back with the spot")
    }

    /// A click on a spot already there selects it: nothing to undo.
    @MainActor func testSelectingAndLookingAreNoSteps() async throws {
        let room = try await room(), analysis = room.analysis, undo = room.undo
        // No grouping on purpose: nothing may be registered.
        analysis.measureSpot(row: 37, col: 40, undoManager: undo)
        XCTAssertEqual(analysis.selection, analysis.spots.first?.id)
        analysis.steps.perform(.changeFFTSettings, in: undo) { $0.setSourceView(.maskedInverse) }
        XCTAssertFalse(undo.canUndo)
    }

    /// Answers that came after a step do not stop its undo, and stay.
    @MainActor func testAnUndoKeepsTheAnswersThatCameMeanwhile() async throws {
        let room = try await room(), analysis = room.analysis, undo = room.undo
        room.act { analysis.measureSpot(row: 31, col: 33, undoManager: undo) }
        let third = try XCTUnwrap(analysis.spots.last?.id)
        room.act { analysis.setInMask(analysis.spots[0].id, false, undoManager: undo) }
        try await room.waitForAnswers()
        undo.undo()
        XCTAssertTrue(analysis.spots[0].inMask)
        XCTAssertEqual(analysis.spots.last?.id, third)
        if case .measuring? = analysis.spots.last?.outcome { XCTFail("the answer that came meanwhile is lost") }
    }

    // MARK: The region's drag

    @MainActor func testADragIsOneStepNamedForWhatItDid() async throws {
        let room = try await room(), analysis = room.analysis, undo = room.undo
        let ids = analysis.spots.map(\.id)
        room.act {
            for column in [14, 10, 6] { analysis.dragRegion(to: PixelCrop(row: 0, col: column, height: 64, width: 64), undoManager: undo) }
            analysis.steps.endDrag()
        }
        XCTAssertEqual(undo.undoActionName, "Move Region")
        XCTAssertTrue(analysis.spots.isEmpty)
        undo.undo()
        XCTAssertEqual(analysis.region, FFTAnalysisTests.regionA)
        XCTAssertEqual(analysis.spots.map(\.id), ids)
        XCTAssertFalse(undo.canUndo, "one step")
        room.act {
            analysis.dragRegion(to: PixelCrop(row: 0, col: 16, height: 48, width: 48), undoManager: undo)
            analysis.steps.endDrag()
        }
        XCTAssertEqual(undo.undoActionName, "Resize Region")
        room.act { analysis.commitRegion(nil, .clearRegion, undoManager: undo) }
        room.act {
            analysis.dragRegion(to: FFTAnalysisTests.regionC, undoManager: undo)
            analysis.steps.endDrag()
        }
        XCTAssertEqual(undo.undoActionName, "Draw Region")
    }

    /// Esc or a second finger: the region, its spots and the filter run are as before the drag, with nothing to undo.
    @MainActor func testACancelledDragLeavesEverything() async throws {
        let room = try await room(), analysis = room.analysis, undo = room.undo
        try await room.filter()
        let ids = analysis.spots.map(\.id)
        analysis.dragRegion(to: FFTAnalysisTests.regionB, undoManager: undo)
        XCTAssertNil(analysis.filtered)
        analysis.steps.cancelDrag()
        analysis.steps.endDrag()
        XCTAssertEqual(analysis.region, FFTAnalysisTests.regionA)
        XCTAssertEqual(analysis.spots.map(\.id), ids)
        XCTAssertNotNil(analysis.filtered)
        XCTAssertEqual(analysis.sourceView, .absf)
        XCTAssertFalse(undo.canUndo)
    }

    /// Back at the place it began, a drag is no step, so what its samples took away has to come back by itself.
    @MainActor func testADragBackToWhereItBeganLeavesEverything() async throws {
        let room = try await room(), analysis = room.analysis, undo = room.undo
        try await room.mapStrain()
        try await room.filter()
        analysis.setSourceView(.wiener)
        for cancels in [false, true] {
            analysis.dragRegion(to: FFTAnalysisTests.regionB, undoManager: undo)
            XCTAssertNil(analysis.filtered)
            analysis.dragRegion(to: FFTAnalysisTests.regionA, undoManager: undo)
            if cancels { analysis.steps.cancelDrag() }
            analysis.steps.endDrag()
            XCTAssertNotNil(analysis.filtered)
            XCTAssertNotNil(analysis.strain)
            XCTAssertEqual(analysis.sourceView, .wiener)
        }
        XCTAssertFalse(undo.canUndo)
        let runs = await [room.runs.filters, room.runs.strains]
        XCTAssertEqual(runs, [1, 1], "the results kept, not made again")
        // The filter still running when the drag began goes on.
        await room.runs.hold()
        analysis.setFilterParameters({ var p = analysis.filterParameters; p.order += 1; return p }())
        analysis.runFilter()
        analysis.dragRegion(to: FFTAnalysisTests.regionB, undoManager: undo)
        XCTAssertFalse(analysis.isFiltering)
        analysis.dragRegion(to: FFTAnalysisTests.regionA, undoManager: undo)
        analysis.steps.endDrag()
        XCTAssertTrue(analysis.isFiltering)
        await room.runs.letGo()
        try await waitUntil("the filter", seconds: 5) { analysis.filtered != nil }
        XCTAssertEqual(analysis.sourceView, .absf)
    }

    /// Another frame in mid-drag: the region shown stays, and no later undo of something else moves it.
    @MainActor func testAnotherPictureInMidDragKeepsTheRegionShown() async throws {
        let room = try await room(), analysis = room.analysis, undo = room.undo
        analysis.dragRegion(to: FFTAnalysisTests.regionB, undoManager: undo)
        analysis.show(FFTAnalysisTests.plant(), contentVersion: 2)
        analysis.steps.endDrag()
        XCTAssertEqual(analysis.region, FFTAnalysisTests.regionB)
        XCTAssertFalse(undo.canUndo)
        room.act { analysis.setMaskRadius(5, undoManager: undo) }
        undo.undo()
        XCTAssertEqual(analysis.region, FFTAnalysisTests.regionB)
        XCTAssertFalse(undo.canUndo)
    }

    // MARK: Long calculations

    /// Red before: the undo ran the filter again, which takes a minute on a large region.
    @MainActor func testAFinishedFilterRunComesBackWithoutAnotherRun() async throws {
        let room = try await room(), analysis = room.analysis, undo = room.undo
        try await room.filter()
        analysis.setSourceView(.wiener)
        let product = try XCTUnwrap(analysis.filtered)
        room.act { analysis.commitRegion(FFTAnalysisTests.regionB, .changeRegion, undoManager: undo) }
        XCTAssertNil(analysis.filtered)
        XCTAssertEqual(analysis.sourceView, .original)
        undo.undo()
        XCTAssertTrue(analysis.filtered === product)
        XCTAssertEqual(analysis.sourceView, .wiener)
        XCTAssertFalse(analysis.isFiltering)

        room.act { changeOrder(analysis, undo) }
        XCTAssertNil(analysis.filtered)
        undo.undo()
        XCTAssertTrue(analysis.filtered === product)
        undo.redo()
        XCTAssertNil(analysis.filtered, "the new parameters had no run")
        XCTAssertEqual(analysis.sourceView, .original)
        let runs = await room.runs.filters
        XCTAssertEqual(runs, 1)
    }

    @MainActor func testFinishedStrainMapsComeBackWithTheirSpot() async throws {
        let room = try await room(), analysis = room.analysis, undo = room.undo
        try await room.mapStrain()
        analysis.setSourceView(.rotation)
        let maps = try XCTUnwrap(analysis.strain)
        room.act { analysis.remove([analysis.spots[0].id], undoManager: undo) }
        XCTAssertNil(analysis.strain)
        undo.undo()
        XCTAssertTrue(analysis.strain === maps)
        XCTAssertEqual(analysis.sourceView, .rotation)
        let runs = await room.runs.strains
        XCTAssertEqual(runs, 1)
    }

    /// Back and forth between two references, each with its maps: no run is made again.
    @MainActor func testTheMapsOfTwoReferencesComeBackInTurn() async throws {
        let room = try await room(), analysis = room.analysis, undo = room.undo
        let reference = analysis.strainReference, other = try XCTUnwrap(FFTStrainReference.allCases.first { $0 != reference })
        try await room.mapStrain()
        room.act { analysis.steps.perform(.changeStrainReference, in: undo) { $0.setStrainReference(other) } }
        XCTAssertNil(analysis.strain)
        try await room.mapStrain()
        for _ in 1...2 {
            undo.undo()
            XCTAssertEqual(analysis.strain?.key.reference, reference)
            undo.redo()
            XCTAssertEqual(analysis.strain?.key.reference, other)
        }
        let runs = await room.runs.strains
        XCTAssertEqual(runs, 2)
    }

    /// Of an older region, whose result is no longer kept, the run is made again. The one it takes the place of is kept, for a redo.
    @MainActor func testAnOlderFilterRunIsMadeAgain() async throws {
        let room = try await room(), analysis = room.analysis, undo = room.undo
        try await room.filter()
        analysis.setSourceView(.wiener)
        room.act { analysis.commitRegion(FFTAnalysisTests.regionB, .changeRegion, undoManager: undo) }
        try await room.filter()
        room.act { analysis.commitRegion(FFTAnalysisTests.regionC, .changeRegion, undoManager: undo) }
        undo.undo()
        XCTAssertEqual(analysis.filtered?.key.spectrum.crop, FFTAnalysisTests.regionB)
        undo.undo()
        XCTAssertTrue(analysis.isFiltering)
        try await waitUntil("the filter", seconds: 5) { analysis.filtered != nil }
        XCTAssertEqual(analysis.filtered?.key.spectrum.crop, FFTAnalysisTests.regionA)
        XCTAssertEqual(analysis.sourceView, .absf, "the view on show stays; Wiener was chosen before it")
        undo.redo()
        XCTAssertEqual(analysis.filtered?.key.spectrum.crop, FFTAnalysisTests.regionB, "there at once")
        undo.undo()
        XCTAssertEqual(analysis.filtered?.key.spectrum.crop, FFTAnalysisTests.regionA, "and back")
        let runs = await room.runs.filters
        XCTAssertEqual(runs, 3)
    }

    /// A view of a result that is made again is there again with it, not before.
    @MainActor func testTheViewComesBackWithTheRunMadeAgain() async throws {
        let room = try await room(), analysis = room.analysis, undo = room.undo
        try await room.filter()
        analysis.setSourceView(.wiener)
        room.act { analysis.commitRegion(FFTAnalysisTests.regionB, .changeRegion, undoManager: undo) }
        try await room.filter()
        analysis.setSourceView(.original)
        room.act { analysis.commitRegion(FFTAnalysisTests.regionC, .changeRegion, undoManager: undo) }
        undo.undo()
        undo.undo()
        XCTAssertTrue(analysis.isFiltering)
        XCTAssertEqual(analysis.sourceView, .original)
        try await waitUntil("the filter", seconds: 5) { analysis.filtered != nil }
        XCTAssertEqual(analysis.sourceView, .wiener)
    }

    /// Two undos in a row, the second while the first one's filter run goes: it takes the strain maps' spot away, not the view to come back to.
    @MainActor func testTheViewStaysWhenAnotherUndoComesDuringTheRunMadeAgain() async throws {
        let room = try await room(), analysis = room.analysis, undo = room.undo
        let second = try XCTUnwrap(analysis.spots.last)
        room.act { analysis.remove([second.id], undoManager: undo) }
        room.act { analysis.measureSpot(row: second.row, col: second.col, undoManager: undo) }
        try await room.waitForAnswers()
        try await room.filter()
        analysis.setSourceView(.maskedInverse)
        room.act { analysis.commitRegion(FFTAnalysisTests.regionB, .changeRegion, undoManager: undo) }
        try await room.filter()
        analysis.setSourceView(.original)
        room.act { analysis.commitRegion(FFTAnalysisTests.regionC, .changeRegion, undoManager: undo) }
        await room.runs.hold()
        undo.undo()
        undo.undo()
        XCTAssertTrue(analysis.isFiltering)
        XCTAssertEqual(analysis.sourceView, .maskedInverse)
        undo.undo()
        XCTAssertEqual(analysis.spots.count, 1)
        XCTAssertTrue(analysis.isFiltering, "the spots are nothing the filter reads")
        await room.runs.letGo()
        try await waitUntil("the filter", seconds: 5) { analysis.filtered != nil }
        XCTAssertEqual(analysis.sourceView, .maskedInverse)
    }

    /// The other way round: the strain maps are on their way back while the filter's result goes.
    @MainActor func testTheViewStaysWhenTheFilterGoesWhileStrainMapsComeBack() async throws {
        let room = try await room(slowRow: 27), analysis = room.analysis, undo = room.undo
        try await room.mapStrain()
        analysis.setSourceView(.region)
        let work = try XCTUnwrap(analysis.work)
        analysis.restore(work)
        await room.runs.hold()
        room.act { analysis.measureSpot(row: 27, col: 24, undoManager: undo) }
        analysis.setFilterParameters({ var p = analysis.filterParameters; p.order += 1; return p }())
        XCTAssertNil(analysis.strain)
        await room.runs.letGo()
        try await waitUntil("the strain maps", seconds: 5) { analysis.strain != nil }
        XCTAssertEqual(analysis.sourceView, .region)
    }

    /// The maps kept are of two other spots than those the undo returns to: they are not shown as theirs.
    @MainActor func testMapsOfOtherSpotsAreNotTakenForThese() async throws {
        let room = try await room(), analysis = room.analysis, undo = room.undo
        analysis.measureSpot(row: 27, col: 24)   // opposite the first
        try await room.waitForAnswers()
        try await room.mapStrain()
        let first = try XCTUnwrap(analysis.strain?.key)
        room.act { analysis.remove([analysis.spots[0].id], undoManager: undo) }
        try await room.mapStrain()
        XCTAssertNotEqual(analysis.strain?.key.g1, first.g1)
        let reference = analysis.strainReference
        for other in FFTStrainReference.allCases where other != reference { analysis.setStrainReference(other) }
        analysis.setStrainReference(reference)
        undo.undo()
        XCTAssertNil(analysis.strain)
        try await waitUntil("the strain maps", seconds: 5) { analysis.strain != nil }
        XCTAssertEqual(analysis.strain?.key, first)
    }

    /// The run of another frame is never shown as this one's: it goes with its picture. Red under: the results kept through the change.
    @MainActor func testAnotherFramesResultsDoNotComeBack() async throws {
        let room = try await room(), analysis = room.analysis, undo = room.undo
        try await room.filter()
        try await room.mapStrain()
        analysis.show(FFTAnalysisTests.plant(), contentVersion: 2)
        await room.runs.hold()
        analysis.runFilter()
        XCTAssertTrue(analysis.isFiltering)
        room.act { changeOrder(analysis, undo) }
        undo.undo()
        XCTAssertNil(analysis.filtered)
        XCTAssertTrue(analysis.isFiltering, "it runs on this frame")
        await room.runs.letGo()
        try await waitUntil("the filter", seconds: 5) { analysis.filtered != nil }
        XCTAssertEqual(analysis.filtered?.key.spectrum.contentVersion, 2)
    }

    /// The time a run took stays with its result: it says whether the room may make the result again by itself. Red under: the last run's kept.
    @MainActor func testEachResultKeepsItsTime() async throws {
        let room = try await room(), analysis = room.analysis, undo = room.undo
        try await room.filter()
        room.act { analysis.commitRegion(FFTAnalysisTests.regionB, .changeRegion, undoManager: undo) }
        await room.runs.hold()
        analysis.runFilter()
        try await Task.sleep(for: .milliseconds(400))
        await room.runs.letGo()
        try await waitUntil("the slow filter", seconds: 5) { analysis.filtered != nil }
        XCTAssertGreaterThan(try XCTUnwrap(analysis.work?.filterSeconds), 0.35)
        undo.undo()
        XCTAssertLessThan(try XCTUnwrap(analysis.work?.filterSeconds), 0.35)
        undo.redo()
        XCTAssertGreaterThan(try XCTUnwrap(analysis.work?.filterSeconds), 0.35)
    }

    /// While a filter runs, the person looks at another picture: an undo that has nothing to do with it leaves that on show.
    @MainActor func testAnUndoLeavesTheViewWhileARunGoes() async throws {
        let room = try await room(), analysis = room.analysis, undo = room.undo
        let other = try XCTUnwrap(FFTStrainReference.allCases.first { $0 != analysis.strainReference })
        room.act { analysis.steps.perform(.changeStrainReference, in: undo) { $0.setStrainReference(other) } }
        await room.runs.hold()
        analysis.runFilter()
        analysis.setSourceView(.maskedInverse)
        undo.undo()
        XCTAssertNotEqual(analysis.strainReference, other)
        XCTAssertEqual(analysis.sourceView, .maskedInverse)
        XCTAssertTrue(analysis.isFiltering)
        XCTAssertEqual(analysis.stoppedByUndo, [])
        await room.runs.letGo()
    }

    /// Strain maps of a file reopened wait for its spots; the one added meanwhile, still measuring as it is taken away again, holds them up no
    /// longer.
    @MainActor func testStrainMapsOnTheirWayBackDoNotWaitForASpotTakenAway() async throws {
        let room = try await room(slowRow: 27), analysis = room.analysis, undo = room.undo
        try await room.mapStrain()
        let work = try XCTUnwrap(analysis.work)
        await room.runs.hold()
        analysis.restore(work)
        room.act { analysis.measureSpot(row: 27, col: 24, undoManager: undo) }
        try await waitUntil("the restored spots", seconds: 5) { analysis.spots.prefix(2).allSatisfy { $0.measured != nil } }
        XCTAssertNil(analysis.strain)
        undo.undo()
        XCTAssertEqual(analysis.spots.count, 2)
        try await waitUntil("the strain maps", seconds: 5) { analysis.strain != nil }
        await room.runs.letGo()
    }

    /// A region that never had a filter run gets none by an undo, though the one left had.
    @MainActor func testAnUndoStartsNoRunThatWasNeverMade() async throws {
        let room = try await room(), analysis = room.analysis, undo = room.undo
        room.act { analysis.commitRegion(FFTAnalysisTests.regionB, .changeRegion, undoManager: undo) }
        try await room.filter()
        undo.undo()
        XCTAssertNil(analysis.filtered)
        XCTAssertFalse(analysis.isFiltering)
        XCTAssertEqual(analysis.sourceView, .original)
        XCTAssertEqual(analysis.stoppedByUndo, [], "it had ended")
    }

    /// The undo of something the filter does not read leaves the run going, and its picture shows when it lands.
    @MainActor func testAnUndoLeavesARunAloneThatReadsNothingItChanges() async throws {
        let room = try await room(), analysis = room.analysis, undo = room.undo
        room.act { analysis.setMaskRadius(5, undoManager: undo) }
        room.act { analysis.setInMask(analysis.spots[0].id, false, undoManager: undo) }
        await room.runs.hold()
        analysis.runFilter()
        undo.undo()
        undo.undo()
        XCTAssertTrue(analysis.isFiltering)
        XCTAssertEqual(analysis.stoppedByUndo, [])
        await room.runs.letGo()
        try await waitUntil("the filter", seconds: 5) { analysis.filtered != nil }
        XCTAssertEqual(analysis.sourceView, .absf)
        let runs = await room.runs.filters
        XCTAssertEqual(runs, 1)
    }

    /// Also where an older result takes the place of the run: minutes of work are not ended without a word.
    @MainActor func testAnUndoThatEndsARunForAnOlderResultSaysSo() async throws {
        let room = try await room(), analysis = room.analysis, undo = room.undo
        try await room.filter()
        room.act { analysis.commitRegion(FFTAnalysisTests.regionB, .changeRegion, undoManager: undo) }
        await room.runs.hold()
        analysis.runFilter()
        undo.undo()
        XCTAssertEqual(analysis.filtered?.key.spectrum.crop, FFTAnalysisTests.regionA)
        XCTAssertFalse(analysis.isFiltering)
        XCTAssertEqual(analysis.stoppedByUndo, [.filter])
        await room.runs.letGo()
    }

    /// The undo of the region the run works on ends it, and says so; the redo has the same run back, not a second one.
    @MainActor func testAnUndoThatEndsARunSaysSo() async throws {
        let room = try await room(), analysis = room.analysis, undo = room.undo
        room.act { analysis.commitRegion(FFTAnalysisTests.regionB, .changeRegion, undoManager: undo) }
        await room.runs.hold()
        analysis.runFilter()
        try await waitUntil("the run starts", seconds: 5) { await room.runs.filters == 1 }
        undo.undo()
        XCTAssertFalse(analysis.isFiltering)
        XCTAssertEqual(analysis.stoppedByUndo, [.filter])
        undo.redo()
        XCTAssertTrue(analysis.isFiltering)
        XCTAssertEqual(analysis.stoppedByUndo, [])
        await room.runs.letGo()
        try await waitUntil("the filter", seconds: 5) { analysis.filtered != nil }
        XCTAssertEqual(analysis.filtered?.key.spectrum.crop, FFTAnalysisTests.regionB)
        XCTAssertEqual(analysis.sourceView, .absf)
        let runs = await room.runs.filters
        XCTAssertEqual(runs, 1)
    }

    // MARK: Find Spots

    /// One step, made when the peaks land: what the person did while the finder ran stays its own step.
    @MainActor func testFindSpotsIsOneStepFromWhenItLands() async throws {
        let room = try await room(), analysis = room.analysis, undo = room.undo
        undo.groupsByEvent = true
        analysis.setSpotFinder(method: .strongest)   // of the flat transform the room is given, not of the image's own
        let ids = analysis.spots.map(\.id)
        let run = analysis.findSpots(undoManager: undo)
        analysis.setMaskRadius(5, undoManager: undo)
        await run.value
        XCTAssertEqual(undo.undoActionName, "Find Spots")
        XCTAssertTrue(analysis.spots.isEmpty, "a flat transform has no spot")
        XCTAssertNotNil(analysis.findSpotsFailure)
        analysis.steps.forget()
        XCTAssertNotEqual(analysis.spots.map(\.id), ids)
    }

    // MARK: Another room, another picture, Start Over

    /// Undone while the Image room is in front: the FFT room has the region, the spots and the quick filter run when it is shown again.
    @MainActor func testAnUndoFromAnotherRoomIsThereWhenTheRoomIsShown() async throws {
        let room = try await room(), analysis = room.analysis, undo = room.undo
        try await room.filter()
        let ids = analysis.spots.map(\.id)
        room.act { analysis.commitRegion(FFTAnalysisTests.regionB, .changeRegion, undoManager: undo) }
        analysis.release()
        undo.undo()
        XCTAssertEqual(analysis.region, FFTAnalysisTests.regionA)
        XCTAssertEqual(analysis.spots.map(\.id), ids)
        analysis.show(FFTAnalysisTests.plant(), contentVersion: 1)
        try await waitUntil("the filter", seconds: 5) { analysis.filtered != nil }
        XCTAssertEqual(analysis.filtered?.key.spectrum.crop, FFTAnalysisTests.regionA)
        XCTAssertEqual(analysis.sourceView, .absf)
        XCTAssertEqual(analysis.spectrum?.key.crop, FFTAnalysisTests.regionA)
    }

    /// A spot removed by hand while it was still measuring holds the strain maps of a file reopened up no longer.
    @MainActor func testStrainMapsOnTheirWayBackDoNotWaitForASpotRemoved() async throws {
        let room = try await room(slowRow: 27), analysis = room.analysis, undo = room.undo
        try await room.mapStrain()
        let work = try XCTUnwrap(analysis.work)
        await room.runs.hold()
        analysis.restore(work)
        room.act { analysis.measureSpot(row: 27, col: 24, undoManager: undo) }
        try await waitUntil("the restored spots", seconds: 5) { analysis.spots.prefix(2).allSatisfy { $0.measured != nil } }
        let third = try XCTUnwrap(analysis.spots.last)
        room.act { analysis.remove([third.id], undoManager: undo) }
        try await waitUntil("the strain maps", seconds: 5) { analysis.strain != nil }
        await room.runs.letGo()
    }

    /// A file reopened, its spots still being measured: only removing one of the maps' two spots ends the maps on their way, and its undo has
    /// them again, of the same two. The list is g, −g, h, −h, as Find Spots has it, so the two are the first and the third.
    @MainActor func testASpotRemovedWhileAReopenedFileIsMeasuredTakesTheMapsOnlyIfTheyAreOfIt() async throws {
        for removed in [[0], [1], [2], [3], [0, 1, 2, 3]] {
            let room = try await room(), analysis = room.analysis, undo = room.undo
            analysis.removeSpot(try XCTUnwrap(analysis.spots.last).id)
            for (row, col) in [(27, 24), (29, 44), (35, 20)] { analysis.measureSpot(row: row, col: col) }
            try await room.waitForAnswers()
            try await room.mapStrain()
            let key = try XCTUnwrap(analysis.strain).key
            XCTAssertEqual([key.g1.spot, key.g2.spot], [analysis.spots[0].number, analysis.spots[2].number])
            analysis.restore(try XCTUnwrap(analysis.work))
            let isOfTheMaps = removed.contains(0) || removed.contains(2)
            room.act { analysis.remove(removed.map { analysis.spots[$0].id }, undoManager: undo) }
            XCTAssertEqual(analysis.work?.isStrained, !isOfTheMaps, "removed \(removed)")
            try await room.waitForAnswers()
            if isOfTheMaps {
                XCTAssertNil(analysis.strain, "removed \(removed): no maps of two other spots")
            } else {
                try await waitUntil("the strain maps, removed \(removed)", seconds: 5) { analysis.strain != nil }
                XCTAssertEqual(analysis.strain?.key, key)
            }
            undo.undo()
            XCTAssertEqual(analysis.work?.isStrained, true)
            try await waitUntil("the strain maps, undone \(removed)", seconds: 5) { analysis.strain != nil }
            XCTAssertEqual(analysis.strain?.key, key)
            XCTAssertEqual(analysis.sourceView, .strainXX)
        }
    }

    /// Find Spots after every spot was removed, and none found: nothing changed, so there is no step.
    @MainActor func testFindingNoSpotWhereNoneIsLeftIsNoStep() async throws {
        let analysis = FFTAnalysis(), undo = UndoManager()
        undo.groupsByEvent = false
        analysis.show(FFTAnalysisTests.flat(width: 64, height: 64), contentVersion: 1)
        try await waitUntil("the spectrum", seconds: 5) { analysis.isSpectrumCurrent }
        analysis.removeAllSpots()
        // No grouping on purpose: nothing may be registered.
        await analysis.findSpots(undoManager: undo).value
        XCTAssertNotNil(analysis.findSpotsFailure)
        XCTAssertFalse(undo.canUndo)
        XCTAssertEqual(analysis.work?.spots, [])
    }

    /// A change taken back before the first transform is there: the file has its spots found on open after all, and the change can be made again.
    @MainActor func testAChangeUndoneBeforeTheFirstTransformLeavesTheSpotsFoundOnOpen() async throws {
        for drags in [false, true] {
            let analysis = FFTAnalysis(), undo = UndoManager()
            undo.groupsByEvent = false
            analysis.findsSpotsOnOpen = true
            analysis.show(FFTAnalysisTests.plant(width: 64, height: 64), contentVersion: 1)
            XCTAssertFalse(analysis.isSpectrumCurrent)
            if drags {
                analysis.dragRegion(to: PixelCrop(row: 0, col: 0, height: 32, width: 32), undoManager: undo)
                analysis.steps.cancelDrag()
                analysis.steps.endDrag()
            } else {
                undo.beginUndoGrouping()
                analysis.setPreprocess(FFTPreprocess(window: .hann), .changeWindow, undoManager: undo)
                undo.endUndoGrouping()
                undo.undo()
            }
            try await waitUntil("the spots found on open", seconds: 10) { analysis.spotsWereFoundOnOpen }
            XCTAssertNil(analysis.work)
            guard !drags else { continue }
            let found = analysis.spots.map(\.id)
            undo.redo()
            XCTAssertEqual(analysis.preprocess.window, .hann)
            XCTAssertTrue(analysis.spots.isEmpty, "they belong to the transform without the window")
            undo.undo()
            XCTAssertEqual(analysis.spots.map(\.id), found)
            XCTAssertNil(analysis.work)
        }
    }

    /// The first region drawn while the finder runs, and taken back: the file has its spots found on open. Also from another room.
    @MainActor func testAChangeUndoneWhileTheFinderRunsLeavesTheSpotsFoundOnOpen() async throws {
        for leaves in [false, true] {
            let runs = Runs(), analysis = openingRoom(runs), undo = UndoManager()
            undo.groupsByEvent = false
            await runs.hold()
            analysis.show(FFTAnalysisTests.plant(width: 64, height: 64), contentVersion: 1)
            try await waitUntil("the finder", seconds: 5) { analysis.isFindingSpots }
            undo.beginUndoGrouping()
            analysis.commitRegion(PixelCrop(row: 0, col: 0, height: 32, width: 32), .drawRegion, undoManager: undo)
            undo.endUndoGrouping()
            await runs.letGo()
            try await waitUntil("the region's transform, and the finder gone", seconds: 5) { analysis.isSpectrumCurrent && !analysis.isFindingSpots }
            if leaves { analysis.release() }
            undo.undo()
            if leaves { analysis.show(FFTAnalysisTests.plant(width: 64, height: 64), contentVersion: 1) }
            XCTAssertNil(analysis.region)
            try await waitUntil("the spots found on open, leaves \(leaves)", seconds: 10) { analysis.spotsWereFoundOnOpen }
            XCTAssertNil(analysis.work)
        }
    }

    /// Spots clicked while the finder still runs on a file just opened: undone and redone they are all there again, for the search is over.
    @MainActor func testSpotsClickedDuringTheSearchOnOpenComeBack() async throws {
        for leaves in [false, true] {
            let runs = Runs(), analysis = openingRoom(runs), undo = UndoManager()
            undo.groupsByEvent = false
            func act(_ body: () -> Void) { undo.beginUndoGrouping(); body(); undo.endUndoGrouping() }
            await runs.hold()
            analysis.show(FFTAnalysisTests.plant(), contentVersion: 1)
            try await waitUntil("the finder", seconds: 5) { analysis.isFindingSpots }
            for (row, col) in [(40, 50), (45, 60), (50, 40)] { act { analysis.measureSpot(row: row, col: col, undoManager: undo) } }
            let clicked = analysis.spots.map(\.id)
            for _ in 0..<3 { undo.undo() }
            await runs.letGo()
            if leaves {
                analysis.release()
                analysis.show(FFTAnalysisTests.plant(), contentVersion: 1)
            }
            try await waitUntil("the transform, and no finder", seconds: 5) { analysis.isSpectrumCurrent && !analysis.isFindingSpots }
            XCTAssertTrue(analysis.spots.isEmpty)
            for _ in 0..<3 { undo.redo() }
            XCTAssertEqual(analysis.spots.map(\.id), clicked)
        }
    }

    /// A file closed while its search runs, with a step still on the window's undo list: neither keeps the room's model, which holds the picture.
    @MainActor func testNeitherARunningSearchNorAStepKeepsAClosedFilesPicture() async throws {
        let runs = Runs(), undo = UndoManager()
        undo.groupsByEvent = false
        weak var closed: FFTAnalysis?
        await runs.hold()
        try await {
            let analysis = openingRoom(runs)
            closed = analysis
            analysis.show(FFTAnalysisTests.plant(), contentVersion: 1)
            try await waitUntil("the finder", seconds: 5) { analysis.isFindingSpots }
            undo.beginUndoGrouping()
            analysis.setMaskRadius(9, undoManager: undo)
            undo.endUndoGrouping()
            XCTAssertTrue(undo.canUndo)
        }()
        try await waitUntil("the model gone, the finder still held", seconds: 5) { closed == nil }
        undo.undo()                                         // finds nothing, and does no harm
        await runs.letGo()
    }

    /// The search on open is made when the file's picture is back: another frame looked at meanwhile in the Image room, or a drag of the kept
    /// region back to its place, does not end it.
    @MainActor func testTheSearchOnOpenIsStillMade() async throws {
        for waits in [false, true] {
            let runs = Runs(), analysis = openingRoom(runs), undo = UndoManager()
            undo.groupsByEvent = false
            if waits { await runs.hold() }
            analysis.show(FFTAnalysisTests.plant(), contentVersion: 1)
            if waits { try await waitUntil("the finder", seconds: 5) { analysis.isFindingSpots } }
            analysis.release()
            analysis.forgetSteps(unlessOn: 2)
            analysis.forgetSteps(unlessOn: 1)
            await runs.letGo()
            analysis.show(FFTAnalysisTests.plant(), contentVersion: 1)
            try await waitUntil("the spots found on open, waits \(waits)", seconds: 10) { analysis.spotsWereFoundOnOpen }
            // The next picture, with a region kept.
            undo.beginUndoGrouping()
            analysis.commitRegion(FFTAnalysisTests.regionA, .drawRegion, undoManager: undo)
            undo.endUndoGrouping()
            if waits { await runs.hold() }
            analysis.show(FFTAnalysisTests.plant(), contentVersion: 2)
            if waits { try await waitUntil("the finder", seconds: 5) { analysis.isFindingSpots } }
            analysis.dragRegion(to: FFTAnalysisTests.regionB, undoManager: undo)
            analysis.dragRegion(to: FFTAnalysisTests.regionA, undoManager: undo)
            analysis.steps.endDrag()
            await runs.letGo()
            try await waitUntil("the spots of the next picture, waits \(waits)", seconds: 10) { analysis.spotsWereFoundOnOpen }
            XCTAssertFalse(undo.canUndo)
        }
    }

    /// A file reopened with a region never had the search: Clear Region, back and forth, brings no spots nobody asked for, and nothing is lost.
    @MainActor func testClearRegionBackAndForthInAReopenedFileFindsNoSpots() async throws {
        let first = FFTAnalysis(), analysis = FFTAnalysis(), undo = UndoManager()
        undo.groupsByEvent = false
        func act(_ body: () -> Void) { undo.beginUndoGrouping(); body(); undo.endUndoGrouping() }
        first.setRegion(FFTAnalysisTests.regionA, committed: true)
        first.show(FFTAnalysisTests.plant(), contentVersion: 1)
        try await waitUntil("the transform", seconds: 5) { first.isSpectrumCurrent }
        await first.findSpots().value
        XCTAssertFalse(first.spots.isEmpty)
        // The file opened again: its work waits for the room to show it.
        analysis.findsSpotsOnOpen = true
        analysis.restore(try XCTUnwrap(first.work))
        analysis.show(FFTAnalysisTests.plant(), contentVersion: 1)
        let ids = analysis.spots.map(\.id)
        XCTAssertEqual(ids.count, first.spots.count)
        act { analysis.commitRegion(nil, .clearRegion, undoManager: undo) }
        for _ in 0..<2 {
            undo.undo()
            XCTAssertEqual(analysis.region, FFTAnalysisTests.regionA)
            XCTAssertEqual(analysis.spots.map(\.id), ids)
            undo.redo()
            XCTAssertNil(analysis.region)
            try await waitUntil("the transform, and no finder", seconds: 5) { analysis.isSpectrumCurrent && !analysis.isFindingSpots }
            XCTAssertTrue(analysis.spots.isEmpty)
        }
        act { analysis.setMaskRadius(5, undoManager: undo) }
        undo.undo()
        try await waitUntil("no finder", seconds: 5) { !analysis.isFindingSpots }
        XCTAssertTrue(analysis.spots.isEmpty)
        undo.undo()
        XCTAssertEqual(analysis.region, FFTAnalysisTests.regionA)
        XCTAssertEqual(analysis.work?.spots?.count, ids.count)
    }

    /// The region that is there already, asked for again right after opening (an agent's `whole_image`), leaves the search on open going.
    @MainActor func testTheSameRegionAgainKeepsTheSearchOnOpen() async throws {
        let analysis = FFTAnalysis()
        analysis.findsSpotsOnOpen = true
        analysis.show(FFTAnalysisTests.plant(width: 64, height: 64), contentVersion: 1)
        analysis.commitRegion(nil, .clearRegion, undoManager: nil)
        try await waitUntil("the spots found on open", seconds: 10) { analysis.spotsWereFoundOnOpen }
        XCTAssertFalse(analysis.spots.isEmpty)
    }

    /// Start Over in mid-drag: what the drag began from is gone for good, also when that region is typed again.
    @MainActor func testStartOverInMidDragBringsNothingBack() async throws {
        let room = try await room(), analysis = room.analysis, undo = room.undo
        analysis.setMask(radius: 6, edge: 2)
        analysis.dragRegion(to: FFTAnalysisTests.regionB, undoManager: undo)
        analysis.restore(FFTSavedWork())
        analysis.steps.endDrag()
        XCTAssertNil(analysis.region)
        room.act { analysis.commitRegion(FFTAnalysisTests.regionA, .changeRegion, undoManager: undo) }
        XCTAssertTrue(analysis.spots.isEmpty)
        XCTAssertEqual(analysis.maskRadius, FFTMask.defaultRadius)
    }

    /// Every spot removed by hand stays removed after the undo of something else, also when the file is opened again.
    @MainActor func testSpotsRemovedByHandStayRemovedAfterAnotherUndo() async throws {
        let analysis = FFTAnalysis(), undo = UndoManager()
        undo.groupsByEvent = false
        func act(_ body: () -> Void) { undo.beginUndoGrouping(); body(); undo.endUndoGrouping() }
        analysis.findsSpotsOnOpen = true
        analysis.show(FFTAnalysisTests.plant(width: 64, height: 64), contentVersion: 1)
        try await waitUntil("the spots found on open", seconds: 10) { analysis.spotsWereFoundOnOpen }
        act { analysis.remove(analysis.spots.map(\.id), undoManager: undo) }
        XCTAssertEqual(analysis.work?.spots, [])
        act { analysis.setPreprocess(FFTPreprocess(window: .hann), .changeWindow, undoManager: undo) }
        undo.undo()
        XCTAssertTrue(analysis.spots.isEmpty)
        XCTAssertEqual(analysis.work?.spots, [], "opened again, the file has no spots")
        undo.undo()
        XCTAssertFalse(analysis.spots.isEmpty)
        XCTAssertNil(analysis.work)
    }

    /// Remove with nothing to remove does nothing: no step, and the finder's message stays.
    @MainActor func testRemovingNoSpotChangesNothing() {
        let analysis = FFTAnalysis(), undo = UndoManager()
        analysis.show(FFTAnalysisTests.plant(width: 64, height: 64), contentVersion: 1)
        analysis.remove([], undoManager: undo)
        XCTAssertFalse(undo.canUndo)
        XCTAssertNil(analysis.work, "not a list emptied by hand")
    }

    @MainActor func testStartOverAndAnotherPictureLeaveNoStep() async throws {
        let room = try await room(), analysis = room.analysis, undo = room.undo
        room.act { analysis.setMaskRadius(5, undoManager: undo) }
        analysis.forgetSteps(unlessOn: 1)
        XCTAssertTrue(undo.canUndo, "the same picture")
        analysis.forgetSteps(unlessOn: 2)
        XCTAssertFalse(undo.canUndo)
        room.act { analysis.setMaskRadius(6, undoManager: undo) }
        analysis.show(FFTAnalysisTests.plant(), contentVersion: 2)
        XCTAssertFalse(undo.canUndo)
        room.act { analysis.setMaskRadius(7, undoManager: undo) }
        analysis.restore(FFTSavedWork())
        XCTAssertFalse(undo.canUndo)
        XCTAssertEqual(analysis.maskRadius, FFTMask.defaultRadius)
        analysis.release()
        room.act { analysis.setMaskRadius(8, undoManager: undo) }
        analysis.restore(FFTSavedWork())
        XCTAssertFalse(undo.canUndo, "Start Over with another room in front")
    }

    /// The spots found when the file opened are still those after an undo: they are not the person's work.
    @MainActor func testTheSpotsFoundOnOpenAreStillThoseAfterAnUndo() async throws {
        let analysis = FFTAnalysis()
        analysis.findsSpotsOnOpen = true
        analysis.show(FFTAnalysisTests.plant(width: 64, height: 64), contentVersion: 1)
        try await waitUntil("the spots found on open", seconds: 10) { analysis.spotsWereFoundOnOpen }
        XCTAssertNil(analysis.work)
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        analysis.setPreprocess(FFTPreprocess(window: .hann), .changeWindow, undoManager: undo)
        undo.endUndoGrouping()
        XCTAssertFalse(analysis.spotsWereFoundOnOpen)
        undo.undo()
        XCTAssertTrue(analysis.spotsWereFoundOnOpen)
        XCTAssertNil(analysis.work)
    }

    // MARK: Another scale

    /// The plant's pixels in a scale ten times larger, as Set Scale gives them.
    private func rescaled() -> CalibratedImage {
        let plant = FFTAnalysisTests.plant()
        return CalibratedImage(width: plant.width, height: plant.height, pixels: plant.pixels, x: AxisCalibration(scale: 0.5, unit: "nm", origin: 0),
                               y: AxisCalibration(scale: 0.4, unit: "nm", origin: 0), fileName: "plant", source: "", voltage: nil)
    }

    /// Red before: the spots kept the spacings of the old scale beside a transform in the new one, and the CSV held both.
    @MainActor func testAScaleSetByHandMeasuresTheSpotsAgain() async throws {
        for isReleased in [true, false] {
            let analysis = FFTAnalysis(), room = Room(analysis: analysis, runs: Runs(), undo: UndoManager())
            analysis.show(FFTAnalysisTests.plant(), contentVersion: 1)
            try await room.waitForAnswers()
            analysis.measureSpot(row: 37, col: 60)
            try await room.waitForAnswers()
            let spot = try XCTUnwrap(analysis.spots.first), old = try XCTUnwrap(spot.measured), step = try XCTUnwrap(analysis.spectrum).spacingX
            if isReleased { analysis.release() }
            analysis.show(rescaled(), contentVersion: 1)
            try await room.waitForAnswers()
            let new = try XCTUnwrap(analysis.spots.first?.measured)
            XCTAssertEqual(new.d / old.d, 10, accuracy: 1e-9)
            XCTAssertEqual(try XCTUnwrap(analysis.spectrum).spacingX * 10, step, accuracy: 1e-12)
            XCTAssertEqual(analysis.spots.map(\.id), [spot.id], "the same spot, not a new one")
            XCTAssertEqual(new.centroidCol, old.centroidCol, "on the same bins")
        }
    }

    /// An undo over a Set Scale brings the spots back in the scale of now. Red before: with the old spacings, which the step had kept.
    @MainActor func testAnUndoAfterASetScaleMeasuresInTheNewScale() async throws {
        let analysis = FFTAnalysis(), undo = UndoManager()
        undo.groupsByEvent = false
        let room = Room(analysis: analysis, runs: Runs(), undo: undo)
        analysis.show(FFTAnalysisTests.plant(), contentVersion: 1)
        try await room.waitForAnswers()
        analysis.measureSpot(row: 37, col: 60)
        try await room.waitForAnswers()
        let old = try XCTUnwrap(analysis.spots.first?.measured)
        room.act { analysis.remove(analysis.spots.map(\.id), undoManager: undo) }
        XCTAssertTrue(analysis.spots.isEmpty)
        analysis.release()
        analysis.show(rescaled(), contentVersion: 1)
        undo.undo()
        try await room.waitForAnswers()
        XCTAssertEqual(try XCTUnwrap(analysis.spots.first?.measured).d / old.d, 10, accuracy: 1e-9)
    }

    /// Undo and redo of Set Scale with the FFT in front: the spacings of either scale, with nothing done by hand. Red under: `shown` without the
    /// scale, which is what the room and the agent door go by.
    @MainActor func testUndoAndRedoOfASetScaleHaveTheSpacingsOfEach() async throws {
        let analysis = FFTAnalysis(), room = Room(analysis: analysis, runs: Runs(), undo: UndoManager())
        let bare = FFTAnalysisTests.plant(), scaled = rescaled()
        analysis.show(bare, contentVersion: 1)
        try await room.waitForAnswers()
        analysis.measureSpot(row: 37, col: 60)
        try await room.waitForAnswers()
        let old = try XCTUnwrap(analysis.spots.first?.measured?.d)
        for (image, ratio) in [(scaled, 10.0), (bare, 1), (scaled, 10)] {
            XCTAssertNotEqual(analysis.shown, FFTAnalysis.Shown(image, contentVersion: 1))
            analysis.show(image, contentVersion: 1)
            XCTAssertEqual(analysis.shown, FFTAnalysis.Shown(image, contentVersion: 1))
            try await room.waitForAnswers()
            XCTAssertEqual(try XCTUnwrap(analysis.spots.first?.measured?.d) / old, ratio, accuracy: 1e-9)
            XCTAssertFalse(analysis.isFindingSpots)
        }
        analysis.release()
        XCTAssertNil(analysis.shown)
    }

    /// The scale changes while a search runs. Red before: neither search listed anything, and nothing said so.
    @MainActor func testAScaleSetDuringASearchLosesNoSearchInSilence() async throws {
        for isOnOpen in [true, false] {
            let runs = Runs()
            var compute = FFTCompute.live
            compute.find = { _, _, _ in
                await runs.pass()
                return [FFTSpotFinder.Found(row: 37, column: 60, contrast: 0.5)]
            }
            let analysis = FFTAnalysis(compute: compute), room = Room(analysis: analysis, runs: runs, undo: UndoManager())
            analysis.findsSpotsOnOpen = isOnOpen
            await runs.hold()
            analysis.show(FFTAnalysisTests.plant(), contentVersion: 1)
            try await room.waitForAnswers()
            if !isOnOpen { analysis.findSpots() }
            XCTAssertTrue(analysis.isFindingSpots)
            analysis.show(rescaled(), contentVersion: 1)
            await runs.letGo()
            try await room.waitForAnswers()
            if isOnOpen {
                try await waitUntil("the search made again", seconds: 5) { !analysis.spots.isEmpty }
                XCTAssertTrue(analysis.spotsWereFoundOnOpen)
            } else {
                XCTAssertFalse(analysis.isFindingSpots)
                XCTAssertTrue(analysis.spots.isEmpty)
                guard case .foundNone(let why) = analysis.situation else { return XCTFail("the search that ended is what there is to say") }
                XCTAssertTrue(why.contains("scale"))
                analysis.measureSpot(row: 37, col: 60)
                try await room.waitForAnswers()
                await runs.hold()
                analysis.findSpots()
                analysis.show(FFTAnalysisTests.plant(), contentVersion: 1)
                await runs.letGo()
                try await room.waitForAnswers()
                analysis.selection = nil
                XCTAssertEqual(analysis.spots.count, 1, "the spot from before")
                guard case .foundNone = analysis.situation else { return XCTFail("the listed spots are not what the search found") }
            }
        }
    }

    /// Set Scale from another room: the results list must not have the old spacings beside marks in the new scale, and the undo of the scale has
    /// nothing left to measure anew by hand. Red before: the spots kept their answers until the FFT was shown.
    @MainActor func testAScaleSetFromAnotherRoomTakesTheOldAnswers() async throws {
        let analysis = FFTAnalysis(), room = Room(analysis: analysis, runs: Runs(), undo: UndoManager())
        let bare = FFTAnalysisTests.plant(), scaled = rescaled()
        analysis.show(bare, contentVersion: 1)
        try await room.waitForAnswers()
        analysis.measureSpot(row: 37, col: 60)
        try await room.waitForAnswers()
        let old = try XCTUnwrap(analysis.spots.first?.measured?.d)
        analysis.scaleChanged(to: scaled)
        XCTAssertNotNil(analysis.spots.first?.measured, "on screen, the room shows the new scale itself")
        analysis.release()
        for (image, ratio) in [(scaled, 10.0), (bare, 1)] {
            analysis.scaleChanged(to: image)
            XCTAssertNil(try XCTUnwrap(analysis.spots.first).measured)
            analysis.show(image, contentVersion: 1)
            try await room.waitForAnswers()
            XCTAssertEqual(try XCTUnwrap(analysis.spots.first?.measured?.d) / old, ratio, accuracy: 1e-9)
            analysis.release()
        }
    }

    /// A damaged file's scale that is not a number is no scale. Red before: it differed from itself, and the room started anew at every look.
    @MainActor func testAScaleThatIsNoNumberStaysEqualToItself() {
        let plant = FFTAnalysisTests.plant(), broken = AxisCalibration(scale: .nan, unit: "nm", origin: 0)
        let image = CalibratedImage(width: plant.width, height: plant.height, pixels: plant.pixels, x: broken, y: plant.y, fileName: "plant", source: "", voltage: nil)
        XCTAssertEqual(FFTAnalysis.Shown(image, contentVersion: 1), FFTAnalysis.Shown(image, contentVersion: 1))
        XCTAssertNil(FFTAnalysis.PictureAxes(x: broken, y: plant.y).x)
    }

    // MARK: What there is to say

    /// Red under: "No spots found" standing over the spacing of a spot touched afterwards.
    @MainActor func testASpotTouchedAfterASearchForNothingIsWhatThereIsToSay() async throws {
        var compute = FFTCompute.live
        compute.find = { _, _, _ in [] }
        let analysis = FFTAnalysis(compute: compute), room = Room(analysis: analysis, runs: Runs(), undo: UndoManager())
        guard case .transforming = analysis.situation else { return XCTFail("before the first transform") }
        analysis.show(FFTAnalysisTests.plant(), contentVersion: 1)
        try await room.waitForAnswers()
        guard case .empty = analysis.situation else { return XCTFail("nothing measured yet") }
        await analysis.findSpots().value
        guard case .foundNone = analysis.situation else { return XCTFail("the search found nothing") }
        analysis.measureSpot(row: 37, col: 60)
        try await room.waitForAnswers()
        guard case .spot(let spot) = analysis.situation else { return XCTFail("the spot comes first") }
        XCTAssertNotNil(spot.measured)
        analysis.selection = nil
        guard case .spots(1) = analysis.situation else { return XCTFail("one spot, none selected") }
    }

    /// Find Spots lists the strongest first and selects none. Red before: the last, the weakest, stayed selected, and its spacing was the headline.
    @MainActor func testFindSpotsSaysHowManyAndNotTheWeakest() async throws {
        var compute = FFTCompute.live
        compute.find = { _, _, _ in
            [FFTSpotFinder.Found(row: 37, column: 60, contrast: 0.5), FFTSpotFinder.Found(row: 37, column: 40, contrast: 0.1)]
        }
        let analysis = FFTAnalysis(compute: compute), room = Room(analysis: analysis, runs: Runs(), undo: UndoManager())
        analysis.show(FFTAnalysisTests.plant(), contentVersion: 1)
        try await room.waitForAnswers()
        await analysis.findSpots().value
        try await room.waitForAnswers()
        XCTAssertNil(analysis.selection)
        guard case .spots(2) = analysis.situation else { return XCTFail("two spots, none selected") }
    }

    /// The bottom line's doubts: no scale, another peak close by, few pixels. Red under: a spacing in pixels said without a word on it.
    func testASpacingNamesItsDoubt() throws {
        let measured = try FFTAnalysisTests.measured(row: 37, col: 40)
        XCTAssertNil(FFTRoomFormat.doubt(measured, width: 256, height: 256))
        XCTAssertEqual(FFTRoomFormat.doubt(measured, width: 64, height: 512), FFTRoomFormat.accuracyNote(width: 64, height: 512))
        let plant = FFTAnalysisTests.plant()
        let bare = CalibratedImage(width: plant.width, height: plant.height, pixels: plant.pixels, x: nil, y: nil, fileName: "plant", source: "", voltage: nil)
        let pixels = try SpotMeasurement.measure(bare.micrograph, crop: FFTAnalysisTests.regionA, clickRow: 37, clickColumn: 40)
        XCTAssertEqual(FFTRoomFormat.doubt(pixels, width: 256, height: 256), "The image has no scale, so this is in pixels.")
    }
}
