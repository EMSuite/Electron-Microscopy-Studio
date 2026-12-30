//
//  PadMeasurementsTests.swift
//  The table of measurements in the iPad's tray: the names are those of the results CSV, the values those beside the marks, and a length in
//  pixels stands beside a length in a unit only.
//

#if os(iOS)
import ImagoCore
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class PadMeasurementsTests: XCTestCase {
    private static let marks = [
        ImageMark(kind: .distance, points: [ImagePoint(x: 0, y: 0), ImagePoint(x: 30, y: 40)]),
        ImageMark(kind: .angle, points: [ImagePoint(x: 10, y: 0), ImagePoint(x: 0, y: 0), ImagePoint(x: 0, y: 10)]),
        ImageMark(kind: .profile, points: [ImagePoint(x: 0, y: 0), ImagePoint(x: 20, y: 0)], width: 3),
        ImageMark(kind: .distance, points: [ImagePoint(x: 0, y: 0), ImagePoint(x: 6, y: 8)])
    ]

    private static func image(_ axis: AxisCalibration?) -> CalibratedImage {
        CalibratedImage(width: 64, height: 64, pixels: [Float](repeating: 1, count: 64 * 64), x: axis, y: axis, fileName: "scan.dm4", source: "ImageList.1", voltage: nil)
    }

    /// Red under: names counted over all kinds, a value of its own, or an angle with a length in pixels.
    @MainActor func testTheTableSaysWhatTheCSVAndThePictureSay() {
        let image = Self.image(AxisCalibration(scale: 0.5, unit: "nm", origin: 0)), rows = PadMeasurement.rows(of: Self.marks, on: image)
        let owner = ImageMeasurements()
        Self.marks.forEach { owner.add($0, on: image) }
        XCTAssertEqual(rows.map(\.name), ResultsLedger.rows(image: image, measurements: owner, analysis: FFTAnalysis()).map(\.label))
        XCTAssertEqual(rows.map(\.id), Self.marks.map(\.id))
        XCTAssertEqual(rows.map(\.value), Self.marks.map { MarkFormat.short($0, x: image.x, y: image.y) })
        XCTAssertEqual(rows.map { $0.pixels != nil }, [true, false, true, true])
        XCTAssertTrue(zip(rows, Self.marks).allSatisfy { row, mark in row.pixels == nil || row.pixels == MarkFormat.short(mark, x: nil, y: nil) })
    }

    /// Red under: the same length twice where the image has no scale.
    @MainActor func testWithoutAScaleAPixelLengthStandsOnce() {
        let rows = PadMeasurement.rows(of: Self.marks, on: Self.image(nil))
        XCTAssertTrue(rows.allSatisfy { $0.pixels == nil })
        XCTAssertTrue(rows[0].value.hasSuffix(" px"))
        XCTAssertTrue(rows[1].value.hasSuffix("(pixel grid)"), "an angle without a scale says what it rests on")
    }

    /// Red under: "Distance 1, Distance, 25 nm", or a name without its number.
    @MainActor func testVoiceOverHearsTheNameOnce() {
        let rows = PadMeasurement.rows(of: Self.marks, on: Self.image(nil))
        for (row, mark) in zip(rows, Self.marks) {
            XCTAssertTrue(row.spoken.hasPrefix(row.name + ","), row.spoken)
            XCTAssertEqual(row.spoken.components(separatedBy: MarkFormat.kindName(mark.kind)).count, 2, row.spoken)
        }
    }
}
#endif
