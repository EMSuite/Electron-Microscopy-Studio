//
//  LengthReadingTests.swift
//  A distance in the shared words (`LengthReading`), through the Mac's Image room too (`MarkFormat.value`), and the grey picture the iPad
//  draws: its window's edges black and white, Auto, and the limits of its two sliders.
//

import CoreGraphics
import ImagoCore
import TEMBase
import TEMCore
import TEMImages
import XCTest
@testable import EMStudio
import TEMSession

nonisolated final class LengthReadingTests: XCTestCase {
    func testTheWordsOfADistance() {
        func words(_ scale: Double, _ unit: String, to x: Double) -> String {
            let axis = AxisCalibration(scale: scale, unit: unit)
            return LengthReading.words(from: PixelPoint(x: 0, y: 0), to: PixelPoint(x: x, y: 0), x: axis, y: axis, locale: Locale(identifier: "en_US"))
        }
        XCTAssertEqual(words(0.0123, "nm", to: 100), "1.23 nm \u{00B7} 100 px")
        XCTAssertEqual(words(1.2e-6, "m", to: 10), "12 µm \u{00B7} 10 px", "a metre axis reads in the unit of one of its pixels: 1.2 µm")
        XCTAssertEqual(words(0.9e-6, "m", to: 10), "9000 nm \u{00B7} 10 px", "and in nm for a pixel of 900 nm, as in the Mac's room")
        XCTAssertEqual(words(1, "", to: 10), "10 px")
    }

    func testTheMacRoomWritesTheSharedWords() {
        let axes: [(AxisCalibration?, AxisCalibration?)] = [
            (AxisCalibration(scale: 0.0123, unit: "nm"), AxisCalibration(scale: 0.0123, unit: "nm")),
            (AxisCalibration(scale: 0.5, unit: "µm"), AxisCalibration(scale: 0.7, unit: "µm")),
            (AxisCalibration(scale: 0.9e-6, unit: "m"), AxisCalibration(scale: 1.1e-6, unit: "m")),
            (AxisCalibration(scale: 1.6e-10, unit: "m"), AxisCalibration(scale: 1.6e-10, unit: "m")),
            (AxisCalibration(scale: 0.02, unit: "1/nm"), AxisCalibration(scale: 0.02, unit: "1/nm")),
            (AxisCalibration(scale: 1, unit: "nm"), AxisCalibration(scale: 1, unit: "µm")),
            (AxisCalibration(scale: 1, unit: ""), AxisCalibration(scale: 1, unit: "")), (nil, nil),
        ]
        let ends = [(PixelPoint(x: 3.25, y: 4.5), PixelPoint(x: 903.75, y: 512)), (PixelPoint(x: -0.5, y: 0), PixelPoint(x: 1, y: 0.25))]
        for locale in [Locale(identifier: "en_US"), Locale(identifier: "de_DE")] {
            for (x, y) in axes {
                for (a, b) in ends {
                    XCTAssertEqual(LengthReading.words(from: a, to: b, x: x, y: y, locale: locale),
                                   MarkFormat.value(ImageMark(kind: .distance, points: [ImagePoint(x: a.x, y: a.y), ImagePoint(x: b.x, y: b.y)]), x: x, y: y, locale: locale))
                }
            }
        }
    }

    func testTheGreyPictureRunsFromBlackToWhiteOverItsWindow() throws {
        let image = CalibratedImage(width: 5, height: 1, pixels: [-10, 0, 50, 100, .nan], x: nil, y: nil, fileName: "a", source: "", voltage: nil)
        XCTAssertEqual(GreyPicture.range(of: image), -10...100)
        let picture = try XCTUnwrap(GreyPicture.make(image, window: 0...100))
        let bytes = try XCTUnwrap(picture.dataProvider?.data) as Data
        XCTAssertEqual([UInt8](bytes), [0, 0, 128, 255, 0])
    }

    /// Red under: the span of -3e38...3e38 is no finite Float, and the grey of infinity over infinity trapped.
    func testAFloatImageOfTheLargestValuesIsDrawn() throws {
        let image = CalibratedImage(width: 3, height: 1, pixels: [-3e38, 0, 3e38], x: nil, y: nil, fileName: "a", source: "", voltage: nil)
        let picture = try XCTUnwrap(GreyPicture.make(image, window: GreyPicture.range(of: image)))
        XCTAssertEqual([UInt8](try XCTUnwrap(picture.dataProvider?.data) as Data), [0, 128, 255])
        XCTAssertTrue(try XCTUnwrap(GreyPicture.autoWindow(of: image)).upperBound.isFinite)
    }

    /// Red under: an edge stood at least a thousandth of the file's range from the other, so beside a hot pixel Black jumped to -901.
    func testAnEdgeOfANarrowWindowMovesWhereItIsPut() {
        let range: ClosedRange<Float> = 0...1e6
        XCTAssertEqual(GreyPicture.window(1...99, black: 5, in: range), 5...99)
        XCTAssertEqual(GreyPicture.window(1...99, white: 90, in: range), 1...90)
        XCTAssertEqual(GreyPicture.window(1...99, black: -4, in: range), 0...99)
        XCTAssertEqual(GreyPicture.window(1...99, white: 2e6, in: range), 1...1e6)
        XCTAssertLessThan(GreyPicture.window(1...99, black: 200, in: range).lowerBound, 99, "black stays under white")
        XCTAssertGreaterThan(GreyPicture.window(1...99, white: 0, in: range).upperBound, 1)
        // A finger that pushes Black on against White: the window gets narrow, never empty, and White opens it again.
        var pushed: ClosedRange<Float> = 0...255
        for _ in 0..<500 { pushed = GreyPicture.window(pushed, black: 300, in: 0...255) }
        XCTAssertLessThan(pushed.lowerBound, pushed.upperBound)
        for _ in 0..<500 { pushed = GreyPicture.window(pushed, white: -5, in: 0...255) }
        XCTAssertLessThan(pushed.lowerBound, pushed.upperBound)
        XCTAssertEqual(GreyPicture.window(pushed, black: 10, in: 0...255).lowerBound, 10)
    }

    /// Red under: an even step reads the same 32 columns of every row of a 2048 px picture, and fringes of 16 px give one value.
    func testAutoReadsEveryColumnOfAFringePattern() throws {
        let side = 2048
        let pixels = (0..<side * side).map { Float($0 % side % 16) * 100 }
        let image = CalibratedImage(width: side, height: side, pixels: pixels, x: nil, y: nil, fileName: "a", source: "", voltage: nil)
        XCTAssertEqual(GreyPicture.autoWindow(of: image), 0...1500)
    }

    func testAutoLeavesOutOneHotPixel() throws {
        var pixels = (0..<10_000).map { Float($0 % 100) }
        pixels[5_000] = 1e6
        let image = CalibratedImage(width: 100, height: 100, pixels: pixels, x: nil, y: nil, fileName: "a", source: "", voltage: nil)
        let window = try XCTUnwrap(GreyPicture.autoWindow(of: image))
        XCTAssertEqual(window.lowerBound, 1, accuracy: 1)
        XCTAssertLessThanOrEqual(window.upperBound, 99)
    }

    /// The iPad opens an image as the Mac does: without its half percent of outliers, a picture exported with its contrast on every value it
    /// holds, and an image that leaves Auto no span on its range. Red under: the whole range for every file (one hot pixel drew it black),
    /// or another share than the Mac's.
    func testAnImageOpensWithoutItsOutliersAndAPhotoWhole() throws {
        func image(_ pixels: [Float], notes: [String] = []) -> CalibratedImage {
            CalibratedImage(width: pixels.count, height: 1, pixels: pixels, x: nil, y: nil, fileName: "a", source: "", voltage: nil, notes: notes)
        }
        let hot = image((0..<999).map { Float($0) } + [60000])
        let window = try XCTUnwrap(GreyPicture.openingWindow(of: hot))
        let mac = try XCTUnwrap(DisplayWindow.quantileWindow(of: CanvasPixels.make(image: hot), ImagePresentation.imageQuantiles))
        XCTAssertEqual(window.lowerBound, 4.995, accuracy: 0.05)
        XCTAssertEqual(window.upperBound, 994.005, accuracy: 0.05)
        XCTAssertEqual(window.lowerBound, mac.lowerBound, accuracy: 0.05)
        XCTAssertEqual(window.upperBound, mac.upperBound, accuracy: 0.05)
        XCTAssertEqual(GreyPicture.openingWindow(of: image(hot.pixels, notes: [PictureImageReader.Note.picture])), 0...60000)
        XCTAssertEqual(GreyPicture.openingWindow(of: image([Float](repeating: 0, count: 9999) + [1])), 0...1)
    }
}
