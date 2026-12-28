//
//  DiffractionStepsTests.swift
//  Edit > Undo for every change in the Diffraction room (#1408; TEMSession/DiffractionSteps.swift): each control is one named step back and
//  forward, an undo brings Index's answer back with its verdict and the crystal it was made with, and it leaves alone what else changed or runs.
//  Red before: only removals and Clear Calibration could be undone; another phase, and a new Index, lost the answer for good.
//

import DiffractoCore
import Foundation
import ShellUndo
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class DiffractionStepsTests: XCTestCase {
    @MainActor private func manager() -> UndoManager {
        let manager = UndoManager()
        manager.groupsByEvent = false
        return manager
    }

    /// What `body` registers is one entry of the menu, as one event of the app is; a calculation it waits for lands in it.
    @MainActor private func step(_ undo: UndoManager, _ body: () async -> Void) async {
        undo.beginUndoGrouping()
        await body()
        undo.endUndoGrouping()
    }

    @MainActor private func isSame(_ a: DiffractionAnalysis.Setup, _ b: DiffractionAnalysis.Setup) -> Bool { DiffractionStep(from: a, to: b) == nil }

    /// Aluminium near [0 1 1], its scale typed, and nothing done yet.
    @MainActor private func aluminium() throws -> (DiffractionAnalysis, CalibratedImage) {
        let al = try XCTUnwrap(StandardCrystals.named("Al"))
        let truth = try CrystalOrientation(zoneAxis: SIMD3(0, 1, 1), inPlaneAngle: 0.4, cell: al.structure.cell).tilted(by: SIMD2(0.8, -0.5) * .pi / 180)
        let image = try DiffractionIndexTests.planted(truth, crystal: al, off: SIMD2(1.5, -1))
        let analysis = DiffractionAnalysis()
        analysis.bind(image)
        analysis.typedDeltaQ = DiffractionIndexTests.deltaQ
        analysis.setCrystal(.preset(al))
        return (analysis, image)
    }

    // MARK: Index's answer

    /// The wrong click that cost the most: another phase dropped Index's answer. Undo brings it back whole, redo drops it again.
    @MainActor func testUndoOfAnotherPhaseBringsIndexsAnswerBack() async throws {
        let (analysis, image) = try aluminium()
        let undo = manager()
        await analysis.index(image: image)?.value
        let before = analysis.setup, outcome = try XCTUnwrap(analysis.indexOutcome), line = try XCTUnwrap(analysis.indexLine)
        XCTAssertNotNil(outcome.orientation, "Index found the pattern: \(line)")

        let gold = try XCTUnwrap(StandardCrystals.named("Au"))
        await step(undo) { analysis.show(.preset(gold), undoManager: undo) }
        XCTAssertNil(analysis.indexOutcome)
        XCTAssertNil(analysis.simulation.indexed)
        XCTAssertEqual(undo.undoActionName, "Show Phase")

        undo.undo()
        XCTAssertEqual(analysis.indexOutcome, outcome, "the answer, with its verdict")
        XCTAssertEqual(analysis.crystal.name, "Al", "and the crystal it was made with")
        XCTAssertEqual(analysis.indexLine, line, "nothing changed since, as before")
        XCTAssertEqual(analysis.simulation.indexed, outcome.orientation, "the simulated spots are drawn at it")
        XCTAssertTrue(isSame(analysis.setup, before))

        undo.redo()
        XCTAssertNil(analysis.indexOutcome)
        XCTAssertEqual(analysis.crystal.name, "Au")
    }

    /// Index is one step, whenever its answer lands: the spots it found, the centre it refined and the simulated spots go with it, and a
    /// redo brings them back without calculating again.
    @MainActor func testIndexIsOneStep() async throws {
        let (analysis, image) = try aluminium()
        let undo = manager()
        let before = analysis.setup
        await step(undo) { await analysis.index(image: image, undoManager: undo)?.value }
        let after = analysis.setup
        XCTAssertNotNil(analysis.indexOutcome?.orientation)
        XCTAssertFalse(analysis.spots.isEmpty)
        XCTAssertEqual(analysis.centre?.source, .spots, "a centre nobody chose was refined")
        XCTAssertTrue(analysis.simulation.isShown)
        XCTAssertEqual(undo.undoActionName, "Index")

        undo.undo()
        XCTAssertTrue(isSame(analysis.setup, before))
        XCTAssertNil(analysis.indexOutcome)
        XCTAssertTrue(analysis.spots.isEmpty)
        XCTAssertFalse(analysis.simulation.isShown, "Index switched the simulated spots on")

        undo.redo()
        XCTAssertFalse(analysis.isIndexing)
        XCTAssertTrue(isSame(analysis.setup, after))
        XCTAssertTrue(analysis.simulation.isShown)
    }

    /// A second Index replaces the first one's answer; undo brings the first back.
    @MainActor func testUndoOfASecondIndexBringsTheFirstAnswerBack() async throws {
        let (analysis, image) = try aluminium()
        let undo = manager()
        await step(undo) { await analysis.index(image: image, undoManager: undo)?.value }
        let first = try XCTUnwrap(analysis.indexOutcome)
        analysis.typedDeltaQ = DiffractionIndexTests.deltaQ * 1.01
        await step(undo) { await analysis.index(image: image, undoManager: undo)?.value }
        XCTAssertNotEqual(analysis.indexOutcome, first)
        undo.undo()
        XCTAssertEqual(analysis.indexOutcome, first)
        XCTAssertTrue(analysis.indexIsStale, "it still says that the scale changed since")
    }

    // MARK: Every control

    /// Each change is one step with its name; undo and redo give exactly the setups before and after it.
    @MainActor func testEveryChangeIsOneNamedStep() async throws {
        let (analysis, image) = try aluminium()
        await analysis.index(image: image)?.value
        let silicon = try XCTUnwrap(StandardCrystals.named("Si"))
        let spot = try XCTUnwrap(analysis.spots.last?.id)
        let tilted = try XCTUnwrap(analysis.drawnOrientation).rotatedInPlane(by: 0.1)
        let changes: [(name: UndoName, text: String, change: (DiffractionAnalysis) -> Void)] = [
            (.changeCentre, "Change Centre", { $0.setCentre(row: 250, column: 251) }),
            (.resetCentre, "Reset Centre", { $0.useImageCentre() }),
            (.changeStandard, "Change Standard", { $0.setStandard(silicon) }),
            (.changeStandardRing, "Change Standard Ring", { $0.familyIndex = 2 }),
            (.changeDeltaQ, "Change Δq", { $0.typedDeltaQ = 0.0081 }),
            (.changeVoltage, "Change Voltage", { $0.typedBeamKV = 300 }),
            (.changeCamera, "Change Camera", { $0.pitchMM = 0.015 }),
            (.changeCameraLength, "Change Camera Length", { $0.setCameraLength(mm: 800) }),
            (.changeQMax, "Change q Max", { $0.setKMax(1.7) }),
            (.changeTolerance, "Change Tolerance", { $0.setTolerance(percent: 2.5) }),
            (.changeFitScale, "Change Fit Scale", { $0.fitScale = false }),
            (.flip, "Flip 180°", { $0.flip() }),
            (.tiltSpots, "Tilt Simulated Spots", { $0.turnByHand(to: tilted) }),
            (.changeZoneAxis, "Change Zone Axis", { $0.setZoneAxis(SIMD3(1, 1, 1)) }),
            (.changeRotation, "Change In-Plane Rotation", { $0.setTurn(degrees: 12) }),
            (.changeDoubleDiffraction, "Change Double Diffraction", { $0.simulation.doubleDiffraction = true }),
            (.changeExcitationError, "Change Excitation Error", { $0.setExcitationError(0.05) }),
            (.addSpot, "Add Spot", { $0.addSpot(image: image, row: 300, column: 300) }),
            (.remove(.spot), "Remove Spot", { $0.remove(spot) }),
            (.removeAllMarks, "Remove All Rings and Spots", { $0.removeAll() }),
            (.hidePhase, "Hide Phase", { $0.clearCrystal() }),
        ]
        let undo = manager()
        var setups = [analysis.setup]
        for (name, text, change) in changes {
            await step(undo) { analysis.steps.perform(name, in: undo, change) }
            XCTAssertEqual(undo.undoActionName, text)
            XCTAssertFalse(isSame(analysis.setup, try XCTUnwrap(setups.last)), "\(text) changed something")
            setups.append(analysis.setup)
        }
        for (index, change) in changes.enumerated().reversed() {
            XCTAssertEqual(undo.undoActionName, change.text)
            undo.undo()
            XCTAssertTrue(isSame(analysis.setup, setups[index]), "undone: \(change.text)")
        }
        XCTAssertFalse(undo.canUndo)
        for (index, change) in changes.enumerated() {
            undo.redo()
            XCTAssertTrue(isSame(analysis.setup, setups[index + 1]), "redone: \(change.text)")
        }
    }

    /// A ring fit lands after its click and is one step with the scale it set.
    @MainActor func testCalibrateOnRingIsOneStep() async throws {
        let image = DemoDocuments.diffractionPattern(), analysis = DiffractionAnalysis(), undo = manager()
        analysis.bind(image)
        let family = try XCTUnwrap(analysis.standardFamilies().first { $0.name == "{111}" }).family
        await step(undo) { await analysis.fitRing(image: image, inner: 29, outer: 37, calibrateOn: family, undoManager: undo)?.value }
        let scale = try XCTUnwrap(analysis.ringCalibration)
        XCTAssertEqual(undo.undoActionName, "Calibrate on Ring")
        undo.undo()
        XCTAssertTrue(analysis.rings.isEmpty)
        XCTAssertNil(analysis.ringCalibration)
        undo.redo()
        XCTAssertEqual(analysis.rings.count, 1)
        XCTAssertEqual(analysis.ringCalibration, scale)
        XCTAssertFalse(analysis.isFitting)
    }

    /// A drag of the simulated spots is one step however many positions it went through.
    @MainActor func testATiltDragIsOneStep() async throws {
        let (analysis, image) = try aluminium()
        await analysis.index(image: image)?.value
        let start = try XCTUnwrap(analysis.drawnOrientation), undo = manager()
        await step(undo) {
            for i in 1...20 { analysis.steps.drag(.tiltSpots, in: undo) { $0.turnByHand(to: start.rotatedInPlane(by: Double(i) * 0.01)) } }
            analysis.steps.endDrag()
        }
        XCTAssertTrue(analysis.isTurnedByHand)
        undo.undo()
        XCTAssertEqual(analysis.drawnOrientation, start)
        XCTAssertFalse(analysis.isTurnedByHand)
        XCTAssertFalse(undo.canUndo)
    }

    // MARK: What an undo leaves alone

    /// The labels, the simulated spots switched by hand and another setting changed since stay.
    @MainActor func testAnUndoLeavesWhatElseChanged() async throws {
        let (analysis, image) = try aluminium()
        let undo = manager()
        await step(undo) { await analysis.index(image: image, undoManager: undo)?.value }
        await step(undo) { analysis.steps.perform(.flip, in: undo) { $0.flip() } }
        analysis.simulation.labelMode = .all
        analysis.simulation.isShown = false
        analysis.setTolerance(percent: 3)
        undo.undo()
        XCTAssertFalse(analysis.isTurnedByHand, "Flip is undone")
        undo.undo()
        XCTAssertNil(analysis.indexOutcome, "Index is undone")
        XCTAssertEqual(analysis.simulation.labelMode, .all)
        XCTAssertFalse(analysis.simulation.isShown)
        XCTAssertEqual(analysis.tolerancePercent, 3)
        undo.redo()
        XCTAssertNotNil(analysis.indexOutcome)
        XCTAssertFalse(analysis.simulation.isShown, "hidden by hand since")
    }

    /// An undo that has nothing to do with it lets a running Index finish; one that changes what Index reads stops it.
    @MainActor func testAnUndoStopsOnlyACalculationItChanges() async throws {
        let (analysis, image) = try aluminium()
        let undo = manager()
        await step(undo) { analysis.steps.perform(.changeCentre, in: undo) { $0.setCentre(row: 257.5, column: 255) } }
        await step(undo) { analysis.steps.perform(.changeCamera, in: undo) { $0.pitchMM = 0.015 } }
        let running = try XCTUnwrap(analysis.index(image: image))
        undo.undo()
        XCTAssertNil(analysis.pitchMM)
        XCTAssertTrue(analysis.isIndexing)
        await running.value
        XCTAssertNotNil(analysis.indexOutcome)

        let again = try XCTUnwrap(analysis.index(image: image))
        undo.undo()
        XCTAssertEqual(analysis.centre?.source, .fileCentre)
        XCTAssertFalse(analysis.isIndexing, "it was reading the pattern about the other centre")
        await again.value
        XCTAssertNotNil(analysis.indexOutcome, "the finished answer stays")
        XCTAssertTrue(analysis.indexCentreMoved)
    }

    /// Start Over, another image and the work of an earlier opening leave no step of the pattern before.
    @MainActor func testAPatternThatStartsOverHasNoSteps() async throws {
        let (analysis, image) = try aluminium()
        let undo = manager()
        await step(undo) { analysis.steps.perform(.changeTolerance, in: undo) { $0.setTolerance(percent: 2) } }
        XCTAssertTrue(undo.canUndo)
        analysis.startOver(on: image)
        XCTAssertFalse(undo.canUndo)

        await step(undo) { analysis.steps.perform(.changeTolerance, in: undo) { $0.setTolerance(percent: 2) } }
        await analysis.restore(DiffractionSavedWork(), on: image).value
        XCTAssertFalse(undo.canUndo)

        await step(undo) { analysis.steps.perform(.changeTolerance, in: undo) { $0.setTolerance(percent: 2) } }
        analysis.bind(CalibratedImage(width: 4, height: 4, pixels: [Float](repeating: 1, count: 16), x: nil, y: nil, fileName: "other", source: "test",
                                       voltage: nil))
        XCTAssertFalse(undo.canUndo)
    }
}
