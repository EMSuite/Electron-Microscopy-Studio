//
//  ImageEditModelTests.swift
//  Undo, Redo and Revert give the images they name, quick taps are all kept, and an edit that cannot be made says why and leaves the list.
//

import XCTest
import TEMCore
import TEMSession

nonisolated final class ImageEditModelTests: XCTestCase {
    private let image = CalibratedImage(width: 8, height: 6, stored: .uint8((0..<48).map { UInt8($0 * 5) }), x: nil, y: nil, fileName: "a.tif", source: "",
                                        voltage: nil)

    @MainActor func testUndoRedoRevert() async throws {
        let model = ImageEditModel(image)
        await model.add(.turnLeft)
        await model.add(.crop(row: 0, column: 0, height: 4, width: 4))
        let cropped = model.image
        XCTAssertEqual(cropped, try ImageEdit.apply(model.edits, to: image))
        await model.undo()
        XCTAssertEqual(model.image, try ImageEdit.turnLeft.applied(to: image))
        await model.redo()
        XCTAssertEqual(model.image, cropped)
        await model.revert()
        XCTAssertEqual(model.image, image)
        XCTAssertFalse(model.canUndo)
        await model.redo()
        XCTAssertEqual(model.edits, [.turnLeft], "redo after Revert starts at the first edit")
        await model.redo()
        XCTAssertEqual(model.image, cropped)
        await model.undo()
        await model.add(.flipHorizontal)
        XCTAssertFalse(model.canRedo, "a new edit ends the redo list")
        await model.redo()
        XCTAssertEqual(model.edits, [.turnLeft, .flipHorizontal])
    }

    @MainActor func testQuickTapsAreAllKept() async throws {
        let model = ImageEditModel(image)
        let taps = (0..<5).map { _ in Task { await model.add(.turnRight) } }
        for tap in taps { await tap.value }
        while model.isWorking { await Task.yield() }
        XCTAssertEqual(model.edits.count, 5)
        XCTAssertEqual(model.shownEdits, model.edits)
        XCTAssertEqual(model.image, try ImageEdit.turnRight.applied(to: image))
    }

    @MainActor func testAnEditThatCannotBeMade() async throws {
        let model = ImageEditModel(image)
        await model.add(.flipVertical)
        await model.add(.crop(row: 0, column: 0, height: 7, width: 2))
        XCTAssertEqual(model.edits, [.flipVertical])
        XCTAssertEqual(model.image, try ImageEdit.flipVertical.applied(to: image))
        XCTAssertEqual(model.failure, "The crop reaches outside the image, which is 8 × 6 px.")
        await model.add(.bin(factor: 2, method: .sum))
        XCTAssertNil(model.failure)
        XCTAssertFalse(model.isWorking)
    }

    /// A refused crop takes neither the Turn tapped after it nor the redo list with it.
    @MainActor func testARefusedEditTakesNothingWithIt() async throws {
        let model = ImageEditModel(image)
        let bad = ImageEdit.crop(row: 0, column: 0, height: 70, width: 2)
        let crop = Task { await model.add(bad) }, turn = Task { await model.add(.turnRight) }
        await crop.value
        await turn.value
        while model.isWorking { await Task.yield() }
        XCTAssertEqual(model.edits, [.turnRight])
        XCTAssertEqual(model.image, try ImageEdit.turnRight.applied(to: image))

        await model.undo()
        await model.add(bad)
        XCTAssertNotNil(model.failure)
        XCTAssertTrue(model.canRedo)
        await model.redo()
        XCTAssertEqual(model.edits, [.turnRight])
    }

    /// Taps faster than the image: an impossible crop neither ends the redo list nor, undone before it was tried, takes its place.
    @MainActor func testQuickTapsKeepTheRedoList() async throws {
        let bad = ImageEdit.crop(row: 0, column: 0, height: 70, width: 2)
        func quickly(_ model: ImageEditModel, _ taps: [@MainActor () async -> Void]) async {
            for task in taps.map({ tap in Task { await tap() } }) { await task.value }
            while model.isWorking { await Task.yield() }
        }
        var model = ImageEditModel(image)
        await model.add(.flipVertical)
        await quickly(model, [{ [model] in await model.undo() }, { [model] in await model.add(bad) }])
        XCTAssertEqual(model.edits, [])
        XCTAssertEqual(model.undone, [.flipVertical])

        model = ImageEditModel(image)
        await model.add(.flipVertical)
        await model.undo()
        await quickly(model, [{ [model] in await model.add(bad) }, { [model] in await model.undo() }])
        XCTAssertEqual(model.edits, [])
        await model.redo()
        await model.redo()
        XCTAssertEqual(model.edits, [.flipVertical], "the crop fails again and the flip is still there")

        // A new edit that repeats the one just undone ends the list too, though the image is the one shown.
        model = ImageEditModel(image)
        await model.add(.turnLeft)
        await model.add(.turnLeft)
        await quickly(model, [{ [model] in await model.undo() }, { [model] in await model.add(.turnLeft) }])
        XCTAssertEqual(model.edits, [.turnLeft, .turnLeft])
        XCTAssertFalse(model.canRedo)

        model = ImageEditModel(image)
        await model.add(.flipVertical)
        // Two quick edits of which one can be made end it.
        await model.undo()
        await quickly(model, [{ [model] in await model.add(bad) }, { [model] in await model.add(.turnLeft) }])
        XCTAssertEqual(model.edits, [.turnLeft])
        XCTAssertFalse(model.canRedo)
    }
}
