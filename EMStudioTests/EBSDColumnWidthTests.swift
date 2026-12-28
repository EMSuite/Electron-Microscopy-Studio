//
//  EBSDColumnWidthTests.swift
//  The columns of the EBSD rooms' tables (`EBSDColumnWidth`): no number is cut, and the columns read first stand beside each other in half a
//  window. Red before (the 2.8.0 look's first pictures, a 1440 pt window): "0,78…", "180,…" and "153,…" in Bands, and the Results
//  table's Fit beyond the pane's edge.
//

import CoreGraphics
import XCTest
@testable import EMStudio

nonisolated final class EBSDColumnWidthTests: XCTestCase {
    /// The Results and the Bands pane: half the centre of a 1440 pt window (the opening size) less the padding, and of a 1280 pt one.
    private static let pane: CGFloat = 420, narrowPane: CGFloat = 359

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

    /// Row, column, phase, the three angles, the score and the fit stand in half a window, in a dictionary's table without the fit; of a scan
    /// of a thousand rows and columns the fit's figures end inside the pane.
    func testTheColumnsReadFirstFitHalfAWindow() {
        func results(_ side: Int) -> [EBSDColumnWidth] {
            [.place(among: side), .place(among: side), .phase, .fourFigures, .fourFigures, .fourFigures, .threeFigures, .fit]
        }
        XCTAssertLessThanOrEqual(EBSDColumnWidth.end(of: results(1000)), Self.pane)
        XCTAssertLessThanOrEqual(EBSDColumnWidth.end(of: results(1001)) - EBSDColumnWidth.fit.ideal + width("1.42"), Self.pane)
        XCTAssertLessThanOrEqual(EBSDColumnWidth.end(of: Array(results(1001).prefix(6)) + [.fourFigures]), Self.pane, "NCC 0.823")
    }

    /// The Bands table shows all of its seven columns in half a window, in a 1280 pt window at their least widths.
    func testTheBandsTableShowsEveryColumn() {
        let bands: [EBSDColumnWidth] = [.rank, .signedPixels, .fourFigures, .peak, .threeFigures, .family, .threeFigures]
        XCTAssertLessThanOrEqual(EBSDColumnWidth.end(of: bands), Self.pane)
        XCTAssertLessThanOrEqual(EBSDColumnWidth.end(of: bands.map { EBSDColumnWidth(min: $0.min, ideal: $0.min) }), Self.narrowPane)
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
