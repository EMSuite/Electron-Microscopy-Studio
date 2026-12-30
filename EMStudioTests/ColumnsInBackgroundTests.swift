//
//  ColumnsInBackgroundTests.swift
//  The atom columns of an open image where nobody asked for a change (#1443): they come back after an app that was ended in the background,
//  wired as on iPad (`WorkKeeping.keepWork`), and stay when the same picture is shown again. Without the app, so that it also runs in the
//  iPad Simulator.
//

import FormatoCore
import Foundation
import ImagoColumns
import ImagoCore
import TEMBase
import TEMCore
import TEMSession
import XCTest

nonisolated final class ColumnsInBackgroundTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ColumnsInBackgroundTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func lattice() throws -> URL {
        let width = 256, height = 224
        let points = PlantedColumns.points(width: width, height: height)
        let pixels = PlantedColumns.pixels(points, width: width, height: height).map { Int16($0) }
        let axis = DM4TestFile.Axis(origin: 0, scale: Float(PlantedColumns.scale), units: "nm")
        let object = DM4TestFile.object(name: "Lattice", dims: [Int32(width), Int32(height)], axes: [axis, axis], pixels: pixels)
        let url = folder.appendingPathComponent("lattice.dm4")
        try DM4TestFile.file([object]).write(to: url)
        return url
    }

    @MainActor private func open(_ url: URL) async throws -> (work: WorkKeeping, items: OpenItems, item: OpenItem) {
        let work = WorkKeeping(store: WorkStore(folder: folder.appendingPathComponent("Work")))
        let items = OpenItems(frameReader: ImageFileReading.readFrame(_:_:), reader: ImageFileReading.read(_:))
        work.keepWork(of: items)
        _ = items.open(urls: [url])
        await items.settled()
        try await waitUntil("the work looked for") { work.restoring.isEmpty }
        return (work, items, try XCTUnwrap(items.selected))
    }

    /// Red before: the iPad kept marks and scale, no columns. Mutation: `followWork` left out of `keepWork`.
    @MainActor func testAnAppEndedInTheBackgroundKeepsTheColumns() async throws {
        let url = try lattice(), first = try await open(url)
        first.item.columns.find()
        await first.item.columns.settled()
        let count = try XCTUnwrap(first.item.columns.report).columns.count
        first.item.columns.delete(4, undoIn: nil)
        await first.item.columns.settled()
        first.work.flush()

        let second = try await open(url)
        try await waitUntil("the columns found again") { second.item.columns.report != nil }
        await second.item.columns.settled()
        XCTAssertEqual(second.item.columns.report?.columns.count, count - 1)
        XCTAssertEqual(second.item.columns.edits, first.item.columns.edits)
    }

    /// The iPad asks before it closes an image whose columns could not be written. Red before: they went without a word. Mutation: a failure not
    /// looked at; asked with nothing done.
    @MainActor func testColumnsThatCouldNotBeKeptAreNamed() async throws {
        let url = try lattice(), key = try WorkKey(ofFileAt: url)
        // A folder in the record's place: there, and not readable as a file.
        let record = folder.appending(path: "Work").appending(path: key.fingerprint).appending(path: "image.json")
        try FileManager.default.createDirectory(at: record, withIntermediateDirectories: true)
        let (work, _, item) = try await open(url)
        XCTAssertFalse(work.losesWork(of: item), "nothing was done")
        item.columns.find()
        await item.columns.settled()
        XCTAssertTrue(work.losesWork(of: item))
        item.columns.startOver()
        XCTAssertFalse(work.losesWork(of: item), "nothing is left to lose")
    }

    /// A simulation draws its image again after every undo in it. Red before: the columns went with each. Mutations: `columns.reset()` whatever
    /// the picture; never.
    @MainActor func testTheSamePictureShownAgainKeepsTheColumns() async throws {
        let (_, items, file) = try await open(try lattice())
        let image = try XCTUnwrap(file.session.image), canvas = try XCTUnwrap(file.presentation.canvas)
        // Only an image the app computes is shown again: the lattice stands in for the simulated one.
        _ = items.open(urls: [DemoDocuments.hrtemURL(of: DemoDocuments.simulationURL(1))])
        await items.settled()
        let item = try XCTUnwrap(items.selected)
        func show(_ image: CalibratedImage) {
            items.showComputed(item, OpenedImage(image: image, canvas: canvas, metadata: AcquisitionMetadata(), url: item.url, thumbnail: nil, bookmark: nil))
        }
        show(image)
        XCTAssertEqual(item.session.image?.width, image.width, "setup")
        item.columns.find()
        await item.columns.settled()
        let report = try XCTUnwrap(item.columns.report)

        show(image)
        XCTAssertTrue(item.columns.report === report)

        let other = (0..<image.width * image.height).map { (i: Int) -> Float in image.value(at: i) + (i == 0 ? 1 : 0) }
        show(CalibratedImage(width: image.width, height: image.height, pixels: other, x: image.x, y: image.y, fileName: image.fileName,
                             source: image.source, voltage: image.voltage))
        XCTAssertNil(item.columns.report)
    }
}
