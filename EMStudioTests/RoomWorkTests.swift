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
import ImagoFilters
import ShellEDXModel
import SpectroEDX
import SpectroEELS
import TEMCore
import TEMSession
@testable import EMStudio

nonisolated final class RoomWorkTests: XCTestCase {

    /// The record as a reopened file reads it.
    private func reread<T: Codable>(_ work: T) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONEncoder().encode(work))
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("RoomWorkTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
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

    /// Spots marked on one picture of a file are not another's: with another frame shown, at the close or at the reopening, only the
    /// settings stand. Mutation: the spots of frame 1 measured on frame 6.
    @MainActor func testSpotsStayWithTheirPicture() async throws {
        let fft = FFTAnalysis()
        fft.setRegion(FFTAnalysisTests.regionA, committed: true)
        fft.show(FFTAnalysisTests.plant(), contentVersion: 1)
        fft.setMask(radius: 6, edge: 2)
        try await waitUntil("the transform") { fft.isSpectrumCurrent }   // a click before it is ignored
        fft.measureSpot(row: 37, col: 40)
        try await waitUntil("the spot") { fft.spots.first?.measured != nil }
        let work = try XCTUnwrap(fft.work(on: 1))
        XCTAssertEqual(work.spots?.count, 1)
        let elsewhere = try XCTUnwrap(fft.work(on: 2))
        XCTAssertNil(elsewhere.spots)
        XCTAssertEqual(elsewhere.maskRadius, 6)

        let again = FFTAnalysis()
        again.restore(work, on: 1)
        XCTAssertEqual(again.work(on: 1), work)
        XCTAssertEqual(again.work(on: 2), elsewhere)
        again.show(FFTAnalysisTests.plant(), contentVersion: 2)
        XCTAssertTrue(again.spots.isEmpty)
        XCTAssertEqual(again.maskRadius, 6)
        // The room still shows page 1 when page 2 and its work come back. Mutation: set at once, and dropped as page 2 is shown.
        let onScreen = FFTAnalysis()
        onScreen.show(FFTAnalysisTests.plant(), contentVersion: 1)
        onScreen.restore(work, on: 2)
        XCTAssertTrue(onScreen.spots.isEmpty)
        XCTAssertEqual(onScreen.work(on: 2), work)
        onScreen.show(FFTAnalysisTests.plant(), contentVersion: 2)
        XCTAssertEqual(onScreen.spots.count, 1)
        XCTAssertEqual(onScreen.work(on: 2), work)
        // Start Over before the room ever showed the file leaves nothing.
        let unseen = FFTAnalysis()
        unseen.restore(FFTSavedWork())
        XCTAssertNil(unseen.work)
    }

    /// A region, two spots, the mask, a filter run and the view chosen come back: the same bins measured to the same d, the run made
    /// again, the same view. Mutation: a spot's bin or mask flag dropped; the filter not run again; its landing changing the view.
    @MainActor func testTheFFTRoomComesBack() async throws {
        let image = FFTAnalysisTests.plant()
        let fft = FFTAnalysis()
        fft.setRegion(FFTAnalysisTests.regionA, committed: true)
        fft.show(image, contentVersion: 1)
        try await waitUntil("the transform") { fft.isSpectrumCurrent }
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
        XCTAssertEqual(again.spotCount, 2, "and counted")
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

    /// Work on the whole image comes back as work on a region does. Mutation: the transform not asked for before the spots, which then go.
    @MainActor func testWorkOnTheWholeImageComesBack() async throws {
        let image = FFTAnalysisTests.plant(width: 128, height: 128)
        let fft = FFTAnalysis()
        fft.show(image, contentVersion: 1)
        try await waitUntil("the transform") { fft.isSpectrumCurrent }
        fft.measureSpot(row: 74, col: 80)
        try await waitUntil("the spot") { fft.spots.allSatisfy { if case .measuring = $0.outcome { false } else { true } } }
        fft.runFilter()
        try await waitUntil("the filter") { fft.filtered != nil }
        let work = try reread(XCTUnwrap(fft.work))
        let again = FFTAnalysis()
        again.findsSpotsOnOpen = true
        again.restore(work)
        again.show(image, contentVersion: 1)
        XCTAssertEqual(again.spots.map(\.number), [1])
        XCTAssertTrue(again.isFiltering)
        try await waitUntil("the filter again") { again.filtered != nil }
        XCTAssertEqual(again.work, work)
    }

    /// A filter run that took long waits for Filter, with its parameters in place. Mutation: started again as the file opens.
    @MainActor func testALongFilterRunWaits() async throws {
        let image = FFTAnalysisTests.plant()
        let fft = FFTAnalysis()
        fft.setRegion(FFTAnalysisTests.regionA, committed: true)
        fft.show(image, contentVersion: 1)
        var parameters = fft.filterParameters
        parameters.cycles -= 1   // the default is the most the filter takes
        fft.setFilterParameters(parameters)
        fft.runFilter()
        try await waitUntil("the filter") { fft.filtered != nil }
        var work = try XCTUnwrap(fft.work)
        XCTAssertNotNil(work.filterSeconds)
        work.filterSeconds = 60
        let again = FFTAnalysis()
        again.restore(work)
        again.show(image, contentVersion: 1)
        XCTAssertFalse(again.isFiltering)
        XCTAssertNil(again.filtered)
        XCTAssertEqual(again.sourceView, .original)
        XCTAssertEqual(again.filterParameters, parameters)
        XCTAssertEqual(again.work?.isFiltered, false)

        // A run left after 5 s was kept as short; made again and still going after 60 s, it is long from then on. Mutation: never learnt, so
        // every opening starts it.
        XCTAssertEqual(FFTSavedWork.filterSeconds(took: 60, isMadeAgain: true, before: 5), 60)
        XCTAssertEqual(FFTSavedWork.filterSeconds(took: 4, isMadeAgain: true, before: 5), 5)
        XCTAssertEqual(FFTSavedWork.filterSeconds(took: 4, isMadeAgain: false, before: 5), 4)
    }

    /// Start Over from another room, with a filter run and the region on show, leaves nothing for the room to bring back. Mutations: what the
    /// room was left with made again; the pane still on a region there is none of.
    @MainActor func testStartOverClearsAnFFTRoomLeft() async throws {
        let image = FFTAnalysisTests.plant()
        let fft = FFTAnalysis()
        fft.setRegion(FFTAnalysisTests.regionA, committed: true)
        fft.show(image, contentVersion: 1)
        fft.runFilter()
        try await waitUntil("the filter") { fft.filtered != nil }
        fft.release()
        fft.restore(FFTSavedWork())
        XCTAssertNil(fft.work)
        fft.show(image, contentVersion: 1)
        XCTAssertNil(fft.work)
        XCTAssertFalse(fft.isFiltering)

        fft.setRegion(FFTAnalysisTests.regionA, committed: true)
        fft.setSourceView(.region)
        fft.restore(FFTSavedWork())
        XCTAssertEqual(fft.sourceView, .original)
        XCTAssertNil(fft.work)
    }

    /// Strain maps wait for their two spots, and the component shown stays. Mutation: the run asked before the spots are measured, which
    /// refuses it.
    @MainActor func testStrainMapsComeBack() async throws {
        let image = FFTAnalysisTests.plant()
        let fft = FFTAnalysis()
        fft.setRegion(FFTAnalysisTests.regionA, committed: true)
        fft.show(image, contentVersion: 1)
        try await waitUntil("the transform") { fft.isSpectrumCurrent }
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
        XCTAssertEqual(fft.work?.view, FFTAnalysis.SourceView.original.rawValue, "and so was the view of it")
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
        let truth = try CrystalOrientation(zoneAxis: SIMD3(0, 0, 1), inPlaneAngle: 0.2, cell: al.structure.cell)
        // Its beam off the middle, so Index refines the centre too.
        let image = try DiffractionIndexTests.planted(truth, crystal: al, off: SIMD2(1.4, -0.8))
        let analysis = DiffractionAnalysis()
        analysis.bind(image)
        analysis.typedDeltaQ = DiffractionIndexTests.deltaQ
        analysis.setCrystal(.preset(al))
        await analysis.index(image: image)?.value
        let found = try XCTUnwrap(analysis.indexOutcome?.orientation)
        let work = try reread(XCTUnwrap(analysis.work))
        XCTAssertEqual(work.centre?.source, .spots)

        let again = DiffractionAnalysis()
        await again.restore(work, on: image).value
        XCTAssertEqual(again.crystal.name, "Al")
        XCTAssertEqual(again.spots.count, analysis.spots.count)
        XCTAssertEqual(again.centre, analysis.centre)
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

        // A spot taken off since: the answer was to other spots, so it is not made again unasked.
        analysis.remove(try XCTUnwrap(analysis.spots.last?.id))
        XCTAssertTrue(analysis.indexSpotsChanged)
        XCTAssertEqual(analysis.work?.isIndexed, false)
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

    // MARK: EELS

    private static let plantedEELSFile = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures/eels-planted.dm4")

    @MainActor private func plantedEELS() throws -> LoadedEELS {
        LoadedEELS(fileName: "kept.dm4", image: try EELSRoomTests.image(), beamEnergyKeV: 200, convergenceMrad: 0, collectionMrad: 10,
                   origin: "planted", coreLoss: try EELSControlsTests.core(), coreLossOrigin: "planted core")
    }

    /// A spectrum image only opened, and mapped as every file is, is no work; nor is a region drawn and removed. Mutation: the thickness
    /// map or the running numbers counted as work.
    @MainActor func testASpectrumImageOnlyLookedAtIsNoWork() async throws {
        let eels = EELSSession()
        XCTAssertNil(eels.work)
        await eels.bind(try plantedEELS()).value
        await eels.settled()
        XCTAssertNotNil(eels.map)
        XCTAssertNil(eels.work)
        let pin = try XCTUnwrap(eels.drawRegion(.rectangle(PixelRect(x0: 0, y0: 0, x1: 1, y1: 1))))
        XCTAssertNotNil(eels.work)
        eels.removePin(pin.id)
        XCTAssertNil(eels.work)
    }

    /// The choices, edges, a moved window, a reference, regions and a line come back, and Align, Deconvolve and Fit run again to the same
    /// numbers. Mutation: a stage left out of `ran`; the fit asked before the aligned core loss; a region's number issued twice.
    @MainActor func testTheEELSRoomComesBack() async throws {
        let eels = EELSSession()
        await eels.bind(try plantedEELS()).value
        eels.setThreshold(.fixed(2.5))
        eels.setMeanFreePath(.given(nanometres: 110))
        await eels.settled()   // the map is made again: Run is off meanwhile
        eels.setConvolveLowLoss(false)
        for (edge, _) in EELSControlsTests.amounts { eels.toggleEdge(edge) }
        eels.setFitOnly("C", true)
        var windows = eels.windows(for: .oxygenK)
        windows.signal = windows.signal.lowerBound...(windows.signal.upperBound - 5)
        eels.setWindows(windows, for: .oxygenK)
        eels.setDeconvolution(.fourierLog)
        eels.drawRegion(.rectangle(PixelRect(x0: 0, y0: 0, x1: 1, y1: 1)))
        let removed = try XCTUnwrap(eels.drawRegion(.rectangle(PixelRect(x0: 1, y0: 0, x1: 2, y1: 1))))
        eels.removePin(removed.id)
        eels.drawLine(from: PixelPoint(x: 0, y: 0), to: PixelPoint(x: 2, y: 1))
        await eels.run().value
        await eels.settled()
        XCTAssertNotNil(eels.model, eels.failure ?? eels.fitRefusal ?? "no fit")
        let work = try reread(XCTUnwrap(eels.work))
        XCTAssertEqual(Set(work.ran.keys), ["align", "deconvolve", "fit"])

        let again = EELSSession()
        await again.bind(try plantedEELS()).value
        await again.restore(work).value
        await again.settled()
        XCTAssertEqual(again.stages.map(\.state), eels.stages.map(\.state))
        XCTAssertEqual(again.regionRows, eels.regionRows)
        XCTAssertEqual(again.pinRows, eels.pinRows)
        XCTAssertEqual(again.modelTiles.map { $0.values.map { $0.isNaN ? nil : $0 } }, eels.modelTiles.map { $0.values.map { $0.isNaN ? nil : $0 } })
        XCTAssertEqual(again.drawRegion(.rectangle(PixelRect(x0: 1, y0: 1, x1: 2, y1: 2)))?.name, "Region 3")
        // Its own record is the one it came from, but for the seconds this run took and the region just drawn.
        again.removePin(try XCTUnwrap(again.selectedPinID))
        again.selectPin(work.selectedRegion)
        var kept = try XCTUnwrap(again.work)
        kept.ran = work.ran; kept.issued = work.issued; kept.selectedRegion = work.selectedRegion
        XCTAssertEqual(kept, work)
    }

    /// A fit that took minutes waits for Run, with everything it needs in place; the quick alignment before it runs. Mutation: the limit
    /// taken per stage or not at all, so opening a file starts minutes of work.
    @MainActor func testALongFitWaitsForRun() async throws {
        let eels = EELSSession()
        await eels.bind(try plantedEELS()).value
        eels.setConvolveLowLoss(false)
        for (edge, _) in EELSControlsTests.amounts { eels.toggleEdge(edge) }
        await eels.run().value
        var work = try XCTUnwrap(eels.work)
        work.ran = ["align": 6, "fit": 6]
        let again = EELSSession()
        await again.bind(try plantedEELS()).value
        await again.restore(work).value
        XCTAssertEqual(again.alignState, .current)
        XCTAssertNil(again.model)
        XCTAssertTrue(again.canRun)
        XCTAssertEqual(again.work?.ran.keys.sorted(), ["align"])
    }

    /// Closed while its stages are on their way back, the room still says they had run; stopped by the person, it does not. Mutation: the
    /// record taken from what has landed so far, so a file opened and closed at once loses its fit.
    @MainActor func testTheEELSWorkIsWholeWhileItComesBack() async throws {
        let eels = EELSSession()
        await eels.bind(try plantedEELS()).value
        eels.setConvolveLowLoss(false)
        for (edge, _) in EELSControlsTests.amounts { eels.toggleEdge(edge) }
        await eels.run().value
        let work = try XCTUnwrap(eels.work)
        XCTAssertEqual(Set(work.ran.keys), ["align", "fit"])

        let closed = EELSSession()
        var left: EELSSavedWork?
        closed.onWillReplace = { [unowned closed] in left = closed.work }
        await closed.bind(try plantedEELS()).value
        closed.onAlignStarted = { [unowned closed] in closed.close() }
        await closed.restore(work).value
        XCTAssertEqual(left, work)
        XCTAssertNil(closed.work)

        let stopped = EELSSession()
        await stopped.bind(try plantedEELS()).value
        stopped.onAlignStarted = { [unowned stopped] in stopped.stop() }
        await stopped.restore(work).value
        XCTAssertEqual(stopped.work?.ran, [:])
        XCTAssertEqual(stopped.work?.edges, work.edges)
    }

    /// A record read after the person's first change fills in what they have not touched, and starts nothing. Mutation: the record dropped, or
    /// set over their change.
    @MainActor func testALateEELSRecordIsFilledIn() async throws {
        let eels = EELSSession()
        await eels.bind(try plantedEELS()).value
        eels.setMeanFreePath(.given(nanometres: 110))
        eels.setConvolveLowLoss(false)
        for (edge, _) in EELSControlsTests.amounts { eels.toggleEdge(edge) }
        eels.drawRegion(.rectangle(PixelRect(x0: 0, y0: 0, x1: 1, y1: 1)))
        var saved = try XCTUnwrap(eels.work)
        saved.ran = ["align": 1, "fit": 1]

        let late = EELSSession()
        await late.bind(try plantedEELS()).value
        late.setMeanFreePath(.given(nanometres: 90))
        await late.complete(from: saved).value
        XCTAssertEqual(late.meanFreePath, .given(nanometres: 90))
        XCTAssertFalse(late.convolveLowLoss)
        XCTAssertEqual(late.work?.edges, saved.edges)
        XCTAssertEqual(late.work?.regions, saved.regions)
        XCTAssertEqual(late.alignState, .notRun)
        XCTAssertNil(late.model)
    }

    /// The window keeps an EELS file's work when it closes and gives it back when it opens; another file starts with the defaults, and
    /// Start Over leaves nothing, on an aligned file too. Mutation: a hook called after the room is emptied, which removes the record.
    @MainActor func testAnEELSFileReopensWithItsWork() async throws {
        let folder = try temporaryFolder()
        let url = folder.appendingPathComponent("kept.dm4")
        try FileManager.default.copyItem(at: Self.plantedEELSFile, to: url)
        let store = WorkStore(folder: folder.appendingPathComponent("Work"))
        let first = AppState(workStore: store)
        await first.eels.open(url: url).value
        first.eels.setMeanFreePath(.given(nanometres: 90))
        await first.eels.align()?.value
        XCTAssertEqual(first.eels.alignState, .current, first.eels.failure ?? "not aligned")
        // Not waited for the record: Align can land before it is open (it does on iPad), and the work is kept either way. The test below
        // forces that order.
        first.eels.close()
        XCTAssertNil(first.eels.work)

        let second = AppState(workStore: store)
        await second.eels.open(url: url).value
        // The planted file's five channels are too few for a thickness map, before Align and after it.
        try await waitUntil("the work is back") { second.eels.alignState == .current && second.work.restoring.isEmpty }
        XCTAssertEqual(second.eels.meanFreePath, .given(nanometres: 90))
        await second.eels.startOver().value
        XCTAssertNil(second.eels.work)
        XCTAssertEqual(second.eels.alignState, .notRun)
        second.eels.close()

        let third = AppState(workStore: store)
        await third.eels.open(url: url).value
        try await waitUntil("the record looked for") { third.work.restoring.isEmpty }
        XCTAssertNil(third.eels.work)
    }

    /// A file closed in the turn it opened in, before anything could be read of its record, keeps what was done on it, and a second such
    /// visit adds to the first. Red before: closed that early, or another file opened in its place, the work was gone without a word, and
    /// `testAnEELSFileReopensWithItsWork` failed whenever the first Align had landed before the record was read.
    @MainActor func testAnEELSFileClosedAtOnceKeepsItsWork() async throws {
        let folder = try temporaryFolder()
        let url = folder.appendingPathComponent("kept.dm4")
        try FileManager.default.copyItem(at: Self.plantedEELSFile, to: url)
        let store = WorkStore(folder: folder.appendingPathComponent("Work"))
        let first = AppState(workStore: store)
        first.eels.bind(try EELSOpening.open(url: url), from: url)
        first.eels.setMeanFreePath(.given(nanometres: 90))
        first.eels.close()

        let second = AppState(workStore: store)
        second.eels.bind(try EELSOpening.open(url: url), from: url)
        second.eels.setBeamEnergy(123)
        second.eels.bind(try EELSOpening.open(url: Self.plantedEELSFile), from: nil)   // another document in its place

        let third = AppState(workStore: store)
        await third.eels.open(url: url).value
        try await waitUntil("the work is back") { third.eels.work != nil && third.work.restoring.isEmpty }
        XCTAssertEqual(third.eels.meanFreePath, .given(nanometres: 90))
        XCTAssertEqual(third.eels.work?.beamEnergyKeV, 123)
    }

    /// Edges, regions or references on both sides are not joined: one side would be gone unseen. Mutations: each part of the guard left out.
    @MainActor func testEELSWorkIsJoinedOnlyWhereNothingGoes() {
        var own = EELSSavedWork(), saved = EELSSavedWork()
        own.beamEnergyKeV = 200; own.ran = ["align": 1]
        saved.beamEnergyKeV = 300; saved.convergenceMrad = 10
        saved.edges = [EELSSavedWork.Edge(CoreLossEdge(element: "Ti", subshell: "L3", onsetEV: 456))]
        let both = own.joined(with: saved)
        XCTAssertEqual(both?.beamEnergyKeV, 200)
        XCTAssertEqual(both?.convergenceMrad, 10)
        XCTAssertEqual(both?.edges, saved.edges)
        XCTAssertEqual(both?.ran, [:])
        var edges = own, regions = own, references = own
        edges.edges = [EELSSavedWork.Edge(CoreLossEdge(element: "O", subshell: "K", onsetEV: 532))]
        let line = EDXLine(name: "Line 1", number: 1, from: PixelPoint(x: 0, y: 0), to: PixelPoint(x: 1, y: 1))
        regions.lines = [EELSSavedWork.Line(line)]
        references.references = [EELSReference(name: "Si", origin: .imported("silicon.msa"), curve: EELSPlotCurve(origin: 0, step: 1, counts: [1]))]
        for work in [edges, regions, references] {
            XCTAssertNil(work.joined(with: work))
            XCTAssertNotNil(own.joined(with: work))
        }
        XCTAssertNil(edges.joined(with: saved))
        XCTAssertNotNil(regions.joined(with: saved))
    }

    // MARK: EDS

    /// A window with the spectrum at `url` in its EDS room, its kept work back, the SEM additions made as the window makes them.
    @MainActor private func edsWindow(_ url: URL, _ store: WorkStore) async throws -> AppState {
        let state = AppState(launch: LaunchOptions(arguments: []), workStore: store)
        await state.edx.open(url: url).value
        await state.addSEMToEDS()
        await state.edx.settled()
        XCTAssertTrue(state.work.restoring.isEmpty)
        return state
    }

    /// A spectrum opened by the room's own Open button comes back with its elements and Quantify; only looked at it leaves no record, and
    /// Start Over opens it as new. Mutations: Auto ID's picks kept as work; the record looked for only by the app's Open.
    @MainActor func testTheEDSRoomComesBack() async throws {
        let folder = try temporaryFolder(), store = WorkStore(folder: folder.appendingPathComponent("Work"))
        let url = folder.appendingPathComponent("spectrum.msa")
        try FileManager.default.copyItem(at: try DemoDocuments.spectrumFile(), to: url)
        let first = try await edsWindow(url, store)
        XCTAssertNil(first.edsWork)
        XCTAssertFalse(first.work.hasWork(.eds))
        first.edx.toggle("Cu")
        await first.edx.quantify()?.value
        await first.edx.settled()
        let work = try reread(EDSSavedWork(room: try XCTUnwrap(first.edsWork), hasFileElements: false))
        first.edx.close()

        let second = try await edsWindow(url, store)
        XCTAssertEqual(second.edsWork, work.room)
        XCTAssertTrue(second.edx.picks.contains { $0.symbol == "Cu" })
        XCTAssertNotNil(second.edx.fit)
        second.navigation.workspaceArea = .edx
        XCTAssertTrue(second.canStartOver)
        second.requestStartOver()
        second.startOver(try XCTUnwrap(second.startOverRequest))
        await second.edx.settled()
        XCTAssertNil(second.edsWork)
        XCTAssertFalse(second.canStartOver)
        second.edx.close()

        let third = try await edsWindow(url, store)
        XCTAssertNil(third.edsWork)
        XCTAssertFalse(third.edx.picks.contains { $0.symbol == "Cu" })
    }

    /// The work given back is what the status line says last, and the steps the room makes again do not count as work to lose: Quit asks only
    /// once something else is done. Red before: "Opened …" took the line's place, and Quit asked while the fit was checked. Mutations: any busy room taken
    /// for one that returns; the room's own line said over it.
    @MainActor func testEDSWorkComingBackIsNothingToLose() async throws {
        let folder = try temporaryFolder(), store = WorkStore(folder: folder.appendingPathComponent("Work"))
        let url = folder.appendingPathComponent("spectrum.msa")
        try FileManager.default.copyItem(at: try DemoDocuments.spectrumFile(), to: url)
        let first = try await edsWindow(url, store)
        first.edx.toggle("Cu")
        await first.edx.quantify()?.value
        await first.edx.settled()
        first.edx.close()

        let second = AppState(launch: LaunchOptions(arguments: []), workStore: store)
        await second.edx.open(url: url).value
        try await waitUntil("the work is back") { second.edsReturned != nil }
        XCTAssertEqual(second.statusText, "Restored the work on spectrum.msa")
        // Every step of the way back, the last ones after the record's own restore has ended.
        try await waitUntil("the steps made again") {
            XCTAssertNil(second.quitQuestion)
            return !second.edx.isBusy && second.work.restoring.isEmpty
        }
        XCTAssertNotNil(second.edx.fit)
        try await waitUntil("the return is over") { !second.isEDSReturning }
        // The same Quantify again, by the person now: nothing in the work tells it apart.
        let fit = second.edx.quantify()
        XCTAssertTrue(try XCTUnwrap(second.quitQuestion).contains("still working"))
        await fit?.value
        await second.edx.settled()
    }

    /// A step the work that came back does not ask for is the person's, though a fit or a map that is not done is not in the room's work yet: Quit
    /// asks while it runs. Red before (within #1532): the work was equal to what came back, so a slow fit went without a question.
    /// Mutation: the work alone compared.
    @MainActor func testAStepStartedWhileEDSWorkComesBackIsAskedFor() async throws {
        let folder = try temporaryFolder(), store = WorkStore(folder: folder.appendingPathComponent("Work"))
        let url = folder.appendingPathComponent("spectrum.msa")
        try FileManager.default.copyItem(at: try DemoDocuments.spectrumFile(), to: url)
        let first = try await edsWindow(url, store)
        first.edx.toggle("Cu")
        let steps = try XCTUnwrap(EDSSavedWork(room: try XCTUnwrap(first.edsWork), hasFileElements: false).steps)
        XCTAssertFalse(steps.isQuantified || steps.hasMaps || steps.isAutoIDDue)
        first.edx.close()

        let second = try await edsWindow(url, store)
        try await waitUntil("the return is over") { !second.isEDSReturning }
        second.edsReturned = second.edx.work   // as while its last step is still being made
        XCTAssertTrue(second.isEDSReturning)
        let fit = second.edx.quantify()
        XCTAssertTrue(second.edx.isFitting)
        XCTAssertEqual(second.edx.work, second.edsReturned, "setup: a fit that is not done is not in the work")
        XCTAssertTrue(try XCTUnwrap(second.quitQuestion).contains("still working"))
        await fit?.value
        await second.edx.settled()
    }

    /// The elements an SEM file names are picked by the app: no work of the person's, and one taken out stays out when the file opens
    /// again. Mutation: the picks kept as work.
    @MainActor func testAnElementTakenOutOfAnSEMSpectrumStaysOut() async throws {
        let folder = try temporaryFolder(), store = WorkStore(folder: folder.appendingPathComponent("Work"))
        let url = folder.appendingPathComponent("sem.hspy")   // a copy: the shipped spectrum itself keeps no work
        try FileManager.default.copyItem(at: try XCTUnwrap(DemoDocuments.Shipped.semEDSSpectrum.url), to: url)
        let first = try await edsWindow(url, store)
        XCTAssertEqual(Set(first.edx.picks.map(\.symbol)), ["Al", "C", "Cu", "Mn", "Zr"])
        XCTAssertNil(first.edsWork)
        first.edx.toggle("Zr")
        first.edx.close()

        let second = try await edsWindow(url, store)
        XCTAssertEqual(Set(second.edx.picks.map(\.symbol)), ["Al", "C", "Cu", "Mn"])
        XCTAssertEqual(second.edx.intensitiesOnly, SEMEDSState.intensitiesOnlyReason)
        second.navigation.workspaceArea = .edx
        second.requestStartOver()
        second.startOver(try XCTUnwrap(second.startOverRequest))
        try await waitUntil("the file's elements") { second.edx.picks.contains { $0.symbol == "Zr" } }
        await second.edx.settled()
        XCTAssertNil(second.edsWork)
    }

    /// An element added before the app has picked the file's own does not keep those away, and is the person's work. Mutation: the file's
    /// elements left out once anything was done.
    @MainActor func testAnEarlyClickKeepsTheFilesElements() async throws {
        let folder = try temporaryFolder(), store = WorkStore(folder: folder.appendingPathComponent("Work"))
        let url = folder.appendingPathComponent("sem.hspy")
        try FileManager.default.copyItem(at: try XCTUnwrap(DemoDocuments.Shipped.semEDSSpectrum.url), to: url)
        let state = AppState(launch: LaunchOptions(arguments: []), workStore: store)
        await state.edx.open(url: url).value
        state.edx.toggle("Ag")
        await state.addSEMToEDS()
        XCTAssertTrue(Set(state.edx.picks.map(\.symbol)).isSuperset(of: ["Ag", "Al", "C", "Cu", "Mn", "Zr"]))
        XCTAssertNotNil(state.edsWork)
    }

    /// An SEM file closed after a click but before the app had picked the file's own elements shows them when it opens again. Mutation:
    /// the kept work taken as complete.
    @MainActor func testAnSEMFileClosedEarlyShowsItsElementsNextTime() async throws {
        let folder = try temporaryFolder(), store = WorkStore(folder: folder.appendingPathComponent("Work"))
        let url = folder.appendingPathComponent("sem.hspy")
        try FileManager.default.copyItem(at: try XCTUnwrap(DemoDocuments.Shipped.semEDSSpectrum.url), to: url)
        let first = AppState(launch: LaunchOptions(arguments: []), workStore: store)
        await first.edx.open(url: url).value
        await first.edsRestore?.value
        first.edx.toggle("Ag")
        first.edx.close()

        let second = try await edsWindow(url, store)
        XCTAssertTrue(Set(second.edx.picks.map(\.symbol)).isSuperset(of: ["Ag", "Al", "C", "Cu", "Mn", "Zr"]))
    }

    /// An element clicked before the kept work has been read is added to it. Mutation: the click taking the place of the kept elements.
    @MainActor func testAClickBeforeTheEDSWorkIsReadIsAddedToIt() async throws {
        let folder = try temporaryFolder(), store = WorkStore(folder: folder.appendingPathComponent("Work"))
        let url = folder.appendingPathComponent("spectrum.msa")
        try FileManager.default.copyItem(at: try DemoDocuments.spectrumFile(), to: url)
        let first = try await edsWindow(url, store)
        first.edx.toggle("Ag")
        first.edx.close()

        let second = AppState(launch: LaunchOptions(arguments: []), workStore: store)
        let toggled = second.edx.onBind
        second.edx.onBind = { [weak edx = second.edx] source in
            toggled?(source)
            edx?.toggle("Au")   // the record is still being read
        }
        await second.edx.open(url: url).value
        await second.addSEMToEDS()
        await second.edx.settled()
        XCTAssertTrue(Set(second.edx.picks.map(\.symbol)).isSuperset(of: ["Ag", "Au"]))
    }

    /// A file opened as new stays so while one of its images is open: a room that lets go of it meanwhile does not bring its kept work back.
    /// Mutation: the first image closed ended it.
    @MainActor func testAFileOpenedAsNewStaysSoWhileItIsOpen() async throws {
        let url = try XCTUnwrap(Bundle(for: RoomWorkTests.self).url(forResource: "velox-detectors", withExtension: "emd"))
        let state = AppState(launch: LaunchOptions(arguments: []), workStore: WorkStore(folder: try temporaryFolder()))
        state.freshOpens.insert(url)
        await state.open(urls: [url])?.value
        let items = state.openItems.items
        XCTAssertGreaterThan(items.count, 1)
        for item in items {
            XCTAssertTrue(state.freshOpens.contains(url))
            state.openItems.close(item.id)
        }
        XCTAssertFalse(state.freshOpens.contains(url))
    }

    /// The same for a file reached through a linked folder: its images and the list of files opened as new name it by one address. Red before:
    /// the first image closed ended it.
    @MainActor func testAFileOpenedAsNewThroughALinkStaysSo() async throws {
        let source = try XCTUnwrap(Bundle(for: RoomWorkTests.self).url(forResource: "velox-detectors", withExtension: "emd"))
        let folder = try temporaryFolder(), real = folder.appendingPathComponent("real"), link = folder.appendingPathComponent("link")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let url = real.appendingPathComponent("detectors.emd"), linked = link.appendingPathComponent("detectors.emd")
        try FileManager.default.copyItem(at: source, to: url)
        let state = AppState(launch: LaunchOptions(arguments: []), workStore: WorkStore(folder: folder.appendingPathComponent("Work")))
        state.freshOpens.insert(linked)
        await state.open(urls: [linked])?.value
        // A room that holds the file by its other address lets go of it: an image of it is still open.
        state.letGoOfFresh(url)
        XCTAssertTrue(state.freshOpens.contains(linked))
        for item in state.openItems.items { state.openItems.close(item.id) }
        XCTAssertFalse(state.freshOpens.contains(linked))
    }

    // MARK: The demos

    /// A demo opens the same way each time, whatever was done on it: shipped, written to the temporary folder, or made in memory. Red before:
    /// the spot pattern came back with the work done on it, so a reference measurement on it could start on an earlier one's.
    /// What the app sets as a demo opens (the spot pattern's crystal) is there each time. A demo takes no session file either.
    @MainActor func testADemoKeepsNoWork() async throws {
        let pattern = try XCTUnwrap(DemoDocuments.Shipped.nanowirePattern.url, "DemoData/ is not in the bundle")
        for url in [pattern, try DemoDocuments.stackFile(), DemoDocuments.latticeURL] {
            XCTAssertTrue(DemoDocuments.isAnyDemo(url), url.path)
            let store = WorkStore(folder: try temporaryFolder())
            for _ in 0..<2 {
                let state = AppState(launch: LaunchOptions(arguments: []), workStore: store)
                await state.open(urls: [url])?.value
                await state.openItems.settled()
                XCTAssertTrue(state.work.restoring.isEmpty)
                let item = try XCTUnwrap(state.openItems.selected)
                XCTAssertNil(item.work?.holder, url.path)
                item.diffractionHolder.setTilts(alphaDeg: 12, betaDeg: -3)
                XCTAssertNotNil(item.work?.holder)
                XCTAssertFalse(item.canTakeASave, url.path)
                XCTAssertFalse(SessionTailInput(item: item).canEverSave)
                state.openItems.close(item.id)
                XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.folder.path), [], url.path)
            }
        }
        for shipped in DemoDocuments.Shipped.all { XCTAssertTrue(DemoDocuments.isAnyDemo(try XCTUnwrap(shipped.url)), shipped.relativePath) }
        XCTAssertFalse(DemoDocuments.isAnyDemo(URL(fileURLWithPath: "/Users/x/DemoData/twinned_nanowire_frame.hspy")))
        let state = AppState(launch: LaunchOptions(arguments: []), workStore: WorkStore(folder: try temporaryFolder()))
        await state.edx.open(url: try DemoDocuments.spectrumFile()).value
        XCTAssertFalse(state.work.keeps(.eds))
    }

    // MARK: A file

    /// A stack closed on its third page with particle settings opens there again in a new window; Start Over opens it as new. Mutation:
    /// the work read after the item let go of its pixels; the frame shown after the work, which drops it.
    @MainActor func testAFileReopensWithItsWork() async throws {
        let folder = try temporaryFolder(), store = WorkStore(folder: folder.appendingPathComponent("Work"))
        let demo = try DemoDocuments.stackFile(), url = folder.appendingPathComponent(demo.lastPathComponent)
        try FileManager.default.copyItem(at: demo, to: url)   // a copy: the demo itself keeps no work

        func opened() async throws -> (AppState, OpenItem) {
            let state = AppState(workStore: store)
            await state.open(urls: [url])?.value
            await state.openItems.settled()
            try await waitUntil("the record read") { state.work.restoring.isEmpty }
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
        XCTAssertNil(third.work)
        XCTAssertEqual(third.frame, 0)
    }

    /// Work done on a page that cannot be read now is not put on another: it stays in the record until the person works on the page shown.
    /// Mutation: page 1 measured with the settings and regions of the lost page, and written over them.
    @MainActor func testWorkOfAPageThatCannotBeReadStaysInTheRecord() async throws {
        let state = AppState(workStore: WorkStore(folder: try temporaryFolder()))
        await state.open(urls: [try DemoDocuments.stackFile()])?.value
        await state.openItems.settled()
        try await waitUntil("the record read") { state.work.restoring.isEmpty }
        let item = try XCTUnwrap(state.openItems.selected)
        var saved = ImageWork()
        saved.frame = 99
        saved.particles = ImageWork.Particles(ParticleSettings(), showsObjects: true)
        let holder = DiffractionHolder()
        holder.setTilts(alphaDeg: 12, betaDeg: -3)
        saved.holder = holder.work
        XCTAssertNotNil(saved.holder)
        await item.restore(saved, in: state.openItems).value
        XCTAssertEqual(item.frame, 0)
        XCTAssertNil(item.particles.work)
        XCTAssertEqual(item.diffractionHolder.work, saved.holder, "the holder is no page's")
        XCTAssertEqual(item.work, saved)
        // Mutation: what a room has back answered for by the record, so clearing it did nothing.
        item.diffractionHolder.restore(nil)
        XCTAssertNil(item.work?.holder)
        item.diffractionHolder.setTilts(alphaDeg: 12, betaDeg: -3)

        item.particles.setSettings { $0.sigma = 1.5 }
        let work = try XCTUnwrap(item.work)
        XCTAssertNil(work.frame)
        XCTAssertEqual(work.particles?.sigma, 1.5)
        XCTAssertEqual(work.particles?.showsObjects, false)
        XCTAssertEqual(work.holder, saved.holder)
    }

    /// Work on its way back to page 3 while the person has gone on to page 2 waits for page 3. Mutation: never asked for again, so no
    /// room had it until the file was opened anew.
    @MainActor func testWorkWaitsForItsPage() async throws {
        let state = AppState(workStore: WorkStore(folder: try temporaryFolder()))
        await state.open(urls: [try DemoDocuments.stackFile()])?.value
        await state.openItems.settled()
        try await waitUntil("the record read") { state.work.restoring.isEmpty }
        let item = try XCTUnwrap(state.openItems.selected)
        var saved = ImageWork()
        var settings = ParticleSettings()
        settings.sigma = 1.5
        saved.frame = 2
        saved.particles = ImageWork.Particles(settings)
        item.workToRestore = saved   // as a restore leaves it whose page the person moved away from
        state.openItems.showFrame(item, to: 1)
        await item.frameShown()
        XCTAssertNil(item.particles.work)
        XCTAssertEqual(item.work, saved)
        state.openItems.showFrame(item, to: 2)
        await item.frameShown()
        XCTAssertNil(item.workToRestore)
        XCTAssertEqual(item.particles.settings.sigma, 1.5)
        XCTAssertEqual(item.work, saved)
    }
}
