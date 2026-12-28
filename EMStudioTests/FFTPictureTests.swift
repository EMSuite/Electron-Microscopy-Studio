//
//  FFTPictureTests.swift
//  From a box on the iPad's canvas to the pixels that are transformed, and from a touch on the transform to its bin.
//

import CoreGraphics
import ImagoCore
import ImagoFFT
import TEMSession
import XCTest

nonisolated final class FFTPictureTests: XCTestCase {
    private let start = PixelCrop(row: 100, col: 200, height: 64, width: 64)
    private let corners: [(FFTRegion.Corner, CGPoint)] = [
        (.topLeft, CGPoint(x: 200, y: 100)), (.topRight, CGPoint(x: 264, y: 100)),
        (.bottomLeft, CGPoint(x: 200, y: 164)), (.bottomRight, CGPoint(x: 264, y: 164)),
    ]

    private func region(_ gesture: FFTBoxGesture, _ a: CGPoint, _ b: CGPoint) -> PixelCrop? { gesture.region(of: [a, b], width: 512, height: 400) }

    /// Red under: half a pixel lost between the canvas and the image, or a column taken for a row.
    func testARegionAndItsBoxAreTheSamePixels() {
        XCTAssertEqual(FFTBoxGesture.box(of: start), [CGPoint(x: 200, y: 100), CGPoint(x: 264, y: 164)])
        for (corner, at) in corners {
            let gesture = FFTBoxGesture(start: start, handle: at)
            XCTAssertEqual(gesture.grip, .resize(corner))
            let across = CGPoint(x: 464 - at.x, y: 264 - at.y)
            XCTAssertEqual(region(gesture, across, at), start, "\(corner) in hand and not moved")
        }
        XCTAssertEqual(region(FFTBoxGesture(start: start, handle: nil), CGPoint(x: 200, y: 100), CGPoint(x: 264, y: 164)), start)
    }

    /// Red under: a box that grows away from the finger, or one that is not square.
    func testANewBoxIsASquareTowardsTheFinger() {
        let draw = FFTBoxGesture(start: nil, handle: nil)
        XCTAssertEqual(region(draw, CGPoint(x: 100, y: 200), CGPoint(x: 180.4, y: 230)), PixelCrop(row: 200, col: 100, height: 80, width: 80))
        XCTAssertEqual(region(draw, CGPoint(x: 100, y: 200), CGPoint(x: 60, y: 130)), PixelCrop(row: 130, col: 30, height: 70, width: 70), "up and to the left")
        XCTAssertEqual(region(draw, CGPoint(x: 100, y: 200), CGPoint(x: 101, y: 201)), PixelCrop(row: 200, col: 100, height: 32, width: 32), "never under 32")
        XCTAssertEqual(region(draw, CGPoint(x: 500, y: 390), CGPoint(x: 512, y: 400)), PixelCrop(row: 368, col: 480, height: 32, width: 32), "inside the image")
        XCTAssertNil(draw.region(of: [CGPoint(x: 1, y: 1), CGPoint(x: 20, y: 20)], width: 30, height: 400), "no region on an image under 32 px")
        XCTAssertNil(draw.region(of: [CGPoint(x: 1, y: 1)], width: 512, height: 400))
    }

    /// Red under: a box that changes its size while it moves, or leaves the image.
    func testAMovedBoxKeepsItsSize() {
        let move = FFTBoxGesture(start: start, handle: nil)
        XCTAssertEqual(region(move, CGPoint(x: 210.4, y: 95.6), CGPoint(x: 274.4, y: 159.6)), PixelCrop(row: 96, col: 210, height: 64, width: 64))
        XCTAssertEqual(region(move, CGPoint(x: 274.4, y: 159.6), CGPoint(x: 210.4, y: 95.6)), PixelCrop(row: 96, col: 210, height: 64, width: 64))
        XCTAssertEqual(region(move, CGPoint(x: 600, y: 600), CGPoint(x: 664, y: 664)), PixelCrop(row: 336, col: 448, height: 64, width: 64))
    }

    /// Red under: the corner across from the finger moving, for any corner, also when the finger moves along one side only or past that corner.
    func testTheCornerAcrossFromTheFingerStays() {
        let down = FFTBoxGesture(start: start, handle: CGPoint(x: 264, y: 164))
        XCTAssertEqual(region(down, CGPoint(x: 200, y: 100), CGPoint(x: 300, y: 200)), PixelCrop(row: 100, col: 200, height: 100, width: 100))
        let up = FFTBoxGesture(start: start, handle: CGPoint(x: 264, y: 100))
        XCTAssertEqual(region(up, CGPoint(x: 200, y: 164), CGPoint(x: 300, y: 64)), PixelCrop(row: 64, col: 200, height: 100, width: 100),
                       "the other corner grows upwards")
        XCTAssertEqual(region(down, CGPoint(x: 200, y: 100), CGPoint(x: 150, y: 50)), PixelCrop(row: 50, col: 150, height: 50, width: 50), "past the corner that stays")
    }

    /// 200 pixels to the right with 48 of them below: the canvas has moved the square up into the picture, corner that stays and all. Red
    /// under: that corner's old place kept, or the corner in hand looked for by its distance.
    func testABoxThatMovedIntoThePictureIsTheRegion() {
        let low = PixelCrop(row: 300, col: 100, height: 64, width: 64)
        let gesture = FFTBoxGesture(start: low, handle: CGPoint(x: 164, y: 364))
        XCTAssertEqual(region(gesture, CGPoint(x: 100, y: 200), CGPoint(x: 300, y: 400)), PixelCrop(row: 200, col: 100, height: 200, width: 200))
        let draw = FFTBoxGesture(start: nil, handle: nil)
        XCTAssertEqual(region(draw, CGPoint(x: 100, y: 200), CGPoint(x: 300, y: 400)), PixelCrop(row: 200, col: 100, height: 200, width: 200))
    }

    /// Red under: a ring drawn as an ellipse on an image that is not square.
    func testTheTransformHasTheShapeOfItsFrequencies() {
        // 512 x 256 pixels of 0.1 nm: the same highest frequency on both axes, in twice as many bins across.
        let wide = FFTSpectrumPicture(width: 512, height: 256, spacingX: 1 / 51.2, unitsX: "1/nm", spacingY: 1 / 25.6, unitsY: "1/nm")
        XCTAssertEqual(wide.size.width, 512)
        XCTAssertEqual(wide.size.height, 512, accuracy: 1e-9)
        let square = FFTSpectrumPicture(width: 256, height: 256, spacingX: 0.02, unitsX: "1/nm", spacingY: 0.02, unitsY: "1/nm")
        XCTAssertEqual(square.size, CGSize(width: 256, height: 256))
    }

    /// Red under: a touch that names the bin beside the one it lies on, or a row counted in the picture's units instead of bins.
    func testATouchNamesTheBinItLiesOn() {
        let wide = FFTSpectrumPicture(width: 512, height: 256, spacingX: 1 / 51.2, unitsX: "1/nm", spacingY: 1 / 25.6, unitsY: "1/nm")
        for (row, col) in [(0, 0), (128, 256), (255, 511), (17, 400)] {
            let middle = wide.point(row: Double(row), column: Double(col))
            for (dx, dy) in [(0.0, 0.0), (0.4, 0.9), (-0.4, -0.9)] {
                let bin = wide.bin(at: CGPoint(x: middle.x + dx, y: middle.y + dy))
                XCTAssertEqual(bin.row, row)
                XCTAssertEqual(bin.col, col)
            }
        }
        let beyond = wide.bin(at: CGPoint(x: 700, y: -5))
        XCTAssertEqual(beyond.row, 0)
        XCTAssertEqual(beyond.col, 511)
        // The zero frequency is the middle of the picture, half a bin on.
        XCTAssertEqual(wide.point(row: 128, column: 256), CGPoint(x: 256.5, y: 257))
    }
}
