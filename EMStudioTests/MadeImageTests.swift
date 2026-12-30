//
//  MadeImageTests.swift
//  A sum and an edited copy as items of their own (`MadeImage`): the names, the scale they take from the image they were made from, what
//  becomes of the file's item (nothing), edits with Undo, and the edits refused while something is drawn or measured on the pixels.
//

import XCTest
import FormatoCore
import ImagoAlignment
import ImagoCore
import ShellExport
import TEMCore
import TEMSession

nonisolated final class MadeImageTests: XCTestCase {
    private static let file = URL(fileURLWithPath: "/data/a.tif")
    private static let axis = AxisCalibration(scale: 0.5, unit: "nm", origin: 4)

    /// A window with one 6 × 4 file open, its values 0, 1, 2, ….
    @MainActor private func window() async throws -> (OpenItems, OpenItem) {
        let items = OpenItems(identify: { FileIdentity(path: $0.path) }, reader: { request in
            let image = CalibratedImage(width: 6, height: 4, stored: .uint16((0..<24).map { UInt16($0) }), x: Self.axis, y: Self.axis,
                                        fileName: request.url.lastPathComponent, source: "DM", voltage: 200_000, notes: ["a note"])
            return OpenedImage(image: image, canvas: CanvasPixels.make(image: image), metadata: AcquisitionMetadata(), url: request.url,
                               thumbnail: nil, bookmark: Data([1]))
        })
        items.open(urls: [Self.file])
        await items.settled()
        return (items, try XCTUnwrap(items.selected))
    }

    @MainActor private func copy(of item: OpenItem, in items: OpenItems) async throws -> OpenItem {
        let made = try XCTUnwrap(MadeImage.copy(of: item, name: MadeImage.name(.copy, of: item, taken: [])))
        return items.open(made, await OpenedImage.made(made.edits.image, url: DemoDocuments.madeURL(made.edits.image.fileName), metadata: item.session.metadata))
    }

    /// The sum of frames 0 to 2 of a series whose first frame `item` shows, of which only columns 1 to 4 and rows 1 to 2 are in all.
    private func sum(leaving: Set<Int> = []) -> DriftSum.Result {
        var settings = DriftSum.SumSettings()
        settings.leftOut = leaving
        let area = PixelCrop(row: 1, col: 1, height: 2, width: 4), own = AxisCalibration(scale: 9, unit: "nm")
        let image = CalibratedImage(width: 4, height: 2, stored: .float32([Float](repeating: 7, count: 8)), x: own, y: own, fileName: "a.tif",
                                    source: "sum of 3 frames", voltage: 200_000, notes: [])
        let frames = (0..<3).map { DriftSum.Frame(index: $0, shift: PixelShift(row: 0, column: Double($0)), match: 0.9, doubt: nil, spread: 1) }
        return DriftSum.Result(image: image, settings: settings, measurement: .init(settings: .init(), frames: frames), area: area,
                               framesAdded: [0, 1, 2].filter { !leaving.contains($0) })
    }

    @MainActor func testTheNamesSayWhatItIsOf() async throws {
        let (_, item) = try await window()
        XCTAssertEqual(MadeImage.name(.sum, of: item, taken: []), "Sum of a.tif")
        XCTAssertEqual(MadeImage.name(.sum, of: item, taken: ["Sum of a.tif", "Sum 2 of a.tif"]), "Sum 3 of a.tif")
        XCTAssertEqual(MadeImage.name(.copy, of: item, taken: ["Sum of a.tif"]), "Copy of a.tif")
    }

    @MainActor func testASumIsAnItemOfItsOwnWithTheScaleOfTheSeries() async throws {
        let (items, item) = try await window()
        let made = try XCTUnwrap(MadeImage.sum(sum(), of: item, name: "Sum of a.tif"))
        let opened = await OpenedImage.made(made.edits.image, url: DemoDocuments.madeURL("Sum of a.tif"), metadata: item.session.metadata)
        let new = items.open(made, opened)
        XCTAssertEqual(items.items.count, 2)
        XCTAssertTrue(items.selected === new)
        XCTAssertEqual(new.residency, .resident)
        XCTAssertEqual(new.url.lastPathComponent, "Sum of a.tif")
        XCTAssertNil(new.bookmark, "it is the only copy, so it never goes cold")
        XCTAssertFalse(new.keepsWork)
        let image = try XCTUnwrap(new.session.image)
        XCTAssertEqual(image.pixels, [Float](repeating: 7, count: 8))
        XCTAssertEqual(image.x?.scale, 0.5, "the scale the series is measured with, not the frames' own")
        XCTAssertEqual(image.x.map { $0.value(at: 0) }, Self.axis.value(at: 1), "its first column is the series' second")
        XCTAssertEqual(image.fileName, "Sum of a.tif")
        XCTAssertEqual(item.session.image?.pixels.count, 24, "the file is as it was")
        XCTAssertEqual(new.made?.steps.map(\.name), ["Drift measurement", "Sum"])
    }

    @MainActor func testAnUntouchedSumTakesTheNextOne() async throws {
        let (items, item) = try await window()
        let made = try XCTUnwrap(MadeImage.sum(sum(), of: item, name: "Sum of a.tif"))
        let new = items.open(made, await OpenedImage.made(made.edits.image, url: DemoDocuments.madeURL("Sum of a.tif"), metadata: item.session.metadata))
        XCTAssertTrue(new.isUntouched)
        XCTAssertFalse(item.isUntouched, "a file is never replaced")
        new.particles.setRegion(PixelCrop(row: 0, col: 0, height: 1, width: 2))
        let taken = await items.replaceSum(on: new, with: sum(leaving: [1]), of: item)
        XCTAssertTrue(taken)
        XCTAssertNil(new.particles.settings.region, "a region was a place in the sum before")
        XCTAssertEqual(new.made?.sum?.framesAdded, [0, 2])
        XCTAssertEqual(new.session.image?.fileName, "Sum of a.tif")
        await items.edit(new) { await $0.add(.smooth(sigma: 1)) }
        XCTAssertFalse(new.isUntouched)
        await items.edit(new) { await $0.undo() }
        XCTAssertFalse(new.isUntouched, "Redo would be lost")
        let again = await items.replaceSum(on: new, with: sum(), of: item)
        XCTAssertFalse(again)
        XCTAssertEqual(new.made?.sum?.framesAdded, [0, 2])
    }

    @MainActor func testEditsShowOnTheCopyAndGoBack() async throws {
        let (items, item) = try await window()
        let new = try await copy(of: item, in: items)
        XCTAssertEqual(new.session.image?.pixels, item.session.image?.pixels)
        await items.edit(new) { await $0.add(.crop(row: 1, column: 2, height: 2, width: 3)) }
        XCTAssertEqual(new.session.image?.pixels, [8, 9, 10, 14, 15, 16])
        XCTAssertEqual(new.summary?.width, 3)
        XCTAssertEqual(new.made?.steps.count, 1)
        await items.edit(new) { await $0.add(.turnAround) }
        XCTAssertEqual(new.session.image?.pixels, [16, 15, 14, 10, 9, 8])
        await items.edit(new) { await $0.undo() }
        XCTAssertEqual(new.session.image?.pixels, [8, 9, 10, 14, 15, 16])
        await items.edit(new) { await $0.revert() }
        XCTAssertEqual(new.session.image?.pixels, item.session.image?.pixels)
        XCTAssertEqual(item.session.image?.width, 6)
        let before = new.session.image?.pixels
        await items.edit(new) { await $0.add(.crop(row: 0, column: 0, height: 40, width: 40)) }
        XCTAssertNotNil(new.made?.edits.failure)
        XCTAssertEqual(new.session.image?.pixels, before)
    }

    /// A contrast range set by hand fits the brightness it was set for: adding pixels or frames lets go of it, an average keeps it.
    /// Mutation: the range kept for a picture four times as bright (white), or lost with every edit.
    @MainActor func testAnAddedImageLetsGoOfTheContrastRange() async throws {
        let (items, item) = try await window()
        let new = try await copy(of: item, in: items)
        new.presentation.windowLow = 3
        await items.edit(new) { await $0.add(.turnAround) }
        await items.edit(new) { await $0.add(.bin(factor: 2, method: .mean)) }
        XCTAssertEqual(new.presentation.windowLow, 3)
        await items.edit(new) { await $0.undo() }
        await items.edit(new) { await $0.add(.bin(factor: 2, method: .sum)) }
        XCTAssertEqual(new.presentation.contrast, .automatic)
        // The full range is no range of values: it fits every brightness.
        new.presentation.showFullRange()
        await items.edit(new) { await $0.undo() }
        XCTAssertEqual(new.presentation.contrast, .fullRange)
    }

    /// A copy looks as the image it was made from does: one of a simulated image opens on its full range, any other without its outliers.
    /// Mutation: the rule asked for the copy's own URL, which is neither a file's nor a simulation's.
    @MainActor func testACopyOpensOnTheContrastOfItsOriginal() async throws {
        let (items, item) = try await window()
        let ofFile = try await copy(of: item, in: items)
        XCTAssertEqual(ofFile.presentation.defaultQuantiles, ImagePresentation.imageQuantiles)
        items.open(urls: [DemoDocuments.cbedURL(of: DemoDocuments.simulationURL(1))])
        await items.settled()
        let ofSimulation = try await copy(of: try XCTUnwrap(items.selected), in: items)
        XCTAssertNil(ofSimulation.presentation.defaultQuantiles)
        XCTAssertNil(ofSimulation.diffractionView.presentation.defaultQuantiles, "the Diffraction room draws it as the simulated pattern")
        XCTAssertNotNil(ofFile.diffractionView.presentation.defaultQuantiles)
        await items.edit(ofSimulation) { await $0.add(.turnLeft) }
        XCTAssertNil(ofSimulation.presentation.defaultQuantiles)
    }

    /// The Drift tab of a sum is of what the sum is made of, whatever was done with the series since.
    @MainActor func testTheDriftShownIsTheSumsOwn() async throws {
        let (items, item) = try await window()
        XCTAssertNil(item.shownDrift)
        let made = try XCTUnwrap(MadeImage.sum(sum(leaving: [2]), of: item, name: "Sum of a.tif"))
        let new = items.open(made, await OpenedImage.made(made.edits.image, url: DemoDocuments.madeURL("Sum of a.tif"), metadata: item.session.metadata))
        await items.edit(new) { await $0.add(.bin(factor: 2, method: .sum)) }
        let drift = try XCTUnwrap(new.shownDrift)
        XCTAssertEqual(drift.sum.leftOut, [2])
        XCTAssertEqual(drift.measurement.frames.count, 3)
        XCTAssertEqual(drift.x?.scale, 0.5, "the frames' scale, not the binned image's")
        XCTAssertEqual(drift.fileName, "a.tif")
    }

    @MainActor func testMarksHoldTheirPixels() async throws {
        let (items, item) = try await window()
        let new = try await copy(of: item, in: items), image = try XCTUnwrap(new.session.image)
        XCTAssertNil(new.refusal(of: .turnLeft))
        let line = ImageMark(kind: .distance, points: [ImagePoint(x: 1, y: 1), ImagePoint(x: 4, y: 1)])
        XCTAssertNil(new.measurements.add(line, on: image))
        XCTAssertNotNil(new.refusal(of: .turnLeft))
        XCTAssertNil(new.refusal(of: .smooth(sigma: 1)), "smoothing moves nothing")
        XCTAssertNotNil(new.refusal(of: [.smooth(sigma: 1), .flipVertical]), "nor may an edit that moved them be taken back")
        XCTAssertFalse(new.isUntouched)
        XCTAssertNil(item.measurements.add(line, on: image))
        XCTAssertNil(item.refusal(of: .turnLeft), "a file's first edit goes to a copy, which has no marks")
    }

    @MainActor func testAScaleSetByHandIsNotBinned() async throws {
        let (items, item) = try await window()
        let scale = try XCTUnwrap(HandScale(pixels: 10, length: 1, unit: "nm"))
        XCTAssertNil(item.measurements.setScale(scale, object: "a.tif"))
        item.takeRestoredScale()
        let new = try await copy(of: item, in: items)
        XCTAssertEqual(new.session.image?.x?.scale ?? 0, 0.1, accuracy: 1e-12, "the copy has the scale the image is measured with")
        XCTAssertNil(new.refusal(of: .bin(factor: 2, method: .sum)))
        await items.edit(new) { await $0.add(.bin(factor: 2, method: .sum)) }
        XCTAssertEqual(new.session.image?.x?.scale ?? 0, 0.2, accuracy: 1e-12)
        XCTAssertNil(new.measurements.setScale(scale, object: "Copy of a.tif"))
        XCTAssertNotNil(new.refusal(of: .bin(factor: 2, method: .sum)))
        XCTAssertNotNil(new.refusal(of: new.made?.edits.edits ?? []))
        XCTAssertNil(new.refusal(of: .turnLeft))
    }

    /// The line and the record of a copy keep where its scale is from. Mutation: a hand scale read as the file's.
    @MainActor func testACopySaysItsScaleWasSetByHand() async throws {
        let (items, item) = try await window()
        let file = try await copy(of: item, in: items)
        XCTAssertNil(file.made?.handScale)
        XCTAssertNil(item.measurements.setScale(try XCTUnwrap(HandScale(pixels: 10, length: 1, unit: "nm")), object: "a.tif"))
        item.takeRestoredScale()
        let new = try await copy(of: item, in: items)
        XCTAssertNotNil(new.made?.handScale)
        XCTAssertEqual(new.made?.steps.first?.name, "Pixel size")
        let notes = try XCTUnwrap(new.session.image).notes.filter { $0.hasPrefix("Pixel size set by hand") }
        XCTAssertEqual(notes.count, 1)
        XCTAssertTrue(notes.first?.hasSuffix(", on the image this was made from") == true, notes.first ?? "")
        let second = try await copy(of: new, in: items)
        XCTAssertEqual(second.session.image?.notes.filter { $0.hasPrefix("Pixel size set by hand") }, notes, "said once, of the file")
        XCTAssertEqual(second.fileURL, Self.file)
    }

    /// A mark drawn while an edit is on its way is on the picture before it, so the edit is not shown and leaves the list again.
    /// Mutation: the picture turned under the mark, or a list that says it was.
    @MainActor func testAMarkDrawnDuringAnEditStopsIt() async throws {
        let (items, item) = try await window()
        let new = try await copy(of: item, in: items), image = try XCTUnwrap(new.session.image)
        await items.edit(new) { await $0.add(.flipHorizontal) }
        let before = new.session.image?.pixels
        let refusal = await items.edit(new) {
            await $0.add(.turnLeft)
            _ = new.measurements.add(ImageMark(kind: .distance, points: [ImagePoint(x: 1, y: 1), ImagePoint(x: 4, y: 1)]), on: image)
        }
        XCTAssertTrue(refusal?.hasPrefix("Marks are drawn") == true)
        XCTAssertEqual(new.made?.edits.edits, [.flipHorizontal])
        XCTAssertEqual(new.made?.edits.shownEdits, [.flipHorizontal])
        XCTAssertEqual(new.session.image?.pixels, before)
        XCTAssertEqual(new.session.image?.width, 6)
    }

    /// Mutation: an FFT or particle region kept from the picture before a turn, or lost with a smoothing.
    @MainActor func testRegionsGoWhenThePictureMoves() async throws {
        let (items, item) = try await window()
        let new = try await copy(of: item, in: items), region = PixelCrop(row: 0, col: 0, height: 2, width: 2)
        new.particles.setRegion(region)
        await items.edit(new) { await $0.add(.smooth(sigma: 1)) }
        XCTAssertEqual(new.particles.settings.region, region)
        await items.edit(new) { await $0.add(.flipHorizontal) }
        XCTAssertNil(new.particles.settings.region, "the size is the same, the place is not")
    }

    /// Mutation: the sum with the scale from before, called the series' newest.
    @MainActor func testAScaleSetOnTheSeriesAfterwardsIsSeen() async throws {
        let (items, item) = try await window()
        let made = try XCTUnwrap(MadeImage.sum(sum(), of: item, name: "Sum of a.tif"))
        let new = items.open(made, await OpenedImage.made(made.edits.image, url: DemoDocuments.madeURL("Sum of a.tif"), metadata: item.session.metadata))
        XCTAssertFalse(new.hasOldScale(of: item))
        XCTAssertNil(item.measurements.setScale(try XCTUnwrap(HandScale(pixels: 10, length: 1, unit: "nm")), object: "a.tif"))
        item.takeRestoredScale()
        XCTAssertTrue(new.hasOldScale(of: item))
        let taken = await items.replaceSum(on: new, with: sum(), of: item)
        XCTAssertTrue(taken)
        XCTAssertFalse(new.hasOldScale(of: item))
        XCTAssertEqual(new.session.image?.x?.scale ?? 0, 0.1, accuracy: 1e-12)
        XCTAssertNotNil(new.made?.handScale)
    }

    /// Mutation: a smoothing told as a move, or a turn not.
    @MainActor func testAMovedPictureIsTold() async throws {
        let (items, item) = try await window()
        let new = try await copy(of: item, in: items)
        var told: [Bool] = []
        items.onPictureChanged = { XCTAssertTrue($0 === new); told.append($1) }
        await items.edit(new) { await $0.add(.smooth(sigma: 1)) }
        await items.edit(new) { await $0.add(.turnAround) }
        await items.edit(new) { await $0.undo() }
        XCTAssertEqual(told, [false, true, true])
    }

    /// Typed numbers of the crop. Mutation: a rectangle that reaches outside, or a width kept when the left edge leaves no room for it.
    @MainActor func testACropCanBeTyped() async throws {
        let (_, item) = try await window()
        let crop = CropDraft()
        crop.set(.left, to: 2, width: 6, height: 4)
        XCTAssertNil(crop.region, "nothing is being cropped")
        crop.begin(on: item)
        crop.set(.left, to: 2, width: 6, height: 4)
        XCTAssertEqual(crop.region, PixelCrop(row: 0, col: 2, height: 4, width: 4))
        crop.set(.height, to: 3, width: 6, height: 4)
        crop.set(.top, to: 2, width: 6, height: 4)
        XCTAssertEqual(crop.region, PixelCrop(row: 2, col: 2, height: 2, width: 4))
        crop.set(.left, to: 99, width: 6, height: 4)
        XCTAssertEqual(crop.region, PixelCrop(row: 2, col: 5, height: 2, width: 1))
        XCTAssertEqual(CropDraft.Side.allCases.map(crop.value), [5, 2, 1, 2])
    }

    /// A copy shown while an older image is still on its way ends on the newest.
    @MainActor func testTheNewestEditIsShown() async throws {
        let (items, item) = try await window()
        let new = try await copy(of: item, in: items)
        async let first: String? = items.edit(new) { await $0.add(.flipHorizontal) }
        async let second: String? = items.edit(new) { await $0.add(.flipHorizontal) }
        async let third: String? = items.edit(new) { await $0.add(.flipVertical) }
        _ = await (first, second, third)
        XCTAssertEqual(new.made?.edits.shownEdits.count, 3)
        XCTAssertEqual(new.session.image?.pixels.first, 18)
    }
}
