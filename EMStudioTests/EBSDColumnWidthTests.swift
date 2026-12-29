//
//  EBSDColumnWidthTests.swift
//  The columns of the EBSD rooms' tables (`EBSDColumnWidth`): no number is cut, and a new window shows every column. Red before (the first
//  pictures of the new look, a 1440 pt window): "0,78…", "180,…" and "153,…" in Bands, and the Results' Fit beyond the pane's edge.
//

import CoreGraphics
import ShellLayout
import TEMCore
import XCTest
@testable import EMStudio

nonisolated final class EBSDColumnWidthTests: XCTestCase {
    /// What the sidebar, the settings and the lines beside them leave the room of a window `window` points wide.
    private func room(in window: CGFloat) -> CGFloat { window - 220 - 310 - 20 }

    /// The two panes' widths as the split lays them out: its divider between them, the leading one in whole points (`PaneSplit`).
    private func panes(in window: CGFloat) -> (results: CGFloat, bands: CGFloat) {
        let tables = room(in: window) - LayoutPolicy.sciencePaneDividerWidth
        let results = (tables * EBSDColumnWidth.resultsShare(in: room(in: window))).rounded()
        return (results - 2 * EBSDColumnWidth.margin, tables - results - 2 * EBSDColumnWidth.margin)
    }

    private func resultsPane(in window: CGFloat) -> CGFloat { panes(in: window).results }
    private func bandsPane(in window: CGFloat) -> CGFloat { panes(in: window).bands }

    /// The width of a number in the table's text.
    private func width(_ number: String) -> CGFloat {
        number.reduce(0) { sum, sign in
            switch sign {
            case ".", ",": sum + EBSDColumnWidth.decimalSign
            case "-": sum + EBSDColumnWidth.minusSign
            default: sum + EBSDColumnWidth.figure
            }
        }
    }

    /// The longest value of each column fits its least width.
    func testNoNumberIsCut() {
        let longest: [(String, EBSDColumnWidth)] = [
            ("88", .place(among: 89)), ("1023", .place(among: 1024)), ("356.6", .fourFigures), ("0.823", .fourFigures), ("0.83", .threeFigures),
            ("1.42", .fit), ("12.50", .similarity), ("12", .bandCount), ("11935", .simulation), ("12350", .quality), ("812.4", .quality),
            ("0.0812", .quality), ("12", .rank), ("-845.3", .signedPixels), ("180.0", .fourFigures), ("12350", .peak), ("95.0", .peak),
            ("0.950", .peak), ("0.78", .bandWidth), ("1.42", .bandFit), ("12480", .grain(among: 12480)), ("2828528", .points), ("1284.57", .diameter),
            ("12.42", .spread), ("0.486", .schmid), ("128", .neighbours),
        ]
        for (value, column) in longest {
            XCTAssertLessThanOrEqual(width(value), column.min, value)
            XCTAssertEqual(column.min, column.ideal, "\(value): a number's column does not get narrower than it")
        }
    }

    /// The Results show all their columns in a new window (1440 pt); in a window of 1280 pt the first seven, down to the confidence.
    @MainActor func testTheResultsShowEveryColumnInANewWindow() {
        func least(_ method: IndexingMethod, _ score: String, side: Int, first: Int = 10) -> CGFloat {
            let columns: [LongTableColumn] = IndexingTableFormat.columns(method: method, scoreTitle: score, scan: (side, side))
            return columns.prefix(first).reduce(0) { sum, column in sum + column.minimum }
        }
        XCTAssertLessThanOrEqual(least(.hough, "CI", side: 1000), resultsPane(in: 1440))
        XCTAssertLessThanOrEqual(least(.dictionary, "NCC", side: 10_000), resultsPane(in: 1440))
        XCTAssertLessThanOrEqual(least(.hough, "CI", side: 1000, first: 7), resultsPane(in: 1280))
    }

    /// The Bands table shows all of its seven columns beside them, at their first widths in every window from 1280 pt. Red before: it had room
    /// for their least widths only, and one time in two the system's table kept the first ones and cut the last column ("0,3" for 0,33).
    func testTheBandsTableShowsEveryColumn() {
        for window in stride(from: 1280 as CGFloat, through: 2560, by: 1) {
            XCTAssertLessThanOrEqual(EBSDColumnWidth.end(of: EBSDColumnWidth.bands), bandsPane(in: window) + 0.001, "\(window)")
        }
    }

    /// The two tables part the room near its middle in any window, and as in a new window before its width is known.
    func testTheShareStaysNearTheMiddle() {
        XCTAssertEqual(EBSDColumnWidth.resultsShare(in: 0), EBSDColumnWidth.resultsShare(in: room(in: 1440)), accuracy: 0.01)
        XCTAssertEqual(EBSDColumnWidth.resultsShare(in: 5000), 0.56)
        XCTAssertEqual(EBSDColumnWidth.resultsShare(in: 300), 0.45)
    }

    /// A phase's name may be cut and is whole under the pointer; no number is.
    @MainActor func testOnlyThePhaseMayBeCut() {
        for (method, score) in [(IndexingMethod.hough, "CI"), (.dictionary, "NCC")] {
            let cut = IndexingTableFormat.columns(method: method, scoreTitle: score, scan: (200, 150)).filter(\.mayCut).map(\.title)
            XCTAssertEqual(cut, ["Phase"])
        }
    }

    /// The Grains table's ten columns fit the bottom area of a 1280 pt window (750 pt less the padding).
    func testTheGrainsTableShowsEveryColumn() {
        let grains: [EBSDColumnWidth] = [.grain(among: 12480), .phase, .points, .diameter, .fourFigures, .fourFigures, .fourFigures, .spread, .schmid,
                                         .neighbours]
        XCTAssertLessThanOrEqual(EBSDColumnWidth.end(of: grains), room(in: 1280))
    }

    /// A title wider than the figures under it widens the column, with room for the sort arrow.
    func testATitleWiderThanItsFiguresWidensTheColumn() {
        XCTAssertEqual(EBSDColumnWidth.number(figures: 2, decimal: false, title: 33).min, 33 + EBSDColumnWidth.sortArrow)
        XCTAssertEqual(EBSDColumnWidth.number(figures: 4, title: 26).min, EBSDColumnWidth.fourFigures.min, "the figures are wider")
        XCTAssertEqual(EBSDColumnWidth.bandWidth.min, 31 + EBSDColumnWidth.titleRoom, "Width, cut to Wi… before")
        XCTAssertGreaterThanOrEqual(EBSDColumnWidth.family.min, 33 + EBSDColumnWidth.titleRoom, "Family, cut to Fam… before")
        XCTAssertEqual(EBSDColumnWidth.place(among: 10), .place(among: 100), "small scans look alike")
    }
}
