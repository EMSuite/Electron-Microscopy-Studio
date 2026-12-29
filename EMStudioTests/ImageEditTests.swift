//
//  ImageEditTests.swift
//  The image edits against NumPy 2.5.4, SciPy 1.18.1 and HyperSpy 2.5.0 on one 8 × 6 image, `((arange(48) * 37) % 101).reshape(6, 8)`:
//  the moved pixels exactly, the computed ones to 1e-4 (the printed references have five decimals), and what each edit does to the scale.
//

import XCTest
import ImagoCore
import TEMCore

nonisolated final class ImageEditTests: XCTestCase {
    private let values = (0..<48).map { UInt8($0 * 37 % 101) }

    private func image(_ stored: StoredPixels? = nil, x: AxisCalibration? = nil, y: AxisCalibration? = nil) -> CalibratedImage {
        CalibratedImage(width: 8, height: 6, stored: stored ?? .uint8(values), x: x, y: y, fileName: "a.tif", source: "page 1", voltage: 200_000,
                        notes: ["a note"])
    }

    /// The pixel at (row, column) of the 8 × 6 image.
    private func a(_ r: Int, _ c: Int) -> Float { Float(values[r * 8 + c]) }

    private func assertClose(_ got: [Float], _ expected: [Double], _ accuracy: Double = 1e-4, line: UInt = #line) {
        XCTAssertEqual(got.count, expected.count, line: line)
        for (i, (g, e)) in zip(got, expected).enumerated() where abs(Double(g) - e) > accuracy { XCTFail("pixel \(i): \(g), not \(e)", line: line) }
    }

    private func isEightBit(_ image: CalibratedImage) -> Bool { if case .uint8 = image.stored { true } else { false } }

    func testQuarterTurnsAndFlipsMovePixelsAndChangeNone() throws {
        // output (r, c) as NumPy's rot90(a), rot90(a, -1), rot90(a, 2), fliplr, flipud read the input.
        let cases: [(ImageEdit, Int, Int, (Int, Int) -> Float)] = [
            (.turnLeft, 6, 8, { r, c in self.a(c, 7 - r) }),
            (.turnRight, 6, 8, { r, c in self.a(5 - c, r) }),
            (.turnAround, 8, 6, { r, c in self.a(5 - r, 7 - c) }),
            (.flipHorizontal, 8, 6, { r, c in self.a(r, 7 - c) }),
            (.flipVertical, 8, 6, { r, c in self.a(5 - r, c) }),
        ]
        for (edit, width, height, expected) in cases {
            let out = try edit.applied(to: image())
            XCTAssertEqual([out.width, out.height], [width, height], edit.title)
            XCTAssertEqual(out.pixels, (0..<height).flatMap { r in (0..<width).map { expected(r, $0) } }, edit.title)
            XCTAssertTrue(isEightBit(out), "\(edit.title) keeps the bit depth")
            XCTAssertEqual(out.notes, ["a note"])
            XCTAssertEqual(out.voltage, 200_000)
        }
        XCTAssertEqual(try ImageEdit.apply([.turnLeft, .turnRight, .flipVertical, .flipVertical], to: image()), image())
        XCTAssertEqual(try ImageEdit.apply(Array(repeating: .turnLeft, count: 4), to: image()), image())
        XCTAssertEqual(try ImageEdit.apply([], to: image()), image())
    }

    /// An axis that differs in x and y, with a stated zero: the axes swap and the zero goes with its pixel.
    func testTurnsAndFlipsCarryTheScale() throws {
        let x = AxisCalibration(scale: 0.5, unit: "1/nm", origin: 3), y = AxisCalibration(scale: 0.25, unit: "1/nm", origin: 1)
        let left = try ImageEdit.turnLeft.applied(to: image(x: x, y: y))
        XCTAssertEqual(left.x, y)
        XCTAssertEqual(left.y, AxisCalibration(scale: 0.5, unit: "1/nm", origin: 4), "column 3 of 8 is row 4 after a turn left")
        let right = try ImageEdit.turnRight.applied(to: image(x: x, y: y))
        XCTAssertEqual(right.x, AxisCalibration(scale: 0.25, unit: "1/nm", origin: 4))
        XCTAssertEqual(right.y, x)
        XCTAssertEqual(try ImageEdit.flipHorizontal.applied(to: image(x: x, y: y)).x?.origin, 4)
        let plain = AxisCalibration(scale: 0.5, unit: "nm")
        XCTAssertEqual(try ImageEdit.flipHorizontal.applied(to: image(x: plain, y: plain)).x, plain, "a zero at the first pixel stays there")
        // A bin puts a plain image's zero before the first pixel's centre and a crop farther out; a flip leaves it there in either order.
        for edit in [ImageEdit.bin(factor: 2, method: .sum), .crop(row: 0, column: 4, height: 6, width: 4)] {
            let after = try ImageEdit.apply([edit, .flipHorizontal], to: image(x: plain, y: plain)).x
            XCTAssertEqual(after, try edit.applied(to: image(x: plain, y: plain)).x)
        }
        // A pattern's centre cropped out of the image is still a place.
        XCTAssertEqual(try ImageEdit.apply([.crop(row: 0, column: 4, height: 6, width: 4), .flipHorizontal], to: image(x: x, y: y)).x?.origin, 4)
    }

    func testCropKeepsEachPixelsPlace() throws {
        let x = AxisCalibration(offset: -3, scale: 0.5, unit: "nm"), y = AxisCalibration(offset: 2, scale: 0.5, unit: "nm")
        let out = try ImageEdit.crop(row: 1, column: 2, height: 4, width: 5).applied(to: image(x: x, y: y))
        XCTAssertEqual(out.pixels, (1..<5).flatMap { r in (2..<7).map { a(r, $0) } })
        XCTAssertEqual(out.x?.offset ?? .nan, -2, accuracy: 1e-12, "HyperSpy's isig[2:7, 1:5]")
        XCTAssertEqual(out.y?.offset ?? .nan, 2.5, accuracy: 1e-12)
        XCTAssertTrue(isEightBit(out))
        for bad in [ImageEdit.crop(row: 0, column: 4, height: 1, width: 5), .crop(row: -1, column: 0, height: 2, width: 2),
                    .crop(row: 0, column: 0, height: 0, width: 2), .crop(row: 1, column: 0, height: .max, width: 1),
                    .crop(row: .max, column: 0, height: 1, width: 1)] {
            XCTAssertThrowsError(try bad.applied(to: image())) { XCTAssertEqual($0 as? ImageEdit.Refusal, .cropOutside(width: 8, height: 6)) }
        }
    }

    func testBinIsHyperSpysRebin() throws {
        let x = AxisCalibration(offset: -3, scale: 0.5, unit: "nm"), y = AxisCalibration(offset: 2, scale: 0.5, unit: "nm")
        let sum = try ImageEdit.bin(factor: 2, method: .sum).applied(to: image(x: x, y: y))
        XCTAssertEqual(sum.pixels, [161, 154, 248, 140, 206, 300, 192, 185, 150, 244, 136, 230])
        XCTAssertEqual(sum.x?.scale, 1)
        XCTAssertEqual(sum.x?.offset ?? .nan, -2.75, accuracy: 1e-12)
        XCTAssertEqual(sum.y?.offset ?? .nan, 2.25, accuracy: 1e-12)
        XCTAssertEqual(try ImageEdit.bin(factor: 2, method: .mean).applied(to: image()).pixels, sum.pixels.map { $0 / 4 })
        // 8 × 6 by 5: one block, the rest cut.
        let one = try ImageEdit.bin(factor: 5, method: .sum).applied(to: image())
        XCTAssertEqual(one.pixels, [(0..<5).reduce(0) { t, r in (0..<5).reduce(t) { $0 + a(r, $1) } }])
        XCTAssertThrowsError(try ImageEdit.bin(factor: 7, method: .sum).applied(to: image())) {
            XCTAssertEqual($0 as? ImageEdit.Refusal, .binTooLarge(factor: 7, width: 8, height: 6))
        }
        for factor in [1, 0, -2, 65] { XCTAssertThrowsError(try ImageEdit.bin(factor: factor, method: .mean).applied(to: image())) }
    }

    func testSmoothIsSciPysGaussian() throws {
        let out = try ImageEdit.smooth(sigma: 1.2).applied(to: image())
        assertClose(out.pixels, [
            34.49327, 40.23978, 43.32511, 42.88041, 46.32475, 49.31601, 47.07908, 47.58191, 52.54704, 48.75139, 47.56599, 46.76336, 47.97495,
            48.58866, 45.546, 44.91618, 62.5468, 53.15723, 51.53151, 52.3527, 51.56339, 50.64911, 47.6261, 44.23492, 61.69477, 51.14395,
            51.19983, 54.0883, 53.1557, 53.72815, 52.35898, 45.37702, 56.50127, 46.03311, 47.04444, 50.94326, 50.79293, 53.69789, 54.07091,
            44.66337, 51.94612, 41.53602, 42.75143, 46.89491, 47.17058, 51.12398, 52.21279, 41.96904])
        for sigma in [0, -1, .nan, .infinity, 101] { XCTAssertThrowsError(try ImageEdit.smooth(sigma: sigma).applied(to: image())) }
    }

    func testTurnByAnAngleIsSciPysRotate() throws {
        let out = try ImageEdit.rotate(degrees: 20, corners: .zero).applied(to: image())
        XCTAssertEqual([out.width, out.height], [10, 8])
        assertClose(out.pixels, [
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 75.26873, 30.41969, 39.0177, 0, 0, 0, 0, 59.91268, 31.33454, 23.66165, 56.03613,
            45.73114, 19.78511, 0, 0, 0, 60.29775, 40.68008, 60.30248, 73.74687, 36.80354, 65.46162, 88.14841, 36.97364, 0, 0, 86.02636,
            23.49189, 53.82197, 86.19646, 37.88849, 49.94543, 82.31992, 52.28508, 0, 0, 0, 38.80333, 34.58938, 66.96387, 53.19993, 30.71284,
            63.08732, 0, 0, 0, 0, 54.11477, 15.35679, 47.73127, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(try ImageEdit.rotate(degrees: -270, corners: .cut).applied(to: image()), try ImageEdit.turnLeft.applied(to: image()))
        let sheared = image(x: AxisCalibration(scale: 1, unit: "nm"), y: AxisCalibration(scale: 2, unit: "nm"))
        XCTAssertThrowsError(try ImageEdit.rotate(degrees: 20, corners: .zero).applied(to: sheared)) {
            XCTAssertEqual($0 as? ImageEdit.Refusal, .pixelsNotSquare)
        }
        XCTAssertNoThrow(try ImageEdit.rotate(degrees: 90, corners: .zero).applied(to: sheared))
        // DigitalMicrograph's image without a scale, and an MRC header's equal scales after float32.
        let none = AxisCalibration(scale: 1, unit: "")
        XCTAssertNoThrow(try ImageEdit.rotate(degrees: 20, corners: .cut).applied(to: image(x: none, y: none)))
        let rounded = image(x: AxisCalibration(scale: 0.83400005, unit: "Å"), y: AxisCalibration(scale: 0.83399999, unit: "Å"))
        XCTAssertNoThrow(try ImageEdit.rotate(degrees: 20, corners: .cut).applied(to: rounded))
        XCTAssertThrowsError(try ImageEdit.rotate(degrees: 20, corners: .cut).applied(to: image(x: AxisCalibration(scale: 1, unit: "nm"), y: none)))
        XCTAssertThrowsError(try ImageEdit.rotate(degrees: .nan, corners: .zero).applied(to: image()))
    }

    /// An image of ones: no corner pixel (below 1) is left inside the cut, and one more row or column on both sides would hold one.
    func testCutLeavesNoEmptyCorner() throws {
        for (width, height) in [(64, 64), (97, 40), (40, 97), (200, 31)] {
            let ones = CalibratedImage(width: width, height: height, pixels: [Float](repeating: 1, count: width * height), x: nil, y: nil, fileName: "",
                                       source: "", voltage: nil)
            for degrees in [0.5, 7, 30, 45, 61, 89, 123, -20] {
                let cut = try ImageEdit.rotate(degrees: degrees, corners: .cut).applied(to: ones)
                XCTAssertTrue(cut.pixels.allSatisfy { abs($0 - 1) < 1e-5 }, "\(width) × \(height) by \(degrees)°")
                let t = degrees * .pi / 180, c = abs(cos(t)), s = abs(sin(t))
                // The largest upright rectangle in a w × h one turned by t (the known closed form), less a pixel or two for whole pixels.
                let (w, h) = (Double(width - 1), Double(height - 1)), long = max(w, h), short = min(w, h)
                let area = short <= 2 * s * c * long ? short * short / (4 * s * c)
                    : (w * c - h * s) * (h * c - w * s) / ((c * c - s * s) * (c * c - s * s))
                XCTAssertGreaterThan(Double(cut.width + 2) * Double(cut.height + 2), area, "\(width) × \(height) by \(degrees)°")
            }
        }
    }

    /// A pattern's centre stays on the same detail when the image is turned.
    func testTurnCarriesTheCentre() throws {
        let side = 65
        var pixels = [Float](repeating: 0, count: side * side)
        for r in 0..<side { for c in 0..<side { pixels[r * side + c] = Float(exp(-(pow(Double(r) - 20, 2) + pow(Double(c) - 41, 2)) / 6)) } }
        let axis = AxisCalibration(scale: 0.1, unit: "1/nm", origin: 41)
        let spot = CalibratedImage(width: side, height: side, pixels: pixels, x: axis, y: AxisCalibration(scale: 0.1, unit: "1/nm", origin: 20),
                                   fileName: "", source: "", voltage: nil)
        for corners in ImageEdit.Corners.allCases {
            let out = try ImageEdit.rotate(degrees: 33, corners: corners).applied(to: spot)
            var total = 0.0, row = 0.0, column = 0.0
            for r in 0..<out.height {
                for c in 0..<out.width {
                    let v = Double(out.value(at: r * out.width + c))
                    total += v; row += v * Double(r); column += v * Double(c)
                }
            }
            XCTAssertEqual(out.x?.origin ?? .nan, column / total, accuracy: 0.02)
            XCTAssertEqual(out.y?.origin ?? .nan, row / total, accuracy: 0.02)
        }
    }

    func testEditsAreSavedAsText() throws {
        let edits: [ImageEdit] = [.crop(row: 1, column: 2, height: 3, width: 4), .turnLeft, .rotate(degrees: -1.5, corners: .cut),
                                  .bin(factor: 2, method: .sum), .smooth(sigma: 1.5)]
        XCTAssertEqual(try JSONDecoder().decode([ImageEdit].self, from: JSONEncoder().encode(edits)), edits)
        XCTAssertEqual(edits.map(\.title), ["Cropped to 4 × 3 px from column 2, row 1", "Turned 90° left", "Turned 1.5° right, empty corners cut",
                                            "Binned 2 × 2, summed", "Smoothed with a Gaussian of 1.5 px"])
        XCTAssertEqual(edits[4].title(locale: Locale(identifier: "de_DE")), "Smoothed with a Gaussian of 1,5 px", "the list on screen has the reader's mark")
    }
}
