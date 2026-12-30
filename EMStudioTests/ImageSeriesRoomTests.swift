//
//  ImageSeriesRoomTests.swift
//  An image series in the Image room (#1382), through what the room's controls call: a TIFF of four frames whose specimen moves by a known
//  drift opens, Align and Sum is the toolbar's verb, the sum opens as an image of its own with its line, its tab and its files; the Edit
//  section's edits go to a copy of a file, and are refused where they would move the picture under a mark.
//

import Foundation
import ImagoCore
import ShellExport
import ShellLayout
import ShellUndo
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class ImageSeriesRoomTests: XCTestCase {
    static let width = 128, height = 96, frames = 4

    /// Frame `f` of a specimen of round particles that moves 2 px right and 1 px down a frame.
    static func pixel(_ f: Int, _ x: Int, _ y: Int) -> UInt16 {
        let particles: [(x: Double, y: Double, r: Double, v: Double)] = [(30, 22, 4, 900), (71, 35, 6, 700), (98, 60, 5, 800), (44, 66, 7, 600),
                                                                        (20, 48, 3, 1000), (84, 14, 3, 950), (62, 80, 4, 850), (110, 30, 4, 750)]
        var value = 200.0
        for p in particles {
            let dx = Double(x - 2 * f) - p.x, dy = Double(y - f) - p.y
            value += p.v * exp(-(dx * dx + dy * dy) / (2 * p.r * p.r))
        }
        return UInt16(value.rounded())
    }

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ImageSeriesRoomTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// A window with the series, or with one image, open.
    @MainActor private func window(frames: Int = ImageSeriesRoomTests.frames) async throws -> (AppState, OpenItem) {
        let url = try folder().appendingPathComponent("drift.tif")
        try DemoDocuments.writeStackTIFF(to: url, frames: frames, width: Self.width, height: Self.height, pixel: Self.pixel)
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.open(urls: [url])?.value
        let item = try XCTUnwrap(state.openItems.selected)
        XCTAssertNotNil(item.session.image)
        state.selectImagingStep(.measure)
        return (state, item)
    }

    /// Mutation: the verb missing for a series, or offered for one image; the sum opened over the series; its line without the drift.
    @MainActor func testAlignAndSumOpensTheSumAsAnImageOfItsOwn() async throws {
        let (state, item) = try await window()
        let verb = try XCTUnwrap(RoomPrimaryAction.current(state))
        XCTAssertEqual(verb.title, "Align and Sum")
        XCTAssertTrue(verb.isEnabled, verb.help)
        XCTAssertEqual(ImageTable.shown(for: item), [.profile, .objects, .columns, .drift])
        XCTAssertNil(item.shownDrift)

        await state.alignAndSum(item)
        XCTAssertNil(item.series?.failure)
        let sum = try XCTUnwrap(state.openItems.selected)
        XCTAssertFalse(sum === item)
        XCTAssertEqual(state.openItems.items.count, 2)
        XCTAssertEqual(sum.url.lastPathComponent, "Sum of drift.tif")
        XCTAssertEqual(sum.session.image?.width, Self.width - 2 * (Self.frames - 1), "what every frame shows")
        XCTAssertEqual(sum.session.image?.height, Self.height - (Self.frames - 1))
        XCTAssertEqual(item.stack?.frameCount, Self.frames, "the series is as it was")
        let line = try XCTUnwrap(state.nextStep(locale: Locale(identifier: "en_US")))
        XCTAssertEqual(line.kind, .done)
        XCTAssertTrue(line.text.hasPrefix("Sum of 4 frames · drift up to 6.7 px"), line.text)
        XCTAssertNil(RoomPrimaryAction.current(state)?.title, "the sum is no series")
        let rows = DriftRow.rows(try XCTUnwrap(sum.shownDrift))
        XCTAssertEqual(rows.map(\.id), [0, 1, 2, 3])
        XCTAssertEqual(try XCTUnwrap(rows.last).right, 6, accuracy: 0.2)
        XCTAssertEqual(try XCTUnwrap(rows.last).down, 3, accuracy: 0.2)
    }

    /// Other settings replace a sum nothing was done with, and never one that was edited. Mutation: every sum a new image; an edited sum lost.
    @MainActor func testANewSumReplacesOnlyAnUntouchedOne() async throws {
        let (state, item) = try await window()
        await state.alignAndSum(item)
        let sum = try XCTUnwrap(state.openItems.selected)
        let added = try XCTUnwrap(sum.session.image).pixels[0]
        XCTAssertNotNil(state.seriesBlocker(of: item), "the sum is of these settings")
        XCTAssertTrue(item.series?.changeSum { $0.value = .mean } == true)
        XCTAssertNil(state.seriesBlocker(of: item))
        await state.alignAndSum(item)
        XCTAssertEqual(state.openItems.items.count, 2)
        XCTAssertTrue(state.openItems.selected === sum)
        XCTAssertEqual(try XCTUnwrap(sum.session.image).pixels[0], added / 4, accuracy: 0.01)

        await state.apply(.turnLeft, to: sum)
        XCTAssertEqual(sum.session.image?.width, Self.height - (Self.frames - 1))
        XCTAssertTrue(item.series?.setLeftOut(3, true) == true)
        await state.alignAndSum(item)
        XCTAssertEqual(state.openItems.items.map(\.url.lastPathComponent), ["drift.tif", "Sum of drift.tif", "Sum 2 of drift.tif"])
        XCTAssertEqual(state.openItems.selected?.made?.sum?.framesAdded, [0, 1, 2])
        XCTAssertTrue(state.nextStep(locale: Locale(identifier: "en_US"))?.warnings.contains("Frame 4 is left out.") == true)
    }

    /// Mutation: an edit written into the file's own image; an edit that moves the picture under a mark; Undo that leaves the turn.
    @MainActor func testAnEditOfAFileGoesToACopy() async throws {
        let (state, item) = try await window(frames: 1)
        XCTAssertNil(item.stack)
        XCTAssertNil(RoomPrimaryAction.current(state)?.title, "one image has nothing to align")
        await state.apply(.turnLeft, to: item)
        XCTAssertEqual(item.session.image?.width, Self.width)
        let copy = try XCTUnwrap(state.openItems.selected)
        XCTAssertEqual(copy.url.lastPathComponent, "Copy of drift.tif")
        XCTAssertEqual(copy.session.image?.width, Self.height)
        await state.apply(.crop(row: 0, column: 0, height: 10, width: 20), to: copy)
        XCTAssertEqual(state.openItems.items.count, 2, "a copy is edited in place")
        XCTAssertEqual(copy.session.image?.width, 20)
        await state.changeEdits(of: copy, .undo)
        XCTAssertEqual(copy.session.image?.width, Self.height)

        await state.apply(.crop(row: 0, column: 0, height: 10, width: 9999), to: copy)
        XCTAssertEqual(state.editRefusal(on: copy), "The crop reaches outside the image, which is 96 × 128 px.")
        XCTAssertNil(state.editRefusal(on: item), "said on the image it was asked for only")
        XCTAssertNil(copy.measurements.add(ImageMark(kind: .distance, points: [ImagePoint(x: 1, y: 1), ImagePoint(x: 9, y: 9)]),
                                           on: try XCTUnwrap(copy.session.image)))
        await state.apply(.flipVertical, to: copy)
        XCTAssertEqual(copy.made?.edits.edits, [.turnLeft])
        XCTAssertTrue(state.editRefusal(on: copy)?.hasPrefix("Marks are drawn on this image") == true)
        let mark = try XCTUnwrap(copy.measurements.marks.first)
        copy.measurements.remove(mark.id)
        XCTAssertNil(state.editRefusal(on: copy), "what was in the way is gone")
        XCTAssertNil(copy.measurements.add(ImageMark(kind: .distance, points: [ImagePoint(x: 2, y: 2), ImagePoint(x: 9, y: 9)]),
                                           on: try XCTUnwrap(copy.session.image)))
        XCTAssertNil(state.editRefusal(on: copy), "nor does it come back with another mark")
        await state.apply(.smooth(sigma: 1), to: copy)
        XCTAssertNil(state.editRefusal(on: copy), "a smoothing moves nothing")
        XCTAssertEqual(state.imageRoomTools.editsRunning, 0)
    }

    /// In the app each opens in a tab of its own, and what is open there is brought forward, not made again. Mutation: the asking window's list.
    @MainActor func testTheSumOpensInATabOfItsOwn() async throws {
        let (state, item) = try await window()
        let windows = AppWindows()
        var made: [AppState] = []
        windows.openWindow = {
            let tab = AppState(launch: LaunchOptions(arguments: []))
            windows.enroll(tab)
            made.append(tab)
        }
        windows.enroll(state)
        await state.alignAndSum(item)
        XCTAssertEqual(state.openItems.items.count, 1)
        XCTAssertEqual(windows.waitingMade.map(\.opened.url.lastPathComponent), ["Sum of drift.tif"])
        let tab = try XCTUnwrap(made.first)
        XCTAssertNil(windows.handWaiting(to: tab), "it is there at once")
        let place = try XCTUnwrap(tab.tabRequest)
        XCTAssertTrue(place.asker === state, "a tab beside its series")
        XCTAssertTrue(AppWindows.TabRequest(asker: state).isBefore(place), "and behind what that window asked for earlier")
        XCTAssertEqual(tab.openItems.selected?.url.lastPathComponent, "Sum of drift.tif")
        XCTAssertEqual(tab.navigation.workspaceArea, .image)
        XCTAssertTrue(windows.waitingMade.isEmpty)
    }

    /// A second press while the copy or the sum is on its way. Mutation: two copies, the second without the first's edit.
    @MainActor func testADoubleClickMakesOneCopyAndOneSum() async throws {
        let (state, item) = try await window(frames: 1)
        async let first: Void = state.apply(.turnLeft, to: item)
        async let second: Void = state.apply(.turnLeft, to: item)
        _ = await (first, second)
        XCTAssertEqual(state.openItems.items.count, 2)
        XCTAssertFalse(state.isMaking(from: item))
        XCTAssertNil(state.editRefusal(on: item), "the copy is there, so no text says that it is still opening")

        let (other, series) = try await window()
        await series.series?.run()
        async let one: Void = other.showSum(of: series)
        async let two: Void = other.showSum(of: series)
        _ = await (one, two)
        XCTAssertEqual(other.openItems.items.count, 2)
    }

    /// What to doubt about a sum is said in every room that measures on it, and its steps are in every room's record.
    /// Mutation: a sum with a frame left out that reads as a plain image in the FFT room.
    @MainActor func testTheSumsDoubtsAndStepsFollowItIntoEveryRoom() async throws {
        let (state, item) = try await window()
        XCTAssertTrue(item.series?.setLeftOut(3, true) == true)
        await state.alignAndSum(item)
        let sum = try XCTUnwrap(state.openItems.selected), made = ["Drift measurement", "Sum"]
        sum.fft.show(try XCTUnwrap(sum.session.image), contentVersion: 1)
        try await waitUntil("the transform", seconds: 60) { sum.fft.isSpectrumCurrent }
        // The Diffraction room has a record once something is measured.
        sum.diffraction.bind(try XCTUnwrap(sum.session.image))
        sum.diffraction.addSpot(image: try XCTUnwrap(sum.session.image), row: 21, column: 24)
        for area in [WorkspaceArea.image, .fft, .diffraction] {
            state.selectWorkspace(area)
            XCTAssertTrue(state.nextStep(locale: Locale(identifier: "en_US"))?.warnings.contains("Frame 4 is left out.") == true, "\(area)")
            let record = try XCTUnwrap(MethodsRecordExport.record(of: state, software: "test"), "\(area)")
            XCTAssertEqual(record.steps.prefix(2).map(\.name), made, "\(area)")
            XCTAssertEqual(record.steps.filter { made.contains($0.name) }.count, 2, "said once, \(area)")
            XCTAssertFalse(record.steps.contains { $0.method.contains("as read") }, "\(area)")
        }
    }

    /// Mutation: Show Sum that brings back the sum with the scale from before, or a record that still states it.
    @MainActor func testAScaleSetAfterSummingReachesTheSum() async throws {
        let (state, item) = try await window()
        await state.alignAndSum(item)
        let sum = try XCTUnwrap(state.openItems.selected), before = try XCTUnwrap(sum.made?.source)
        XCTAssertFalse(state.sumHasOldScale(item))
        XCTAssertNil(item.setScale(try XCTUnwrap(HandScale(pixels: 10, length: 1, unit: "nm"))))
        XCTAssertTrue(state.sumHasOldScale(item))
        await state.showSum(of: item)
        XCTAssertTrue(state.openItems.selected === sum, "nothing was done with it, so it takes the new scale")
        XCTAssertFalse(state.sumHasOldScale(item))
        XCTAssertEqual(try XCTUnwrap(sum.session.image?.x).scale, 0.1, accuracy: 1e-12)
        let now = try XCTUnwrap(sum.made?.source)
        XCTAssertNotEqual(now.calibrations, before.calibrations)
        XCTAssertEqual(now.shape, before.shape)
        XCTAssertEqual(now.shape.last, Self.frames)
    }

    /// Edit > Undo puts back what was on the picture before a turn, so a turn ends it; a smoothing does not.
    /// Mutation: a removed mark back at its old place on the turned picture.
    @MainActor func testATurnEndsTheUndoOfWhatWasOnThePictureBefore() async throws {
        let (state, item) = try await window(frames: 1)
        await state.apply(.smooth(sigma: 1), to: item)
        let copy = try XCTUnwrap(state.openItems.selected), undo = UndoManager()
        undo.groupsByEvent = false
        state.undoManager = undo
        let mark = ImageMark(kind: .distance, points: [ImagePoint(x: 1, y: 1), ImagePoint(x: 9, y: 9)])
        XCTAssertNil(copy.measurements.add(mark, on: try XCTUnwrap(copy.session.image)))
        undo.beginUndoGrouping()
        MarkUndo.remove([mark.id], in: copy.measurements, session: copy.session, undoManager: undo)
        undo.endUndoGrouping()
        await state.apply(.smooth(sigma: 1), to: copy)
        XCTAssertTrue(undo.canUndo)
        await state.apply(.turnLeft, to: copy)
        XCTAssertEqual(copy.made?.edits.edits.count, 3)
        if undo.canUndo { undo.undo() }
        XCTAssertTrue(copy.measurements.marks.isEmpty)
    }

    /// A step of the FFT room is of the transform before, so any edit ends it, a smoothing too, and before the room shows the new picture.
    /// Mutation: a cleared region back on the smoothed picture.
    @MainActor func testAnEditEndsTheStepsOfTheFFTRoom() async throws {
        let (state, item) = try await window(frames: 1)
        await state.apply(.flipVertical, to: item)
        let copy = try XCTUnwrap(state.openItems.selected), undo = UndoManager()
        undo.groupsByEvent = false
        copy.fft.show(try XCTUnwrap(copy.session.image), contentVersion: try XCTUnwrap(copy.presentation.canvas).contentVersion)
        let region = PixelCrop(row: 8, col: 8, height: 64, width: 64)
        copy.fft.setRegion(region, committed: true)
        func clear() {
            undo.beginUndoGrouping()
            copy.fft.steps.perform(.clearRegion, in: undo) { $0.setRegion(nil, committed: true) }
            undo.endUndoGrouping()
        }
        clear()
        undo.undo()
        XCTAssertEqual(copy.fft.region, region, "the picture is the one it was cleared on")
        clear()
        await state.apply(.smooth(sigma: 1), to: copy)
        XCTAssertEqual(copy.made?.edits.edits.count, 2)
        if undo.canUndo { undo.undo() }
        XCTAssertNil(copy.fft.region)
    }

    /// The frames of a stack share the file's fingerprint, and the simulation is matched to the brightness of the one shown (#1521).
    /// Mutation: the fingerprint alone, which gave every frame the mean of the first one drawn.
    @MainActor func testPlaceBesideTellsTheFramesOfAStackApart() async throws {
        let (state, item) = try await window(), first = AppState.besidePixels(of: item)
        state.openItems.showFrame(item, to: 1)
        try await waitUntil("frame 1 to land") { item.frame == 1 }
        XCTAssertNotEqual(AppState.besidePixels(of: item), first)
        state.openItems.showFrame(item, to: 0)
        try await waitUntil("frame 0 to land") { item.frame == 0 }
        XCTAssertEqual(AppState.besidePixels(of: item), first)
    }

    /// The app keeps the marks of a file, by its contents. Those on a copy are of another picture: they never reach the file's record, and
    /// closing the copy asks. Mutation: a copy's marks kept under the file it was made from; the copy closed without a word.
    @MainActor func testMarksOnACopyStayOutOfTheFilesRecord() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ImageSeriesRoomTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("planted.dm4"), store = WorkStore(folder: folder.appendingPathComponent("Work"))
        try FileManager.default.copyItem(at: try XCTUnwrap(Bundle(for: Self.self).url(forResource: "planted-2d", withExtension: "dm4")), to: url)
        func open() async throws -> (AppState, OpenItem) {
            let state = AppState(launch: LaunchOptions(arguments: []), workStore: store)
            await state.open(urls: [url])?.value
            try await waitUntil("the records looked for") { state.work.restoring.isEmpty }
            return (state, try XCTUnwrap(state.openItems.selected))
        }
        func draw(_ item: OpenItem, to x: Double) throws {
            let mark = ImageMark(kind: .distance, points: [ImagePoint(x: 1, y: 1), ImagePoint(x: x, y: 3)])
            XCTAssertNil(item.measurements.add(mark, on: try XCTUnwrap(item.session.image)))
        }
        let (state, item) = try await open()
        try draw(item, to: 2)
        await state.apply(.flipVertical, to: item)
        let copy = try XCTUnwrap(state.openItems.selected)
        XCTAssertNotNil(copy.made)
        XCTAssertTrue(copy.measurements.marks.isEmpty)
        try draw(copy, to: 3)
        XCTAssertTrue(state.work.losesMarks(of: copy))
        XCTAssertFalse(state.work.losesMarks(of: item))
        state.requestClose([copy.id])
        XCTAssertNotNil(state.closeRequest)

        let (_, again) = try await open()
        XCTAssertEqual(again.measurements.marks.map { $0.points.last?.x }, [2])
    }

    /// A copy has no fingerprint, and Place Beside must still see that it shows another picture: the range set by hand is of the one before.
    /// Mutation: no key at all for a copy, so that a copy four times as bright kept the range.
    @MainActor func testPlaceBesideSeesAnEditedCopyAsAnotherPicture() async throws {
        let (state, item) = try await window(frames: 1)
        await state.apply(.flipVertical, to: item)
        let copy = try XCTUnwrap(state.openItems.selected), before = AppState.besidePixels(of: copy)
        XCTAssertEqual(AppState.besidePixels(of: copy), before)
        await state.apply(.bin(factor: 2, method: .sum), to: copy)
        XCTAssertEqual(copy.made?.edits.edits.count, 2)
        XCTAssertNotEqual(AppState.besidePixels(of: copy), before)
    }

    /// As in the FFT room, an edit ends the steps of the Particles view, whose steps hold the region: one on the picture before would come back on the turned one.
    @MainActor func testAnEditEndsTheStepsOfTheParticlesView() async throws {
        let (state, item) = try await window(frames: 1)
        await state.apply(.flipVertical, to: item)
        let copy = try XCTUnwrap(state.openItems.selected), undo = UndoManager()
        undo.groupsByEvent = false
        copy.particles.setRegion(PixelCrop(row: 8, col: 8, height: 32, width: 32))
        undo.beginUndoGrouping()
        copy.particles.useWholeImage(undoManager: undo)
        undo.endUndoGrouping()
        await state.apply(.turnLeft, to: copy)
        XCTAssertEqual(copy.made?.edits.edits.count, 2)
        if undo.canUndo { undo.undo() }
        XCTAssertNil(copy.particles.settings.region)
    }

    /// Spots are measured from the pixels' values, so a smoothing under them would leave a record of what was never measured.
    /// Mutation: only an edit that moves the picture refused; the room's own find counted as the person's work.
    @MainActor func testMeasuredSpotsHoldTheirPixels() async throws {
        let (state, item) = try await window(frames: 1)
        await state.apply(.flipVertical, to: item)
        let copy = try XCTUnwrap(state.openItems.selected), image = try XCTUnwrap(copy.session.image)
        copy.diffraction.bind(image)
        XCTAssertNil(copy.refusal(of: .smooth(sigma: 1)), "a room that was only opened has no work")
        copy.diffraction.addSpot(image: image, row: 21, column: 24)
        await state.apply(.smooth(sigma: 1), to: copy)
        XCTAssertEqual(copy.made?.edits.edits, [.flipVertical])
        XCTAssertTrue(state.editRefusal(on: copy)?.hasPrefix("The Diffraction room has work") == true)
        await state.changeEdits(of: copy, .undo)
        XCTAssertEqual(copy.made?.edits.edits, [.flipVertical], "nor is one taken back under them")
        XCTAssertFalse(copy.isUntouched)
        let undo = UndoManager()
        undo.groupsByEvent = false
        state.undoManager = undo
        undo.beginUndoGrouping()
        copy.diffraction.steps.perform(.removeAllMarks, in: undo) { $0.removeAll() }
        undo.endUndoGrouping()
        XCTAssertNil(state.editRefusal(on: copy), "removed in another room, so the Image room no longer asks for it")
        await state.apply(.smooth(sigma: 1), to: copy)
        XCTAssertEqual(copy.made?.edits.edits.count, 2)
        if undo.canUndo { undo.undo() }
        XCTAssertTrue(copy.diffraction.spots.isEmpty)

        let fit = try XCTUnwrap(copy.diffraction.fitRing(image: try XCTUnwrap(copy.session.image), inner: 10, outer: 20))
        await state.apply(.smooth(sigma: 1), to: copy)
        XCTAssertEqual(copy.made?.edits.edits.count, 2, "a ring is being fitted on these pixels")
        await fit.value
        XCTAssertNotEqual(state.editRefusal(on: copy)?.hasPrefix("A ring is being fitted"), true, "the fit is over")
        copy.diffraction.removeAll()

        copy.diffractionHolder.setTilts(alphaDeg: 12, betaDeg: -3)
        XCTAssertNil(copy.refusal(of: .smooth(sigma: 1)), "the stage has nothing to do with the values")
        XCTAssertNotNil(copy.refusal(of: .turnLeft), "its axis is a direction on the picture")
    }

    /// A flipped pattern of the same size has its beam elsewhere. Mutation: the centre found before the flip kept after it.
    @MainActor func testAFlipLetsGoOfTheBeamCentre() async throws {
        let (state, item) = try await window(frames: 1)
        await state.apply(.smooth(sigma: 1), to: item)
        let copy = try XCTUnwrap(state.openItems.selected), analysis = copy.diffraction
        await state.apply(.flipVertical, to: copy)
        XCTAssertNil(analysis.centre, "nothing for a room never opened")
        analysis.bind(try XCTUnwrap(copy.session.image))
        let middle = try XCTUnwrap(analysis.centre)
        let search = try XCTUnwrap(analysis.findCentreOnOpen(try XCTUnwrap(copy.session.image)))
        await state.apply(.flipHorizontal, to: copy)
        XCTAssertFalse(analysis.isFindingCentre)
        await search.value
        XCTAssertEqual(analysis.centre, middle, "the search was of the picture before")
        XCTAssertNotNil(analysis.findCentreOnOpen(try XCTUnwrap(copy.session.image)), "it is looked for again")
    }

    /// Mutation: the TIFF written with the display's contrast, without its record, or the drift's CSV without its frames.
    @MainActor func testTheSumsFiles() async throws {
        let (state, item) = try await window()
        await state.alignAndSum(item)
        let sum = try XCTUnwrap(state.openItems.selected)
        for export in [RoomExport.imageTIFF, .drift] { XCTAssertNil(RoomExportList.blocker(export, in: state), export.title) }
        let snapshot = try XCTUnwrap(ImageTIFFExport.snapshot(of: state, software: "test"))
        XCTAssertEqual(snapshot.name, "Sum of drift")
        XCTAssertEqual(snapshot.record?.steps.map(\.name), ["Drift measurement", "Sum"])
        XCTAssertEqual(snapshot.record?.sources.first?.fileName, "drift.tif", "the record names the file, not the sum")
        let url = try folder().appendingPathComponent("sum.tif")
        try await ImageTIFFExport.write(snapshot, to: url, leaveOutFileNames: false, software: "test")
        let again = AppState(launch: LaunchOptions(arguments: []))
        await again.open(urls: [url])?.value
        XCTAssertEqual(again.openItems.selected?.session.image?.pixels, sum.session.image?.pixels)

        // A simulated image has no record: the file says what the image says of itself. Mutation: no info text without a record.
        var simulated = snapshot
        simulated.record = nil
        simulated.image = CalibratedImage(width: 2, height: 1, pixels: [1, 2], x: nil, y: nil, fileName: "STEM", source: "simulation", voltage: nil,
                                          notes: ["Not finished: 3 of 9 positions"])
        try await ImageTIFFExport.write(simulated, to: url, leaveOutFileNames: false, software: "test")
        XCTAssertEqual(ImageTIFF.info(in: try Data(contentsOf: url)), "Not finished: 3 of 9 positions")
        try await ImageTIFFExport.write(simulated, to: url, leaveOutFileNames: true, software: "test")
        XCTAssertNil(ImageTIFF.info(in: try Data(contentsOf: url)), "a note can name the picture placed beside it")

        let csv = ExportSnapshot.driftCSV(try XCTUnwrap(sum.shownDrift), of: sum)
        XCTAssertEqual(csv.split(separator: "\n").filter { !$0.hasPrefix("#") }.count, Self.frames + 1, "the titles and a row a frame")
        XCTAssertTrue(csv.contains("drift.tif"))
    }
}
