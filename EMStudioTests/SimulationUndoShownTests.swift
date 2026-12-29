//
//  SimulationUndoShownTests.swift
//  An undo in a simulation is seen (#1408; UndoShown.swift): it brings the step in front whose inspector shows what changed, says so where that
//  picture was closed, says which run it ended, and has the voltage in the pattern and the image alike.
//  Red before: no control of the simulation registered a step.
//

import DiffractoCore
import Foundation
import ShellUndo
import SimulatoCore
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class SimulationUndoShownTests: XCTestCase {
    /// A new simulation of silicon along [1 1 0], half a nanometre thick, and an undo manager.
    @MainActor private func silicon() async throws -> (AppState, OpenItem, UndoManager) {
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.newSimulation()?.value
        let simulation = try XCTUnwrap(state.openItems.selected)
        simulation.diffraction.setCrystal(.phase(PhaseCrystal(id: "mp-149", name: "Si", structure: CrystalPresets.silicon)))
        simulation.diffraction.setZoneAxis(SIMD3(1, 1, 0))
        simulation.multislice.setThickness(nm: 0.5)
        let undo = UndoManager()
        undo.groupsByEvent = false
        return (state, simulation, undo)
    }

    @MainActor private func step(_ undo: UndoManager, _ body: () -> Void) {
        undo.beginUndoGrouping()
        body()
        undo.endUndoGrouping()
    }

    @MainActor func testEachStepBringsItsOwnPictureInFront() async throws {
        let (state, simulation, undo) = try await silicon()
        await state.selectSimulationStep(.cbed)?.value
        await state.selectSimulationStep(.stem)?.value
        let edge = simulation.cbed.settings.edgeMrad
        step(undo) { simulation.multislice.steps.perform(.changeThickness, in: undo) { $0.setThickness(nm: 3) } }
        step(undo) { simulation.multislice.steps.perform(.useDynamicalIntensities, in: undo) { $0.setDynamical(true) } }
        step(undo) { simulation.cbed.steps.perform(.changePatternEdge, in: undo) { $0.changeSettings { $0.edgeMrad = edge + 5 } } }
        step(undo) { simulation.stem.steps.perform(.changeDetector, in: undo) { $0.setDetector(.bf) } }
        state.selectSimulationStep(.crystal)

        undo.undo()
        XCTAssertEqual(state.simulationStep, .stem)
        XCTAssertEqual(simulation.stem.detector, .haadf)
        undo.undo()
        XCTAssertEqual(state.simulationStep, .cbed)
        XCTAssertEqual(simulation.cbed.settings.edgeMrad, edge)
        undo.undo()
        XCTAssertEqual(state.simulationStep, .diffraction)
        XCTAssertFalse(simulation.multislice.isDynamical)
        undo.undo()
        XCTAssertEqual(state.simulationStep, .crystal)
        XCTAssertEqual(simulation.multislice.thicknessNM, 0.5)
        state.selectSimulationStep(.stem)
        undo.redo()
        XCTAssertEqual(state.simulationStep, .crystal, "a redo too")
    }

    /// The HRTEM image was never opened, or its tab was closed: nothing to bring in front, so the status line says what was undone.
    @MainActor func testAnUndoOfAClosedPictureIsSaid() async throws {
        let (state, simulation, undo) = try await silicon()
        step(undo) { simulation.lens.steps.perform(.changeDefocus, in: undo) { $0.model.setDefocus(nm: 30) } }
        state.selectSimulationStep(.crystal)
        undo.undo()
        XCTAssertNil(simulation.multislice.defocusNM)
        XCTAssertEqual(state.simulationStep, .crystal)
        XCTAssertEqual(state.openItems.items.count, 1, "no picture is opened by an undo")
        XCTAssertEqual(state.statusText, "Undone: Change Defocus.")
    }

    /// One voltage for the document: typed in either room, its undo has the pattern and the image at the one before.
    @MainActor func testTheVoltageIsUndoneInPatternAndImage() async throws {
        let (_, simulation, undo) = try await silicon()
        let before = try XCTUnwrap(simulation.diffraction.typedBeamKV)
        simulation.multislice.adoptVoltage(kV: before)
        func check(_ kV: Double, _ words: String, line: UInt = #line) {
            XCTAssertEqual(simulation.diffraction.typedBeamKV, kV, words, line: line)
            XCTAssertEqual(simulation.multislice.optics.volts, kV * 1000, words, line: line)
        }
        step(undo) { simulation.lens.steps.perform(.changeVoltage, in: undo) { $0.setVoltage(kV: 120) } }
        check(120, "typed under the image")
        undo.undo()
        check(before, "undone")
        step(undo) { simulation.diffraction.steps.perform(.changeVoltage, in: undo) { $0.typedBeamKV = 80 } }
        simulation.multislice.adoptVoltage(kV: 80)
        undo.undo()
        check(before, "typed under the pattern, undone")
        undo.redo()
        check(80, "and redone")
    }

    /// An undo that changes what a frozen-phonon run works from ends it, and the status line says so.
    @MainActor func testARunAnUndoEndsIsNamed() async throws {
        let (state, simulation, undo) = try await silicon()
        let model = simulation.multislice
        step(undo) {
            simulation.lens.steps.perform(.turnOnFrozenPhonons, in: undo) { $0.model.setThermal(HRTEMThermal(sigmas: [14: 0.1], configurations: 3)) }
        }
        let run = Task.immediate { await state.simulateHRTEM(of: simulation) }
        XCTAssertTrue(model.isSimulating, "setup")
        undo.undo()
        XCTAssertNil(model.thermal)
        XCTAssertEqual(state.statusText, "Simulate on \(simulation.url.lastPathComponent) stopped: an undo or redo changed what it works from.")
        await run.value
        XCTAssertFalse(model.isSimulating)
        XCTAssertNil(model.exitWaves?.thermal, "no configuration of settings that are gone")
    }

    /// The run before is shown again by the undo itself, with the HRTEM image open: no inspector is on screen here to ask for it.
    @MainActor func testAnUndoShowsTheRunBefore() async throws {
        let (state, simulation, undo) = try await silicon()
        await state.selectSimulationStep(.hrtem)?.value
        let model = simulation.multislice
        func set(_ sigma: Double) {
            step(undo) {
                simulation.lens.steps.perform(.changeVibration, in: undo) { $0.model.setThermal(HRTEMThermal(sigmas: [14: sigma], configurations: 1)) }
            }
        }
        set(0.1)
        await state.simulateHRTEM(of: simulation)
        let first = try XCTUnwrap(model.exitWaves)
        XCTAssertNotNil(first.thermal, "setup")
        set(0.2)
        await state.simulateHRTEM(of: simulation)
        XCTAssertNotEqual(model.exitWaves, first, "setup")
        undo.undo()
        try await waitUntil("the run before", seconds: 30) { model.exitWaves == first }
        undo.undo()
        XCTAssertNil(model.thermal, "setup")
        try await waitUntil("the static lattice", seconds: 30) { model.exitWaves != nil && model.exitWaves?.thermal == nil }
    }

    /// The CBED step in the sidebar switches a parallel beam to a convergent one, which a person may want back.
    @MainActor func testTheBeamTheSidebarSwitchedComesBack() async throws {
        let (state, simulation, undo) = try await silicon()
        state.undoManager = undo
        undo.beginUndoGrouping()
        let opening = state.selectSimulationStep(.cbed)
        undo.endUndoGrouping()
        await opening?.value
        XCTAssertTrue(simulation.cbed.isConvergent)
        XCTAssertEqual(undo.undoActionName, "Use Convergent Beam")
        undo.undo()
        XCTAssertFalse(simulation.cbed.isConvergent)
        undo.removeAllActions()
        simulation.cbed.setConvergent(true)
        state.selectSimulationStep(.crystal)
        state.selectSimulationStep(.cbed)
        XCTAssertFalse(undo.canUndo, "going to the step alone is none")
    }

    /// Closing the document takes the steps of all its pictures with it.
    @MainActor func testAClosedSimulationLeavesNoStep() async throws {
        let (state, simulation, undo) = try await silicon()
        step(undo) { simulation.multislice.steps.perform(.changeThickness, in: undo) { $0.setThickness(nm: 3) } }
        step(undo) { simulation.lens.steps.perform(.changeDefocus, in: undo) { $0.model.setDefocus(nm: 30) } }
        step(undo) { simulation.cbed.steps.perform(.useConvergentBeam, in: undo) { $0.setConvergent(true) } }
        step(undo) { simulation.stem.steps.perform(.changeDetector, in: undo) { $0.setDetector(.bf) } }
        XCTAssertTrue(undo.canUndo)
        state.openItems.close(simulation.id)
        XCTAssertFalse(undo.canUndo)
    }
}
