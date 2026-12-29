//
//  RoomStatesJourney.swift
//  What the window says when a file does not open, and while a large one does (plan 2.22), by its buttons: the message stands over the
//  picture that is still good, Copy Details fills the clipboard and leaves it, Choose a File… brings the open panel, Close ends it; and
//  Stop ends an open and leaves the empty room. The unit tests hold the words and the actions (RoomStatesTests); only a click shows that
//  the buttons reach them. The app writes both files itself: its sandbox keeps it from the test's. Show in Finder is looked at and not
//  pressed: it brings another app to the front.
//

import AppKit
import XCTest

nonisolated final class RoomStatesJourney: Journey {
    @MainActor private func click(_ id: String) throws {
        let button = waitFor(id, timeout: 20)
        XCTAssertTrue(button.isEnabled, "\(id) is dimmed")
        try requireFrontmost()
        button.click()
    }

    @MainActor func testTheMessageOverAPictureAnswersEachButton() throws {
        try step("a damaged file beside a good picture: the message names it") {
            launch(["--demo-fixture", "--demo-damaged-file"])
            let panel = waitFor("state.problemPanel", timeout: 60)
            // Title and reason are one element for VoiceOver.
            let words = panel.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@",
                                                                              "Can't open damaged.dm4", "Can't open damaged.dm4"))
            XCTAssertTrue(words.firstMatch.waitForExistence(timeout: 10), "the message does not name the file")
            XCTAssertTrue(waitFor("state.problem.showInFiles").isEnabled)
            // The scale bar stands beside the zoom buttons, at the picture's foot: a message that ends above them covers neither.
            let zoom = waitFor("picture.zoomOut", timeout: 20)
            XCTAssertLessThan(panel.frame.maxY, zoom.frame.minY, "the message \(panel.frame) reaches down to the zoom buttons \(zoom.frame)")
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
        try step("a damaged file: the message stands") {
            launch(["--demo-fixture", "--demo-damaged-file"])
            waitFor("state.problemPanel", timeout: 60)
        }
        try step("Close ends it") {
            try click("state.problem.close")
            waitGone("state.problemPanel", timeout: 10)
        }
    }

    @MainActor func testStopEndsAnOpen() throws {
        try step("Stop while a map of two million points opens leaves the empty room, without a message") {
            launch(["--demo-large-map"])
            waitFor("state.loading.stop", timeout: 120)
            try click("state.loading.stop")
            waitGone("state.loading", timeout: 30)
            waitFor("state.empty.action", timeout: 20)
            XCTAssertFalse(element("state.problemPanel").exists, "a stopped open is no error")
        }
    }
}
