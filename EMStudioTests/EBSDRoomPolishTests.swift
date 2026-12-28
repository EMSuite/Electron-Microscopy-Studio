//
//  EBSDRoomPolishTests.swift
//  The EBSD rooms after the pass of 25 Nov 2026 (#1061, Ni demo at 1280 × 800): a pane heading names its pane (progress is the toolbar's
//  busy line alone, the long facts the line under it), every switch in the EBSD inspectors is one size, and the Bands table shows every
//  column at the opening window size. Red before: the map heading held a progress bar and "675 of 4125 reac…", the Results heading ran
//  to "PC (0,4…", nine Patterns switches were `.controlSize(.small)`, and the tables' columns took their default widths.
//

import ShellLayout
import XCTest
@testable import EMStudio

nonisolated final class EBSDRoomPolishTests: XCTestCase {
    private func ui(_ name: String) throws -> String { try FFTRoomWiringTests.squeezedUI(name) }

    /// The EBSD rooms' inspector and pane sources.
    private let ebsdFiles = ["PatternsRoom.swift", "PatternsRoomInspector.swift", "PatternsProcessingInspector.swift", "PatternsSimulationOverlay.swift",
                             "IndexingRoom.swift", "IndexingRoomInspector.swift", "IndexingCompare.swift", "IndexingSimulationOverlay.swift",
                             "MapsRoom.swift", "MapsRoomInspector.swift", "MapsRoomAnalysis.swift"]

    /// A heading names its pane: the Results heading is the run alone, short enough for the pane at the opening size, with no count and
    /// no PC; no EBSD heading draws a progress bar.
    func testAPaneHeadingNamesItsPane() throws {
        for run in ["Hough", "Dictionary", "Dictionary · Refined"] {
            let heading = IndexingInfoFormat.resultsHeading(run: run)
            XCTAssertLessThanOrEqual(heading.count, 32, heading)
            XCTAssertFalse(heading.contains(where: \.isNumber), "\(heading): no count or PC in the heading")
        }
        let indexing = try ui("IndexingRoom.swift")
        XCTAssertFalse(indexing.contains("ProgressView(value: session.progress)"), "the map heading's progress bar is the toolbar's")
        XCTAssertFalse(indexing.contains("reached\""), "the map shows no running count")
        // The count of a finished run is the line above the picture (#1348), so the heading leaves it out as well.
        XCTAssertTrue(indexing.contains("guard let result = session.result, !session.isIndexing, !session.isRefining, !session.showsFinishedRun else { return nil }"))
        let patterns = try ui("PatternsRoom.swift")
        XCTAssertFalse(patterns.contains("ProgressView(value: session.mapProgress)"))
        XCTAssertFalse(patterns.contains("ProgressView(value: session.qualityProgress)"))
    }

    /// One switch size in the EBSD inspectors: every on/off a regular switch with its label hidden, none made small (EMSuiteUI's
    /// histogram footer keeps its own Log y-axis switch until EMSuiteUI#253).
    func testEverySwitchIsOneSize() throws {
        for file in ebsdFiles {
            let text = try ui(file)
            XCTAssertFalse(text.contains(".toggleStyle(.switch).controlSize(.small)"), file)
            XCTAssertFalse(text.contains(".labelsHidden().toggleStyle(.switch)"), "\(file): one spelling, .toggleStyle(.switch).labelsHidden()")
            for range in text.ranges(of: ".controlSize(.small)") {
                let start = text.index(range.lowerBound, offsetBy: -160, limitedBy: text.startIndex) ?? text.startIndex
                let before = text[start..<range.lowerBound]
                XCTAssertTrue(before.contains("ProgressView"), "\(file): only a spinner is small")
            }
        }
    }

    /// Every column of the Results tables, the Bands table and the Grains table has the width its values need (`EBSDColumnWidth`). Red
    /// before: the Grains table's had the table's own, and the others one width for every number.
    func testEveryColumnHasItsWidth() throws {
        let room = try ui("IndexingRoom.swift")
        let results = try XCTUnwrap(room.components(separatedBy: "@ViewBuilder private var table: some View {").last?
            .components(separatedBy: "private func refresh() async {").first)
        let bands = try XCTUnwrap(room.components(separatedBy: "Table(session.detectedBands, selection: $selection) {").last?
            .components(separatedBy: ".focused($tableFocused)").first)
        let grains = try XCTUnwrap(ui("MapsRoomAnalysis.swift").components(separatedBy: "session.selectGrains(picked) }), sortOrder: $sortOrder) {").last?
            .components(separatedBy: ".focused($tableFocused)").first)
        for (table, columns) in [(results, 9 + 10), (bands, 7), (grains, 10)] {
            XCTAssertEqual(table.components(separatedBy: "TableColumn(").count - 1, columns)
            XCTAssertEqual(table.components(separatedBy: ".sized(").count - 1, columns)
        }
    }
}
