//
//  PadDistanceTests.swift
//  From a finger on the iPad's canvas to a length and a pixel: the canvas counts from the first pixel's corner, the image from its centre.
//

import CoreGraphics
import Foundation
import ImagoCore
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class PadDistanceTests: XCTestCase {
    /// Red under: half a pixel lost, added twice or added the wrong way round between the canvas and the image.
    func testThePictureCornerIsHalfAPixelBeforeTheFirstPixelsCentre() {
        XCTAssertEqual(PictureCorner.imagePoint(.zero), ImagePoint(x: -0.5, y: -0.5))
        XCTAssertEqual(PictureCorner.imagePoint(CGPoint(x: 3.5, y: 7.5)), ImagePoint(x: 3, y: 7), "the centre of a pixel is its own number")
        XCTAssertEqual(PictureCorner.canvasPoint(ImagePoint(x: 3, y: 7)), CGPoint(x: 3.5, y: 7.5))
        let point = ImagePoint(x: 76.25, y: 97.75)
        XCTAssertEqual(PictureCorner.imagePoint(PictureCorner.canvasPoint(point)), point)
    }

    /// Red under: a touch past the picture's middle reading the pixel before or after the one it lies on, or one that does not exist.
    func testATouchReadsThePixelItLiesOn() {
        let image = CalibratedImage(width: 4, height: 3, pixels: (0..<12).map(Float.init), x: nil, y: nil, fileName: "a.tif", source: "test",
                                    voltage: nil, notes: [])
        func value(_ x: CGFloat, _ y: CGFloat) -> String? { ImageReadout.text(image, at: PictureCorner.pixel(at: CGPoint(x: x, y: y), of: image)) }
        XCTAssertEqual(value(0.1, 0.1), "x 0, y 0 \u{00B7} 0")
        XCTAssertEqual(value(1.9, 1.1), "x 1, y 1 \u{00B7} 5")
        XCTAssertEqual(value(2.1, 1.9), "x 2, y 1 \u{00B7} 6")
        XCTAssertEqual(value(4, 3), "x 3, y 2 \u{00B7} 11", "the picture's far corner, where a finger dragged past it is held")
        XCTAssertEqual(value(0, 0), "x 0, y 0 \u{00B7} 0")
    }

    /// The line the iPad runner drew on the public DM4 (Zenodo 10609594, 44.9 pm/px in the file), as the canvas counts it, measured by the
    /// Mac app: the length the iPad showed.
    @MainActor func testALineAFingerDrewIsAsLongOnTheMac() throws {
        let path = RealDataFolder.path + "/public/zenodo-10609594/HAADF Image (SI Survey).dm4"
        try XCTSkipUnless(FileManager.default.fileExists(atPath: path), "zenodo-10609594 is not in the data folder ($MACEM_DATA)")
        let mac = try AppState.decode(URL(fileURLWithPath: path)).0
        let line = ImageMark(kind: .distance, points: [CGPoint(x: 76.76, y: 98.34), CGPoint(x: 179.24, y: 165.75)].map(PictureCorner.imagePoint))
        XCTAssertEqual(MarkFormat.value(line, x: mac.x, y: mac.y, locale: Locale(identifier: "de_DE")), "5,509 nm \u{00B7} 122,7 px")
    }

    /// Red under: a peak lost where a long profile is thinned for the chart, a sample out of order, or a short profile thinned at all.
    func testALongProfileKeepsItsPeaksInTheChart() {
        var values = (0..<19_433).map { Double($0 % 7) }
        values[12_345] = 900
        values[777] = -50
        let kept = MarkFormat.chartedSamples(values, columns: 600)
        XCTAssertLessThanOrEqual(kept.count, 1202)
        XCTAssertTrue(kept.contains(12_345) && kept.contains(777))
        XCTAssertEqual([kept.first, kept.last], [0, 19_432])
        XCTAssertEqual(kept, Array(Set(kept)).sorted())
        XCTAssertEqual(MarkFormat.chartedSamples([1, 2, 3], columns: 600), [0, 1, 2])
    }

    /// Pixels without a value (#1511). Red before: `<` is never true for one, so it stood for the lowest and the highest of its stretch and the
    /// peak beside it was gone, or it was left out and the curve ran on across the gap.
    func testAPixelWithoutAValueHidesNoPeakAndStaysAGap() {
        var values = Array(repeating: 100.0, count: 12_000)
        values[5000] = .nan
        values[5004] = 9000
        for i in 7001...7009 { values[i] = .nan }
        let kept = MarkFormat.chartedSamples(values, columns: 600)
        XCTAssertTrue(kept.contains(5000) && kept.contains(5004), "the gap and the peak in one stretch of 20")
        XCTAssertTrue(kept.contains { (7001...7009).contains($0) }, "a gap of nine")
        XCTAssertLessThanOrEqual(kept.count, 1204)
        XCTAssertEqual(kept, Array(Set(kept)).sorted())
        let none = MarkFormat.chartedSamples(Array(repeating: .nan, count: 5000), columns: 600)
        XCTAssertEqual(none.count, 601, "one a stretch, and the end")
    }
}
