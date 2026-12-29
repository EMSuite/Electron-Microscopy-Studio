//
//  SaveExportJourney.swift
//  Saving and exporting through the system's own save panel, in the real, sandboxed app: the one journey that does NOT use
//  `--export-dir`, which writes past the panel (and so past the access macOS gives with it).
//    1. The demo lattice's figure and its results table go to the temporary folder with ⇧⌘G and a typed name, and the files are read
//       back from the disk: the PNG decodes at the image's size, the CSV has its header and the mark's rows. Exported once more under
//       the same name, with a second mark, the panel asks to replace the table, and the new table is what is there.
//    2. That figure, opened with the open panel as any file of a person's, gets a Distance; File > Save to Session… keeps it in the
//       session file beside the picture; the file is closed and opened again, and the same Distance is back. Then the same after the app
//       was quit, which needs the access macOS remembers for the session file. A UI-testing launch keeps no work of its own
//       (`EMStudioApp.workStore`), so what comes back is the session file's.
//
//  Runs every week on GitHub's macOS runner (ui.yml's schedule) and by name: Actions > UI journeys > Run workflow > SaveExportJourney.
//  Never on a pull request. What it takes for granted about the panel, none of it seen on a Mac when it was written, is listed in
//  Support/FilePanels.swift.
//
//  Each run's files have a name of their own (`ems-save-<8 letters>-…` in /private/tmp), so nothing is there before; a sandboxed
//  runner cannot remove them, and macOS empties the folder by itself.
//

import CoreGraphics
import Foundation
import ImageIO
import XCTest

