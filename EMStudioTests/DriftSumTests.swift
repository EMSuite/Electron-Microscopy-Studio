//
//  DriftSumTests.swift
//  Drift-corrected sums on planted series: particles drawn at places known to a fraction of a pixel, with and without counting noise.
//  The shifts found are held to the planted ones, the sum to the frames' own counts, and a series that cannot be followed is said to be.
//

import XCTest
import ImagoAlignment
import ImagoCore
import Synchronization
import TEMCore

nonisolated final class DriftSumTests: XCTestCase {
    /// A small seeded generator (SplitMix64), so every run draws the same noise.
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func poisson(_ mean: Double) -> Int {
            var k = 0, p = 1.0
            let limit = exp(-mean)
            repeat { k += 1; p *= Double.random(in: 0..<1, using: &self) } while p > limit
            return k - 1
        }
    }

    /// Particles on a flat ground, about `dose` counts a pixel; the specimen moved by (x, y) pixels.
    private static func scene(width: Int, height: Int, moved: (x: Double, y: Double), dose: Double) -> [Double] {
        var random = Seeded(state: 7)
        var out = [Double](repeating: dose * 0.7, count: width * height)
        for _ in 0..<40 {
            let x = Double.random(in: -20..<Double(width + 20), using: &random) + moved.x, y = Double.random(in: -20..<Double(height + 20), using: &random) + moved.y
            let radius = Double.random(in: 2.5..<6, using: &random), strength = dose * Double.random(in: 1..<3, using: &random)
            for r in (Int(y - 4 * radius)..<Int(y + 4 * radius) + 1).clamped(to: 0..<height) {
                for c in (Int(x - 4 * radius)..<Int(x + 4 * radius) + 1).clamped(to: 0..<width) {
                    let d = (Double(r) - y) * (Double(r) - y) + (Double(c) - x) * (Double(c) - x)
                    out[r * width + c] += strength * exp(-d / (2 * radius * radius))
                }
            }
        }
        return out
    }

    /// The series of `drift`, 16-bit counts; `noise` draws each pixel's count.
    private func series(_ drift: [(x: Double, y: Double)], width: Int = 160, height: Int = 128, dose: Double = 200, noise: Bool = false,
                        reads: ReadCount? = nil) -> FrameSeries {
        let frames = drift.indices.map { k -> CalibratedImage in
            var random = Seeded(state: UInt64(k) + 100)
            let counts = Self.scene(width: width, height: height, moved: drift[k], dose: dose).map { v in
                UInt16(noise ? Double(random.poisson(v)) : v.rounded())
            }
            return Self.frame(counts, width: width, height: height, index: k, of: drift.count)
        }
        return FrameSeries(count: drift.count, width: width, height: height) { k in
            reads?.count.withLock { $0 += 1 }
            return frames[k]
        }
    }

    private final class ReadCount: Sendable { let count = Mutex(0) }

    private static func frame(_ counts: [UInt16], width: Int, height: Int, index: Int, of count: Int) -> CalibratedImage {
        let axis = AxisCalibration(scale: 0.2, unit: "nm")
        return CalibratedImage(width: width, height: height, stored: .uint16(counts), x: axis, y: axis, fileName: "series.tif",
                               source: "frame \(index + 1) of \(count)", voltage: 200_000, notes: ["frame \(index + 1) of \(count)", "a note"])
    }

    private let whole: [(x: Double, y: Double)] = [(0, 0), (2, -1), (4, -1), (5, -3), (7, -4), (9, -4), (12, -5), (13, -7)]
    private let part: [(x: Double, y: Double)] = [(0, 0), (1.3, 0.4), (2.6, 1.1), (3.7, 1.9), (5.2, 2.4), (6.1, 3.3), (7.4, 3.9), (8.8, 4.6)]

    private func assertDrift(_ m: DriftSum.Measurement, _ planted: [(x: Double, y: Double)], within: Double, line: UInt = #line) {
        XCTAssertEqual(m.frames.count, planted.count, line: line)
        for (frame, p) in zip(m.frames, planted) {
            XCTAssertEqual(frame.drift.x, p.x, accuracy: within, "frame \(frame.index + 1) x", line: line)
            XCTAssertEqual(frame.drift.y, p.y, accuracy: within, "frame \(frame.index + 1) y", line: line)
        }
    }

    // MARK: - Shifts

    func testPlantedDriftIsFound() throws {
        for reference in DriftSum.Reference.allCases {
            for refines in [true, false] {
                let settings = DriftSum.MeasureSettings(reference: reference, refines: refines)
                for planted in [whole, part] {
                    let m = try DriftSum.measure(series(planted), settings: settings)
                    assertDrift(m, planted, within: reference == .first || refines ? 0.15 : 0.4)
                    XCTAssertEqual(m.frames[0].shift, .zero)
                    XCTAssertTrue(m.doubted.isEmpty, "\(m.doubted)")
                    XCTAssertTrue(m.frames.allSatisfy { ($0.match ?? 0) > 0.95 })
                }
            }
        }
    }

    /// Two counts a pixel: the frames are mostly noise, the drift is still found to half a pixel.
    func testDriftIsFoundInNoise() throws {
        let m = try DriftSum.measure(series(part, dose: 2, noise: true))
        assertDrift(m, part, within: 0.5)
        XCTAssertTrue(m.doubted.isEmpty, "\(m.doubted)")
    }

    /// A frame above `measuringSide` is compared on block means; the shift is still in the frame's own pixels.
    func testALongFrameIsMeasuredOnBlocks() throws {
        let planted: [(x: Double, y: Double)] = [(0, 0), (6, 3), (11, -4)]
        let m = try DriftSum.measure(series(planted, width: 2304, height: 64))
        assertDrift(m, planted, within: 0.4)
    }

    /// Frames of nothing but noise match nothing, and every one is doubted.
    func testNoiseIsDoubted() throws {
        let frames = (0..<6).map { k -> CalibratedImage in
            var random = Seeded(state: UInt64(k))
            return Self.frame((0..<(128 * 128)).map { _ in UInt16(random.poisson(4)) }, width: 128, height: 128, index: k, of: 6)
        }
        let m = try DriftSum.measure(FrameSeries(count: 6, width: 128, height: 128) { frames[$0] })
        XCTAssertEqual(m.doubted.map(\.index), Array(0..<6))
    }

    /// A frame that jumped and came back is doubted; a stage that jumped and stayed is not.
    func testAJumpOutIsDoubted() throws {
        var planted = part
        planted[4] = (30, -20)
        let out = try DriftSum.measure(series(planted))
        assertDrift(out, planted, within: 0.3)
        XCTAssertEqual(out.doubted.map(\.index), [4])
        XCTAssertEqual(out.doubted.first?.doubt, .jumpsOut)
        for k in 4..<planted.count { planted[k] = (part[k].x + 24, part[k].y - 22) }
        XCTAssertTrue(try DriftSum.measure(series(planted)).doubted.isEmpty)
    }

    /// Dead pixels that are not numbers, a flat frame: an answer, never a crash.
    func testBadPixelsAndFlatFrames() throws {
        let good = series(whole)
        let broken = FrameSeries(count: whole.count, width: 160, height: 128) { k in
            var pixels = try good.frame(k).pixels
            pixels[37] = .nan
            pixels[4000] = .infinity
            return CalibratedImage(width: 160, height: 128, pixels: pixels, x: nil, y: nil, fileName: "", source: "", voltage: nil)
        }
        assertDrift(try DriftSum.measure(broken), whole, within: 0.15)
        let flat = try DriftSum.measure(FrameSeries(count: 3, width: 32, height: 32) { _ in
            CalibratedImage(width: 32, height: 32, stored: .uint8([UInt8](repeating: 5, count: 1024)), x: nil, y: nil, fileName: "", source: "", voltage: nil)
        })
        XCTAssertEqual(flat.doubted.count, 3)
    }

    // MARK: - Sums

    /// Whole pixels, common area: each pixel is the sum of the frames' own counts at the shifted places.
    func testWholePixelSumAddsCounts() throws {
        let s = series(whole, noise: true), m = try DriftSum.measure(s)
        let result = try DriftSum.sum(s, m)
        // x drifts by 13 to the right and y by 7 up: 147 columns from column 0, 121 rows from row 7.
        XCTAssertEqual([result.area.col, result.area.row, result.area.width, result.area.height], [0, 7, 147, 121])
        let frames = try whole.indices.map { try s.frame($0) }
        for (r, c) in [(0, 0), (60, 80), (120, 146)] {
            let expected = whole.indices.reduce(Float(0)) { t, k in
                t + frames[k].value(at: (r + 7 + Int(whole[k].y)) * 160 + c + Int(whole[k].x))
            }
            XCTAssertEqual(result.image.value(at: r * 147 + c), expected, "row \(r), column \(c)")
        }
        XCTAssertEqual(result.image.x?.offset ?? .nan, 0, accuracy: 1e-12)
        XCTAssertEqual(result.image.y?.offset ?? .nan, 1.4, accuracy: 1e-12, "the crop keeps each pixel's place")
        XCTAssertEqual(result.image.notes, ["a note", "sum of 8 frames, drift taken out"])
        let mean = try DriftSum.sum(s, m, settings: .init(value: .mean)).image
        XCTAssertEqual(mean.value(at: 500), result.image.value(at: 500) / 8, accuracy: 1e-3)
    }

    /// The sum is as sharp as a frame; the sum of the frames as recorded is blurred.
    func testTheSumIsSharp() throws {
        let s = series(part), m = try DriftSum.measure(s)
        for step in DriftSum.SumSettings.Step.allCases {
            let result = try DriftSum.sum(s, m, settings: .init(step: step, value: .mean))
            let area = result.area
            let first = try ImageEdit.crop(row: area.row, column: area.col, height: area.height, width: area.width).applied(to: s.frame(0))
            let still = try DriftSum.unalignedSum(s, like: result)
            XCTAssertEqual([still.width, still.height], [area.width, area.height])
            func error(_ image: CalibratedImage) -> Double {
                (zip(image.pixels, first.pixels).reduce(0.0) { $0 + pow(Double($1.0 - $1.1), 2) } / Double(first.pixels.count)).squareRoot()
            }
            XCTAssertLessThan(error(result.image), error(still) / 6, step.rawValue)
        }
    }

    /// The whole area: edge pixels some frames miss are scaled to the full number of frames, so a flat specimen stays flat.
    func testWholeAreaStaysFlat() throws {
        let flat = Self.frame([UInt16](repeating: 10, count: 64 * 48), width: 64, height: 48, index: 0, of: 3)
        let shifts = [PixelShift.zero, PixelShift(row: 5, column: -3.4), PixelShift(row: -60, column: 0)]
        let m = DriftSum.Measurement(settings: .init(), frames: shifts.enumerated().map { .init(index: $0.offset, shift: $0.element, match: 1, doubt: nil) })
        let s = FrameSeries(count: 3, width: 64, height: 48) { _ in flat }
        XCTAssertThrowsError(try DriftSum.sum(s, m)) { XCTAssertEqual($0 as? DriftSum.Refusal, .noCommonArea) }
        for step in DriftSum.SumSettings.Step.allCases {
            let result = try DriftSum.sum(s, m, settings: .init(step: step, area: .whole))
            XCTAssertEqual([result.image.width, result.image.height], [64, 48])
            XCTAssertTrue(result.image.pixels.allSatisfy { abs($0 - 30) < 1e-3 }, step.rawValue)
        }
        // The frame far away left out, the other two have a common area.
        let two = try DriftSum.sum(s, m, settings: .init(leftOut: [2]))
        XCTAssertEqual(two.framesAdded, [0, 1])
        XCTAssertEqual([two.area.row, two.area.col, two.area.height, two.area.width], [5, 0, 43, 61])
        XCTAssertTrue(two.image.pixels.allSatisfy { $0 == 20 })
        XCTAssertThrowsError(try DriftSum.sum(s, m, settings: .init(leftOut: [1, 2]))) { XCTAssertEqual($0 as? DriftSum.Refusal, .tooFewFrames) }
    }

    // MARK: - Series

    /// Two reads a frame to measure and one to add, whatever the length: nothing keeps the series in memory.
    func testFramesAreReadOneAtATime() throws {
        let reads = ReadCount(), s = series(whole, reads: reads)
        let fractions = Mutex<[Double]>([])
        let m = try DriftSum.measure(s) { f in fractions.withLock { $0.append(f) } }
        XCTAssertEqual(reads.count.withLock { $0 }, 2 * whole.count)
        XCTAssertEqual(fractions.withLock { $0 }, (1...16).map { Double($0) / 16 })
        _ = try DriftSum.sum(s, m)
        XCTAssertEqual(reads.count.withLock { $0 }, 3 * whole.count)
    }

    func testCancelStopsBetweenFrames() async throws {
        let reads = ReadCount(), s = series(whole, reads: reads)
        let task = Task { try DriftSum.measure(s) { _ in withUnsafeCurrentTask { $0?.cancel() } } }
        do {
            _ = try await task.value
            XCTFail("a cancelled measurement gave an answer")
        } catch is CancellationError {}
        XCTAssertEqual(reads.count.withLock { $0 }, 1)
    }

    func testRefusals() throws {
        let one = series([(0, 0)])
        XCTAssertThrowsError(try DriftSum.measure(one)) { XCTAssertEqual($0 as? DriftSum.Refusal, .tooFewFrames) }
        XCTAssertThrowsError(try DriftSum.measure(series(whole, width: 160, height: 15))) { XCTAssertEqual($0 as? DriftSum.Refusal, .tooSmall) }
        XCTAssertThrowsError(try DriftSum.measure(series(whole), settings: .init(smoothing: .nan))) {
            XCTAssertEqual($0 as? DriftSum.Refusal, .smoothing)
        }
        let good = series(whole), other = series(whole, width: 40, height: 40)
        let mixed = FrameSeries(count: 3, width: 160, height: 128) { try $0 == 2 ? other.frame(2) : good.frame($0) }
        XCTAssertThrowsError(try DriftSum.measure(mixed)) { XCTAssertEqual($0 as? DriftSum.Refusal, .frameSize(frame: 3)) }
        let m = try DriftSum.measure(good)
        XCTAssertThrowsError(try DriftSum.sum(series(part + part), m)) { XCTAssertEqual($0 as? DriftSum.Refusal, .notMeasured) }
    }
}
