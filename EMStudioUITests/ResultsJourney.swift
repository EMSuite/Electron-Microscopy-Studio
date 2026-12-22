//
//  ResultsJourney.swift
//  The Results tray: a distance drawn in the Image room is counted in the collapsed tray, then a row of its table, and Export Results writes the CSV into the folder given by
//  --export-dir (no save panel is driven); the status bar says it was exported.
//

import XCTest

nonisolated final class ResultsJourney: Journey {
    @MainActor func testADistanceMarkIsAResultAndExportsAsCSV() throws {
        try step("launch with the demo image") {
            launch(["--demo-fixture", "--export-dir", "macTEM-ui-export"])
            XCTAssertTrue(app.staticTexts["Demo lattice"].firstMatch.waitForExistence(timeout: 30))
        }
        try step("draw a distance") { drawADistanceMark() }
        try step("the collapsed tray counts it, in the Image room") {
            let line = waitFor("results.line", timeout: 30)
            let counted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH 'Results 1'"), object: line)
            XCTAssertEqual(XCTWaiter().wait(for: [counted], timeout: 30), .completed, "the line reads \(line.label)")
        }
        try step("the Results tray lists it") {
            showResults()
            let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'results.row.'"))
            XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 30), "the table has no row for the distance")
        }
        try step("export the results") {
            export("Export Results…")
            let bar = waitFor("status.bar", timeout: 30)
            let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS[c] 'exported' OR value CONTAINS[c] 'exported'"), object: bar)
            XCTAssertEqual(XCTWaiter().wait(for: [done], timeout: 30), .completed, "status bar: \(bar.label)")
        }
    }
}
