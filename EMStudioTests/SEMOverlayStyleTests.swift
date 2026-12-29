//
//  SEMOverlayStyleTests.swift
//  The Indexing room's detected bands are stroked as every mark on a picture is (`PictureLook`; Paul, 2026-11-11: "cant really see the
//  orange lines in the patterns indicating indexing"): every dark track before any line, the track solid under a dashed line, the matched
//  and the unmatched bands told apart by their dash as well as by their ink. Red before: no `SEMOverlayStyle`, the unmatched bands on a
//  dashed black 0.45 track 3 pt wide under a 1.25 pt line, the tracks drawn between the lines, the family labels on a shadow.
//

import ShellControls
import SwiftUI
import XCTest
@testable import EMStudio

nonisolated final class SEMOverlayStyleTests: XCTestCase {

    /// The suite's mark: a line 1.5 pt wide over a dark track that shows a point on each side, as `strokeOnPicture` draws one.
    func testTheStrokesAreTheSuitesMark() {
        XCTAssertEqual(SEMOverlayStyle.lineWidth, PictureLook.markWidth)
        XCTAssertEqual(SEMOverlayStyle.haloWidth, PictureLook.markWidth + 2 * PictureLook.edge)
        XCTAssertEqual(SEMOverlayStyle.haloOpacity, PictureLook.edgeOpacity)
        XCTAssertEqual(SEMOverlayStyle.dash, [4, 3])
        XCTAssertGreaterThan(SEMOverlayStyle.haloWidth - SEMOverlayStyle.lineWidth, 1.5, "a track a point wider than the line each side")
    }

    /// The track is solid whatever the line's dash, so a dashed band reads on an unbroken dark track; a solid line has no dash.
    func testTheTrackIsSolidUnderADashedLine() {
        XCTAssertEqual(SEMOverlayStyle.halo.dash, [])
        XCTAssertEqual(SEMOverlayStyle.halo.lineWidth, SEMOverlayStyle.haloWidth)
        XCTAssertEqual(SEMOverlayStyle.line(dashed: true).dash, SEMOverlayStyle.dash)
        XCTAssertEqual(SEMOverlayStyle.line(dashed: true).lineWidth, SEMOverlayStyle.lineWidth)
        XCTAssertEqual(SEMOverlayStyle.line(dashed: false).dash, [])
    }

    /// The band overlay draws through the style: both tracks before either line (a track drawn after a line cut it where two bands
    /// crossed), no private widths, opacities or dash left, the family labels on the plate instead of a shadow.
    func testTheBandOverlayDrawsTheTracksFirstThroughTheStyle() throws {
        let root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent("EMStudio/UI/IndexingRoom.swift"), encoding: .utf8)
        let begin = try XCTUnwrap(text.range(of: "private struct DetectedBandsOverlay: View {"))
        let end = try XCTUnwrap(text.range(of: "\n}\n", range: begin.upperBound..<text.endIndex))
        let overlay = String(text[begin.lowerBound..<end.upperBound])
        for stale in ["0.45", "0.55", "1.25", "[5, 4]", ".shadow("] {
            XCTAssertFalse(overlay.contains(stale), "the overlay still draws \(stale)")
        }
        let halos = overlay.ranges(of: "style: SEMOverlayStyle.halo)")
        let lines = overlay.ranges(of: "style: SEMOverlayStyle.line(dashed:")
        XCTAssertEqual(halos.count, 2, "a track for the matched and one for the unmatched bands")
        XCTAssertEqual(lines.count, 2, "a line for the matched and one for the unmatched bands")
        XCTAssertLessThan(try XCTUnwrap(halos.last).lowerBound, try XCTUnwrap(lines.first).lowerBound, "every track before any line")
        // The inks of a spot that is explained and of one that is not; the dash tells the bands apart without them.
        XCTAssertTrue(overlay.contains("path(true).stroke(MarkInk.spot.color, style: SEMOverlayStyle.line(dashed: false))"))
        XCTAssertTrue(overlay.contains("path(false).stroke(MarkInk.unexplained.color, style: SEMOverlayStyle.line(dashed: true))"))
        // The family stands on the suite's label plate, drawn where `EBSDOverlayLabels` places it (#1059).
        XCTAssertTrue(overlay.contains("context.fillLabelPlate(placed.frame)"))
    }
}
