//
//  STEMDocumentTests.swift
//  The STEM run of a Simulation document as both apps start it (`STEMDocument`), and what the iPad's bottom line says at each point of it:
//  before, while the first positions land, between two vibrations, stopped, finished, and after a setting changed. Small runs on the CPU
//  or the GPU, whichever the Mac takes; every number in the words is read from the run itself.
//

import XCTest
import DiffractoCore
import ImagoCore
import TEMBase
import TEMCore
import TEMSession

nonisolated final class STEMDocumentTests: XCTestCase {

    /// Si [1 1 0], 0.5 nm, a 20 mrad probe at 1.4 Å steps, rings to 50 mrad.
    @MainActor private func document(vibrations: Int? = nil) -> STEMDocument {
        let document = STEMDocument(analysis: DiffractionAnalysis(), multislice: SimulationModel(), stem: STEMModel(stopGrace: .seconds(60)))
        document.analysis.setCrystal(.phase(PhaseCrystal(id: "mp-149", name: "Si", structure: CrystalPresets.silicon)))
        document.analysis.setZoneAxis(SIMD3(1, 1, 0))
        document.analysis.typedBeamKV = 200
        document.multislice.setThickness(nm: 0.5)
        if let vibrations { document.multislice.setThermal(HRTEMThermal(sigmas: [14: 0.1], configurations: vibrations)) }
        document.stem.changeSettings {
            $0.semiangleMrad = 20
            $0.scanStepAngstrom = 1.4
            $0.collectMrad = 50
            $0.defocusNM = 0
        }
        document.stem.setDetector(.abf)
        return document
    }

    /// Waits until the run has begun, with an end: another document's run would keep it from beginning at all.
    @MainActor private func started(_ document: STEMDocument) async {
        for _ in 0 ..< 1000 where !document.stem.isRunning { await Task.yield() }
        XCTAssertTrue(document.stem.isRunning)
    }

    /// Mutation: a document without a crystal or a beam energy offering a button that does nothing.
    @MainActor func testWhatIsMissingIsSaidBeforeARun() async throws {
        let empty = STEMDocument(analysis: DiffractionAnalysis(), multislice: SimulationModel(), stem: STEMModel())
        XCTAssertEqual(empty.report(), STEMReport(status: .empty, title: "No image yet", detail: "Add a phase to simulate.", verb: .compute,
                                                  verbRefusal: "Add a phase to simulate."))
        let document = document()
        document.analysis.typedBeamKV = nil
        var report = document.report()
        XCTAssertEqual(report.verb, .compute)
        XCTAssertEqual(report.verbRefusal, "Type the beam energy to simulate.")
        XCTAssertEqual(report.detail, "Type the beam energy to simulate.")

        document.analysis.typedBeamKV = 200
        report = document.report()
        XCTAssertNil(report.verbRefusal)
        let count = try STEMImage.positionCount(document.run().get().built, settings: document.stem.settings, volts: 200_000)
        XCTAssertEqual(report, STEMReport(status: .empty, title: "Set the ring, then compute",
                                          detail: "\(count) beam positions, atoms at rest.", verb: .compute))
        XCTAssertNil(document.picture(name: "Si"), "no run, no picture")
        XCTAssertEqual(document.plate, "No image yet")
    }

    /// The whole way: the first positions with their doubt, Stop, Continue, the vibrations counted, the result. Mutation: a picture without
    /// all its positions said to be a result; Continue starting again; "not finished" left out.
    @MainActor func testTheWordsFollowTheRun() async throws {
        let document = document(vibrations: 2)
        XCTAssertEqual(document.report().detail?.hasSuffix("beam positions, 2 vibrations."), true)
        // Each round of positions lands by itself, and one round is not all of them: Stop finds the first vibration unfinished.
        var landed: [(report: STEMReport, plate: String, done: Int)] = []
        let first = Task {
            await document.simulate(slice: .zero) {
                landed.append((document.report(), document.plate, document.stem.scan?.completedPositions ?? 0))
                if document.stem.scan?.isEmpty == false { document.stem.stop() }
            }
        }
        await first.value
        let preparing = try XCTUnwrap(landed.first)
        XCTAssertEqual(preparing.report, STEMReport(status: .working(nil), title: "Preparing the crystal", verb: .stop))
        let scan = try XCTUnwrap(document.stem.scan)
        XCTAssertEqual(scan.completedConfigurations, 0)
        XCTAssertFalse(scan.isEmpty)
        let going = try XCTUnwrap(landed.first { $0.done > 0 })
        XCTAssertEqual(going.report.title, "ABF, \(going.done) of \(scan.positionCount) positions")
        XCTAssertEqual(going.report.detail, STEMReport.coarseBrightness)
        XCTAssertEqual(going.report.verb, .stop)
        XCTAssertEqual(going.plate, "ABF, \(UnitDisplay.number(scan.thicknessNM, digits: 3)) nm, not finished")

        XCTAssertEqual(document.report(), STEMReport(status: .empty, title: "Stopped at \(scan.completedPositions) of \(scan.positionCount) positions",
                                                     detail: STEMReport.coarseBrightness, verb: .resume))
        let picture = try XCTUnwrap(document.picture(name: "Si"))
        XCTAssertTrue(STEMImage.isUnfinished(picture))

        landed = []
        await document.simulate { landed.append((document.report(), document.plate, document.stem.scan?.completedPositions ?? 0)) }
        XCTAssertTrue(landed.allSatisfy { !$0.report.title.hasPrefix("Preparing") }, "Continue goes on with the run held")
        let finished = try XCTUnwrap(document.stem.scan)
        XCTAssertTrue(finished.isComplete)
        // The image drawn is the unit repeated: its darkest and brightest pixels are the unit's.
        let pixels = try XCTUnwrap(document.picture(name: "Si")).pixels.map(Double.init)
        let low = UnitDisplay.number(try XCTUnwrap(pixels.min()) * 100, digits: 3), high = UnitDisplay.number(try XCTUnwrap(pixels.max()) * 100, digits: 3)
        XCTAssertEqual(document.report(), STEMReport(status: .result, title: "ABF, 10 to 20 mrad", detail: "\(low) % to \(high) % of the beam."))
        XCTAssertFalse(document.plate.contains("not finished"))
    }

    /// A run stopped after a whole vibration counts vibrations. Mutation: positions counted once every one has a value.
    @MainActor func testAfterTheFirstVibrationTheVibrationsAreCounted() async throws {
        let document = document(vibrations: 3)
        await document.simulate(slice: .zero) { if document.stem.scan?.completedConfigurations == 1 { document.stem.stop() } }
        let scan = try XCTUnwrap(document.stem.scan)
        XCTAssertEqual(scan.completedConfigurations, 1)
        XCTAssertEqual(document.report(), STEMReport(status: .empty, title: "Stopped at 1 of 3 vibrations",
                                                     detail: STEMReport.moreVibrations, verb: .resume))
    }

    /// Another thickness needs a new run, and the picture of the old one says so. Mutation: the old image standing for the new settings.
    @MainActor func testAChangedSettingAsksForANewRun() async throws {
        let document = document()
        await document.simulate {}
        XCTAssertNil(document.report().verb, "finished")
        document.multislice.setThickness(nm: 1)
        XCTAssertEqual(document.report(), STEMReport(status: .check, title: "ABF, 10 to 20 mrad", detail: STEMReport.otherSettings, verb: .compute))
        XCTAssertNotNil(document.picture(name: "Si"), "the image stays")
    }

    /// The ring moves after the run with no new one; past the angles of the probe a crystal at rest is no measure of brightness. Mutation:
    /// the doubt dropped; a new run asked for.
    @MainActor func testTheRingMovesAfterTheRun() async throws {
        let document = document()
        await document.simulate {}
        XCTAssertTrue(document.stem.setBand(STEMBand(inner: 30, outer: 45)))
        XCTAssertEqual(document.report(), STEMReport(status: .check, title: "30 to 45 mrad", detail: STEMImage.notQuantitative))
        XCTAssertEqual(document.detectorName, "30 to 45 mrad")
    }

    /// An error of the round that Stop gives up is not the run's: iPadOS takes the GPU from an app out of sight. Mutation: "No image" said
    /// after a Stop; an error without a Stop kept quiet.
    @MainActor func testAnErrorAfterStopIsNoFailure() async throws {
        struct Refused: Error {}
        let document = document(), run = try document.run().get()
        for stops in [true, false] {
            let isGoing = DispatchSemaphore(value: 0)
            let task = Task {
                await document.stem.simulate(run.key, isWanted: { true }, prepare: { isGoing.wait(); throw Refused() })
            }
            await started(document)
            if stops { document.stem.stop() }
            isGoing.signal()
            await task.value
            XCTAssertFalse(document.stem.isRunning)
            XCTAssertEqual(document.stem.failure == nil, stops)
            XCTAssertEqual(document.report().status, stops ? .empty : .check)
        }
    }

    /// "No image" is said of the settings that failed. Mutation: said over the image of other settings, or gone with the settings still there.
    @MainActor func testAFailureGoesWithItsSettings() async throws {
        struct Refused: LocalizedError { var errorDescription: String? { "Too thick." } }
        let document = document()
        await document.simulate {}
        let finished = document.report()
        document.multislice.setThickness(nm: 1)
        let key = try document.run().get().key
        await document.stem.simulate(key, isWanted: { true }, prepare: { throw Refused() })
        let failed = document.report()
        XCTAssertEqual([failed.title, failed.verb?.rawValue], ["No image", "Compute Image"])
        XCTAssertTrue(try XCTUnwrap(failed.detail).hasPrefix("Too thick"))
        document.multislice.setThickness(nm: 0.5)
        XCTAssertEqual(document.report(), finished)
    }

    /// While a second run is prepared the image is still the first one's, and the words are not. Mutation: the first run's title shown as the
    /// second's progress.
    @MainActor func testTheSecondRunIsPreparedInItsOwnWords() async throws {
        let document = document()
        await document.simulate {}
        document.multislice.setThickness(nm: 1)
        let run = try document.run().get(), isRead = DispatchSemaphore(value: 0)
        struct Ended: Error {}
        let task = Task { await document.stem.simulate(run.key, isWanted: { true }, prepare: { isRead.wait(); throw Ended() }) }
        await started(document)
        XCTAssertEqual(document.report(), STEMReport(status: .working(nil), title: "Preparing the crystal", verb: .stop))
        isRead.signal()
        await task.value
    }

    /// A round that fails after others keeps their picture, and the button goes on from there, as the run would. Mutation: "No image" said
    /// over the picture; Compute Image offered for a run that Continue goes on with.
    @MainActor func testAFailureHalfwayKeepsThePicture() async throws {
        struct Refused: LocalizedError { var errorDescription: String? { "The GPU is not available." } }
        let document = document(vibrations: 2)
        await document.simulate(slice: .zero) { if document.stem.scan?.isEmpty == false { document.stem.stop() } }
        let done = try XCTUnwrap(document.stem.scan)
        document.stem.beforeSlice = { throw Refused() }
        await document.simulate {}
        XCTAssertEqual(document.report(), STEMReport(status: .check, title: "Stopped at \(done.completedPositions) of \(done.positionCount) positions",
                                                     detail: ErrorDetail.text(Refused()), verb: .resume))
        XCTAssertNotNil(document.picture(name: "Si"))
        document.stem.beforeSlice = nil
        await document.simulate {}
        XCTAssertEqual(document.stem.scan?.isComplete, true)
        XCTAssertEqual(document.report().status, .result)
    }

    /// A ring past the angles the settings collect is refused before the run. Mutation: a run of minutes that ends without an image.
    @MainActor func testARingPastTheAnglesIsRefusedBeforeTheRun() throws {
        let document = document()
        XCTAssertTrue(document.stem.setBand(STEMBand(inner: 25, outer: 45)))
        XCTAssertTrue(document.stem.changeSettings { $0.collectMrad = 40 })
        let report = document.report()
        XCTAssertEqual(report.title, "No image yet")
        XCTAssertTrue(try XCTUnwrap(report.verbRefusal).hasPrefix("The band runs to 45 mrad, past the 40 mrad collected"))
        XCTAssertEqual(report.detail, report.verbRefusal)
    }

    /// The same with an image held, which stays and is still of its ring. Mutation: the ring measured against the held run's angles, so a run
    /// that can give no image takes the picture's place.
    @MainActor func testARingTheNextRunCannotCollectIsRefusedWithAnImageHeld() async throws {
        let document = document()
        XCTAssertTrue(document.stem.setBand(STEMBand(inner: 25, outer: 45)))
        await document.simulate {}
        let plate = document.plate
        XCTAssertTrue(document.stem.changeSettings { $0.collectMrad = 40 })
        var report = document.report()
        XCTAssertEqual([report.title, report.verb?.rawValue], ["25 to 45 mrad", "Compute Image"])
        let refusal = try XCTUnwrap(report.verbRefusal)
        XCTAssertTrue(refusal.hasPrefix("The band runs to 45 mrad, past the 40 mrad collected"), refusal)
        XCTAssertEqual(report.detail, STEMReport.otherSettings + " " + refusal)
        XCTAssertEqual(document.plate, plate)
        XCTAssertNotNil(document.picture(name: "Si"))

        // A preset grows with the probe: ABF ends at its angle.
        document.stem.setDetector(.abf)
        document.stem.changeSettings { $0.semiangleMrad = 45 }
        report = document.report()
        XCTAssertEqual(report.title, "ABF, 10 to 20 mrad")
        XCTAssertTrue(try XCTUnwrap(report.verbRefusal).hasPrefix("ABF runs to 45 mrad, past the 40 mrad collected"))

        document.stem.changeSettings { $0.collectMrad = 50 }
        XCTAssertNil(document.report().verbRefusal)
    }

    /// A ring past the angles of the run gives no picture, so the one shown is of another ring. Mutation: the new ring's name on the old picture.
    @MainActor func testThePictureOfAnEarlierRingIsNotNamedForTheNewOne() async throws {
        let document = document()
        await document.simulate {}
        XCTAssertNotNil(document.picture(name: "Si"), "the picture on screen")
        document.stem.changeSettings { $0.collectMrad = 200 }
        XCTAssertTrue(document.stem.setBand(STEMBand(inner: 60, outer: 200)))
        XCTAssertNil(document.picture(name: "Si"))
        XCTAssertEqual(document.plate, "No image for this ring")
        XCTAssertEqual(document.report(), STEMReport(status: .check, title: "No image for this ring", detail: STEMReport.ringNeedsNewRun, verb: .compute))
    }
}
