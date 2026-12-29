//
//  TransferSpacingLabelsTests.swift
//  #1085: under the HRTEM transfer function, a spacing's label that would overlap a stronger one's is left out, as the pattern's
//  hkl labels are (#1045). Red before: `TransferSpacingLabels` did not exist and every label was drawn, {220} over {311}'s on Si [110].
//

import XCTest
@testable import EMStudio

nonisolated final class TransferSpacingLabelsTests: XCTestCase {
    func testALabelThatWouldOverlapAStrongerOneIsLeftOut() {
        // Si: {111} 3.135 Å, {220} 1.920 Å, {311} 1.637 Å, strongest first; an axis to 10 1/nm.
        let f = [10 / 3.135, 10 / 1.920, 10 / 1.637]
        XCTAssertEqual(TransferSpacingLabels.labelled(f, across: 10), [0, 1], "{311} sits 0.9 1/nm from {220}: its label goes")
        XCTAssertEqual(TransferSpacingLabels.labelled([1, 5, 9], across: 10), [0, 1, 2], "apart, all stay")
        XCTAssertEqual(TransferSpacingLabels.labelled([], across: 10), [])
    }

    /// A spacing's dot sits on the curve: between two of its points on the line that joins them, at its ends on the end. Red under: the nearest
    /// point's value, which put the dot beside a steep curve.
    func testASpacingsDotSitsOnTheCurve() {
        let frequencies = [0.0, 1, 2, 4], transfer = [0.0, -1, 1, 0]
        func value(_ f: Double) -> Double { TransferSpacingLabels.value(of: transfer, over: frequencies, at: f) }
        XCTAssertEqual(value(1), -1)
        XCTAssertEqual(value(1.25), -0.5, accuracy: 1e-12)
        XCTAssertEqual(value(3), 0.5, accuracy: 1e-12)
        XCTAssertEqual([value(0), value(4), value(9)], [0, 0, 0])
        XCTAssertEqual(TransferSpacingLabels.value(of: [], over: [], at: 1), 0)
    }
}
