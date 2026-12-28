//
//  ColumnAnalysisTests.swift
//  The Atom Columns step's owner: when it computes, what stays while it does, undo of the changes made by hand, and the saved work.
//

import Foundation
import ImagoColumns
import ImagoCore
import TEMCore
import TEMSession
import XCTest

nonisolated final class ColumnAnalysisTests: XCTestCase {
    @MainActor private func model() -> ColumnAnalysis {
        let model = ColumnAnalysis(), image = PlantedColumns.image()
        model.image = { image }
        return model
    }

    @MainActor private func manager() -> UndoManager {
        let manager = UndoManager()
        manager.groupsByEvent = false
        return manager
    }

    /// Runs a change inside a group of its own, as an event does.
    @MainActor private func step(_ manager: UndoManager, _ model: ColumnAnalysis, _ body: () -> Task<Void, Never>?) async {
        manager.beginUndoGrouping()
        await body()?.value
        manager.endUndoGrouping()
        await model.settled()
    }

    @MainActor func testColumnsAreThoseOfTheSettingsUntilOneMoves() async {
        let model = model()
        XCTAssertFalse(model.isCurrent)
        XCTAssertNil(model.work, "nothing was done yet")
        model.find()
        XCTAssertTrue(model.isComputing)
        await model.settled()
        XCTAssertFalse(model.isComputing)
        XCTAssertTrue(model.isCurrent)
        let count = model.report?.columns.count
        XCTAssertEqual(count, PlantedColumns.points(width: 256, height: 224).count)
        model.setSettings { $0.fitRadius = 0.3 }
        XCTAssertFalse(model.isCurrent)
        XCTAssertEqual(model.report?.columns.count, count, "what was found stays on screen")
    }

    @MainActor func testSettingsAreHeldToTheirRanges() {
        let model = model()
        model.setSettings { $0.separation = 0; $0.fitRadius = 7; $0.weakest = .nan }
        XCTAssertEqual(model.settings.separation, 1)
        XCTAssertEqual(model.settings.fitRadius, 0.5)
        XCTAssertNil(model.settings.weakest)
    }

    @MainActor func testThePreviewFollowsTheSettings() async {
        let model = model()
        model.updatePreview()
        await model.settled()
        XCTAssertEqual(model.preview?.settings, model.settings)
        XCTAssertNil(model.updatePreview(), "it is there already")
        model.setSettings { $0.separation = 5 }
        model.updatePreview()
        await model.settled()
        XCTAssertEqual(model.preview?.search?.separation, 5)
    }

    @MainActor func testDeletingAndAddingCanBeUndone() async throws {
        let model = model(), manager = manager()
        model.find()
        await model.settled()
        let n = try XCTUnwrap(model.report?.columns.count), first = try XCTUnwrap(model.report?.columns[10])
        model.select(11)
        await step(manager, model) { model.delete(11, undoIn: manager) }
        XCTAssertEqual(model.report?.columns.count, n - 1)
        XCTAssertNil(model.selected, "the column selected is gone")
        XCTAssertEqual(manager.undoActionName, "Delete Column")
        await step(manager, model) { model.add(x: first.column.x, y: first.column.y, undoIn: manager) }
        XCTAssertEqual(model.report?.columns.count, n)
        XCTAssertEqual(manager.undoActionName, "Add Column")
        manager.undo()
        await model.settled()
        XCTAssertEqual(model.report?.columns.count, n - 1)
        manager.undo()
        await model.settled()
        XCTAssertEqual(model.report?.columns.count, n)
        XCTAssertEqual(model.report?.column(11), first)
        manager.redo()
        await model.settled()
        XCTAssertEqual(model.report?.columns.count, n - 1)
    }

    /// Two columns deleted one right after the other are both gone, and each has its own step.
    @MainActor func testQuickChangesAreAllMade() async throws {
        let model = model(), manager = manager()
        model.find()
        await model.settled()
        let n = try XCTUnwrap(model.report?.columns.count)
        manager.beginUndoGrouping()
        model.delete(3)
        model.delete(5)
        await model.settled()
        manager.endUndoGrouping()
        XCTAssertEqual(model.report?.columns.count, n - 2)
        XCTAssertEqual(model.edits.count, 2)
    }

    /// A change made while a search runs is made on its columns, and does not stop it.
    @MainActor func testAChangeDuringASearchWaitsForIt() async throws {
        let model = model()
        model.find()
        await model.settled()
        let n = try XCTUnwrap(model.report?.columns.count)
        model.setSettings { $0.fitRadius = 0.3 }
        model.find()
        model.delete(3)
        await model.settled()
        XCTAssertTrue(model.isCurrent)
        XCTAssertEqual(model.report?.columns.count, n - 1)
    }

    @MainActor func testAColumnThatCannotBeAddedLeavesNothingToUndo() async throws {
        let model = model(), manager = manager()
        model.find()
        await model.settled()
        let first = try XCTUnwrap(model.report?.columns[0].column)
        await step(manager, model) { model.add(x: first.x, y: first.y, undoIn: manager) }
        XCTAssertEqual(model.failure, "There is a column here already.")
        XCTAssertEqual(model.edits, [])
        XCTAssertEqual(manager.undoActionName, "")
        XCTAssertNotNil(model.report)
        await step(manager, model) { model.delete(1, undoIn: manager) }
        XCTAssertNil(model.failure, "the next change clears it")
    }

    @MainActor func testDistancesAndStrainAreMadeWhenShown() async throws {
        let model = model()
        model.find()
        await model.settled()
        XCTAssertNil(model.distances)
        model.setShow(.distances)
        await model.settled()
        XCTAssertEqual(try XCTUnwrap(model.distances).mean, PlantedColumns.rowGap, accuracy: 0.02)
        model.setDistances(kind: .columnToColumn)
        await model.settled()
        XCTAssertEqual(model.distances?.kind, .columnToColumn)
        model.setDistances(direction: 99)
        XCTAssertEqual(model.direction, 0, "there is no such direction")
        model.setShow(.strain)
        await model.settled()
        XCTAssertNotNil(model.strain)
        model.setReference(PixelCrop(row: 0, col: 0, height: 5, width: 5))
        await model.settled()
        XCTAssertNil(model.strain)
        XCTAssertEqual(model.viewFailure, ColumnFailure.emptyReference.errorDescription)
        model.setReference(nil)
        await model.settled()
        XCTAssertNotNil(model.strain)
        XCTAssertNil(model.viewFailure)
    }

    /// The distances shown follow a change by hand, along the same direction.
    @MainActor func testWhatIsShownFollowsTheColumns() async throws {
        let model = model()
        model.find()
        await model.settled()
        model.setShow(.distances)
        model.setDistances(kind: .columnToColumn, direction: 2)
        await model.settled()
        let before = try XCTUnwrap(model.distances), direction = try XCTUnwrap(model.report).directions[2]
        model.delete(20)
        await model.settled()
        let after = try XCTUnwrap(model.distances), now = try XCTUnwrap(model.report).directions[model.direction]
        XCTAssertLessThan(after.links.count, before.links.count)
        XCTAssertEqual(ColumnFormat.angle(now), ColumnFormat.angle(direction), accuracy: 1)
    }

    @MainActor func testStoppingKeepsWhatWasFound() async throws {
        let model = model()
        model.find()
        await model.settled()
        let edits = model.edits
        model.find()
        model.delete(4)
        model.stop()
        await model.settled()
        XCTAssertFalse(model.isComputing)
        XCTAssertEqual(model.edits, edits)
        XCTAssertNotNil(model.report)
    }

    /// The nearest column to a tap, and none when the tap is far from all.
    @MainActor func testATapFindsTheNearestColumn() async throws {
        let model = model()
        model.find()
        await model.settled()
        let column = try XCTUnwrap(model.report?.column(9)?.column)
        XCTAssertEqual(model.column(near: column.x + 2, column.y - 1, within: 6), 9)
        XCTAssertNil(model.column(near: column.x + 7, column.y + 1, within: 3))
    }

    @MainActor func testTheWorkComesBack() async throws {
        let model = model()
        model.setSettings { $0.separation = 9 }
        model.find()
        await model.settled()
        model.delete(7)
        await model.settled()
        model.setShow(.strain)
        model.setStrain(.rotation)
        model.setReference(PixelCrop(row: 10, col: 20, height: 100, width: 120))
        await model.settled()
        let work = try JSONDecoder().decode(ColumnWork.self, from: JSONEncoder().encode(XCTUnwrap(model.work)))
        let other = self.model()
        other.restore(work)
        await other.settled()
        XCTAssertEqual(other.report?.columns, model.report?.columns)
        XCTAssertEqual(other.strain?.reference, model.strain?.reference)
        XCTAssertEqual(other.work, work)
        XCTAssertTrue(other.isCurrent)
    }

    @MainActor func testANewImageForgetsWhatWasFound() async {
        let model = model(), manager = manager()
        model.find()
        await model.settled()
        await step(manager, model) { model.delete(2, undoIn: manager) }
        model.setSettings { $0.separation = 9 }
        model.find()
        model.reset()
        await model.settled()
        XCTAssertNil(model.report)
        XCTAssertEqual(model.edits, [])
        XCTAssertFalse(model.isComputing)
        XCTAssertFalse(manager.canUndo)
        XCTAssertEqual(model.settings.separation, 9, "the settings are the person's")
    }
}
