//
//  RoomStatesJourney.swift
//  What the window says when a file does not open, and while a large one does (plan 2.22), by its buttons: the message stands over the
//  picture that is still good, Copy Details fills the clipboard and leaves it, Choose a File… brings the open panel, Close ends it; and
//  Stop ends an open and leaves the empty room. The unit tests hold the words and the actions (RoomStatesTests); only a click shows that
//  the buttons reach them. Show in Finder is looked at and not pressed: it brings another app to the front.
//

import AppKit
import XCTest

nonisolated final class RoomStatesJourney: Journey {
    private var folder: URL?

    override func tearDown() {
        if let folder { try? FileManager.default.removeItem(at: folder) }
        folder = nil
        super.tearDown()
    }

    private func newFile(_ name: String) throws -> URL {
        let made = FileManager.default.temporaryDirectory.appendingPathComponent("room-states-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
        folder = made
        return made.appendingPathComponent(name)
    }

    /// The head of a DigitalMicrograph 4 file and nothing after it.
    private func damagedFile() throws -> String {
        let file = try newFile("damaged.dm4")
        try Data([0, 0, 0, 4, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 1, 0, 0, 0]).write(to: file)
        return file.path
    }

    /// An EDAX map of `points` points: enough lines that reading them takes seconds.
    private func largeMap(points: Int) throws -> String {
        let file = try newFile("large-scan.ang")
        let columns = 2000, rows = points / columns
        var head = "# TEM_PIXperUM 1.000000\n# x-star 0.5\n# y-star 0.5\n# z-star 0.5\n# WorkingDistance 15.0\n#\n"
        head += "# Phase 1\n# MaterialName Iron\n# Formula Fe\n# Info\n# Symmetry 43\n# LatticeConstants 2.870 2.870 2.870 90.000 90.000 90.000\n"
        head += "# NumberFamilies 0\n#\n# GRID: SqrGrid\n# XSTEP: 0.100000\n# YSTEP: 0.100000\n"
        head += "# NCOLS_ODD: \(columns)\n# NCOLS_EVEN: \(columns)\n# NROWS: \(rows)\n#\n"
        try Data(head.utf8).write(to: file)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        for row in 0..<rows {
            var line = ""
            for column in 0..<columns {
                line += "  1.00000   0.50000   2.00000  \(Double(column) / 10)  \(Double(row) / 10)  100.0  0.900  1  1  0.500\n"
            }
            try handle.write(contentsOf: Data(line.utf8))
        }
        return file.path
    }

    @MainActor private func click(_ id: String) throws {
        let button = waitFor(id, timeout: 20)
        XCTAssertTrue(button.isEnabled, "\(id) is dimmed")
        try requireFrontmost()
        button.click()
    }

    @MainActor func testTheMessageOverAPictureAnswersEachButton() throws {
        let file = try damagedFile()
        try step("a damaged file beside a good picture: the message names it") {
            launch(["--demo-fixture", "--open", file])
            waitFor("state.problemPanel", timeout: 60)
            XCTAssertTrue(app.staticTexts["Can't open damaged.dm4"].firstMatch.waitForExistence(timeout: 10), "the message does not name the file")
            XCTAssertTrue(waitFor("state.problem.showInFiles").isEnabled)
        }
        try step("Copy Details fills the clipboard and leaves the message") {
            NSPasteboard.general.clearContents()
            try click("state.problem.copyDetails")
            XCTAssertTrue(becomesTrue({ NSPasteboard.general.string(forType: .string)?.contains("damaged.dm4") == true }, timeout: 10),
                          "the clipboard does not name the file")
            XCTAssertTrue(element("state.problemPanel").exists, "copying closed the message")
        }
        try step("Choose a File… brings the open panel, and the message is answered") {
            try click("state.problem.chooseFile")
            let buttons = [app.buttons["OKButton"].firstMatch, app.sheets.buttons["Open"].firstMatch, app.dialogs.buttons["Open"].firstMatch]
            XCTAssertTrue(becomesTrue({ buttons.contains { $0.exists } }, timeout: 20), "no open panel")
            app.typeKey(.escape, modifierFlags: [])
            waitGone("state.problemPanel", timeout: 10)
        }
    }

    @MainActor func testCloseEndsTheMessage() throws {
        let file = try damagedFile()
        try step("a damaged file: the message stands") {
            launch(["--demo-fixture", "--open", file])
            waitFor("state.problemPanel", timeout: 60)
        }
        try step("Close ends it") {
            try click("state.problem.close")
            waitGone("state.problemPanel", timeout: 10)
        }
    }

    @MainActor func testStopEndsAnOpen() throws {
        let file = try largeMap(points: 2_000_000)
        try step("a map of two million points is on its way") {
            launch(["--open", file])
            waitFor("state.loading.stop", timeout: 60)
        }
        try step("Stop leaves the empty room, without a message") {
            try click("state.loading.stop")
            waitGone("state.loading", timeout: 30)
            waitFor("state.empty.action", timeout: 20)
            XCTAssertFalse(element("state.problemPanel").exists, "a stopped open is no error")
        }
    }
}
