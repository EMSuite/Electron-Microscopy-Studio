//
//  PixelSizeDisplayTests.swift
//  A pixel-size readout shows at most three significant figures in the unit where the number reads between 0.1 and 100 (#1314):
//  134.896 nm/px reads 0.135 µm/px, 0.0446179 nm/px reads 44.6 pm/px. Red before: `UnitDisplay.number` wrote six digits in the
//  file's unit, and the inspector, the header line and the status line each built the string their own way.
//

import XCTest
import ImagoCore
import TEMCore
import TEMSession
@testable import EMStudio

nonisolated final class PixelSizeDisplayTests: XCTestCase {

    private static let point = Locale(identifier: "en_US_POSIX")
    private static let comma = Locale(identifier: "de_DE")

    private func text(_ scale: Double, _ unit: String, _ locale: Locale) -> String {
        let size = UnitDisplay.pixelSize(scale, unit: unit, locale: locale)
        return "\(size.number) \(size.unit)/px"
    }

    /// The four pixel sizes of the walk, in a comma and a point locale. Mutation: the unit chosen before rounding, six digits kept,
    /// or the file's unit kept - red.
    func testTheFourPixelSizesOfTheWalk() {
        XCTAssertEqual(text(134.896, "nm", Self.comma), "0,135 µm/px")
        XCTAssertEqual(text(1.64483, "nm", Self.comma), "1,64 nm/px")
        XCTAssertEqual(text(0.0446179, "nm", Self.comma), "44,6 pm/px")
        XCTAssertEqual(text(0.00620703, "µm", Self.comma), "6,21 nm/px")
        XCTAssertEqual(text(134.896, "nm", Self.point), "0.135 µm/px")
        XCTAssertEqual(text(0.0446179, "nm", Self.point), "44.6 pm/px")
        XCTAssertEqual(text(4.46179e-11, "m", Self.point), "44.6 pm/px", "a metre axis reads the same")
    }

    /// Rounded first, the unit chosen after: 99.96 nm is 100 at three figures, so it reads 0.1 µm.
    func testTheUnitIsChosenAfterRounding() {
        XCTAssertEqual(text(99.96, "nm", Self.comma), "0,1 µm/px")
        XCTAssertEqual(text(99.94, "nm", Self.point), "99.9 nm/px")
        XCTAssertEqual(text(0.1, "nm", Self.point), "0.1 nm/px")
        XCTAssertEqual(text(2, "mm", Self.point), "2 mm/px")
    }

    /// A zero keeps the file's unit, a value that is not finite is the dash, and a unit that is not a length keeps its label.
    func testAZeroANonFiniteValueAndAForeignUnit() {
        XCTAssertEqual(text(0, "nm", Self.point), "0 nm/px")
        XCTAssertEqual(text(.nan, "nm", Self.point), "\(UnitDisplay.noValue) nm/px")
        XCTAssertEqual(text(.infinity, "nm", Self.point), "\(UnitDisplay.noValue) nm/px")
        XCTAssertEqual(text(1.23456, "px", Self.point), "1.23 px/px")
    }

    /// The inspector's row, the header line and the status line show one text for one file.
    @MainActor func testTheInspectorTheHeaderLineAndTheStatusLineAgree() {
        let x = AxisCalibration(scale: 134.896, unit: "nm", origin: 0)
        let image = CalibratedImage(width: 4, height: 2, pixels: [Float](repeating: 0, count: 8), x: x, y: x,
                                    fileName: "Ni.tif", source: "TIFF", voltage: nil)
        let shown = text(134.896, "nm", .autoupdatingCurrent)
        XCTAssertEqual(ImageInfoFormat.sampling(x), shown)
        XCTAssertEqual(OpenItemRowFormat.detailLine(width: 4, height: 2, x: x), "4 × 2 · \(shown)")
        XCTAssertEqual(AppState.openedLine(image), "Opened Ni.tif — 4 × 2 px, \(shown)")
    }
}