nonisolated final class SaveExportJourney: Journey {
    /// The results table's columns, as every CSV of results has them (ImagoKit's `TidyResultsCSV.columns`).
    private static let header = "group,id,label,quantity,value,unit,text,validation,lineage"
    /// The demo lattice's side in pixels; its PNG has the image's own pixels.
    private static let side = 512

    // MARK: The files on the disk

    /// A name no earlier run used.
    private static func newStem() -> String { "ems-save-" + UUID().uuidString.prefix(8).lowercased() }

    private static func url(_ name: String) -> URL { URL(fileURLWithPath: panelFolder).appendingPathComponent(name) }

    /// Waits until the file is there and `check` accepts its bytes, and returns them.
    @MainActor
    private func waitForFile(_ name: String, _ what: String, where check: @escaping (Data) -> Bool = { !$0.isEmpty }) throws -> Data {
        let url = Self.url(name)
        let there = becomesTrue({ (try? Data(contentsOf: url)).map(check) ?? false }, timeout: 30)
        let size = (try? Data(contentsOf: url)).map { "\($0.count) bytes" } ?? "no file"
        XCTAssertTrue(there, "\(url.path) is not \(what): \(size)")
        return try Data(contentsOf: url)
    }

    /// The width and height of the picture in `data`, its pixels decoded; nil when it is no picture.
    private static func pictureSize(_ data: Data) -> [Int]? {
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, options) else { return nil }
        return [image.width, image.height]
    }

    /// The lines of a results table after its `# key: value` lines: the columns first, then the rows.
    private static func table(_ data: Data) -> [String] {
        String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init).filter { !$0.hasPrefix("#") }
    }

    // MARK: Steps both journeys take

    /// The demo lattice in the Image room, and its figure written as `name` through the panel; returns the file's bytes.
    @MainActor
    private func exportTheLattice(as name: String) throws -> Data {
        XCTAssertTrue(FileManager.default.isReadableFile(atPath: Self.panelFolder), "the test runner may not read \(Self.panelFolder)")
        launch(["--demo-fixture"])
        XCTAssertTrue(app.staticTexts["Demo lattice"].firstMatch.waitForExistence(timeout: 30))
        try requireFrontmost()
        export("Export Figure…")
        saveInPanel(as: name, prompt: "Export")
        waitStatus(containing: ["Exported", name], timeout: 60)
        return try waitForFile(name, "a file with something in it")
    }

    /// File > Open…, the file's path in the panel, and the picture is in the Image room.
    @MainActor
    private func openPicture(_ name: String) throws {
        try requireFrontmost()
        export("Open…")   // `export` chooses any item of the File menu once it is on
        openInPanel(Self.url(name).path)
        waitStatus(containing: ["Opened", name], timeout: 60)
        waitFor("image.view", timeout: 30)
    }

    /// The picture just opened holds one mark, read from its session file, that reads `value`.
    @MainActor
    private func theMarkIsBack(reading value: String) {
        waitStatus(containing: ["restored 1 mark"], timeout: 30)
        showInspector(waitingFor: "image.mark")
        waitValue("image.mark", timeout: 20) { $0 == value }
        XCTAssertEqual(app.buttons.matching(identifier: "image.mark").count, 1, "one mark was saved")
    }

    // MARK: The journeys

    @MainActor func testAFigureAndATableAreWrittenThroughTheSavePanel() throws {
        let stem = Self.newStem()
        let figure = stem + "-figure.png", results = stem + "-results.csv"
        addTeardownBlock { for name in [figure, results] { try? FileManager.default.removeItem(at: Self.url(name)) } }

        try step("the demo lattice's figure is exported and decodes at the image's size") {
            let data = try exportTheLattice(as: figure)
            XCTAssertEqual(Self.pictureSize(data), [Self.side, Self.side], "\(data.count) bytes")
        }
        try step("a Distance, and Export Results… writes its table") {
            drawADistanceMark()
            try requireFrontmost()
            export("Export Results…")
            saveInPanel(as: results, prompt: "Export")
            waitStatus(containing: ["Exported", results], timeout: 60)
            let table = Self.table(try waitForFile(results, "a file with something in it"))
            XCTAssertEqual(table.first, Self.header)
            XCTAssertFalse(table.dropFirst().filter { $0.contains(",Distance 1,") }.isEmpty, "no row of the Distance: \(table)")
        }
        try step("a second Distance, and the same name again: the panel asks, and Replace writes the new table") {
            let pane = waitFor("image.view")
            pane.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.65))
                .click(forDuration: 0.1, thenDragTo: pane.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.65)))
            let marks = app.buttons.matching(identifier: "image.mark")
            XCTAssertTrue(becomesTrue({ marks.count == 2 }, timeout: 20), "\(marks.count) marks listed")
            try requireFrontmost()
            export("Export Results…")
            saveInPanel(as: results, prompt: "Export", replacing: true)
            let data = try waitForFile(results, "the table with both marks") { Self.table($0).contains { $0.contains(",Distance 2,") } }
            let table = Self.table(data)
            XCTAssertEqual(table.first, Self.header)
            XCTAssertFalse(table.filter { $0.contains(",Distance 1,") }.isEmpty, "the first Distance is gone: \(table)")
        }
    }

    @MainActor func testAMarkSavedToTheSessionFileIsThereWhenTheFileOpensAgain() throws {
        let picture = Self.newStem() + "-lattice.png"
        let session = picture + ".mactem.h5"
        addTeardownBlock { for name in [picture, session] { try? FileManager.default.removeItem(at: Self.url(name)) } }
        var value = ""

        try step("the demo lattice as a file of its own") { _ = try exportTheLattice(as: picture) }
        try step("a new launch opens it, and a Distance is drawn") {
            launch()
            try openPicture(picture)
            value = drawADistanceMark()
        }
        try step("Save to Session… keeps it beside the picture") {
            try requireFrontmost()
            export("Save to Session…")
            saveInPanel(asOffered: session, prompt: "Save")
            waitStatus(containing: ["Saved", session, "1 mark"], timeout: 60)
            // The eight bytes every HDF5 file starts with.
            _ = try waitForFile(session, "an HDF5 file") { $0.starts(with: [0x89, 0x48, 0x44, 0x46, 0x0D, 0x0A, 0x1A, 0x0A]) }
        }
        try step("the file is closed and opened again: the Distance is back") {
            try requireFrontmost()
            export("Close File")
            waitGone("image.view", timeout: 20)
            try openPicture(picture)
            theMarkIsBack(reading: value)
        }
        try step("the app is quit and opened again: the Distance is back") {
            launch()
            try openPicture(picture)
            theMarkIsBack(reading: value)
        }
    }
}
