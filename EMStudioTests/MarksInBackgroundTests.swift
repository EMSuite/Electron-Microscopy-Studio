//
//  MarksInBackgroundTests.swift
//  An app ended in the background brings marks and a scale set by hand back when the image opens again (#1378), wired as on iPad
//  (`WorkKeeping.keepMarks`). Without the app, so that it also runs in the iPad Simulator. The Mac's rules are in MarkKeepingTests.
//

import ImagoCore
import TEMCore
import TEMSession
import XCTest

nonisolated final class MarksInBackgroundTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("MarksInBackgroundTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    /// A file of 16 by 12 pixels.
    private func image(_ name: String) throws -> URL {
        let axis = DM4TestFile.Axis(origin: 0, scale: 0.5, units: "nm"), url = folder.appendingPathComponent(name)
        try DM4TestFile.file([DM4TestFile.object(name: "Image", dims: [16, 12], axes: [axis, axis])]).write(to: url)
        return url
    }

    @MainActor private func open(_ url: URL) async throws -> (work: WorkKeeping, items: OpenItems, item: OpenItem) {
        let work = WorkKeeping(store: WorkStore(folder: folder.appendingPathComponent("Work")))
        let items = OpenItems(frameReader: ImageFileReading.readFrame(_:_:), reader: ImageFileReading.read(_:))
        work.keepMarks(of: items)
        _ = items.open(urls: [url])
        await items.settled()
        try await waitUntil("the marks looked for") { work.restoring.isEmpty }
        return (work, items, try XCTUnwrap(items.selected))
    }

    /// Nothing is closed: the app goes to the background and is gone. Red before: marks and scale lived in memory only. Mutations: no `flush`;
    /// `marksStore` or `onFirstRead` left out of `keepMarks`.
    @MainActor func testAnAppEndedInTheBackgroundKeepsMarksAndScale() async throws {
        let url = try image("a.dm4"), first = try await open(url)
        XCTAssertNil(first.item.setScale(try XCTUnwrap(HandScale(pixels: 4, length: 10, unit: "nm"))))
        let line = ImageMark(kind: .distance, points: [ImagePoint(x: 1, y: 1), ImagePoint(x: 9, y: 3)])
        XCTAssertNil(first.item.measurements.add(line, on: try XCTUnwrap(first.item.session.image)))
        first.work.flush()
        XCTAssertFalse(first.work.losesMarks(of: first.item))

        let second = try await open(url)
        XCTAssertEqual(second.item.measurements.marks.map(\.points), [line.points])
        XCTAssertEqual(second.item.measurements.handScale, first.item.measurements.handScale)
        XCTAssertEqual(try XCTUnwrap(second.item.session.image?.x).scale, 2.5, accuracy: 1e-12)

        // A mark removed and the app ended again: it stays away.
        second.item.measurements.removeAll()
        second.work.flush()
        let third = try await open(url)
        XCTAssertTrue(third.item.measurements.marks.isEmpty)
        XCTAssertNotNil(third.item.measurements.handScale)
    }

    /// Every mark of the session file is deleted and the app ended: that comes back, and so does the way to the file's marks. Red before: on
    /// iPad nothing brought them back. Mutation: `canGoBack` false for a restored file; the marks here not let go.
    @MainActor func testTheSessionFilesMarksCanBeHadBack() async throws {
        let url = try image("b.dm4"), first = try await open(url)
        XCTAssertFalse(first.item.canGoBack)
        let line = ImageMark(kind: .distance, points: [ImagePoint(x: 1, y: 1), ImagePoint(x: 9, y: 3)])
        XCTAssertNil(first.item.measurements.add(line, on: try XCTUnwrap(first.item.session.image)))
        _ = try await SessionSaving.save(first.item, to: .url(try SessionSidecarFile.sidecarURL(forSource: url)))
        XCTAssertFalse(first.item.canGoBack, "the marks shown are the file's")
        first.item.measurements.removeAll()
        first.work.flush()

        let second = try await open(url)
        XCTAssertTrue(second.item.measurements.marks.isEmpty)
        XCTAssertTrue(second.item.canGoBack)
        let (wentBack, _) = await second.item.goBackToSessionFile()
        XCTAssertTrue(wentBack)
        XCTAssertEqual(second.item.measurements.marks.map(\.points), [line.points])
        XCTAssertFalse(second.item.canGoBack)
        second.work.flush()
        let third = try await open(url)
        XCTAssertEqual(third.item.measurements.marks.count, 1)
        XCTAssertFalse(third.item.measurements.isDirty, "nothing is kept beside the file any more")
    }
}
