//
//  HairlineColourTests.swift
//  A picture ends in the suite's own edge (EMSuiteUI's `pictureEdge`): a hairline in a dark window, where black data are as dark as the ground
//  behind them; none in a light one, whose gray ground says it. Red while eleven pictures drew a line of their own, or none.
//

import XCTest

nonisolated final class HairlineColourTests: XCTestCase {
    private let ui = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("EMStudio/UI")

    func testEveryPictureEndsInTheSharedEdge() throws {
        let files = try FileManager.default.contentsOfDirectory(at: ui, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        XCTAssertFalse(files.isEmpty, "no views under \(ui.path)")
        var edges = 0
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            XCTAssertFalse(text.contains(".border("), "\(file.lastPathComponent) draws a line of its own round a picture")
            edges += text.components(separatedBy: ".pictureEdge()").count - 1
        }
        XCTAssertGreaterThanOrEqual(edges, 11, "the edge of every room's pictures")
    }
}
