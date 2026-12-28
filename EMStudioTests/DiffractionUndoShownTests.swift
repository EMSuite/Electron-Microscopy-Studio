//
//  DiffractionUndoShownTests.swift
//  An undo is seen (#1408; DiffractionUndoShown.swift): a window has one Edit > Undo for all its files, so a step of a pattern that is not on
//  screen brings its file, the Diffraction room and the part with the section in front; a step that no longer fits says so and moves nothing.
//  Red before: ⌘Z changed a file nobody was looking at.
//

import Foundation
import ShellUndo
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class DiffractionUndoShownTests: XCTestCase {
    /// The demo pattern open in the Diffraction room, and an undo manager.
    @MainActor private func pattern() async throws -> (AppState, OpenItem, UndoManager) {
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.openDemo(.diffraction)?.value
        let item = try XCTUnwrap(state.openItems.selected)
        state.selectWorkspace(.diffraction)
        XCTAssertEqual(state.navigation.workspaceArea, .diffraction)
        let undo = UndoManager()
        undo.groupsByEvent = false
        return (state, item, undo)
    }

    @MainActor private func step(_ undo: UndoManager, _ body: () -> Void) {
        undo.beginUndoGrouping()
        body()
        undo.endUndoGrouping()
    }

    @MainActor func testAnUndoBringsItsFileAndRoomInFront() async throws {
        let (state, item, undo) = try await pattern()
        step(undo) { item.diffraction.steps.perform(.changeTolerance, in: undo) { $0.setTolerance(percent: 4) } }
        await state.open(urls: [DemoDocuments.latticeURL])?.value
        state.selectWorkspace(.image)
        XCTAssertNotEqual(state.openItems.selected?.id, item.id)

        undo.undo()
        XCTAssertEqual(item.diffraction.tolerancePercent, 1)
        XCTAssertEqual(state.openItems.selected?.id, item.id)
        XCTAssertEqual(state.navigation.workspaceArea, .diffraction)

        state.selectWorkspace(.image)
        undo.redo()
        XCTAssertEqual(item.diffraction.tolerancePercent, 4)
        XCTAssertEqual(state.navigation.workspaceArea, .diffraction, "a redo too")
    }

    /// The powder pattern's settings are in Powder only: the undo goes there. What shows on the pattern moves no part.
    @MainActor func testAnUndoShowsThePartWithItsSection() async throws {
        let (state, item, undo) = try await pattern()
        step(undo) { item.diffractionPowder.steps.perform(.changePowderPattern, in: undo) { $0.setReach(2) } }
        step(undo) { item.diffraction.steps.perform(.changeTolerance, in: undo) { $0.setTolerance(percent: 4) } }
        state.selectDiffractionPart(.calibrate)
        undo.undo()
        XCTAssertEqual(state.diffractionPart, .calibrate, "the pattern shows it in every part")
        undo.undo()
        XCTAssertEqual(state.diffractionPart, .powder)
        XCTAssertEqual(item.diffractionPowder.settings.ringReach, 1.5)
    }

    @MainActor func testAStepThatNoLongerFitsSaysSoAndMovesNothing() async throws {
        let (state, item, undo) = try await pattern()
        step(undo) { item.diffraction.steps.perform(.changeTolerance, in: undo) { $0.setTolerance(percent: 4) } }
        item.diffraction.setTolerance(percent: 5)
        state.selectWorkspace(.image)
        undo.undo()
        XCTAssertEqual(item.diffraction.tolerancePercent, 5)
        XCTAssertEqual(state.navigation.workspaceArea, .image)
        XCTAssertEqual(state.statusText, "Not undone: Change Tolerance no longer fits what is there now.")
    }
}
