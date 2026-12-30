//
//  ImagingStepTests.swift
//  The Imaging workspace's steps (#1345): Measure, Particles, Atom Columns (#1443) and FFT, Simulate first for a simulated image; each with its line, its tick
//  and its verb in the toolbar; the inspector's sections of a step; the step belongs to the file it was chosen for.
//  Red before: the sidebar listed the rooms Image and FFT, Show Objects and Find Spots were buttons in the inspector, and neither room
//  had a verb.
//

import Foundation
import ShellAgentDoor
import ShellLayout
import TEMCore
import TEMSession
import SwiftUI
import XCTest
@testable import EMStudio

nonisolated final class ImagingStepTests: XCTestCase {
    // MARK: As data

    /// Mutation: Simulate offered for a recorded image; FFT before Particles.
    func testTheStepsPerKindOfImage() {
        XCTAssertEqual(ImagingStep.steps(.measured), [.measure, .particles, .columns, .fft])
        XCTAssertEqual(ImagingStep.steps(.hrtem), [.simulate, .measure, .particles, .columns, .fft])
        XCTAssertEqual(ImagingStep.steps(.stem), [.simulate, .measure, .particles, .columns, .fft])
    }

    /// Every section an image has is reached from one of its steps, and no step shows a section twice.
    /// Mutation: a section left out of every step.
    func testEverySectionIsInAStep() {
        for kind in [ImageSections.Kind.measured, .hrtem, .stem] {
            var reached: Set<ImageSections.Section> = []
            for step in ImagingStep.steps(kind) {
                let shown = step.mainSections(kind) + step.moreSections(kind)
                XCTAssertEqual(Set(shown).count, shown.count, "\(step) \(kind)")
                reached.formUnion(shown)
            }
            XCTAssertEqual(reached, Set(ImageSections.order(kind)), "\(kind)")
        }
        XCTAssertEqual(ImagingStep.particles.mainSections(.measured), [.images, .stack, .particles], "what the count needs, first")
        XCTAssertEqual(ImagingStep.columns.mainSections(.measured), [.images, .stack, .columns])
        XCTAssertEqual(ImagingStep.simulate.mainSections(.stem), [.stem])
        XCTAssertTrue(ImagingStep.fft.mainSections(.measured).isEmpty, "the FFT room has its own sections")
    }

    /// Mutation: a tick on a stale count; "1 spots".
    func testWhereAStepStands() {
        XCTAssertEqual(ImagingStep.measureStanding(marks: 0), .init(isDone: false, line: "Nothing measured yet"))
        XCTAssertEqual(ImagingStep.measureStanding(marks: 1), .init(isDone: true, line: "1 mark"))
        XCTAssertEqual(ImagingStep.measureStanding(marks: 3), .init(isDone: true, line: "3 marks"))
        func particles(_ counted: Int?, running: Bool = false, current: Bool = true, failed: Bool = false) -> ImagingStep.Standing {
            ImagingStep.particlesStanding(counted: counted, isRunning: running, isCurrent: current, failed: failed)
        }
        XCTAssertEqual(particles(nil, current: false), .init(isDone: false, line: "Not counted yet"))
        XCTAssertEqual(particles(24), .init(isDone: true, line: "24 counted"))
        XCTAssertEqual(particles(0), .init(isDone: false, line: "None counted"), "no tick for nothing found")
        XCTAssertEqual(particles(24, current: false), .init(isDone: false, line: "Settings changed: show again"))
        XCTAssertEqual(particles(24, running: true), .init(isDone: false, line: "Finding…"))
        XCTAssertEqual(particles(nil, failed: true), .init(isDone: false, line: "Could not be found"))
        func columns(_ found: Int?, running: Bool = false, current: Bool = true, failed: Bool = false, sound: Bool = true) -> ImagingStep.Standing {
            ImagingStep.columnsStanding(found: found, isRunning: running, isCurrent: current, failed: failed, isSound: sound)
        }
        XCTAssertEqual(columns(nil, current: false), .init(isDone: false, line: "Not found yet"))
        XCTAssertEqual(columns(1007), .init(isDone: true, line: "1007 columns"))
        XCTAssertEqual(columns(1), .init(isDone: true, line: "1 column"))
        XCTAssertEqual(columns(40, sound: false), .init(isDone: false, line: "40 columns"), "no tick for columns that repeat in no direction")
        XCTAssertEqual(columns(1007, current: false), .init(isDone: false, line: "Settings changed: find again"))
        XCTAssertEqual(columns(1007, running: true), .init(isDone: false, line: "Finding…"))
        XCTAssertEqual(columns(nil, failed: true), .init(isDone: false, line: "Could not be found"))
        XCTAssertEqual(ImagingStep.fftStanding(spots: 0, isRunning: false), .init(isDone: false, line: "No spots yet"))
        XCTAssertEqual(ImagingStep.fftStanding(spots: 1, isRunning: false), .init(isDone: true, line: "1 spot"))
        XCTAssertEqual(ImagingStep.fftStanding(spots: 29, isRunning: false), .init(isDone: true, line: "29 spots"))
        XCTAssertEqual(ImagingStep.scanStanding(isRunning: false, isComplete: nil, extent: "").isDone, false)
        XCTAssertEqual(ImagingStep.scanStanding(isRunning: false, isComplete: false, extent: "40 of 63 positions"),
                       .init(isDone: false, line: "Stopped at 40 of 63 positions"))
        XCTAssertEqual(ImagingStep.scanStanding(isRunning: true, isComplete: false, extent: "40 of 63 positions"),
                       .init(isDone: false, line: "40 of 63 positions"), "no tick while it runs")
        XCTAssertEqual(ImagingStep.scanStanding(isRunning: true, isComplete: nil, extent: "").line, "Scanning…", "no scan of these settings yet")
        XCTAssertEqual(ImagingStep.scanStanding(isRunning: false, isComplete: true, extent: "63 of 63 positions"), .init(isDone: true, line: "Simulated"))
    }

    /// Mutation: no wrap; a step that cannot be entered landed on.
    func testNextAndPreviousStep() {
        let steps = ImagingStep.steps(.measured)
        XCTAssertEqual(ImagingStep.measure.neighbour(forward: true, in: steps) { _ in true }, .particles)
        XCTAssertEqual(ImagingStep.measure.neighbour(forward: false, in: steps) { _ in true }, .fft)
        XCTAssertEqual(ImagingStep.particles.neighbour(forward: true, in: steps) { $0 != .columns && $0 != .fft }, .measure)
        XCTAssertEqual(ImagingStep.particles.neighbour(forward: true, in: steps) { _ in true }, .columns)
        XCTAssertNil(ImagingStep.measure.neighbour(forward: true, in: steps) { _ in false })
    }

    // MARK: On a window's state

    /// The demo image walked through its steps: the sidebar's row, the verb of each, the count and the spots on their rows.
    /// Mutation: the verb of another step; a refused step entered; Show Next Room skipping Particles.
    @MainActor func testAnImageThroughItsSteps() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.openDemo(.lattice)?.value
        try await waitUntil("the image to open", seconds: 30) { state.openItems.selected?.presentation.canvas != nil }
        let item = try XCTUnwrap(state.openItems.selected)
        state.selectWorkspace(.image)
        XCTAssertEqual(state.sidebarRoute.wrappedValue, .imagingStep(.measure))
        XCTAssertNil(RoomPrimaryAction.current(state)?.title, "Measure has no single run")
        state.selectImagingStep(.simulate)
        XCTAssertEqual(state.imagingStep, .measure, "a recorded image has no Simulate")

        XCTAssertTrue(state.canShowNeighbour(forward: true))
        state.showNeighbour(forward: true)
        XCTAssertEqual(state.sidebarRoute.wrappedValue, .imagingStep(.particles))
        XCTAssertEqual(state.navigation.workspaceArea, .image)
        let show = try XCTUnwrap(RoomPrimaryAction.current(state))
        XCTAssertEqual(show.title, "Show Objects")
        XCTAssertTrue(show.isEnabled, show.help)
        XCTAssertEqual(state.imagingStanding(.particles)?.isDone, false)
        RoomPrimaryAction.runActive(state)
        try await waitUntil("the objects", seconds: 60) { item.particles.report != nil && !item.particles.isComputing }
        XCTAssertEqual(state.imagingStanding(.particles), ImagingStep.Standing(isDone: true, line: "5 counted"), "the five planted discs")

        state.sidebarRoute.wrappedValue = .imagingStep(.fft)
        XCTAssertEqual(state.navigation.workspaceArea, .fft)
        XCTAssertEqual(state.imagingStep, .fft)
        XCTAssertEqual(RoomPrimaryAction.current(state)?.title, "Find Spots")
        state.selectWorkspaceGroup(.diffraction)
        state.selectWorkspace(.image)
        XCTAssertEqual(state.imagingStep, .particles, "the Image room keeps this file's step")
    }

    /// The step belongs to its file: a choice made for another one is not taken. Mutation: the step kept across files.
    @MainActor func testAnotherFileOpensOnItsFirstStep() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.openDemo(.lattice)?.value
        try await waitUntil("the image to open", seconds: 30) { state.openItems.selected != nil }
        state.navigation.workspaceArea = .image
        state.navigation.imagingChoice = ImagingChoice(item: UUID(), step: .particles)
        XCTAssertEqual(state.imagingStep, .measure)
        state.selectImagingStep(.particles)
        XCTAssertEqual(state.imagingStep, .particles)
    }

    /// Draw Region ends with its step, where its Cancel is (#1375). Red before: the next drag in Measure drew the region, not a mark.
    @MainActor func testDrawRegionEndsWithItsStep() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.openDemo(.lattice)?.value
        try await waitUntil("the image to open", seconds: 30) { state.openItems.selected != nil }
        state.navigation.workspaceArea = .image
        state.selectImagingStep(.particles)
        let particles = try XCTUnwrap(state.openItems.selected).particles
        particles.setDrawingRegion(true)
        state.selectImagingStep(.measure)
        XCTAssertFalse(particles.isDrawingRegion)
    }

    // MARK: The door

    /// Mutation: the step tool not registered, or a verb without a tool.
    @MainActor func testTheDoorReachesTheStepsAndTheirVerbs() {
        let names = Set(MacTEMAgentDoor.allTools.map(\.name))
        XCTAssertTrue(names.contains("set_imaging_step"))
        XCTAssertEqual(AgentDoorCoverage.toolbarVerbs["Image · Particles step · Show Objects"], .tool("set_particles"))
        XCTAssertEqual(AgentDoorCoverage.toolbarVerbs["Image · Atom Columns step · Find Columns"], .tool("set_atom_columns"))
        XCTAssertEqual(AgentDoorCoverage.toolbarVerbs["FFT · Find Spots"], .tool("set_fft_spots"))
    }
}
