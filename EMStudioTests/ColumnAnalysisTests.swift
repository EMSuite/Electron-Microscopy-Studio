//
//  ColumnAnalysisTests.swift
//  The Atom Columns step's owner: when it computes, what stays while it does, undo of the changes made by hand, and the saved work.
//

import Foundation
import ImagoColumns
import ImagoCore
import Observation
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
    @MainActor private func step(_ manager: UndoManager, _ model: ColumnAnalysis, _ body: () -> Void) async {
        manager.beginUndoGrouping()
        body()
        await model.settled()
        manager.endUndoGrouping()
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

    /// The points of a search are drawn before it and while a setting is moved after it; a view that asks twice gets the same marks.
    @MainActor func testThePictureFollowsWhatIsShown() async throws {
        let model = model()
        XCTAssertNil(model.picture)
        XCTAssertNil(model.chart)
        XCTAssertNil(model.words())
        XCTAssertNil(model.separation)
        model.updatePreview()
        await model.settled()
        XCTAssertTrue(model.showsPreview)
        let before = try XCTUnwrap(model.picture)
        XCTAssertTrue(before.ellipses.isEmpty)
        XCTAssertEqual(model.words()?.title, "\(before.dots.count) places to start from")
        XCTAssertEqual(model.separation, model.preview?.search?.separation)
        XCTAssertGreaterThanOrEqual(model.largestSeparation, model.separation ?? 0)
        XCTAssertTrue(before === model.picture)
        XCTAssertEqual(model.chart?.xTitle, "Smallest distance (nm)")
        XCTAssertTrue(model.rows.isEmpty)
        model.find()
        await model.settled()
        XCTAssertFalse(model.showsPreview)
        let columns = try XCTUnwrap(model.picture)
        XCTAssertEqual(columns.ellipses.count, model.report?.columns.count)
        XCTAssertEqual(model.words()?.title.hasPrefix("\(columns.dots.count) columns · "), true)
        model.select(3)
        XCTAssertEqual(model.words()?.title.hasPrefix("Column 3: nearest"), true)
        XCTAssertEqual(model.rows.map(\.id), model.report?.columns.map(\.id))
        model.setShow(.distances)
        await model.settled()
        XCTAssertEqual(model.picture?.range?.unit, "nm")
        XCTAssertEqual(model.words()?.title.hasPrefix("Rows "), true)
        XCTAssertEqual(model.chart?.marksZero, false)
        model.setShow(.strain)
        await model.settled()
        XCTAssertEqual(model.picture?.range?.unit, "%")
        model.setStrain(.rotation)
        XCTAssertEqual(model.picture?.range?.unit, "°")
        XCTAssertEqual(model.chart?.marksZero, true)
        model.setShow(.columns)
        XCTAssertEqual(model.picture?.ellipses.count, columns.ellipses.count)
        model.setSettings { $0.separation = 5 }
        XCTAssertFalse(model.showsPreview, "the columns stay until the points of the new setting are there")
        model.updatePreview()
        await model.settled()
        XCTAssertTrue(model.showsPreview)
        XCTAssertEqual(model.picture?.ellipses.count, 0)
        model.reset()
        XCTAssertNil(model.picture)
    }

    @MainActor func testAFailureGoesWithTheSettingsItWasOf() async {
        let model = model()
        model.setSettings { $0.separation = 200 }
        model.find()
        await model.settled()
        XCTAssertNotNil(model.failure)
        model.setSettings { $0.separation = 200 }
        XCTAssertNotNil(model.failure, "nothing changed")
        model.setSettings { $0.separation = 6 }
        XCTAssertNil(model.failure)
        model.setSettings { $0.separation = 200 }
        model.find()
        model.setSettings { $0.separation = 6 }
        await model.settled()
        XCTAssertNil(model.failure, "the search was of settings that moved on")
    }

    func testTheSecondPressOfADoubleClickIsNone() {
        var presses = RepeatedPress()
        let start = Date(timeIntervalSince1970: 0)
        XCTAssertFalse(presses.isRepeat(x: 10, y: 10, at: start))
        XCTAssertTrue(presses.isRepeat(x: 11, y: 12, at: start.addingTimeInterval(0.2)))
        XCTAssertFalse(presses.isRepeat(x: 40, y: 12, at: start.addingTimeInterval(0.4)), "another place")
        XCTAssertFalse(presses.isRepeat(x: 40, y: 12, at: start.addingTimeInterval(2)), "later")
    }

    @MainActor func testAToolIsInHandOnlyWhereItHasAUse() async {
        let model = model()
        model.setTool(.add)
        XCTAssertEqual(model.tool, .select, "there is no column yet")
        model.find()
        await model.settled()
        XCTAssertEqual(model.tool, .add)
        model.setTool(.reference)
        XCTAssertEqual(model.tool, .select, "a reference belongs to the strain")
        model.setShow(.strain)
        XCTAssertEqual(model.tool, .select)
        model.setTool(.reference)
        XCTAssertEqual(model.tool, .reference)
        model.setShow(.columns)
        XCTAssertEqual(model.tool, .select)
        model.setTool(.add)
        model.reset()
        model.find()
        await model.settled()
        XCTAssertEqual(model.tool, .select)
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
        for id in [3, 5] {
            manager.beginUndoGrouping()
            model.delete(id, undoIn: manager)
            manager.endUndoGrouping()
        }
        model.delete(5)
        XCTAssertEqual(model.edits.count, 2, "the second press on the same column is none")
        await model.settled()
        XCTAssertEqual(model.report?.columns.count, n - 2)
        // Both are taken back while the first undo is still being computed.
        manager.undo()
        manager.undo()
        await model.settled()
        XCTAssertEqual(model.report?.columns.count, n)
        manager.redo()
        manager.redo()
        await model.settled()
        XCTAssertEqual(model.report?.columns.count, n - 2)
    }

    /// A change is taken back while it is still being made.
    @MainActor func testAChangeIsUndoneBeforeItIsThere() async throws {
        let model = model(), manager = manager()
        model.find()
        await model.settled()
        let report = try XCTUnwrap(model.report)
        manager.beginUndoGrouping()
        model.delete(3, undoIn: manager)
        manager.endUndoGrouping()
        manager.undo()
        XCTAssertFalse(model.isComputing, "the columns shown are the right ones already")
        await model.settled()
        XCTAssertTrue(model.report === report)
        XCTAssertTrue(manager.canRedo)
    }

    /// Places in pixels stay under a new scale, and so do the steps that made them. Mutation: the undo forgotten with the lengths.
    @MainActor func testANewScaleKeepsTheUndoOfTheChanges() async throws {
        let model = model(), manager = manager()
        model.find()
        await model.settled()
        let n = try XCTUnwrap(model.report?.columns.count)
        await step(manager, model) { model.delete(9, undoIn: manager) }
        model.scaleChanged()
        await model.settled()
        XCTAssertEqual(model.report?.columns.count, n - 1)
        XCTAssertTrue(manager.canUndo)
        manager.undo()
        await model.settled()
        XCTAssertEqual(model.report?.columns.count, n)
        XCTAssertEqual(model.edits, [])
        model.reset()
        XCTAssertFalse(manager.canRedo, "another image: nothing of the old one comes back")
    }

    /// The scale can change twice before the first new search has landed (a session file's scale in place of one set by hand). The columns stay
    /// those of the settings they were found with. Mutation: the second search takes the settings moved since, which nobody has searched with.
    @MainActor func testTwoNewScalesInOneGoKeepTheColumnsSettings() async throws {
        let model = model()
        model.setSettings { $0.fitRadius = 0.35 }
        model.find()
        await model.settled()
        model.setSettings { $0.fitRadius = 0.3 }
        model.scaleChanged()
        model.scaleChanged()
        XCTAssertEqual(model.work?.fitRadius, 0.35, "what comes back with the file")
        await model.settled()
        XCTAssertEqual(model.report?.settings.fitRadius, 0.35)
        XCTAssertEqual(model.settings.fitRadius, 0.3)
        XCTAssertFalse(model.isCurrent)

        // The same without the pixels: the search waits for them.
        let image = PlantedColumns.image()
        model.image = { nil }
        model.releasePixels()
        model.scaleChanged()
        model.scaleChanged()
        XCTAssertNil(model.report)
        model.image = { image }
        model.refresh()
        await model.settled()
        XCTAssertEqual(model.report?.settings.fitRadius, 0.35)
        XCTAssertEqual(model.settings.fitRadius, 0.3)
    }

    /// Work that comes back while the start points are being read stops that: the views hear that they have to ask again. Red before: the points
    /// never came, and the settings showed a weakest column of 2 %.
    @MainActor func testStartPointsDroppedOnTheWayAreAskedForAgain() async throws {
        let model = model()
        model.updatePreview()
        let before = model.previewDrops
        model.reset()
        XCTAssertGreaterThan(model.previewDrops, before)
        XCTAssertNil(model.preview)
        model.updatePreview()
        await model.settled()
        XCTAssertNotNil(model.preview)

        model.find()
        await model.settled()
        let weakest = try XCTUnwrap(model.report?.search.relativeThreshold)
        model.releasePixels()
        XCTAssertNil(model.preview)
        XCTAssertEqual(model.weakest, weakest, "the search's own, while there are no start points")
    }

    /// Pixels that are not square, then a scale set by hand that makes them so. Red before: no start points until a setting moved.
    @MainActor func testStartPointsAreAskedForAfterAFailedReading() async throws {
        let good = PlantedColumns.image(), axis = try XCTUnwrap(good.x), model = ColumnAnalysis()
        let long = AxisCalibration(scale: axis.scale * 2, unit: axis.unit)
        var shown = good.withAxes(x: axis, y: long)
        model.image = { shown }
        model.updatePreview()
        await model.settled()
        XCTAssertNotNil(model.failure)
        let before = model.previewDrops
        shown = good
        model.scaleChanged()
        XCTAssertGreaterThan(model.previewDrops, before)
        model.updatePreview()
        await model.settled()
        XCTAssertNotNil(model.preview?.search)
    }

    /// Set and read on the main actor only.
    private final class Heard: @unchecked Sendable { var isTold = false }

    /// The work is written as it changes. Red before: with a search running nothing followed the settings.
    @MainActor func testTheWorkIsFollowedDuringASearch() {
        let model = model()
        model.find()
        let heard = Heard()
        withObservationTracking { _ = model.work } onChange: { heard.isTold = true }
        model.stop()
        model.setSettings { $0.fitRadius = 0.3 }
        XCTAssertTrue(heard.isTold)
        XCTAssertEqual(model.work?.fitRadius, 0.3)
    }

    /// Mutation: the changes made by hand, or a setting, left.
    @MainActor func testStartOverClearsTheStep() async throws {
        let model = model(), manager = manager()
        model.setSettings { $0.fitRadius = 0.3 }
        model.find()
        await model.settled()
        await step(manager, model) { model.delete(9, undoIn: manager) }
        model.setShow(.strain)
        XCTAssertNotNil(model.work)
        model.startOver()
        await model.settled()
        XCTAssertNil(model.work)
        XCTAssertNil(model.report)
        XCTAssertEqual(model.settings, ColumnSettings())
        XCTAssertEqual(model.show, .columns)
        XCTAssertFalse(manager.canUndo)
    }

    /// Why a column was not added is a word about the columns. Mutation: it stood in the place of the distances and the strain.
    @MainActor func testARefusedColumnIsNotSaidOverTheDistances() async throws {
        let model = model()
        model.find()
        await model.settled()
        let first = try XCTUnwrap(model.report?.columns.first?.column)
        model.add(x: first.x, y: first.y)
        await model.settled()
        XCTAssertNotNil(model.changeFailure)
        model.setShow(.distances)
        XCTAssertNil(model.changeFailure)
        model.setShow(.columns)
        model.add(x: first.x, y: first.y)
        await model.settled()
        XCTAssertNotNil(model.changeFailure)
        model.select(1)
        XCTAssertNil(model.changeFailure, "the person went on")
    }

    /// Undo, and a column added at a place where one is, while a search runs.
    @MainActor func testASearchTakesTheChangesMadeMeanwhile() async throws {
        let model = model(), manager = manager()
        model.find()
        await model.settled()
        let n = try XCTUnwrap(model.report?.columns.count), first = try XCTUnwrap(model.report?.columns[0].column)
        await step(manager, model) { model.delete(9, undoIn: manager) }
        model.setSettings { $0.fitRadius = 0.3 }
        model.find()
        manager.undo()
        model.add(x: first.x, y: first.y, undoIn: manager)
        await model.settled()
        XCTAssertTrue(model.isCurrent)
        XCTAssertEqual(model.report?.columns.count, n)
        XCTAssertEqual(model.edits, [])
        XCTAssertEqual(model.changeFailure, "There is a column here already.")
        XCTAssertNil(model.failure)
        XCTAssertFalse(manager.canUndo)
    }

    /// A search that fails leaves its reason, whatever was changed by hand meanwhile, and the change is made in the columns that stay.
    @MainActor func testAFailedSearchKeepsItsReason() async throws {
        let model = model()
        model.find()
        await model.settled()
        let n = try XCTUnwrap(model.report?.columns.count)
        model.setSettings { $0.separation = 200 }
        model.find()
        model.delete(3)
        await model.settled()
        XCTAssertNotNil(model.failure)
        XCTAssertFalse(model.isCurrent)
        XCTAssertEqual(model.report?.columns.count, n - 1)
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
        XCTAssertEqual(model.changeFailure, "There is a column here already.")
        XCTAssertEqual(model.edits, [])
        XCTAssertEqual(manager.undoActionName, "")
        XCTAssertNotNil(model.report)
        await step(manager, model) { model.delete(1, undoIn: manager) }
        XCTAssertNil(model.changeFailure, "the next change clears it")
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
        model.setReference(PixelCrop(row: 0, col: 900, height: 50, width: 50))
        await model.settled()
        XCTAssertNil(model.strain, "a box beside the image is not the whole image")
        XCTAssertEqual(model.viewFailure, ColumnFailure.emptyReference.errorDescription)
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

    /// With the first direction's columns thinned out the directions change places, and the one measured is followed.
    @MainActor func testTheDirectionMeasuredIsFollowed() async throws {
        let width = 256, height = 224
        let model = ColumnAnalysis()
        // Two images of the same lattice, stretched a little so that its two diagonals, of one length, come in another order.
        func image(_ turn: Double) -> CalibratedImage { PlantedColumns.image(width: width, height: height, turn: turn) }
        var shown = image(0.0005)
        model.image = { shown }
        model.find()
        await model.settled()
        model.setShow(.distances)
        let count = try XCTUnwrap(model.report).directions.count
        for k in 0..<count {
            shown = image(0.0005)
            model.find()
            await model.settled()
            model.setDistances(direction: k)
            await model.settled()
            let angle = ColumnFormat.angle(try XCTUnwrap(model.report).directions[model.direction])
            shown = image(-0.0005)
            model.find()
            await model.settled()
            // Up and down are one direction.
            let turned = abs(ColumnFormat.angle(try XCTUnwrap(model.report).directions[model.direction]) - angle)
            XCTAssertLessThan(min(turned, 180 - turned), 2)
            XCTAssertEqual(model.distances?.direction, model.direction)
        }
    }

    /// Changes that can no longer be made (the image has unequal axes now) end with a sentence, not in a circle.
    @MainActor func testAChangeThatFailsIsNotTriedForEver() async throws {
        var image = PlantedColumns.image()
        let model = ColumnAnalysis()
        model.image = { image }
        model.find()
        await model.settled()
        let first = try XCTUnwrap(model.report?.columns[0].column)
        model.delete(1)
        model.add(x: first.x, y: first.y)
        await model.settled()
        image = image.withAxes(x: image.x, y: AxisCalibration(scale: 1, unit: "nm"))
        model.delete(5)
        await model.settled()
        XCTAssertFalse(model.isComputing)
        XCTAssertEqual(model.changeFailure, ColumnFailure.unequalPixels.errorDescription)
        XCTAssertNil(model.failure, "the last search was fine")
        model.add(x: first.x, y: first.y)
        await model.settled()
        XCTAssertEqual(model.changeFailure, ColumnFailure.unequalPixels.errorDescription, "still the reason")
        // With the right image back, the next change brings the one that failed along: the fifth is deleted, then fitted again.
        let n = try XCTUnwrap(model.report?.columns.count), fifth = try XCTUnwrap(model.report?.column(5)?.column)
        image = PlantedColumns.image()
        model.add(x: fifth.x, y: fifth.y)
        await model.settled()
        XCTAssertNil(model.changeFailure)
        XCTAssertNil(model.report?.column(5))
        XCTAssertEqual(model.report?.columns.count, n)
        XCTAssertEqual(model.report?.edits, model.edits)
    }

    /// Columns deleted at any moment while one is being fitted: no change is lost.
    @MainActor func testADeleteDuringAnAddLosesNothing() async throws {
        for k in 0..<12 {
            let model = model()
            model.find()
            await model.settled()
            let n = try XCTUnwrap(model.report?.columns.count), first = try XCTUnwrap(model.report?.columns[0].column)
            model.delete(1)
            await model.settled()
            model.add(x: first.x, y: first.y)
            try await Task.sleep(for: .microseconds(400 * k))
            model.delete(7)
            await model.settled()
            XCTAssertEqual(model.report?.columns.count, n - 1, "\(k)")
            XCTAssertEqual(model.report?.edits, model.edits, "\(k)")
            XCTAssertNil(model.report?.column(7), "\(k)")
        }
    }

    /// A column being added is dropped by Stop, by an undo, and with the pixels; one whose neighbours change meanwhile is fitted again.
    @MainActor func testAColumnBeingAddedGivesWay() async throws {
        let image = PlantedColumns.image(), manager = manager()
        var isThere = true
        let model = ColumnAnalysis()
        model.image = { isThere ? image : nil }
        model.find()
        await model.settled()
        let n = try XCTUnwrap(model.report?.columns.count), first = try XCTUnwrap(model.report?.columns[0].column)
        await step(manager, model) { model.delete(1, undoIn: manager) }
        await step(manager, model) { model.delete(2, undoIn: manager) }
        model.add(x: first.x, y: first.y, undoIn: manager)
        model.stop()
        await model.settled()
        XCTAssertEqual(model.edits.count, 2)
        model.add(x: first.x, y: first.y, undoIn: manager)
        manager.undo()
        await model.settled()
        XCTAssertEqual(model.report?.columns.count, n - 1)
        XCTAssertTrue(manager.canRedo)
        manager.redo()
        await model.settled()
        XCTAssertEqual(model.report?.columns.count, n - 2)
        model.add(x: first.x, y: first.y)
        model.releasePixels()
        await model.settled()
        XCTAssertEqual(model.edits.count, 2)
        isThere = false
        model.add(x: first.x, y: first.y)
        await model.settled()
        XCTAssertEqual(model.changeFailure, ColumnFailure.noPixels.errorDescription)
        isThere = true
        model.add(x: first.x, y: first.y)
        model.delete(7)
        await model.settled()
        XCTAssertEqual(model.report?.columns.count, n - 2)
        XCTAssertEqual(model.report?.columns.last?.isAdded, true)
    }

    /// A search goes on with its own settings when a change by hand starts it again, and what is kept with the file are those of the columns on screen.
    @MainActor func testASearchKeepsItsOwnSettings() async throws {
        let model = model()
        model.find()
        await model.settled()
        model.setSettings { $0.fitRadius = 0.3 }
        model.find()
        model.setSettings { $0.fitRadius = 0.5 }
        model.delete(3)
        await model.settled()
        XCTAssertEqual(model.report?.settings.fitRadius, 0.3)
        XCTAssertEqual(model.settings.fitRadius, 0.5)
        XCTAssertEqual(model.work?.fitRadius, 0.3)
    }

    /// Another search numbers the columns anew. The one selected stays the one at its place.
    @MainActor func testTheSelectionStaysAtItsPlace() async throws {
        let model = ColumnAnalysis()
        var image = PlantedColumns.image()
        model.image = { image }
        model.find()
        await model.settled()
        let old = try XCTUnwrap(model.report?.column(40)?.column)
        model.select(40)
        // The same columns, brightest first in another order.
        let ramp = image.pixels.enumerated().map { $1 * (1 + Float($0 % 256) / 256) }
        image = PlantedColumns.image(ramp, width: 256, height: 224)
        model.find()
        await model.settled()
        let id = try XCTUnwrap(model.selected), now = try XCTUnwrap(model.report?.column(id)?.column)
        XCTAssertNotEqual(id, 40)
        XCTAssertEqual(hypot(now.x - old.x, now.y - old.y), 0, accuracy: 0.5)
    }

    @MainActor func testStoppingKeepsWhatWasFound() async throws {
        let model = model()
        model.find()
        await model.settled()
        let n = try XCTUnwrap(model.report?.columns.count)
        model.setSettings { $0.fitRadius = 0.3 }
        model.find()
        model.delete(4)
        model.add(x: 100, y: 100)
        model.stop()
        await model.settled()
        XCTAssertFalse(model.isComputing)
        XCTAssertFalse(model.isCurrent, "the search was stopped")
        XCTAssertEqual(model.report?.columns.count, n - 1, "the column deleted is deleted, the one not added yet is not there")
        XCTAssertEqual(model.report?.edits, model.edits)
    }

    /// Settings tried and taken back while their preview is made: the one shown is of the settings now.
    @MainActor func testAPreviewOfSettingsTakenBackDoesNotLand() async throws {
        let model = model()
        model.updatePreview()
        await model.settled()
        let first = try XCTUnwrap(model.preview)
        model.setSettings { $0.separation = 5 }
        let late = model.updatePreview()
        model.setSettings { $0.separation = nil }
        model.updatePreview()
        await late?.value
        await model.settled()
        XCTAssertTrue(model.preview === first)
    }

    /// The pixels go while a change is made, and come back.
    @MainActor func testTheColumnsAreBroughtUpToDateWithThePixels() async throws {
        let image = PlantedColumns.image(), manager = manager()
        var isThere = true
        let model = ColumnAnalysis()
        model.image = { isThere ? image : nil }
        model.find()
        await model.settled()
        model.updatePreview()
        await model.settled()
        let n = try XCTUnwrap(model.report?.columns.count), first = try XCTUnwrap(model.report?.columns[0].column)
        await step(manager, model) { model.delete(1, undoIn: manager) }
        await step(manager, model) { model.add(x: first.x, y: first.y, undoIn: manager) }
        manager.undo()
        await model.settled()
        XCTAssertEqual(model.report?.columns.count, n - 1)
        isThere = false
        model.releasePixels()
        XCTAssertNil(model.preview)
        manager.redo()
        await model.settled()
        XCTAssertEqual(model.edits.count, 2, "the step is not lost")
        XCTAssertEqual(model.report?.columns.count, n - 1, "adding needs the pixels")
        isThere = true
        model.refresh()
        await model.settled()
        XCTAssertEqual(model.report?.columns.count, n)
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

    /// Work given back before the pixels are there is kept, and the columns are found with them.
    @MainActor func testWorkWithoutPixelsWaitsForThem() async throws {
        var work = ColumnWork()
        work.isFound = true
        work.edits = [ColumnWork.Edit(change: "remove", x: 0, y: 0), ColumnWork.Edit(change: "of a later version", x: 0, y: 0)]
        let image = PlantedColumns.image()
        var isThere = false
        let model = ColumnAnalysis()
        model.image = { isThere ? image : nil }
        XCTAssertNil(model.restore(work))
        XCTAssertEqual(model.work?.isFound, true)
        XCTAssertEqual(model.edits.count, 1)
        isThere = true
        model.refresh()
        XCTAssertTrue(model.isComputing)
        model.releasePixels()
        XCTAssertEqual(model.work?.isFound, true, "the pixels went before the columns were there")
        model.refresh()
        await model.settled()
        XCTAssertNotNil(model.report)
    }

    /// A file of another version: words this one does not know and fields that are missing cost only themselves.
    @MainActor func testWorkOfAnotherVersionIsReadAsFarAsItGoes() async throws {
        let json = #"{"show": "polarisation", "separation": 9, "component": "exy", "somethingNew": [1]}"#
        let model = model()
        model.restore(try JSONDecoder().decode(ColumnWork.self, from: Data(json.utf8)))
        XCTAssertEqual(model.settings.separation, 9)
        XCTAssertEqual(model.show, .columns)
        XCTAssertEqual(model.component, .exy)
        XCTAssertNil(model.report)
    }

    @MainActor func testANewImageForgetsWhatWasFound() async {
        let model = model(), manager = manager()
        model.find()
        await model.settled()
        await step(manager, model) { model.delete(2, undoIn: manager) }
        model.setSettings { $0.separation = 9 }
        model.setReference(PixelCrop(row: 0, col: 0, height: 50, width: 50))
        model.find()
        model.reset()
        await model.settled()
        XCTAssertNil(model.reference)
        XCTAssertNil(model.report)
        XCTAssertEqual(model.edits, [])
        XCTAssertFalse(model.isComputing)
        XCTAssertFalse(manager.canUndo)
        XCTAssertEqual(model.settings.separation, 9, "the settings are the person's")
    }
}
