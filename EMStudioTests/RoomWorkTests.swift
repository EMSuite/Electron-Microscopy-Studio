//
//  RoomWorkTests.swift
//  Each room's work goes into its kept record and comes back from it as it was (#1378). Every record is written as JSON and read again
//  on the way, as a file closed and opened does, and the restored room's own record equals the one it was restored from, so a field left
//  out of either side shows. Red before: a file reopened without its FFT, diffraction and particle work.
//

import XCTest
import DiffractoCore
import DiffractoGeometry
import DiffractoOrientation
import ImagoCore
import ImagoFFT
import TEMCore
import TEMSession
@testable import EMStudio

nonisolated final class RoomWorkTests: XCTestCase {

    /// The record as a reopened file reads it.
    private func reread<T: Codable>(_ work: T) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONEncoder().encode(work))
    }

    // MARK: FFT

    /// Nothing done is no record: a shown file, and one whose spots the room found itself. Mutation: the found spots kept, so a better
    /// finder is never heard on a file opened before.
    @MainActor func testAnFFTOnlyLookedAtIsNoWork() async throws {
        let fft = FFTAnalysis()
        fft.findsSpotsOnOpen = true
        XCTAssertNil(fft.work)
        fft.show(FFTAnalysisTests.plant(width: 128, height: 128), contentVersion: 1)
        try await waitUntil("the spots found on open") { fft.spotsWereFoundOnOpen && fft.spots.allSatisfy { $0.measured != nil } }
        XCTAssertNil(fft.work)
        fft.setInMask(fft.spots[0].id, false)
        XCTAssertEqual(fft.work?.spots?.count, fft.spots.count, "the person's choice keeps the list")
    }

    /// A region, two spots, the mask, a filter run and the view chosen come back: the same bins measured to the same d, the run made
    /// again, the same view. Mutation: a spot's bin or mask flag dropped; the filter not run again; its landing changing the view.
    @MainActor func testTheFFTRoomComesBack() async throws {
        let image = FFTAnalysisTests.plant()
        let fft = FFTAnalysis()
        fft.setRegion(FFTAnalysisTests.regionA, committed: true)
        fft.show(image, contentVersion: 1)
        fft.measureSpot(row: 37, col: 40)
        fft.measureSpot(row: 29, col: 44)
        fft.setMask(radius: 6, edge: 2)
        fft.spectrumWindowLow = 0.5
        try await waitUntil("the spots") { fft.spots.count == 2 && fft.spots.allSatisfy { $0.measured != nil } }
        fft.setInMask(fft.spots[1].id, false)
        fft.runFilter()
        try await waitUntil("the filter") { fft.filtered != nil }
        fft.setSourceView(.wiener)
        let work = try reread(XCTUnwrap(fft.work))

        let again = FFTAnalysis()
        again.findsSpotsOnOpen = true
        again.restore(work)
        XCTAssertEqual(again.work, work, "kept while the room has not shown the file yet")
        again.show(image, contentVersion: 1)
        XCTAssertEqual(again.work, work, "and while its products are made")
        try await waitUntil("the restored room") { again.filtered != nil && again.spots.count == 2 && again.spots.allSatisfy { $0.measured != nil } }
        XCTAssertEqual(again.work, work)
        XCTAssertEqual(again.region, FFTAnalysisTests.regionA)
        XCTAssertEqual(again.spots.map(\.inMask), [true, false])
        XCTAssertEqual(again.spots.map { $0.measured?.d }, fft.spots.map { $0.measured?.d })
        XCTAssertEqual(again.sourceView, .wiener)
        XCTAssertFalse(again.spotsWereFoundOnOpen, "the room did not search again")
    }

    /// Strain maps wait for their two spots, and the component shown stays. Mutation: the run asked before the spots are measured, which
    /// refuses it.
    @MainActor func testStrainMapsComeBack() async throws {
        let image = FFTAnalysisTests.plant()
        let fft = FFTAnalysis()
        fft.setRegion(FFTAnalysisTests.regionA, committed: true)
        fft.show(image, contentVersion: 1)
        fft.measureSpot(row: 37, col: 40)
        fft.measureSpot(row: 29, col: 44)
        try await waitUntil("the spots") { fft.spots.count == 2 && fft.spots.allSatisfy { $0.measured != nil } }
        fft.runStrain()
        try await waitUntil("the maps, or why not: \(fft.strainFailure ?? "")") { fft.strain != nil }
        fft.setSourceView(.rotation)
        let work = try reread(XCTUnwrap(fft.work))
        XCTAssertTrue(work.isStrained)
        let again = FFTAnalysis()
        again.restore(work)
        again.show(image, contentVersion: 1)
        XCTAssertEqual(again.work, work)
        try await waitUntil("the restored maps") { again.strain != nil }
        XCTAssertNil(again.strainFailure)
        XCTAssertEqual(again.sourceView, .rotation)
        XCTAssertEqual(again.work, work)
    }

    /// Leaving the room lets its products go; the record still says they were made, and the room makes them again when it is back.
    /// Mutation: a file closed from another room loses its filter run.
    @MainActor func testLeavingTheFFTRoomIsNotUndoingItsRuns() async throws {
        let image = FFTAnalysisTests.plant()
        let fft = FFTAnalysis()
        fft.setRegion(FFTAnalysisTests.regionA, committed: true)
        fft.show(image, contentVersion: 1)
        fft.runFilter()
        try await waitUntil("the filter") { fft.filtered != nil }
        let work = try XCTUnwrap(fft.work)
        fft.release()
        XCTAssertNil(fft.filtered)
        XCTAssertEqual(fft.work, work)
        fft.release()
        XCTAssertEqual(fft.work, work, "released twice: left, then closed")
        fft.show(image, contentVersion: 1)
        try await waitUntil("the filter again") { fft.filtered != nil }
        XCTAssertEqual(fft.sourceView, .absf)
        XCTAssertEqual(fft.work, work)
        fft.release()
        fft.show(FFTAnalysisTests.plant(width: 160), contentVersion: 2)
        XCTAssertEqual(fft.work?.isFiltered, false, "other pixels: the run was of the old ones")
    }

    /// Every spot removed is the person's list. Mutation: an empty list read as nothing done, so the room finds spots again.
    @MainActor func testSpotsRemovedStayRemoved() async throws {
        let image = FFTAnalysisTests.plant(width: 128, height: 128)
        let fft = FFTAnalysis()
        fft.findsSpotsOnOpen = true
        fft.show(image, contentVersion: 1)
        try await waitUntil("the spots found on open") { fft.spotsWereFoundOnOpen }
        fft.removeAllSpots()
        let work = try reread(XCTUnwrap(fft.work))
        let again = FFTAnalysis()
        again.findsSpotsOnOpen = true
        again.restore(work)
        again.show(image, contentVersion: 1)
        try await waitUntil("the spectrum") { again.isSpectrumCurrent }
        XCTAssertFalse(again.isFindingSpots)
        XCTAssertTrue(again.spots.isEmpty)
        XCTAssertEqual(again.work, work)
    }

    // MARK: Diffraction

    /// Mutation: the centre or k_max the room set itself taken for the person's.
    @MainActor func testAPatternOnlyLookedAtIsNoWork() async {
        let image = DemoDocuments.diffractionPattern()
        let analysis = DiffractionAnalysis()
        XCTAssertNil(analysis.work)
        analysis.bind(image)
        await analysis.findCentreOnOpen(image)?.value
        XCTAssertNil(analysis.work)
    }

    /// The scale set on a ring comes back, fitted again about the centre it had. Mutation: the calibrating family or the ring's centre
    /// dropped.
    @MainActor func testACalibrationComesBack() async throws {
        let image = DemoDocuments.diffractionPattern()
        let analysis = DiffractionAnalysis()
        analysis.bind(image)
        let family = try XCTUnwrap(analysis.standardFamilies().first { $0.name == "{111}" })
        await analysis.fitRing(image: image, inner: 29, outer: 37, calibrateOn: family.family)?.value
        await analysis.fitRing(image: image, inner: 37, outer: 42)?.value
        analysis.setKMax(1.5)
        analysis.setTolerance(percent: 2)
        analysis.pitchMM = 0.028
        let work = try reread(XCTUnwrap(analysis.work))

        let again = DiffractionAnalysis()
        let task = again.restore(work, on: image)
        XCTAssertEqual(again.work, work, "kept until it has landed")
        await task.value
        XCTAssertEqual(again.work, work)
        XCTAssertEqual(again.rings.map(\.isCalibrating), [true, false])
        XCTAssertEqual(again.calibration(for: image)?.deltaQ, analysis.calibration(for: image)?.deltaQ)
        XCTAssertEqual(again.calibratedFamily, "{111}")
        XCTAssertEqual(again.kMax, 1.5)
    }

    /// Index's answer comes back from the spots it found, and an orientation turned by hand over it. Mutation: the centre Index ran
    /// about left out, so it answers about the image's middle; the hand-turned orientation lost under Index's.
    @MainActor func testAnIndexedPatternComesBack() async throws {
        let al = try XCTUnwrap(StandardCrystals.named("Al"))
        let truth = try CrystalOrientation(zoneAxis: SIMD3(0, 1, 1), inPlaneAngle: 0.4, cell: al.structure.cell)
        let image = try DiffractionIndexTests.planted(truth, crystal: al)
        let analysis = DiffractionAnalysis()
        analysis.bind(image)
        analysis.typedDeltaQ = DiffractionIndexTests.deltaQ
        analysis.setCrystal(.preset(al))
        await analysis.index(image: image)?.value
        let found = try XCTUnwrap(analysis.indexOutcome?.orientation)
        let work = try reread(XCTUnwrap(analysis.work))
        XCTAssertNotNil(work.centre)

        let again = DiffractionAnalysis()
        await again.restore(work, on: image).value
        XCTAssertEqual(again.crystal.name, "Al")
        XCTAssertEqual(again.spots.count, analysis.spots.count)
        let orientation = try XCTUnwrap(again.indexOutcome?.orientation)
        let apart = try PatternOrientation(structure: al.structure, volts: 200_000, kMax: PatternIndexing.reach)
            .solver.angle(between: orientation, and: found, includingHalfTurn: false)
        XCTAssertLessThan(apart * 180 / .pi, 0.05, "the same answer from the same spots")
        XCTAssertEqual(again.simulation.isShown, analysis.simulation.isShown)
        XCTAssertFalse(again.isTurnedByHand)

        analysis.flip()
        let turned = try reread(XCTUnwrap(analysis.work))
        let third = DiffractionAnalysis()
        await third.restore(turned, on: image).value
        XCTAssertTrue(third.isTurnedByHand)
        XCTAssertEqual(third.simulation.indexed, analysis.simulation.indexed)
        XCTAssertNotNil(third.indexOutcome, "Index's answer is under it")
        XCTAssertEqual(third.work, turned)
    }

    /// Start Over is the pattern as it opened. Mutation: any of the room's choices left.
    @MainActor func testStartOverClearsThePattern() async throws {
        let al = try XCTUnwrap(StandardCrystals.named("Al"))
        let image = DemoDocuments.diffractionPattern()
        let analysis = DiffractionAnalysis()
        analysis.bind(image)
        analysis.setCrystal(.preset(al))
        analysis.setCentre(row: 250, column: 250)
        analysis.typedBeamKV = 300
        await analysis.fitRing(image: image, inner: 29, outer: 37)?.value
        XCTAssertNotNil(analysis.work)
        analysis.startOver(on: image)
        XCTAssertNil(analysis.work)
        XCTAssertFalse(analysis.isCrystalChosen)
        XCTAssertTrue(analysis.rings.isEmpty)
    }

    // MARK: A file

    /// A stack closed on its third page with particle settings opens there again in a new window; Start Over opens it as new. Mutation:
    /// the work read after the item let go of its pixels; the frame shown after the work, which drops it.
    @MainActor func testAFileReopensWithItsWork() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("RoomWorkTests-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let store = WorkStore(folder: folder)
        let url = try DemoDocuments.stackFile()

        func opened() async throws -> (AppState, OpenItem) {
            let state = AppState(workStore: store)
            await state.open(urls: [url])?.value
            await state.openItems.settled()
            return (state, try XCTUnwrap(state.openItems.selected))
        }
        let (first, item) = try await opened()
        XCTAssertNil(item.work)
        first.openItems.showFrame(item, to: 2)
        await item.frameShown()
        item.particles.setSettings { $0.sigma = 1.5; $0.minimumArea = 9 }
        item.diffractionHolder.setTilts(alphaDeg: 12, betaDeg: -3)
        let work = try XCTUnwrap(item.work)
        XCTAssertEqual(work.frame, 2)
        first.openItems.close(item.id)

        let (second, back) = try await opened()
        try await waitUntil("the work is back") { back.frame == 2 && back.workToRestore == nil && back.work == work }
        XCTAssertEqual(back.particles.settings.sigma, 1.5)
        XCTAssertEqual(back.diffractionHolder.settings.alphaDeg, 12)
        back.startOver()
        XCTAssertNil(back.particles.work)
        XCTAssertNil(back.diffractionHolder.work)
        second.openItems.showFrame(back, to: 0)
        await back.frameShown()
        second.openItems.close(back.id)

        let (_, third) = try await opened()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(third.work)
        XCTAssertEqual(third.frame, 0)
    }
}
