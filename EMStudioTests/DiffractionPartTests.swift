//
//  DiffractionPartTests.swift
//  The Diffraction workspace's parts in the sidebar (#1044): Calibrate, Index, Simulate, Tilt Plan, Powder, Thickness, each showing a
//  few of the room's sections; a part the document has nothing for listed, dimmed, with its reason; the part a document opens on; the
//  sidebar route round trip; the steps the sidebar lists and where each stands (#1345); Show Next Room through the steps; the toolbar naming the part; the door reaching each row. Read as data
//  from `DiffractionPart` and on a window's state. Red before: no `DiffractionPart`; the inspector stacked up to fifteen sections and
//  the sidebar listed Diffraction as one room.
//

import DiffractoCore
import DiffractoGeometry
import DiffractoOrientation
import Foundation
import ShellAgentDoor
import SwiftUI
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class DiffractionPartTests: XCTestCase {
    private typealias Facts = DiffractionPart.Facts

    // MARK: Sections

    /// Mutation: a section in the wrong part, Display not closed in Index, Export in Thickness - red.
    func testEachPartListsItsSections() {
        XCTAssertEqual(DiffractionPart.allCases.map(\.title), ["Calibrate", "Index", "Crystal", "Simulate", "Tilt Plan", "Powder", "Thickness"])
        XCTAssertEqual(DiffractionPart.sections(.calibrate, kind: .measured), [.centre, .calibration, .display, .rings])
        XCTAssertEqual(DiffractionPart.sections(.index, kind: .measured),
                       [.phases, .index, .simulation, .crystalView, .precipitate, .display])
        XCTAssertEqual(DiffractionPart.sections(.crystal, kind: .simulation), [.phases, .orientation, .specimen, .crystalView, .precipitate])
        XCTAssertEqual(DiffractionPart.sections(.simulate, kind: .simulation), [.simulatedCalibration, .microscope, .simulation, .rings, .display])
        XCTAssertTrue(DiffractionPart.sections(.crystal, kind: .cbed).isEmpty, "the crystal is the Simulation document's")
        XCTAssertEqual(DiffractionPart.sections(.tiltPlan, kind: .measured), [.holder])
        XCTAssertEqual(DiffractionPart.sections(.powder, kind: .measured), [.phases, .powder])
        XCTAssertEqual(DiffractionPart.sections(.thickness, kind: .cbed), [.phases, .thickness, .display])
        XCTAssertEqual(DiffractionPart.sections(.thickness, kind: .measured), [.phases, .thickness, .display], "the phase is picked where it is needed (#1083)")
        XCTAssertTrue(DiffractionPart.sections(.calibrate, kind: .simulation).isEmpty)
        XCTAssertTrue(DiffractionPart.sections(.simulate, kind: .measured).isEmpty)

        XCTAssertFalse(DiffractionPart.startsClosed(.display, in: .calibrate))
        for part in [DiffractionPart.index, .simulate, .thickness] { XCTAssertTrue(DiffractionPart.startsClosed(.display, in: part)) }

        // The tables are tabs of the bottom area (#1094, #1112); the one the strip under the pattern showed is selected on its own.
        XCTAssertEqual(DiffractionPart.tables(.calibrate), [.readout])
        XCTAssertEqual(DiffractionPart.tables(.index), [.readout, .spots])
        XCTAssertEqual(DiffractionPart.tables(.simulate), [.readout, .spots])
        XCTAssertEqual(DiffractionPart.tables(.thickness), [])
        XCTAssertEqual(DiffractionPart.openingTable(.calibrate, hasMarks: true, hasSpots: true), .readout)
        for part in [DiffractionPart.calibrate, .index, .crystal, .simulate] {
            XCTAssertNil(DiffractionPart.openingTable(part, hasMarks: false, hasSpots: false), "\(part): nothing to list, no dot (#1397)")
        }
        XCTAssertEqual(DiffractionPart.openingTable(.index, hasMarks: true, hasSpots: false), .readout, "the readout until Index answers")
        XCTAssertEqual(DiffractionPart.openingTable(.index, hasMarks: true, hasSpots: true), .spots)
        XCTAssertEqual(DiffractionPart.openingTable(.simulate, hasMarks: false, hasSpots: true), .spots)
        XCTAssertNil(DiffractionPart.openingTable(.thickness, hasMarks: true, hasSpots: true))
        XCTAssertEqual(DiffractionPart.allCases.filter(DiffractionPart.showsCrystalPane), [.index, .crystal, .simulate])
    }

    /// Regrouping only: every section a document had before (#1043's list) is in one of the parts it can enter. Mutation: a section
    /// dropped from every part - red.
    func testNoSectionIsLost() {
        let facts: [Facts] = [Facts(kind: .measured, isIndexed: true), Facts(kind: .simulation), Facts(kind: .cbed)]
        for fact in facts {
            let reachable = Set(DiffractionPart.allCases.filter { DiffractionPart.unavailableReason($0, facts: fact) == nil }
                .flatMap { DiffractionPart.sections($0, kind: fact.kind) })
            XCTAssertEqual(Set(DiffractionSections.order(fact.kind)).subtracting(reachable), [], "\(fact.kind)")
        }
    }

    // MARK: Availability, opening part, status

    /// Mutation: Calibrate offered for a computed pattern, Simulate for a measured one, Tilt Plan without an orientation, Powder for an
    /// atom model, a reason missing - red.
    func testAvailabilityAndItsReasonsPerDocument() {
        func available(_ facts: Facts) -> [DiffractionPart] {
            DiffractionPart.allCases.filter { DiffractionPart.unavailableReason($0, facts: facts) == nil }
        }
        XCTAssertEqual(available(Facts(kind: .measured)), [.calibrate, .index, .powder, .thickness])
        XCTAssertEqual(available(Facts(kind: .measured, isIndexed: true)), [.calibrate, .index, .tiltPlan, .powder, .thickness])
        XCTAssertEqual(available(Facts(kind: .simulation)), [.crystal, .simulate, .tiltPlan, .powder, .thickness])
        XCTAssertEqual(available(Facts(kind: .cbed)), [.simulate, .tiltPlan, .powder, .thickness])
        XCTAssertEqual(available(Facts(kind: .simulation, hasPhase: false)), [.crystal, .simulate, .tiltPlan])
        XCTAssertEqual(DiffractionPart.unavailableReason(.thickness, facts: Facts(kind: .cbed, hasPhase: false)), DiffractionPart.noPhaseSentence)

        XCTAssertEqual(DiffractionPart.unavailableReason(.calibrate, facts: Facts(kind: .simulation)), DiffractionPart.measuredOnlySentence)
        XCTAssertEqual(DiffractionPart.unavailableReason(.simulate, facts: Facts(kind: .measured)), DiffractionPart.simulationOnlySentence)
        XCTAssertEqual(DiffractionPart.unavailableReason(.tiltPlan, facts: Facts(kind: .measured)), DiffractionPart.noOrientationSentence)
        XCTAssertEqual(DiffractionPart.unavailableReason(.powder, facts: Facts(kind: .cbed, hasPhase: false)), DiffractionPart.noPhaseSentence)
    }

    /// Mutation: a measured pattern opening on Index without a scale, a Simulation document on Calibrate, a CBED pattern on Thickness,
    /// a chosen part kept where it cannot be entered - red.
    func testTheOpeningPartPerDocument() {
        XCTAssertEqual(DiffractionPart.opening(Facts(kind: .measured)), .calibrate)
        XCTAssertEqual(DiffractionPart.opening(Facts(kind: .measured, hasScale: true)), .index)
        XCTAssertEqual(DiffractionPart.opening(Facts(kind: .simulation, hasScale: true)), .crystal)
        XCTAssertEqual(DiffractionPart.opening(Facts(kind: .cbed, hasScale: true)), .simulate)
        XCTAssertEqual(DiffractionPart.shown(chosen: .powder, facts: Facts(kind: .measured)), .powder)
        XCTAssertEqual(DiffractionPart.shown(chosen: .calibrate, facts: Facts(kind: .simulation)), .crystal)
        XCTAssertEqual(DiffractionPart.shown(chosen: nil, facts: Facts(kind: .cbed)), .simulate)
    }

    /// The steps a document lists (#1312, #1345): its own only, and every part of its kind inside one of them. Red before: six rows for
    /// every document, two to four of them dimmed. Mutation: Simulate listed for a measured pattern, Powder in no step - red.
    func testTheStepsPerDocument() {
        XCTAssertEqual(DiffractionStep.steps(.measured), [.calibrate, .index, .thickness])
        XCTAssertEqual(DiffractionStep.steps(.simulation), [.crystal, .simulate, .thickness])
        XCTAssertEqual(DiffractionStep.steps(.cbed), [.simulate, .thickness])
        for facts in [Facts(kind: .measured, isIndexed: true), Facts(kind: .simulation), Facts(kind: .cbed)] {
            for step in DiffractionStep.steps(facts.kind) {
                XCTAssertNil(DiffractionPart.unavailableReason(step.part, facts: facts), "\(facts.kind): \(step) is not dimmed")
            }
            let enterable = DiffractionPart.allCases.filter { DiffractionPart.unavailableReason($0, facts: facts) == nil }
            XCTAssertEqual(Set(DiffractionStep.steps(facts.kind).flatMap(\.parts)), Set(enterable), "\(facts.kind)")
        }
        XCTAssertNil(DiffractionPart.unavailableReason(.index, facts: Facts(kind: .measured)), "Index is never dimmed for a measured pattern")
        XCTAssertEqual(DiffractionStep.containing(.powder, kind: .measured), .index)
        XCTAssertEqual(DiffractionStep.containing(.tiltPlan, kind: .cbed), .simulate)
        XCTAssertEqual(DiffractionStep.index.parts.map(DiffractionStep.besideTitle), ["Crystal", "Tilt Plan", "Powder"])
        XCTAssertEqual(DiffractionStep.index.missingViews(Facts(kind: .measured)), "Tilt Plan needs an orientation: index the pattern first.")
        XCTAssertNil(DiffractionStep.index.missingViews(Facts(kind: .measured, isIndexed: true)))
    }

    /// The line and the tick of each step. Mutation: a tick on an answer that no longer fits the pattern, or on "not found" - red.
    func testWhereEachStepStands() {
        let en = Locale(identifier: "en_US")
        XCTAssertEqual(DiffractionStep.calibrateStanding(deltaQ: nil), .init(isDone: false, line: "No scale yet"))
        XCTAssertEqual(DiffractionStep.calibrateStanding(deltaQ: 0.0125, locale: en), .init(isDone: true, line: "0.01250 Å⁻¹/px"))

        func outcome(_ verdict: PatternIndexing.Verdict, angle: Double?, found: Bool = true, hint: PatternIndexing.ScaleHint? = nil,
                     offset: Double? = nil, spread: Double? = nil, room: Bool = false) -> PatternIndexing.Outcome {
            PatternIndexing.Outcome(phase: "Al", verdict: verdict, spots: [], explained: found ? 22 : 0, indexed: 24,
                                    orientation: found ? CrystalOrientation.identityForTests : nil, alternatives: [],
                                    zoneAxis: found ? SIMD3(0, 0, 1) : nil, zoneAxisAngle: angle.map { $0 * .pi / 180 },
                                    scale: found ? 1 : nil, misfitPercent: found ? 0.07 : nil, tiltSpread: spread, scaleHint: hint, centreOffset: offset, needsRoom: room)
        }
        func index(_ outcome: PatternIndexing.Outcome?, running: Bool = false, stale: Bool = false, scale: Bool = true) -> DiffractionStep.Standing {
            DiffractionStep.indexStanding(outcome, isRunning: running, isStale: stale, hasScale: scale, locale: en)
        }
        XCTAssertEqual(index(nil, scale: false), .init(isDone: false, line: "Needs the scale first"))
        XCTAssertEqual(index(nil), .init(isDone: false, line: "Not indexed yet"))
        XCTAssertEqual(index(nil, running: true), .init(isDone: false, line: "Indexing…"))
        XCTAssertEqual(index(outcome(.found, angle: 0.3)), .init(isDone: true, line: "Al [001]"))
        // No tick on an answer Index doubts (#1375). Red before: "poor" was done.
        XCTAssertEqual(index(outcome(.poor, angle: 2.1)), .init(isDone: false, line: "Al · 2.1° from [001], poor"))
        XCTAssertEqual(index(outcome(.tied(count: 2), angle: 0.3)), .init(isDone: true, line: "Al [001], 2 tied"))
        // An answer only a stretch or a looser match gives has no tick, tied or not (#1393).
        XCTAssertEqual(index(outcome(.possible, angle: 2.1, room: true)), .init(isDone: false, line: "Al · 2.1° from [001], possible"))
        XCTAssertEqual(index(outcome(.unsure(count: 2), angle: 2.1, room: true)), .init(isDone: false, line: "Al · 2.1° from [001], unsure between 2"))
        XCTAssertEqual(index(outcome(.tied(count: 2), angle: 0.3, room: true)), .init(isDone: false, line: "Al [001], 2 tied"))
        // What Index found to check stands in for the verdict's word (#1377). Red before: "2 tied" at half the right scale.
        let twice = PatternIndexing.ScaleHint(factor: 2, explained: 20, indexed: 20)
        XCTAssertEqual(index(outcome(.tied(count: 2), angle: 0.3, hint: twice, offset: 1)), .init(isDone: false, line: "Al [001], check the scale"))
        XCTAssertEqual(index(outcome(.tied(count: 2), angle: 0.3, offset: 1)), .init(isDone: false, line: "Al [001], check the centre"))
        XCTAssertEqual(index(outcome(.found, angle: 0.3, spread: 0.03)).line, "Al [001], tilt uncertain")
        XCTAssertEqual(index(outcome(.poor, angle: 0.3, offset: 1)).line, "Al [001], check the centre")
        XCTAssertEqual(index(outcome(.oneRow, angle: nil, found: false)), .init(isDone: false, line: "Al, only one row of spots"))
        XCTAssertEqual(index(outcome(.found, angle: 0.3), stale: true), .init(isDone: false, line: "Pattern changed: index again"))

        XCTAssertEqual(DiffractionStep.thicknessStanding(nil, isRunning: false, isCurrent: false), .init(isDone: false, line: "Not measured yet"))
        XCTAssertEqual(DiffractionStep.thicknessStanding(.failure(.noScale), isRunning: false, isCurrent: false),
                       .init(isDone: false, line: "Could not be measured"))
        XCTAssertEqual(DiffractionStep.thicknessStanding(nil, isRunning: true, isCurrent: false).line, "Measuring…")
    }

    /// More Settings holds what most patterns never need, and no section is in both lists or in none. Mutation: Phases or Index
    /// behind it, a section dropped - red.
    func testMoreSettingsHoldsTheRest() {
        for kind in [DiffractionSections.Kind.measured, .simulation, .cbed] {
            for part in DiffractionPart.allCases {
                let main = DiffractionPart.mainSections(part, kind: kind), more = DiffractionPart.moreSections(part, kind: kind)
                XCTAssertEqual(Set(main).union(more), Set(DiffractionPart.sections(part, kind: kind)), "\(kind) \(part)")
                XCTAssertTrue(Set(main).isDisjoint(with: more), "\(kind) \(part)")
            }
        }
        XCTAssertEqual(DiffractionPart.mainSections(.index, kind: .measured), [.phases, .index, .simulation])
        XCTAssertEqual(DiffractionPart.moreSections(.index, kind: .measured), [.crystalView, .precipitate, .display])
        XCTAssertEqual(DiffractionPart.mainSections(.calibrate, kind: .measured), [.centre, .calibration, .display, .rings])
    }

    /// Show Next Room and Show Previous Room step through the steps, round from the last to the first; from a view inside a step, on to
    /// the next step.
    func testNextAndPreviousStepThroughTheSteps() {
        let measured = Facts(kind: .measured)
        XCTAssertEqual(DiffractionPart.calibrate.neighbour(forward: true, facts: measured), .index)
        XCTAssertEqual(DiffractionPart.index.neighbour(forward: true, facts: measured), .thickness)
        XCTAssertEqual(DiffractionPart.powder.neighbour(forward: true, facts: measured), .thickness)
        XCTAssertEqual(DiffractionPart.powder.neighbour(forward: false, facts: measured), .calibrate)
        XCTAssertEqual(DiffractionPart.thickness.neighbour(forward: true, facts: measured), .calibrate)
        XCTAssertEqual(DiffractionPart.calibrate.neighbour(forward: false, facts: measured), .thickness)
        XCTAssertEqual(DiffractionPart.crystal.neighbour(forward: true, facts: Facts(kind: .simulation)), .simulate)
        XCTAssertNil(DiffractionPart.simulate.neighbour(forward: true, facts: Facts(kind: .cbed, hasPhase: false)))
        XCTAssertEqual(DiffractionPart.toolbarRoom(.index), "Diffraction · Index")
    }

    // MARK: On a window's state

    /// The sidebar's selection is the part shown; selecting a row shows its part; a part that cannot be entered is not; the menu's
    /// Show Next Room steps to the next part. Mutation: the route not reading the part, a refused part entered - red.
    @MainActor func testTheSidebarRouteRoundTrip() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.openDemo(.lattice)?.value
        try await waitUntil("the image to open", seconds: 30) { state.openItems.selected != nil }
        state.navigation.workspaceArea = .diffraction
        XCTAssertEqual(state.navigation.workspaceArea, .diffraction)
        state.settleDiffractionPart(restored: nil)
        let facts = try XCTUnwrap(state.diffractionPartFacts)
        XCTAssertEqual(facts.kind, .measured)
        XCTAssertEqual(state.diffractionPart, DiffractionPart.opening(facts))
        XCTAssertEqual(state.sidebarRoute.wrappedValue, .diffractionPart(state.diffractionPart))
        XCTAssertEqual(state.diffractionSteps, [.calibrate, .index, .thickness])
        XCTAssertEqual(state.diffractionStanding(.index)?.isDone, false)

        state.selectDiffractionPart(.powder)
        XCTAssertEqual(state.diffractionPart, .powder)
        XCTAssertEqual(state.sidebarRoute.wrappedValue, .diffractionPart(.index), "Powder is a view inside Index: its row stays selected")
        state.sidebarRoute.wrappedValue = .diffractionPart(.simulate)
        XCTAssertEqual(state.diffractionPart, .powder, "a measured pattern has no Simulate")

        XCTAssertTrue(state.canShowNeighbour(forward: true))
        state.showNeighbour(forward: true)
        XCTAssertEqual(state.diffractionPart, .thickness)
        XCTAssertEqual(state.navigation.workspaceArea, .diffraction)
        // A restored part is taken only when none is chosen yet.
        state.settleDiffractionPart(restored: .calibrate)
        XCTAssertEqual(state.diffractionPart, .thickness)
    }

    /// The source draws the parts from the data: the sidebar's rows, the inspector's sections, the toolbar's name.
    func testTheViewsDrawTheParts() throws {
        let root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
        func source(_ path: String) throws -> String { try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }
        XCTAssertTrue(try source("EMStudio/UI/WorkspaceSidebar.swift").contains("ForEach(appState.listedDiffractionSteps) { step in"))
        XCTAssertTrue(try source("EMStudio/UI/DiffractionRoomInspector.swift").contains("DiffractionPart.mainSections(part, kind: kind)"))
        XCTAssertTrue(try source("EMStudio/UI/ToolbarDisplay.swift").contains("DiffractionPart.toolbarRoom(appState.diffractionPart)"))
    }

    // MARK: The door

    /// Each of the seven parts names a registered tool; get_window says the part. Mutation: a row without a tool - red.
    @MainActor func testTheDoorReachesEachPart() {
        let names = Set(MacTEMAgentDoor.allTools.map(\.name))
        XCTAssertTrue(names.contains("set_diffraction_part"))
        XCTAssertEqual(Set(AgentDoorCoverage.diffractionParts.keys), Set(DiffractionPart.allCases.map(\.identifier)))
        for (row, reach) in AgentDoorCoverage.diffractionParts {
            guard case .tool(let name) = reach else { XCTFail("\(row): reached by a tool"); continue }
            XCTAssertTrue(names.contains(name), "\(row) names \(name)")
        }
        let tool = MacTEMAgentDoor.allTools.first { $0.name == "set_diffraction_part" }
        XCTAssertEqual(tool?.parameters.map(\.name), ["part"])
        XCTAssertEqual(tool?.acts, true)
    }
}
