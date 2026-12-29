//
//  ParticleStepsTests.swift
//  Edit > Undo for every change in the Particles view (#1408; TEMSession/ParticleSteps.swift): each control is one named step back and forth, and
//  the objects found with the settings a step goes back to are there again without a run.
//  Red before: no control registered anything, and objects that gave way to a newer run were gone.
//

import Foundation
import ImagoCore
import ShellUndo
import TEMCore
import TEMSession
import XCTest

nonisolated final class ParticleStepsTests: XCTestCase {
    @MainActor private struct Room {
        let analysis = ParticleAnalysis()
        let undo = UndoManager()
        let image = CalibratedImage(width: ParticleTests.width, height: ParticleTests.height, pixels: ParticleTests.planted(), x: nil, y: nil,
                                    fileName: "p.dm4", source: "", voltage: nil)

        init() {
            undo.groupsByEvent = false
            analysis.setSettings { $0 = .byLevel }
        }

        /// One press of a control, as the menu groups it.
        func act(_ body: () -> Void) {
            undo.beginUndoGrouping()
            body()
            undo.endUndoGrouping()
        }

        func setMinimumArea(_ area: Int) { act { analysis.change(.changeMinimumArea, undoManager: undo) { $0.minimumArea = area } } }

        func showObjects() async { await analysis.analyse(image: image).value }
    }

    // MARK: Every control

    @MainActor func testEverySettingIsOneNamedStepBackAndForth() {
        let room = Room(), analysis = room.analysis, undo = room.undo
        func check(_ title: String, line: UInt = #line, _ change: () -> Void) {
            let before = analysis.settings
            room.act(change)
            let after = analysis.settings
            XCTAssertNotEqual(before, after, "\(title) changed nothing", line: line)
            XCTAssertEqual(undo.undoActionName, title, line: line)
            undo.undo()
            XCTAssertEqual(analysis.settings, before, "undo \(title)", line: line)
            XCTAssertEqual(undo.redoActionName, title, line: line)
            undo.redo()
            XCTAssertEqual(analysis.settings, after, "redo \(title)", line: line)
        }
        check("Choose Dark Objects") { analysis.change(.chooseDarkObjects, undoManager: undo) { $0.polarity = .dark } }
        check("Choose Automatic Side") { analysis.change(.chooseAutomaticSide, undoManager: undo) { $0.polarity = .automatic } }
        check("Level Background") { analysis.change(.levelBackground, undoManager: undo) { $0.unevenBackground = true } }
        check("Keep Weaker Particles") { analysis.change(.keepWeakerParticles, undoManager: undo) { $0.leavesOutWeaker = false } }
        check("Change Split") { analysis.change(.changeSplit, undoManager: undo) { $0.split = .necks } }
        check("Change Threshold Method") { analysis.change(.changeThresholdMethod, undoManager: undo) { $0.method = .otsu } }
        check("Change Level") { analysis.adjust(.changeLevel, undoManager: undo) { $0.thresholdFraction = 0.25 } }
        check("Change Minimum Area") { analysis.adjust(.changeMinimumArea, undoManager: undo) { $0.minimumArea = 9 } }
        check("Change Smoothing") { analysis.change(.changeSmoothing, undoManager: undo) { $0.sigma = 1.5 } }
        check("Change Connectivity") { analysis.change(.changeConnectivity, undoManager: undo) { $0.connectivity = .four } }
        check("Join Touching Particles") { analysis.change(.joinTouchingParticles, undoManager: undo) { $0.splitsTouching = false } }
        check("Change Centre Distance") { analysis.adjust(.changeCentreDistance, undoManager: undo) { $0.minimumCentreDistance = 4 } }
        check("Leave Out Edge Particles") { analysis.change(.leaveOutEdgeParticles, undoManager: undo) { $0.leavesOutEdge = true } }
        check("Draw Region") {
            analysis.dragRegion(to: PixelCrop(row: 1, col: 2, height: 30, width: 40), undoManager: undo)
            analysis.steps.endDrag()
        }
        check("Use Whole Image") { analysis.useWholeImage(undoManager: undo) }
        while undo.canUndo { undo.undo() }
        XCTAssertEqual(analysis.settings, .byLevel, "all the way back")
    }

    /// A slider's positions, or a stepper held down, are one step; so is a drag of the region, back to the region there was before it.
    @MainActor func testManyPositionsOfOneControlAreOneStep() {
        let room = Room(), analysis = room.analysis, undo = room.undo
        room.act {
            for area in 5...20 { analysis.adjust(.changeMinimumArea, undoManager: undo) { $0.minimumArea = area } }
        }
        undo.undo()
        XCTAssertEqual(analysis.settings.minimumArea, 4)
        XCTAssertFalse(undo.canUndo)

        let first = PixelCrop(row: 0, col: 0, height: 20, width: 20)
        room.act { analysis.dragRegion(to: first, undoManager: undo); analysis.steps.endDrag() }
        room.act {
            for width in 30...60 { analysis.dragRegion(to: PixelCrop(row: 10, col: 10, height: 30, width: width), undoManager: undo) }
            analysis.steps.endDrag()
        }
        XCTAssertEqual(analysis.settings.region?.width, 60)
        undo.undo()
        XCTAssertEqual(analysis.settings.region, first)
        undo.undo()
        XCTAssertNil(analysis.settings.region)
    }

    /// Another step of the room, or an agent's call, ends the drawing while the button is down: the drag is a step, and so is what follows.
    @MainActor func testADragCutShortIsItsOwnStep() {
        let room = Room(), analysis = room.analysis, undo = room.undo, region = PixelCrop(row: 10, col: 10, height: 30, width: 40)
        room.setMinimumArea(9)
        analysis.setDrawingRegion(true)
        room.act {
            analysis.dragRegion(to: region, undoManager: undo)
            analysis.setDrawingRegion(false)
        }
        undo.undo()
        XCTAssertNil(analysis.settings.region)
        XCTAssertEqual(analysis.settings.minimumArea, 9)
        undo.redo()
        XCTAssertEqual(analysis.settings.region, region)
    }

    /// The outlines, the tint, the selected object and Show Objects itself change no setting.
    @MainActor func testWhatIsLookedAtIsNoStep() async {
        let room = Room(), analysis = room.analysis
        await room.showObjects()
        analysis.selectedLabel = 1
        analysis.hideObjects()
        analysis.setPreviewsMask(true)
        analysis.setDrawingRegion(true)
        // No grouping on purpose: nothing may be registered.
        analysis.change(.changeMinimumArea, undoManager: room.undo) { $0.minimumArea = 4 }
        XCTAssertFalse(room.undo.canUndo)
    }

    // MARK: The objects found

    /// Undo and redo over a change that was followed by Show Objects bring each one's objects back at once.
    @MainActor func testTheObjectsOfBothSettingsAreKept() async throws {
        let room = Room(), analysis = room.analysis, undo = room.undo
        await room.showObjects()
        let before = try XCTUnwrap(analysis.report)
        room.setMinimumArea(400)
        XCTAssertEqual(analysis.report, before, "stale, and still on screen")
        await room.showObjects()
        let after = try XCTUnwrap(analysis.report)
        XCTAssertNotEqual(after.objects, before.objects)
        for _ in 0..<2 {
            undo.undo()
            XCTAssertTrue(analysis.isCurrent)
            XCTAssertEqual(analysis.report, before)
            undo.redo()
            XCTAssertTrue(analysis.isCurrent)
            XCTAssertEqual(analysis.report, after)
        }
        XCTAssertFalse(analysis.isComputing, "no run was needed")
        // Show Objects again with the same settings leaves the other report kept.
        await room.showObjects()
        undo.undo()
        XCTAssertEqual(analysis.report, before)
    }

    /// An undo while Show Objects runs leaves the run alone, and its objects never take the place of current ones: a redo has them.
    @MainActor func testAnUndoDuringARunLosesNeitherResult() async throws {
        let room = Room(), analysis = room.analysis, undo = room.undo
        await room.showObjects()
        let before = try XCTUnwrap(analysis.report)
        room.setMinimumArea(400)
        let run = analysis.analyse(image: room.image)
        undo.undo()
        XCTAssertTrue(analysis.isComputing, "the run goes on")
        await run.value
        XCTAssertFalse(analysis.isComputing)
        XCTAssertEqual(analysis.report, before)
        XCTAssertTrue(analysis.isCurrent)
        undo.redo()
        XCTAssertTrue(analysis.isCurrent)
        XCTAssertEqual(analysis.report?.summary.counted, 0, "no ellipse reaches 400 pixels")
    }

    /// The number selected in one table names another object in the other.
    @MainActor func testASelectionStaysWithItsObjects() async {
        let room = Room(), analysis = room.analysis
        await room.showObjects()
        room.setMinimumArea(30)
        await room.showObjects()
        analysis.selectedLabel = 1
        room.undo.undo()
        XCTAssertNil(analysis.selectedLabel)

        analysis.selectedLabel = 1
        await room.showObjects()
        XCTAssertEqual(analysis.selectedLabel, 1, "the same objects again")
        room.setMinimumArea(20)
        await room.showObjects()
        XCTAssertNil(analysis.selectedLabel, "a run with other settings")
    }

    /// A run that failed says so until the settings go back to objects that are there.
    @MainActor func testAFailureGoesWithItsSettings() async {
        let room = Room(), analysis = room.analysis
        await room.showObjects()
        room.setMinimumArea(400)
        let empty = CalibratedImage(width: 2, height: 1, pixels: [.nan, .nan], x: nil, y: nil, fileName: "n.dm4", source: "", voltage: nil)
        await analysis.analyse(image: empty).value
        XCTAssertNotNil(analysis.failure)
        room.undo.undo()
        XCTAssertNil(analysis.failure)
        room.undo.redo()
        let run = analysis.analyse(image: empty)
        room.undo.undo()
        await run.value
        XCTAssertNil(analysis.failure, "the objects shown are those of the settings")
    }

    /// Also on a file that has no objects yet. Red before: the message stayed after the undo of what caused it.
    @MainActor func testAFailureGoesWithItsSettingsWithoutObjects() async {
        let analysis = ParticleAnalysis(), undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        analysis.dragRegion(to: PixelCrop(row: 0, col: 0, height: 2, width: 2), undoManager: undo)
        analysis.steps.endDrag()
        undo.endUndoGrouping()
        let empty = CalibratedImage(width: 3, height: 2, pixels: [Float](repeating: .nan, count: 6), x: nil, y: nil, fileName: "n.dm4", source: "",
                                    voltage: nil)
        await analysis.analyse(image: empty).value
        XCTAssertNotNil(analysis.failure)
        undo.undo()
        XCTAssertNil(analysis.failure)
    }

    /// The kept objects are as large as the image: they go with its pixels when the file is put aside.
    @MainActor func testTheKeptObjectsGoWithThePixels() async {
        let room = Room(), analysis = room.analysis
        await room.showObjects()
        room.setMinimumArea(400)
        await room.showObjects()
        analysis.releasePixels()
        XCTAssertTrue(analysis.isCurrent, "the objects shown stay")
        room.undo.undo()
        XCTAssertFalse(analysis.isCurrent)
    }

    /// Another picture has no objects yet, whatever the settings go back to; the settings' steps stay, for they fit any picture.
    @MainActor func testAnotherPictureBringsNoOldObjectsBack() async {
        let room = Room(), analysis = room.analysis
        await room.showObjects()
        room.setMinimumArea(400)
        await room.showObjects()
        analysis.reset()
        room.undo.undo()
        XCTAssertEqual(analysis.settings.minimumArea, 4)
        XCTAssertNil(analysis.report)
    }
}
