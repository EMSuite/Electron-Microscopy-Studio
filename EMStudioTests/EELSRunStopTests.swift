//
//  EELSRunStopTests.swift
//  Stop ends the EELS room's whole Run, not only the stage in flight: Run chains the stages that are not current (Align, Thickness, Deconvolve,
//  Fit), and a stage that was stopped must not hand over to the next one.
//
//  THE ROOM: the planted spectrum image of `EELSRoomTests` with the planted core loss of `EELSControlsTests` and a fixed 2.5 eV threshold, so the
//  thickness map is current after the open. With C K, N K and O K picked and Fourier-log chosen, Align, Deconvolve and Fit are pending and nothing
//  blocks the fit.
//

import XCTest
import SpectroEELS
import TEMCore
import TEMSession
import ShellEDXModel
@testable import EMStudio

nonisolated final class EELSRunStopTests: XCTestCase {

    /// Stop while Align runs ends the Run there: Deconvolve and Fit never start (their results stay nil), the stopped alignment does not land, and
    /// the room is idle with no failure. The Stop comes from Align's start (`onAlignStarted`), before its landing can take a turn on the main actor.
    /// Red under: the chain guarded only by `failure == nil`, which ran Fourier-log and then the fit after the Stop.
    @MainActor func testStopEndsTheWholeRunNotOnlyTheStageInFlight() async throws {
        let loaded = LoadedEELS(fileName: "run-stop.dm4", image: try EELSRoomTests.image(), beamEnergyKeV: 200, convergenceMrad: 0, collectionMrad: 10,
                                origin: "planted", coreLoss: try EELSControlsTests.core(), coreLossOrigin: "planted core")
        let session = EELSSession()
        await session.bind(loaded).value
        session.setThreshold(.fixed(2.5))
        await session.settled()
        XCTAssertNotNil(session.map, session.failure ?? "no map")
        session.setConvolveLowLoss(false)
        for (edge, _) in EELSControlsTests.amounts { session.toggleEdge(edge) }
        session.setDeconvolution(.fourierLog)
        XCTAssertNil(session.fitBlocker, "the fit can run")
        XCTAssertEqual(session.stages.map(\.stage), [.align, .thickness, .deconvolve, .edges, .fit])
        XCTAssertEqual(session.stages.map(\.state), [.notRun, .current, .notRun, .current, .notRun], "Align, Deconvolve and Fit are pending")
        XCTAssertTrue(session.canRun)

        // The Stop comes from Align's start, on the main actor before its landing can run. Waiting with yields let Align land first on a
        // fast runner (#556): each yield is a turn the landing can take.
        var stoppedDuringAlign = false
        session.onAlignStarted = { [unowned session] in
            guard !stoppedDuringAlign else { return }
            XCTAssertEqual(session.computingStage, .align, "Align is in flight")
            stoppedDuringAlign = true
            session.stop()
        }
        let run = session.run()
        await run.value
        XCTAssertTrue(stoppedDuringAlign, "Align started")
        await session.settled()

        XCTAssertNil(session.deconvolution, "Deconvolve started after the Stop")
        XCTAssertNil(session.model, "Fit started after the Stop")
        XCTAssertNil(session.alignment, "the stopped alignment does not land")
        XCTAssertFalse(session.isComputing)
        XCTAssertNil(session.failure)
        XCTAssertEqual(session.stages.map(\.state), [.notRun, .current, .notRun, .current, .notRun], "the pending stages are still pending")
    }

    /// Run fits once it knows where the core loss is empty, however slow that search is: the edge on the empty stretch is left out, not fitted
    /// on nothing. Red under: the fit begun while the search for the empty stretches was still going.
    @MainActor func testRunWaitsForTheEmptyStretchesBeforeTheFit() async throws {
        let nx = EELSRoomTests.nx, ny = EELSRoomTests.ny, channels = 400
        var counts = [Double](repeating: 0, count: nx * ny * channels)
        for p in 0..<(nx * ny) { for c in 0..<250 { counts[p * channels + c] = 500 * pow((600 + Double(c)) / 600, -3) } }   // nothing from 850 eV on
        let core = try CoreLossSpectrumImage(nx: nx, ny: ny, channels: channels, counts: counts, energyOffsetEV: 600, energyScaleEV: 1)
        let session = EELSSession()
        session.beforeDeadStretchesLand = { try? await Task.sleep(for: .seconds(2)) }
        await session.bind(LoadedEELS(fileName: "dead.dm4", image: try EELSRoomTests.image(), beamEnergyKeV: 200, convergenceMrad: 0,
                                      collectionMrad: 10, origin: "planted", coreLoss: core, coreLossOrigin: "planted core")).value
        session.setThreshold(.fixed(2.5))
        try await waitUntil("the thickness map") { !session.isComputing }   // not `settled()`, which waits for the search as well
        session.setConvolveLowLoss(false)
        session.toggleEdge(.copperL3); session.toggleEdge(.ironL3)
        await session.run().value
        XCTAssertNotNil(session.alignment, session.failure ?? "no alignment")
        XCTAssertEqual(session.refusals.map { EELSFitCompute.title($0.edge) }, ["Cu L3"])
        XCTAssertEqual(session.model?.edges.count, 1, session.failure ?? session.fitRefusal ?? "no fit")
    }
}
