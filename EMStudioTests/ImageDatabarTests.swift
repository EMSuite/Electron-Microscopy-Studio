//
//  ImageDatabarTests.swift
//  The databar found from the pixels, and the Calibration section's Databar switch (#1315). `DatabarPicture` has no vendor record.
//

import DiffractoGeometry
import Foundation
import ImagoCore
import ShellUndo
import XCTest
import TEMCore
import TEMSession
@testable import EMStudio

nonisolated final class ImageDatabarTests: XCTestCase {
    private func found(_ pixels: [Float]) -> DatabarDetector.Found? { DatabarDetector.find(in: DatabarPicture.image(pixels)) }

    /// A real SEM picture of 2560 × 1920 px opens without its databar; this one records no pixel size (Zenodo 7497682).
    func testAPublicSEMPictureOpensAsItsScanAlone() throws {
        let path = RealDataFolder.path + "/sem-public/zenodo-7497682-ni-gain/backscatter_electron_image.tif"
        try XCTSkipUnless(FileManager.default.fileExists(atPath: path), "zenodo-7497682 is not in the data folder ($MACEM_DATA)")
        let image = try AppState.decode(URL(fileURLWithPath: path)).0
        XCTAssertEqual(image.width, 2560)
        XCTAssertLessThan(image.height, 1920)
        XCTAssertNil(image.x)
    }

    // MARK: Finding it

    /// Red before: a databar was cut only where a Thermo or Tescan record named its rows.
    func testADrawnDatabarIsFoundAtItsRowCount() {
        let scan = DatabarPicture.scan(), black = DatabarPicture.bar(), white = DatabarPicture.bar(ground: 255, ink: 0)
        XCTAssertEqual(found(scan + black), DatabarDetector.Found(edge: .bottom, rows: 30))
        XCTAssertEqual(found(black + scan), DatabarDetector.Found(edge: .top, rows: 30))
        XCTAssertEqual(found(scan + white), DatabarDetector.Found(edge: .bottom, rows: 30), "a dark picture over a white databar: the picture is no line of it")
        XCTAssertEqual(found(white + scan), DatabarDetector.Found(edge: .top, rows: 30))
        XCTAssertEqual(found((scan + black).map { $0 * 257 }), DatabarDetector.Found(edge: .bottom, rows: 30), "16 bit")
        let width = DatabarPicture.width
        let line = [Float](repeating: 255, count: 2 * width)
        XCTAssertEqual(found(scan + line + black.dropFirst(2 * width)), DatabarDetector.Found(edge: .bottom, rows: 30), "a separator line is the databar's")
        XCTAssertEqual(found(scan + black + scan.suffix(width)), DatabarDetector.Found(edge: .bottom, rows: 31), "one row of the scan below it goes with it")
    }

    /// Mutations (each red): the glyphs not asked for (the flat strips are found); the ground not asked for (the noise is).
    func testAPictureWithoutADatabarIsLeftWhole() {
        let scan = DatabarPicture.scan(), width = DatabarPicture.width
        func flat(_ level: Float) -> [Float] { [Float](repeating: level, count: 30 * width) }
        XCTAssertNil(found(scan))
        XCTAssertNil(found(scan + flat(0)), "a black strip without text")
        XCTAssertNil(found(scan + flat(255)), "a white strip without text")
        XCTAssertNil(found(scan + flat(8)), "a flat dark substrate")
        XCTAssertNil(found((0..<(190 * width)).map { Float($0 / width) }), "a gradient")
        XCTAssertNil(found([Float](repeating: 0, count: 190 * width)), "a constant image")
        XCTAssertNil(found([Float](repeating: .nan, count: 190 * width)))
        XCTAssertNil(ImageDatabar.cut(from: DatabarPicture.image(scan), sem: nil))
        let small = CalibratedImage(width: 1, height: 1, pixels: [1], x: nil, y: nil, fileName: "", source: "", voltage: nil)
        XCTAssertNil(DatabarDetector.find(in: small))
    }

    /// The scan and the strip are the whole picture again, at the file's bit depth and with its axes.
    func testCutAndWholeAreInverse() throws {
        for top in [false, true] {
            let pixels = DatabarPicture.pixels(top: top)
            let axis = AxisCalibration(scale: 2, unit: "nm")
            let whole = CalibratedImage(width: DatabarPicture.width, height: 190, stored: .uint8(pixels.map { UInt8($0) }), x: axis, y: axis,
                                        fileName: "a.tif", source: "page 1", voltage: nil)
            let cut = try XCTUnwrap(ImageDatabar.cut(from: whole, sem: nil))
            XCTAssertEqual(cut.databar.source, .pixels)
            XCTAssertEqual(cut.scan.pixels, DatabarPicture.scan())
            XCTAssertEqual(cut.databar.strip.pixels, DatabarPicture.bar())
            XCTAssertEqual(cut.databar.whole(with: cut.scan), whole)
            XCTAssertEqual(cut.databar.whole(with: cut.scan).stored.bytesPerPixel, 1)
            XCTAssertEqual(cut.databar.scan(of: whole), cut.scan)
        }
    }

    /// The rows a record names are taken before the pixels are looked at.
    func testTheRecordsRowsComeFirst() throws {
        var sem = SEMImageMetadata(vendor: .thermo, imageWidth: DatabarPicture.width, imageHeight: 190, stageUnit: "m")
        sem.databarRows = 28
        let cut = try XCTUnwrap(ImageDatabar.cut(from: DatabarPicture.image(DatabarPicture.pixels()), sem: sem))
        XCTAssertEqual(cut.databar.source, .file)
        XCTAssertEqual(cut.scan.height, 162)
    }

    // MARK: The switch

    private func file(top: Bool = false) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("databar-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("discs.tif")
        try DatabarPicture.tiff(DatabarPicture.pixels(top: top)).write(to: url)
        return url
    }

    @MainActor private func opened(_ url: URL) async throws -> OpenItem {
        let items = OpenItems(identify: { FileIdentity(path: $0.path) }, reader: AppState.read(_:))
        items.open(urls: [url])
        await items.settled()
        let item = try XCTUnwrap(items.items.first)
        XCTAssertNil(item.readFailure)
        kept.append(items)
        return item
    }
    @MainActor private var kept: [OpenItems] = []

    /// The file opens without its databar; the switch puts it back and takes it off again, and a report never outlives its picture.
    @MainActor func testTheSwitchPutsTheDatabarBackAndLeavesItOut() async throws {
        let item = try await opened(try file())
        XCTAssertEqual(item.session.image?.height, 160)
        XCTAssertEqual(item.databarRowsLeftOut, 30)
        XCTAssertEqual(item.databar?.height, 30)
        XCTAssertEqual(item.databarCut?.note(leftOut: true), "Found at the bottom. Left out of every measurement.")
        let scanIdentity = item.openedIdentity
        await item.particles.analyse(image: try XCTUnwrap(item.session.image), databarRows: item.databarRowsLeftOut).value
        XCTAssertEqual(item.particles.report?.summary.counted, 8)

        let on = try XCTUnwrap(item.setKeepsDatabar(true))
        XCTAssertTrue(item.isChangingDatabar)
        await on.value
        XCTAssertFalse(item.isChangingDatabar)
        XCTAssertEqual(item.session.image?.pixels, DatabarPicture.pixels())
        XCTAssertEqual(item.presentation.canvas?.height, 190)
        XCTAssertEqual(item.databarRowsLeftOut, 0)
        XCTAssertNil(item.databar)
        XCTAssertNil(item.particles.report, "the objects were the other picture's")
        XCTAssertNotEqual(item.openedIdentity, scanIdentity)
        XCTAssertNil(item.setKeepsDatabar(true), "nothing to change")

        await item.setKeepsDatabar(false)?.value
        XCTAssertEqual(item.session.image?.pixels, DatabarPicture.scan())
        XCTAssertEqual(item.openedIdentity, scanIdentity)
        XCTAssertEqual(item.databarRowsLeftOut, 30)
    }

    /// A mark on the databar has no place without it: the databar cannot be left out until the mark is gone.
    @MainActor func testAMarkOnTheDatabarKeepsIt() async throws {
        let item = try await opened(try file())
        await item.setKeepsDatabar(true)?.value
        let image = try XCTUnwrap(item.session.image)
        XCTAssertNil(item.databarRefusal)
        item.measurements.add(ImageMark(kind: .distance, points: [ImagePoint(x: 10, y: 20), ImagePoint(x: 60, y: 20)]), on: image)
        XCTAssertEqual(item.marksOnDatabar, [])
        let mark = ImageMark(kind: .distance, points: [ImagePoint(x: 10, y: 170), ImagePoint(x: 60, y: 170)])
        item.measurements.add(mark, on: image)
        XCTAssertNotNil(item.databarRefusal)
        XCTAssertEqual(item.marksOnDatabar, [mark.id], "only this one has to go")
    }

    /// A databar at the top moves the picture down when it is put back: the marks and the region stay on their pixels, and the marks
    /// can be saved for the picture shown.
    @MainActor func testMarksAndTheRegionStayOnTheirPixelsUnderATopDatabar() async throws {
        let item = try await opened(try file(top: true))
        let image = try XCTUnwrap(item.session.image)
        item.measurements.add(ImageMark(kind: .distance, points: [ImagePoint(x: 10, y: 20), ImagePoint(x: 60, y: 40)]), on: image)
        item.particles.setRegion(PixelCrop(row: 5, col: 6, height: 70, width: 80))
        await item.setKeepsDatabar(true)?.value
        XCTAssertEqual(item.measurements.marks.first?.points, [ImagePoint(x: 10, y: 50), ImagePoint(x: 60, y: 70)])
        XCTAssertEqual(item.particles.settings.region, PixelCrop(row: 35, col: 6, height: 70, width: 80))
        XCTAssertNoThrow(try item.measurements.saveRequest(opened: try XCTUnwrap(item.openedIdentity)))
        await item.setKeepsDatabar(false)?.value
        XCTAssertEqual(item.measurements.marks.first?.points, [ImagePoint(x: 10, y: 20), ImagePoint(x: 60, y: 40)])
        XCTAssertNoThrow(try item.measurements.saveRequest(opened: try XCTUnwrap(item.openedIdentity)))
    }

    /// The centre a person set, and the spots measured about it, stay on their pixels too: a spacing is a distance from that point. Red
    /// before: the centre went to the picture's middle. Mutations: the centre not carried; carried without the databar's rows.
    @MainActor func testTheDiffractionCentreAndSpotsStayOnTheirPixels() async throws {
        for (top, rows) in [(true, 30.0), (false, 0)] {
            for spots in [[], [MeasuredSpot(clickRow: 40, clickColumn: 60, row: 41.5, column: 60.25, radius: nil, refusal: nil)]] {
                let item = try await opened(try file(top: top)), image = try XCTUnwrap(item.session.image)
                var work = DiffractionSavedWork()
                work.centre = .init(DiffractionCentre(row: 70.5, column: 50.25, source: .ring))
                work.spots = spots.map(DiffractionSavedWork.Spot.init)
                await item.diffraction.restore(work, on: image).value
                for (keeps, shift) in [(true, rows), (false, 0)] {
                    await item.setKeepsDatabar(keeps)?.value
                    XCTAssertEqual(item.diffraction.centre, DiffractionCentre(row: 70.5 + shift, column: 50.25, source: .ring), "top: \(top)")
                    XCTAssertEqual(item.diffraction.spots.map(\.row), spots.map { $0.row.map { $0 + shift } })
                    XCTAssertEqual(item.diffraction.spots.map(\.clickRow), spots.map { $0.clickRow + shift })
                }
            }
        }
    }

    /// A ring that was fitted keeps its fit: fitted again, it could read the databar. Mutation: the rings fitted again.
    func testAFittedRingMovesWithItsPicture() throws {
        let fit = EllipseCalibrationFit(centerQX: 70, centerQY: 50, a: 40, b: 38, theta: 0.3, normalizedResidual: 0.01, conicResidual: 0.02,
                                        sampleCount: 900, occupiedAngularBins: 36, model: .conic,
                                        profile: nil, profileFallbackReason: nil)
        let ring = MeasuredRing(innerRadius: 35, outerRadius: 45, fit: RingRadiusFit(fit: fit, report: nil, refusals: []), refusal: nil, isCalibrating: true)
        let moved = ring.shifted(byRows: 30)
        XCTAssertEqual(moved.id, ring.id)
        XCTAssertEqual(moved.fit?.fit?.centerQX, 100)
        XCTAssertEqual(moved.fit?.fit?.centerQY, 50)
        let before = try XCTUnwrap(ring.ellipse), after = try XCTUnwrap(moved.ellipse)
        XCTAssertEqual(after, RingEllipse(x: before.x, y: before.y + 30, a: before.a, b: before.b, theta: before.theta))
        XCTAssertTrue(moved.isCalibrating)
        XCTAssertEqual(ring.shifted(byRows: 0), ring)
    }

    /// The region an undo went back to would lie on other pixels once the picture has moved: its steps go. At the bottom nothing moves.
    @MainActor func testTheParticlesStepsGoWithATopDatabar() async throws {
        for top in [true, false] {
            let item = try await opened(try file(top: top)), undo = UndoManager()
            undo.groupsByEvent = false
            undo.beginUndoGrouping()
            item.particles.dragRegion(to: PixelCrop(row: 5, col: 6, height: 70, width: 80), undoManager: undo)
            item.particles.steps.endDrag()
            undo.endUndoGrouping()
            await item.setKeepsDatabar(true)?.value
            XCTAssertEqual(undo.canUndo, !top)
        }
    }

    @MainActor private func removed(_ mark: ImageMark, from item: OpenItem) throws -> UndoManager {
        let undo = UndoManager()
        undo.groupsByEvent = false
        XCTAssertNil(item.measurements.add(mark, on: try XCTUnwrap(item.session.image)))
        undo.beginUndoGrouping()
        MarkUndo.remove([mark.id], in: item.measurements, session: item.session, undoManager: undo)
        undo.endUndoGrouping()
        return undo
    }

    /// Red under: a removed mark put back where it was drawn, after a databar at the top has moved the picture down.
    @MainActor func testUndoPutsAMarkBackOnItsPixelsUnderATopDatabar() async throws {
        let item = try await opened(try file(top: true))
        let line = ImageMark(kind: .distance, points: [ImagePoint(x: 10, y: 20), ImagePoint(x: 60, y: 40)])
        let undo = try removed(line, from: item)
        await item.setKeepsDatabar(true)?.value
        undo.undo()
        XCTAssertEqual(item.measurements.marks.first?.points, [ImagePoint(x: 10, y: 50), ImagePoint(x: 60, y: 70)])
        undo.redo()
        XCTAssertEqual(item.measurements.marks, [])
    }

    /// Red under: a line that ran into the databar put back on the picture without it, cut at the last row and so too short.
    @MainActor func testUndoNeverPutsBackALineCutShort() async throws {
        let item = try await opened(try file())
        await item.setKeepsDatabar(true)?.value
        let undo = try removed(ImageMark(kind: .distance, points: [ImagePoint(x: 10, y: 100), ImagePoint(x: 60, y: 180)]), from: item)
        await item.setKeepsDatabar(false)?.value
        undo.undo()
        XCTAssertEqual(item.measurements.marks, [])
        XCTAssertEqual(item.measurements.notes, [.notBroughtBack(1)])
        XCTAssertFalse(undo.canRedo)
        XCTAssertFalse(ExportSnapshot.sessionHeader(SessionTailInput(item: item)).contains("brought back"), "an export's header names where the marks are kept")
        await item.setKeepsDatabar(true)?.value
        XCTAssertEqual(item.measurements.notes, [], "the picture is another: the note is answered")
        let next = ImageMark(kind: .distance, points: [ImagePoint(x: 10, y: 20), ImagePoint(x: 60, y: 40)])
        item.measurements.noteNotBroughtBack(1)
        XCTAssertNil(item.measurements.add(next, on: try XCTUnwrap(item.session.image)))
        XCTAssertEqual(item.measurements.notes, [], "a mark drawn")
        item.measurements.noteNotBroughtBack(1)
        item.measurements.remove(next.id)
        XCTAssertEqual(item.measurements.notes, [], "a mark removed")
    }

    /// Red under: Remove All (what the app asks for before it leaves the databar out) with an undo that brings back all marks or none.
    @MainActor func testUndoOfRemoveAllBringsBackWhatFits() async throws {
        let item = try await opened(try file())
        await item.setKeepsDatabar(true)?.value
        let image = try XCTUnwrap(item.session.image)
        let onScan = ImageMark(kind: .distance, points: [ImagePoint(x: 10, y: 20), ImagePoint(x: 60, y: 40)])
        XCTAssertNil(item.measurements.add(onScan, on: image))
        XCTAssertNil(item.measurements.add(ImageMark(kind: .distance, points: [ImagePoint(x: 10, y: 170), ImagePoint(x: 60, y: 170)]), on: image))
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        MarkUndo.remove(item.measurements.marks.map(\.id), in: item.measurements, session: item.session, undoManager: undo)
        undo.endUndoGrouping()
        await item.setKeepsDatabar(false)?.value
        undo.undo()
        XCTAssertEqual(item.measurements.marks, [onScan])
        XCTAssertEqual(item.measurements.notes.map(\.sentence), ["1 mark was not brought back: it reaches beyond the picture shown."])
        undo.redo()
        XCTAssertEqual(item.measurements.marks, [])
    }

    /// Marks saved with the databar in the picture (as every version before did) open on that picture, the switch off; red under an
    /// open that always cuts it: the session file is refused, its picture being of another size.
    @MainActor func testMarksSavedOnTheWholePictureOpenOnIt() async throws {
        let url = try file()
        let item = try await opened(url)
        await item.setKeepsDatabar(true)?.value
        item.measurements.add(ImageMark(kind: .distance, points: [ImagePoint(x: 10, y: 20), ImagePoint(x: 60, y: 40)]),
                              on: try XCTUnwrap(item.session.image))
        _ = try await SessionSaving.save(item, to: .url(try SessionSidecarFile.sidecarURL(forSource: url)))

        let again = try await opened(url)
        XCTAssertEqual(again.session.image?.height, 190)
        XCTAssertTrue(again.keepsDatabar)
        XCTAssertEqual(again.measurements.marks.count, 1)
        XCTAssertEqual(again.databarCut?.rows, 30, "the switch is there to leave it out")
    }

    /// A picture whose session file opens it with its databar comes back with its other work too: the switch says what is looked at, and is
    /// no work of the person's. Mutation: the open's own databar taken for work, which replaced the kept record.
    @MainActor func testAPictureOpenedWithItsDatabarKeepsItsWork() async throws {
        let url = try file(), store = WorkStore(folder: url.deletingLastPathComponent().appendingPathComponent("Work"))
        func window() async throws -> (AppState, OpenItem) {
            let state = AppState(workStore: store)
            await state.open(urls: [url])?.value
            await state.openItems.settled()
            try await waitUntil("the record read") { state.work.restoring.isEmpty }
            return (state, try XCTUnwrap(state.openItems.selected))
        }
        let (first, item) = try await window()
        await item.setKeepsDatabar(true)?.value
        item.measurements.add(ImageMark(kind: .distance, points: [ImagePoint(x: 10, y: 20), ImagePoint(x: 60, y: 40)]),
                              on: try XCTUnwrap(item.session.image))
        _ = try await SessionSaving.save(item, to: .url(try SessionSidecarFile.sidecarURL(forSource: url)))
        item.particles.setSettings { $0.sigma = 1.5 }
        first.openItems.close(item.id)

        let (second, again) = try await window()
        XCTAssertTrue(again.keepsDatabar)
        XCTAssertEqual(again.particles.settings.sigma, 1.5)
        again.startOver()
        XCTAssertNil(again.work, "as the file opens")
        second.openItems.close(again.id)
        let (_, third) = try await window()
        XCTAssertNil(third.particles.work)
    }

    /// Work done without the databar waits while a mark on the databar holds it in the picture. Mutation: the databar taken from under the
    /// mark, or the work put on the other picture.
    @MainActor func testAMarkOnTheDatabarHoldsIt() async throws {
        let item = try await opened(try file()), items = try XCTUnwrap(kept.last)
        await item.setKeepsDatabar(true)?.value
        item.measurements.add(ImageMark(kind: .distance, points: [ImagePoint(x: 10, y: 170), ImagePoint(x: 60, y: 170)]),
                              on: try XCTUnwrap(item.session.image))
        XCTAssertNotNil(item.databarRefusal)
        var settings = ParticleSettings(), saved = ImageWork()
        settings.sigma = 1.5
        saved.particles = ImageWork.Particles(settings)
        await item.restore(saved, in: items).value
        XCTAssertTrue(item.keepsDatabar)
        XCTAssertNil(item.particles.work)
        XCTAssertEqual(item.work, saved)
        item.measurements.removeAll()
        await item.setKeepsDatabar(false)?.value
        XCTAssertEqual(item.particles.settings.sigma, 1.5)
        XCTAssertNil(item.workToRestore)
    }

    /// The same marks from a session file the person picks (macOS did not let the open read it) bring the databar back too; red before:
    /// the file was refused, its picture being of another size. Over a mark drawn meanwhile nothing changes.
    @MainActor func testAChosenSessionFileOfTheWholePictureBringsItBack() async throws {
        let url = try file()
        let item = try await opened(url)
        await item.setKeepsDatabar(true)?.value
        let mark = ImageMark(kind: .distance, points: [ImagePoint(x: 10, y: 20), ImagePoint(x: 60, y: 40)])
        item.measurements.add(mark, on: try XCTUnwrap(item.session.image))
        let sidecar = try SessionSidecarFile.sidecarURL(forSource: url)
        _ = try await SessionSaving.save(item, to: .url(sidecar))
        // Out of the open's sight, as a file the app may not read is.
        let away = url.deletingLastPathComponent().appendingPathComponent("away.h5")
        try FileManager.default.moveItem(at: sidecar, to: away)
        let again = try await opened(url), marked = try await opened(url)
        XCTAssertEqual(again.session.image?.height, 160)
        try FileManager.default.moveItem(at: away, to: sidecar)

        let answer = await again.chosenOutcome(sidecar)
        let chosen = try XCTUnwrap(answer)
        XCTAssertEqual(chosen.image.height, 190)
        XCTAssertTrue(again.keepsDatabar)
        XCTAssertTrue(again.adopt(chosen.outcome, identity: chosen.identity, on: chosen.image))
        XCTAssertEqual(again.measurements.marks.count, 1)

        marked.measurements.add(mark, on: try XCTUnwrap(marked.session.image))
        let refusal = await marked.chosenOutcome(sidecar)
        guard case .refused? = refusal?.outcome else { return XCTFail("the marks drawn keep their picture") }
        XCTAssertEqual(marked.session.image?.height, 160)
    }

    /// Going back to a session file brings back the picture it was saved on, with the databar or without. Red before: "could not be shown on
    /// this picture", for as long as the person did not think of the switch. Mutation: the other picture not asked for.
    @MainActor func testGoingBackTurnsTheDatabar() async throws {
        for whole in [true, false] {
            let url = try file(), item = try await opened(url)
            await item.setKeepsDatabar(whole)?.value
            let mark = ImageMark(kind: .distance, points: [ImagePoint(x: 10, y: 20), ImagePoint(x: 60, y: 40)])
            item.measurements.add(mark, on: try XCTUnwrap(item.session.image))
            _ = try await SessionSaving.save(item, to: .url(try SessionSidecarFile.sidecarURL(forSource: url)))
            item.measurements.removeAll()
            await item.setKeepsDatabar(!whole)?.value
            if !whole {   // one on the databar, which holds it for the switch
                let low = ImageMark(kind: .distance, points: [ImagePoint(x: 5, y: 5), ImagePoint(x: 20, y: 185)])
                item.measurements.add(low, on: try XCTUnwrap(item.session.image))
            }
            XCTAssertTrue(item.canGoBack)
            let (wentBack, _) = await item.goBackToSessionFile()
            XCTAssertTrue(wentBack)
            XCTAssertEqual(item.session.image?.height, whole ? 190 : 160)
            XCTAssertEqual(item.measurements.marks.map(\.points), [mark.points])
            XCTAssertFalse(item.measurements.isDirty)
        }
    }

    /// A turn that is no longer wanted when the other picture is ready (a mark drawn while Go Back read the file) changes nothing.
    /// Mutation: `when` not asked; the switch left turned.
    @MainActor func testATurnNoLongerWanted() async throws {
        let item = try await opened(file()), before = item.openedIdentity
        await item.setKeepsDatabar(true, when: { false }, then: { XCTFail("done though not wanted") })?.value
        XCTAssertEqual(item.session.image?.height, 160)
        XCTAssertFalse(item.keepsDatabar)
        XCTAssertEqual(item.openedIdentity, before)
    }

    /// A session file saved without the databar, chosen while the switch has it in the picture. Red before: the file was refused.
    @MainActor func testAChosenSessionFileWithoutTheDatabarLeavesItOut() async throws {
        let url = try file(), item = try await opened(url)
        let mark = ImageMark(kind: .distance, points: [ImagePoint(x: 10, y: 20), ImagePoint(x: 60, y: 40)])
        item.measurements.add(mark, on: try XCTUnwrap(item.session.image))
        let sidecar = try SessionSidecarFile.sidecarURL(forSource: url), away = sidecar.appendingPathExtension("away")
        _ = try await SessionSaving.save(item, to: .url(sidecar))
        try FileManager.default.moveItem(at: sidecar, to: away)
        let again = try await opened(url)
        try FileManager.default.moveItem(at: away, to: sidecar)
        await again.setKeepsDatabar(true)?.value
        let answer = await again.chosenOutcome(sidecar)
        let chosen = try XCTUnwrap(answer)
        XCTAssertEqual(chosen.image.height, 160)
        XCTAssertFalse(again.keepsDatabar)
        XCTAssertTrue(again.adopt(chosen.outcome, identity: chosen.identity, on: chosen.image))
        XCTAssertEqual(again.measurements.marks.map(\.points), [mark.points])
    }

    /// The same file chosen under a mark drawn on the other picture: the mark stays, and the way back is offered. Red before: "was not used",
    /// and neither Save nor Go Back until the image was closed.
    @MainActor func testChoosingAFileOfTheWholePictureUnderAMark() async throws {
        let url = try file(), item = try await opened(url)
        await item.setKeepsDatabar(true)?.value
        let mark = ImageMark(kind: .distance, points: [ImagePoint(x: 10, y: 20), ImagePoint(x: 60, y: 40)])
        item.measurements.add(mark, on: try XCTUnwrap(item.session.image))
        let sidecar = try SessionSidecarFile.sidecarURL(forSource: url), away = sidecar.appendingPathExtension("away")
        _ = try await SessionSaving.save(item, to: .url(sidecar))
        try FileManager.default.moveItem(at: sidecar, to: away)
        let again = try await opened(url)
        try FileManager.default.moveItem(at: away, to: sidecar)
        let mine = ImageMark(kind: .distance, points: [ImagePoint(x: 3, y: 4), ImagePoint(x: 5, y: 6)])
        again.measurements.add(mine, on: try XCTUnwrap(again.session.image))
        again.sidecarNeedsAccess = true
        await SessionPanels.restoreChosen(sidecar, into: again, appState: AppState(launch: LaunchOptions(arguments: [])))
        addTeardownBlock { @MainActor in SessionGrants.drop(for: again) }
        XCTAssertEqual(again.measurements.marks.map(\.points), [mine.points])
        XCTAssertEqual(again.measurements.notes, [.sessionFileDiffers])
        XCTAssertTrue(again.canSave && again.canGoBack)
        let (wentBack, _) = await again.goBackToSessionFile()
        XCTAssertTrue(wentBack)
        XCTAssertEqual(again.session.image?.height, 190)
        XCTAssertEqual(again.measurements.marks.map(\.points), [mark.points])
    }

    /// Marks kept on the picture without its databar, and a session file someone else saved with it: both stay, a save asks, and Go Back shows
    /// the file's on its picture. Red before: "was not used", with neither Save nor Go Back.
    @MainActor func testKeptMarksBesideAFileOfTheOtherPicture() async throws {
        let url = try file(), store = WorkStore(folder: url.deletingLastPathComponent().appendingPathComponent("Work"))
        func window() async throws -> (AppState, OpenItem) {
            let state = AppState(launch: LaunchOptions(arguments: []), workStore: store)
            await state.open(urls: [url])?.value
            try await waitUntil("the records looked for") { state.work.restoring.isEmpty }
            return (state, try XCTUnwrap(state.openItems.selected))
        }
        let (state, item) = try await window()
        let mine = ImageMark(kind: .distance, points: [ImagePoint(x: 3, y: 4), ImagePoint(x: 5, y: 6)])
        item.measurements.add(mine, on: try XCTUnwrap(item.session.image))
        state.requestCloseSelected()
        XCTAssertTrue(state.openItems.items.isEmpty)
        let theirs = try await opened(url)
        await theirs.setKeepsDatabar(true)?.value
        let mark = ImageMark(kind: .distance, points: [ImagePoint(x: 10, y: 20), ImagePoint(x: 60, y: 40)])
        theirs.measurements.add(mark, on: try XCTUnwrap(theirs.session.image))
        let sidecar = try SessionSidecarFile.sidecarURL(forSource: url)
        _ = try await SessionSaving.save(theirs, to: .url(sidecar))

        let (_, again) = try await window()
        XCTAssertEqual(again.session.image?.height, 160)
        XCTAssertEqual(again.measurements.marks.map(\.points), [mine.points])
        XCTAssertEqual(again.measurements.notes, [.sessionFileDiffers])
        XCTAssertTrue(again.canSave && again.canGoBack)
        do {
            _ = try await SessionSaving.save(again, to: .url(sidecar))
            XCTFail("a session file with other marks was written over")
        } catch let failure as SessionSaving.Failure {
            XCTAssertTrue(failure.offersReplace)
        }
        let (wentBack, _) = await again.goBackToSessionFile()
        XCTAssertTrue(wentBack)
        XCTAssertEqual(again.session.image?.height, 190)
        XCTAssertEqual(again.measurements.marks.map(\.points), [mark.points])
    }

    /// Marks the app kept (#1378) belong to the picture they were drawn on: drawn with the databar in it, they bring that picture back.
    /// Mutation: only the session file asked for its picture; the session file saved without the databar refused under the marks that go on
    /// from it.
    @MainActor func testKeptMarksOpenThePictureTheyWereDrawnOn() async throws {
        let url = try file(), store = WorkStore(folder: url.deletingLastPathComponent().appendingPathComponent("Work"))
        func window() async throws -> (AppState, OpenItem) {
            let state = AppState(launch: LaunchOptions(arguments: []), workStore: store)
            await state.open(urls: [url])?.value
            try await waitUntil("the records looked for") { state.work.restoring.isEmpty }
            return (state, try XCTUnwrap(state.openItems.selected))
        }
        let (state, item) = try await window()
        item.measurements.add(ImageMark(kind: .distance, points: [ImagePoint(x: 5, y: 5), ImagePoint(x: 20, y: 25)]),
                              on: try XCTUnwrap(item.session.image))
        _ = try await SessionSaving.save(item, to: .url(try SessionSidecarFile.sidecarURL(forSource: url)))
        await item.setKeepsDatabar(true)?.value
        XCTAssertEqual(item.session.image?.height, 190)
        item.measurements.add(ImageMark(kind: .distance, points: [ImagePoint(x: 5, y: 5), ImagePoint(x: 20, y: 185)]),
                              on: try XCTUnwrap(item.session.image))
        state.requestCloseSelected()
        XCTAssertTrue(state.openItems.items.isEmpty)
        let (_, again) = try await window()
        XCTAssertEqual(again.session.image?.height, 190)
        XCTAssertEqual(again.measurements.marks.last?.points.last?.y, 185)
        // The session file is of the picture without its databar, and still the one these marks go on from: it can be saved to.
        XCTAssertEqual(again.measurements.sidecar, .restored)
        _ = try await SessionSaving.save(again, to: .url(try SessionSidecarFile.sidecarURL(forSource: url)))
        XCTAssertFalse(again.measurements.isDirty)
    }

    /// A re-read of an item that went cold with the switch off reads the whole picture.
    func testAReReadKeepsTheSwitch() async throws {
        let opened = try await AppState.read(ReadRequest(url: try file(), bookmark: nil, keepsDatabar: true))
        XCTAssertEqual(opened.image.height, 190)
        XCTAssertNil(opened.databar)
        XCTAssertEqual(opened.databarCut?.rows, 30)
    }
}
