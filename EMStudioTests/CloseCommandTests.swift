//
//  CloseCommandTests.swift
//  What File > Close (⌘W) and Close Window (⇧⌘W) act on (`CloseCommand`): the image window closes the document its room shows with ⌘W
//  (the window when it shows none) and itself with ⇧⌘W; with no image window key neither acts.
//

import XCTest
@testable import EMStudio

nonisolated final class CloseCommandTests: XCTestCase {

    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    private func squeezed(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    /// The image window focused: ⌘W closes the document the room shows, titled with it, or the window when it shows none; ⇧⌘W the
    /// window. Nothing key: both off. Red under: an item on with no image window key.
    func testTheImageWindowClosesItsDocumentOrItselfAndNothingKeyIsOff() {
        XCTAssertEqual(CloseCommand.close(imageWindowFocused: true, shown: .ebsdDataset), .document(.ebsdDataset))
        XCTAssertEqual(CloseCommand.close(imageWindowFocused: true, shown: .image).closeTitle, "Close File")
        XCTAssertEqual(CloseCommand.close(imageWindowFocused: true, shown: nil), .imageWindow)
        XCTAssertEqual(CloseCommand.close(imageWindowFocused: true, shown: nil).closeTitle, "Close")
        XCTAssertEqual(CloseCommand.closeWindow(imageWindowFocused: true), .imageWindow)
        XCTAssertEqual(CloseCommand.close(imageWindowFocused: false, shown: nil), .unavailable)
        XCTAssertEqual(CloseCommand.closeWindow(imageWindowFocused: false), .unavailable)
    }

    /// The File menu routes both items through `CloseCommand`. Red under: an item with a rule of its own.
    func testTheFileMenuUsesTheRule() throws {
        let app = squeezed(try source("EMStudio/App/EMStudioApp.swift"))
        XCTAssertTrue(app.contains("Button(close.closeTitle) { runClose(close) } .keyboardShortcut(\"w\", modifiers: .command) "
            + ".disabled(close == .unavailable)"), "⌘W")
        XCTAssertTrue(app.contains("Button(\"Close Window\") { runClose(closeWindow) } .keyboardShortcut(\"w\", modifiers: [.command, .shift]) "
            + ".disabled(closeWindow == .unavailable)"), "⇧⌘W")
    }
}
