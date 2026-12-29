//
//  UndoShownTests.swift
//  An undo is seen (#1408; UndoShown.swift): a window has one Edit > Undo for all its files, so a step of a file that is not on
//  screen brings it, its room and, in Diffraction, the part with the section in front; a step that no longer fits says so and moves nothing.
//  Red before: ⌘Z changed a file nobody was looking at.
//

import Foundation
import FormatoCore
import ImagoCore
import ImagoFFT
import ShellUndo
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class UndoShownTests: XCTestCase {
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

    /// The powder pattern's settings are in Powder only: the undo goes there. The
    /// tolerance is in Phases, which Calibrate has not. What shows on the pattern moves no part.
    @MainActor func testAnUndoShowsThePartWithItsSection() async throws {
        let (state, item, undo) = try await pattern()
        step(undo) { item.diffractionPowder.steps.perform(.changePowderPattern, in: undo) { $0.setReach(2) } }
        step(undo) { item.diffraction.steps.perform(.changeTolerance, in: undo) { $0.setTolerance(percent: 4) } }
        step(undo) { item.diffraction.steps.perform(.changeCentre, in: undo) { $0.setCentre(row: 250, column: 250) } }
        state.selectDiffractionPart(.calibrate)
        undo.undo()
        XCTAssertEqual(state.diffractionPart, .calibrate, "the pattern shows the centre in every part")
        undo.undo()
        XCTAssertEqual(state.diffractionPart, .index)
        undo.undo()
        XCTAssertEqual(state.diffractionPart, .powder)
        XCTAssertEqual(item.diffractionPowder.settings.ringReach, 1.5)
    }

    /// A closed file's steps go with it, also while something still holds its models.
    @MainActor func testAClosedFileLeavesNoStep() async throws {
        let (state, item, undo) = try await pattern()
        await state.open(urls: [DemoDocuments.latticeURL])?.value
        let other = try XCTUnwrap(state.openItems.selected)
        XCTAssertNotEqual(other.id, item.id)
        state.selectWorkspace(.image)
        step(undo) { item.diffraction.steps.perform(.changeTolerance, in: undo) { $0.setTolerance(percent: 4) } }
        step(undo) { item.diffractionPowder.steps.perform(.changePowderPattern, in: undo) { $0.setReach(2) } }
        step(undo) { item.diffractionHolder.steps.perform(.changeTiltAxis, in: undo) { $0.setAxis(degrees: 30) } }
        step(undo) { item.diffractionVariants.steps.perform(.changeDoubleDiffraction, in: undo) { $0.doubleDiffraction = true } }
        state.openItems.close(item.id)
        XCTAssertFalse(undo.canUndo)
        XCTAssertEqual(item.diffraction.tolerancePercent, 4)

        // A field left with a number typed commits as its view goes, after the close: its undo moves nothing.
        step(undo) { item.diffraction.steps.perform(.changeTolerance, in: undo) { $0.setTolerance(percent: 6) } }
        undo.undo()
        XCTAssertEqual(state.navigation.workspaceArea, .image)
        XCTAssertEqual(state.openItems.selected?.id, other.id)
    }

    /// Start Over leaves no step of any section.
    @MainActor func testStartOverLeavesNoStep() async throws {
        let (_, item, undo) = try await pattern()
        step(undo) { item.diffractionPowder.steps.perform(.changePowderPattern, in: undo) { $0.setReach(2) } }
        step(undo) { item.diffractionVariants.steps.perform(.changeDoubleDiffraction, in: undo) { $0.doubleDiffraction = true } }
        item.startOver()
        XCTAssertFalse(undo.canUndo)
        XCTAssertEqual(item.diffractionPowder.settings.ringReach, 1.5)
    }

    /// The word that a run was stopped is still there once the window has followed to its file, which ends the line of any other event. Red
    /// under: `selectionDidChange` without the file the undo brought in front.
    @MainActor func testAStoppedRunIsSaidUnderItsOwnFile() async throws {
        let (state, item, undo) = try await pattern()
        let image = try XCTUnwrap(item.session.image), silicon = try XCTUnwrap(StandardCrystals.named("Si"))
        item.diffraction.bind(image)   // the room's view binds it on screen
        step(undo) { item.diffraction.steps.perform(.changeStandard, in: undo) { $0.setStandard(silicon) } }
        await state.open(urls: [DemoDocuments.latticeURL])?.value
        let other = try XCTUnwrap(state.openItems.selected)
        state.selectionDidChange()
        let family = try XCTUnwrap(item.diffraction.standardFamilies().first).family
        let running = try XCTUnwrap(item.diffraction.fitRing(image: image, inner: 29, outer: 37, calibrateOn: family, undoManager: nil))
        undo.undo()
        XCTAssertFalse(item.diffraction.isFitting)
        XCTAssertEqual(state.openItems.selected?.id, item.id)
        let line = DiffractionEventLine.line(.ringFitStopped, fileName: image.fileName)
        XCTAssertEqual(state.statusText, line)
        state.selectionDidChange()      // what the window calls once it shows the other file
        XCTAssertEqual(state.statusText, line)
        state.openItems.select(other.id)
        state.selectionDidChange()
        XCTAssertEqual(state.statusText, "", "the next file ends it")
        await running.value
    }

    /// A step of the Particles view brings the Image room and its Particles step in front; Start Over and closing the file leave none.
    @MainActor func testAParticlesStepIsSeenAndGoesWithItsFile() async throws {
        let (state, pattern, undo) = try await pattern()
        await state.open(urls: [DemoDocuments.latticeURL])?.value
        let item = try XCTUnwrap(state.openItems.selected), particles = item.particles
        func change(_ area: Int) {
            step(undo) { particles.change(.changeMinimumArea, undoManager: undo) { $0.minimumArea = area } }
        }
        change(9)
        state.selectImagingStep(.measure)
        undo.undo()
        XCTAssertEqual(particles.settings.minimumArea, 4)
        XCTAssertEqual(state.imagingStep, .particles, "another step of the same room")
        state.openItems.select(pattern.id)
        state.selectWorkspace(.diffraction)
        undo.redo()
        XCTAssertEqual(state.openItems.selected?.id, item.id)
        XCTAssertEqual(state.navigation.workspaceArea, .image)
        XCTAssertEqual(state.imagingStep, .particles)

        item.startOver()
        XCTAssertFalse(undo.canUndo)
        change(9)
        state.openItems.close(item.id)
        XCTAssertFalse(undo.canUndo)
    }

    /// A simulation draws its images again after every undo in it: one with the same pixels and scale keeps the objects found on it, and
    /// a search going on. Red under: every redraw dropped them.
    @MainActor func testTheSamePictureDrawnAgainKeepsItsObjects() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.open(urls: [DemoDocuments.hrtemURL(of: DemoDocuments.simulationURL(1))])?.value
        let item = try XCTUnwrap(state.openItems.selected)
        /// Two bright squares, one of `side` pixels, made anew each time.
        func picture(side: Int = 12, nm: Double = 0.1, notes: [String] = []) -> CalibratedImage {
            let pixels = (0 ..< 128 * 128).map { i -> Float in
                let row = i / 128, col = i % 128
                let isFirst = (20 ..< 20 + side).contains(row) && (20 ..< 20 + side).contains(col)
                return isFirst || ((80 ..< 92).contains(row) && (80 ..< 92).contains(col)) ? 100 : 1
            }
            let axis = AxisCalibration(scale: nm, unit: "nm")
            return CalibratedImage(width: 128, height: 128, pixels: pixels, x: axis, y: axis, fileName: item.url.lastPathComponent,
                                   source: "simulation", voltage: nil, notes: notes)
        }
        func draw(_ image: CalibratedImage) {
            state.openItems.showComputed(item, OpenedImage(image: image, canvas: AppState.canvas(for: image), metadata: AcquisitionMetadata(),
                                                           url: item.url, thumbnail: nil, bookmark: nil))
        }
        draw(picture())
        XCTAssertEqual(item.session.image?.width, 128, "setup")
        let run = item.particles.analyse(image: try XCTUnwrap(item.session.image))
        draw(picture())
        await run.value
        XCTAssertEqual(item.particles.report?.objects.count, 2, "the search went on")
        draw(picture(notes: ["Computed at 200 kV"]))
        XCTAssertNotNil(item.particles.report, "a note changes no size")
        draw(picture(nm: 0.2))
        XCTAssertNil(item.particles.report, "another scale: other sizes")
        await item.particles.analyse(image: try XCTUnwrap(item.session.image)).value
        XCTAssertNotNil(item.particles.report, "setup")
        draw(picture(side: 11, nm: 0.2))
        XCTAssertNil(item.particles.report, "other pixels")
    }

    /// The FFT room's steps bring it in front, and a filter run the undo ended is said there too. The step undone after it, before the window has
    /// followed, ends nothing, and leaves that line. Red under: the file of the line forgotten by the next step.
    @MainActor func testAnFFTStepIsSeenAndSaysWhatItStopped() async throws {
        let (state, pattern, undo) = try await pattern()
        await state.open(urls: [DemoDocuments.latticeURL])?.value
        let item = try XCTUnwrap(state.openItems.selected), image = try XCTUnwrap(item.session.image), fft = item.fft
        fft.show(image, contentVersion: try XCTUnwrap(item.presentation.canvas).contentVersion)
        step(undo) { fft.setMaskRadius(5, undoManager: undo) }
        step(undo) { fft.commitRegion(PixelCrop(row: 0, col: 0, height: 128, width: 128), .changeRegion, undoManager: undo) }
        state.openItems.select(pattern.id)
        state.selectWorkspace(.diffraction)
        state.selectionDidChange()
        fft.runFilter()
        XCTAssertTrue(fft.isFiltering)
        undo.undo()
        XCTAssertNil(fft.region)
        XCTAssertEqual(state.openItems.selected?.id, item.id)
        XCTAssertEqual(state.navigation.workspaceArea, .fft)
        let line = AppState.line(.filter, fileName: image.fileName)
        XCTAssertEqual(state.statusText, line)
        undo.undo()
        XCTAssertEqual(fft.maskRadius, FFTMask.defaultRadius)
        state.selectionDidChange()
        XCTAssertEqual(state.statusText, line)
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
