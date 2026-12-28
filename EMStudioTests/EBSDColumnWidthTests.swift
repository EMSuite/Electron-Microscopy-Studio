//
//  EBSDColumnWidthTests.swift
//  The columns of the EBSD rooms' tables (`EBSDColumnWidth`): no number is cut, and a new window shows every column. Red before (the first
//  pictures of the new look, a 1440 pt window): "0,78…", "180,…" and "153,…" in Bands, and the Results' Fit beyond the pane's edge.
//

import CoreGraphics
import XCTest
@testable import EMStudio

nonisolated final class EBSDColumnWidthTests: XCTestCase {
    /// The Results and the Bands pane: half the centre of a 1440 pt window (the opening size) less the padding, and of a 1280 pt one.
    private static let pane: CGFloat = 420, narrowPane: CGFloat = 359

    private static let bands: [EBSDColumnWidth] = [.rank, .signedPixels, .fourFigures, .peak, .threeFigures, .family, .threeFigures]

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
            ("1.42", .fit), ("0.83", .similarity), ("12", .bandCount), ("11935", .simulation), ("12350", .quality), ("812.4", .quality),
            ("0.0812", .quality), ("12", .rank), ("-845.3", .signedPixels), ("180.0", .fourFigures), ("12350", .peak), ("95.0", .peak),
            ("0.950", .peak), ("0.78", .threeFigures), ("12480", .grain(among: 12480)), ("2828528", .points), ("1284.57", .diameter),
            ("12.42", .spread), ("0.486", .schmid), ("128", .neighbours),
        ]
        for (value, column) in longest {
            XCTAssertLessThanOrEqual(width(value), column.min, value)
            XCTAssertEqual(column.min, column.ideal, "\(value): a number's column does not get narrower than it")
        }
    }

    /// The Results show all their columns in a new window, beside the Bands table with all of its own; in a window of 1280 pt the first nine,
    /// down to the matched bands.
    @MainActor func testTheResultsShowEveryColumnInANewWindow() {
        func least(_ method: IndexingMethod, _ score: String, side: Int, first: Int = 10) -> CGFloat {
            IndexingTableFormat.columns(method: method, scoreTitle: score, scan: (side, side))
                .prefix(first).reduce(0) { $0 + $1.minimum }
        }
        let share = IndexingTableFormat.resultsShare
        func results(_ half: CGFloat) -> CGFloat { 2 * (half + 16) * share - 16 }
        XCTAssertLessThanOrEqual(least(.hough, "CI", side: 1000), results(Self.pane))
        XCTAssertLessThanOrEqual(least(.dictionary, "NCC", side: 10_000), results(Self.pane))
        XCTAssertLessThanOrEqual(least(.hough, "CI", side: 1000, first: 9), results(Self.narrowPane))
        XCTAssertLessThanOrEqual(EBSDColumnWidth.end(of: Self.bands), 2 * (Self.pane + 16) * (1 - share) - 16)
    }

    /// The Bands table shows all of its seven columns in half a window, in a 1280 pt window at their least widths.
    func testTheBandsTableShowsEveryColumn() {
        XCTAssertLessThanOrEqual(EBSDColumnWidth.end(of: Self.bands), Self.pane)
        XCTAssertLessThanOrEqual(EBSDColumnWidth.end(of: Self.bands.map { EBSDColumnWidth(min: $0.min, ideal: $0.min) }), Self.narrowPane)
    }

    /// The Grains table's ten columns fit the bottom area of a 1280 pt window (750 pt less the padding).
    func testTheGrainsTableShowsEveryColumn() {
        let grains: [EBSDColumnWidth] = [.grain(among: 12480), .phase, .points, .diameter, .fourFigures, .fourFigures, .fourFigures, .spread, .schmid,
                                         .neighbours]
        XCTAssertLessThanOrEqual(EBSDColumnWidth.end(of: grains), 1280 - 220 - 310 - 20)
    }

    /// A title wider than the figures under it widens the column, with room for the sort arrow.
    func testATitleWiderThanItsFiguresWidensTheColumn() {
        XCTAssertEqual(EBSDColumnWidth.number(figures: 2, decimal: false, title: 33).min, 33 + EBSDColumnWidth.sortArrow)
        XCTAssertEqual(EBSDColumnWidth.number(figures: 4, title: 26).min, EBSDColumnWidth.fourFigures.min, "the figures are wider")
        XCTAssertEqual(EBSDColumnWidth.place(among: 10), .place(among: 100), "small scans look alike")
    }
}
