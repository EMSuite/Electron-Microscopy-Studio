//
//  SimulationStepTests.swift
//  A simulation is one document with the steps Crystal, Diffraction, HRTEM, CBED, STEM (#1311): what can be entered without a phase, the
//  sidebar's selection and rows in each of its pictures, no long run started by choosing a step, a picture's tab in another window,
//  and the door's tool. Red before: no `SimulationStep`; three Show buttons in two sections of the inspector.
//

import DiffractoCore
import Foundation
import ShellAgentDoor
import ShellLayout
import SwiftUI
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class SimulationStepTests: XCTestCase {
    func testTheStepsAndWhatTheyNeed() {
        XCTAssertEqual(SimulationStep.allCases.map(\.title), ["Crystal", "Diffraction", "HRTEM", "CBED", "STEM"])
        XCTAssertEqual(SimulationStep.allCases.filter { $0.unavailableReason(hasCrystal: false) == nil }, [.crystal])
        XCTAssertTrue(SimulationStep.allCases.allSatisfy { $0.unavailableReason(hasCrystal: true) == nil })
        XCTAssertEqual(SimulationStep.cbed.toolbarRoom, "Simulation · CBED")
        XCTAssertEqual(SimulationStep.cbedStanding(isRunning: false, hasPattern: true, isCurrent: true), .init(isDone: true, line: "Simulated"))
        XCTAssertFalse(SimulationStep.cbedStanding(isRunning: false, hasPattern: true, isCurrent: false).isDone, "no tick on old settings")
        XCTAssertEqual(SimulationStep.cbedStanding(isRunning: false, hasPattern: false, isCurrent: false).line, "Not simulated yet")
    }

    /// Open simulations are told apart by what they simulate and by which one they are. Red before: "Simulation 1", "STEM of Simulation 1".
    /// Mutation: the phase left out; the number left out (two of one crystal read the same).
    func testTheTitleOfASimulation() {
        let first = DemoDocuments.simulationURL(1), second = DemoDocuments.simulationURL(2)
        func title(_ url: URL, _ source: String? = "Si [1 1 0]", savedAs: String? = nil) -> String {
            DemoDocuments.simulationTitle(url, source: source, savedAs: savedAs)
        }
        XCTAssertEqual(title(first), "Si [1 1 0], Simulation 1")
        XCTAssertEqual(title(DemoDocuments.stemURL(of: first)), "STEM of Si [1 1 0], Simulation 1")
        XCTAssertEqual(title(DemoDocuments.cbedURL(of: first)), "CBED of Si [1 1 0], Simulation 1")
        XCTAssertEqual(title(DemoDocuments.hrtemURL(of: first)), "HRTEM of Si [1 1 0], Simulation 1")
        XCTAssertEqual(title(first, nil), "Simulation 1", "no phase yet")
        XCTAssertEqual(title(DemoDocuments.stemURL(of: first), savedAs: "gate oxide"), "STEM of Si [1 1 0], gate oxide")
        XCTAssertEqual(Set([title(first), title(second), title(first, "MgO [0 0 1]"), title(DemoDocuments.stemURL(of: second)),
                            title(DemoDocuments.hrtemURL(of: second))]).count, 5)
    }

    /// One simulation walked through its steps in one window. Mutation: a step entered without a phase; the row of another step
    /// selected; Crystal or Simulate listed twice; CBED or STEM computed by choosing the step.
    @MainActor func testASimulationThroughItsSteps() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.newSimulation()?.value
        let simulation = try XCTUnwrap(state.openItems.selected)
        XCTAssertTrue(state.simulationFamily === simulation)
        XCTAssertEqual(state.sidebarRoute.wrappedValue, .simulationStep(.crystal), "a new simulation opens on its first step")
        XCTAssertEqual(state.listedDiffractionSteps, [.thickness])
        XCTAssertEqual(state.simulationStanding(.crystal), .init(isDone: false, line: "No phase yet"))
        XCTAssertEqual(state.simulationStanding(.stem)?.line, SimulationStep.noCrystalSentence)
        XCTAssertNil(state.selectSimulationStep(.stem))
        XCTAssertEqual(state.openItems.items.count, 1, "nothing opened without a phase")

        XCTAssertEqual(state.windowTitle, simulation.url.lastPathComponent, "no phase to name yet")
        Self.setSilicon(simulation)
        XCTAssertEqual(state.simulationStanding(.crystal)?.isDone, true)
        XCTAssertTrue(state.windowTitle.hasPrefix("Si ["), state.windowTitle)
        XCTAssertTrue(state.windowTitle.hasSuffix(", \(simulation.url.lastPathComponent)"), state.windowTitle)
        state.sidebarRoute.wrappedValue = .simulationStep(.diffraction)
        XCTAssertEqual(state.diffractionPart, .simulate)
        XCTAssertEqual(state.simulationStep, .diffraction)

        await state.selectSimulationStep(.cbed)?.value
        XCTAssertEqual(state.openItems.selected?.url, DemoDocuments.cbedURL(of: simulation.url))
        XCTAssertEqual(state.sidebarRoute.wrappedValue, .simulationStep(.cbed))
        XCTAssertTrue(simulation.cbed.isConvergent, "the step is a convergent beam's")
        XCTAssertFalse(simulation.cbed.isComputing, "Simulate runs it, not the row")
        XCTAssertNil(simulation.cbed.pattern)
        XCTAssertEqual(RoomPrimaryAction.current(state)?.title, "Simulate")

        await state.selectSimulationStep(.stem)?.value
        XCTAssertEqual(state.navigation.workspaceArea, .image)
        XCTAssertEqual(state.sidebarRoute.wrappedValue, .simulationStep(.stem))
        XCTAssertTrue(state.windowTitle.hasPrefix("STEM of Si ["), state.windowTitle)
        XCTAssertEqual(state.listedImagingSteps, [.measure, .particles, .columns, .fft])
        XCTAssertFalse(simulation.stem.isRunning)
        XCTAssertNil(simulation.stem.scan)
        state.selectImagingStep(.measure)
        XCTAssertNil(state.simulationStep, "Measure is the Imaging workspace's own")

        // Back from a picture to the document it was made from.
        state.selectSimulationStep(.crystal)
        XCTAssertTrue(state.openItems.selected === simulation)
        XCTAssertEqual(state.navigation.workspaceArea, .diffraction)
        XCTAssertEqual(state.simulationStep, .crystal)
        // And to a picture left on another step: its Simulate step again.
        state.selectSimulationStep(.stem)
        XCTAssertEqual(state.simulationStep, .stem)
    }

    /// With the simulation in one window and its picture in another, both list the steps, and a row in one brings the other forward
    /// without moving its own. Mutation: the picture's window without the section; the pressed row left lit.
    @MainActor func testAStepInAnotherTab() async throws {
        let windows = AppWindows()
        var made: [AppState] = []
        windows.openWindow = {
            let tab = AppState(launch: LaunchOptions(arguments: []))
            windows.enroll(tab)
            made.append(tab)
        }
        let first = AppState(launch: LaunchOptions(arguments: []))
        windows.enroll(first)
        await first.newSimulation()?.value
        let simulation = try XCTUnwrap(first.openItems.selected)
        Self.setSilicon(simulation)
        let identity = first.sidebarListIdentity
        await first.selectSimulationStep(.stem)?.value
        XCTAssertEqual(first.simulationStep, .crystal, "the Simulation window stays where it was")
        XCTAssertNotEqual(first.sidebarListIdentity, identity, "the list is rebuilt, so the pressed row is not left lit")

        let tab = try XCTUnwrap(made.first)
        await tab.open(urls: try XCTUnwrap(windows.takeWaitingURLs()))?.value
        XCTAssertEqual(tab.simulationStep, .stem)
        XCTAssertTrue(tab.simulationFamily === simulation)
        var cameForward = 0
        first.showWindow = { cameForward += 1 }
        tab.selectSimulationStep(.diffraction)
        XCTAssertEqual(cameForward, 1)
        XCTAssertEqual(first.simulationStep, .diffraction)
        XCTAssertEqual(tab.simulationStep, .stem)
    }

    /// A measured file belongs to no simulation. Mutation: the section listed beside a recorded image.
    @MainActor func testAMeasuredImageHasNoSimulation() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.openDemo(.lattice)?.value
        XCTAssertNotNil(state.openItems.selected)
        XCTAssertNil(state.simulationFamily)
        XCTAssertNil(state.simulationStep)
        XCTAssertEqual(state.listedImagingSteps, state.imagingSteps)
        XCTAssertTrue(MacTEMAgentDoor.allTools.contains { $0.name == "set_simulation_step" && $0.acts })
    }

    /// Silicon down [1 1 0], a slab small enough to build at once.
    @MainActor private static func setSilicon(_ simulation: OpenItem) {
        simulation.diffraction.setCrystal(.phase(PhaseCrystal(id: "mp-149", name: "Si", structure: CrystalPresets.silicon)))
        simulation.diffraction.setZoneAxis(SIMD3(1, 1, 0))
        simulation.multislice.setThickness(nm: 0.5)
    }
}
