//
//  TSVCopyTests.swift
//  ⌘C's lines keep their columns (#287): a tab or a line break inside a cell (a file's name) becomes a space in each of the three
//  table copies, which write their lines through one helper (`TSV.line`); and the error alert's Copy Details writes through the
//  app's one pasteboard writer (`SystemPaneTextWriter`).
//

import TEMCore
import XCTest
@testable import EMStudio

nonisolated final class TSVCopyTests: XCTestCase {

    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    /// One field per cell, whatever a cell holds: a tab, a line feed, a carriage return or the pair (one space) becomes a space.
    /// Red before: no such helper.
    func testALineKeepsOneFieldPerCell() {
        XCTAssertEqual(TSV.line(["a", "b"]), "a\tb")
        XCTAssertEqual(TSV.line(["a\tb", "c\r\nd", "e\nf", "g\rh"]), "a b\tc d\te f\tg h", "a CRLF is one space")
        XCTAssertEqual(TSV.line([]), "")
        XCTAssertEqual(TSV.line(["", ""]), "\t", "an empty cell keeps its column")
    }

    /// The Results tray's Copy: a row whose From or name holds a tab pastes as its four columns, and a line break in a name does not
    /// start a row. Red before: a field more, and three lines for two rows.
    func testTheResultsCopyKeepsFourColumnsWhenANameHoldsATab() {
        let export = SEMSessionRow(id: "export:0", kind: .export, label: "scan indexed.ang", value: "EDAX ANG", source: "a\tb.ang")
        let dataset = SEMSessionRow(id: "dataset", kind: .dataset, label: "a\nb.h5", value: "HDF5", source: "Patterns")
        let lines = ResultsTrayRow.copyText(ResultsTrayRow.rows([], image: nil, session: [export, dataset])).components(separatedBy: "\n")
        XCTAssertEqual(lines, ["a b.h5\tHDF5\t\tPatterns", "scan indexed.ang\tEDAX ANG\t\ta b.ang"], "the dataset's section comes first")
    }

    /// The table copies write their lines through the one helper, and none joins its cells itself.
    /// Red under: a formatter joining raw cells again.
    func testTheTableCopiesWriteThroughTheOneHelper() throws {
        for path in ["EMStudio/App/IndexingTableFormat.swift", "EMStudio/App/ResultsTrayRow.swift"] {
            let text = try source(path)
            XCTAssertTrue(text.contains("TSV.line("), path)
            XCTAssertFalse(text.contains("joined(separator: \"\\t\")"), "\(path) joins its cells itself")
        }
    }

    /// The error alert's Copy Details writes through the app's one pasteboard writer, not one of the window's own.
    /// Red before: the window cleared and set the general pasteboard itself.
    func testCopyDetailsWritesThroughTheOnePasteboardWriter() throws {
        let view = try source("EMStudio/UI/ContentView.swift")
        XCTAssertTrue(view.contains("if action == .copyDetails { SystemPaneTextWriter().write(appState.errorMessage ?? \"\") }"))
        XCTAssertFalse(view.contains("NSPasteboard"), "the window has no pasteboard code of its own")
    }
}
