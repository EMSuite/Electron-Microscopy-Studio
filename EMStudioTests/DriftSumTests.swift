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
        mutating func normal(_ deviation: Double) -> Double {
            let u = Double.random(in: 1e-12..<1, using: &self), angle = Double.random(in: 0..<(2 * Double.pi), using: &self)
            return deviation * (-2 * log(u)).squareRoot() * cos(angle)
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
                    assertDrift(m, planted, within: reference == .earlier || refines ? 0.15 : 0.4)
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

    /// Every pixel of a series doubled each way: measured on blocks of 2 × 2, which are the pixels of the first, so each frame has moved twice as
    /// far, and holds twice as loosely, in its own pixels.
    func testBlocksScaleTheShiftAndTheSpread() throws {
        let small = series([(0, 0), (6, 3), (11, -4)], width: 1152, height: 32, dose: 5, noise: true)
        let large = FrameSeries(count: 3, width: 2304, height: 64) { k in
            let pixels = try small.frame(k).pixels
            return Self.frame((0..<(2304 * 64)).map { UInt16(pixels[$0 / 2304 / 2 * 1152 + $0 % 2304 / 2]) }, width: 2304, height: 64, index: k, of: 3)
        }
        let one = try DriftSum.measure(small, settings: .init(smoothing: 2)), two = try DriftSum.measure(large, settings: .init(smoothing: 4))
        XCTAssertEqual([one.block, two.block], [1, 2])
        for (a, b) in zip(one.frames, two.frames) {
            XCTAssertEqual(b.drift.x, 2 * a.drift.x, accuracy: 0.1)
            XCTAssertEqual(b.drift.y, 2 * a.drift.y, accuracy: 0.1)
            XCTAssertEqual(b.spread, 2 * a.spread, accuracy: 0.1 * a.spread)
        }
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

    /// The same in series too short for a usual step to show.
    func testAJumpOutIsDoubtedInAShortSeries() throws {
        for count in 3...5 {
            var planted = Array(part.prefix(count))
            planted[1] = (30, -20)
            XCTAssertEqual(try DriftSum.measure(series(planted)).doubted.map(\.index), [1], "\(count) frames")
        }
    }

    /// `frame` with `edit` made to its counts.
    private static func changed(_ frame: CalibratedImage, _ edit: (inout [Float]) -> Void) -> CalibratedImage {
        var pixels = frame.pixels
        edit(&pixels)
        return CalibratedImage(width: frame.width, height: frame.height, pixels: pixels, x: frame.x, y: frame.y, fileName: frame.fileName,
                               source: frame.source, voltage: nil, notes: frame.notes)
    }

    /// Pixels that are hot in every frame, a hot column, a dead one and a spike of one frame stay in place and would hold the drift at 0.
    func testHotPixelsDoNotHoldTheDrift() throws {
        for (dose, hot) in [(20.0, Float(65535)), (20, 4095), (2, 255)] {
            let good = series(part, dose: dose, noise: true)
            let bad = FrameSeries(count: part.count, width: 160, height: 128) { k in
                Self.changed(try good.frame(k)) { p in
                    for i in [50 * 160 + 70, 81 * 160 + 33, 20 * 160 + 140] { p[i] = hot }
                    for r in 0..<128 { (p[r * 160 + 100], p[r * 160 + 30]) = (p[r * 160 + 100] + hot / 16, 0) }
                    if k == 4 { p[70 * 160 + 90] = 20000 }
                }
            }
            let m = try DriftSum.measure(bad)
            assertDrift(m, part, within: 0.6)
            XCTAssertTrue(m.doubted.isEmpty)
            // The sum adds them: a camera's defect is not taken out of the data unasked.
            let sum = try DriftSum.sum(bad, m).image.pixels
            XCTAssertGreaterThan(sum.max() ?? 0, hot)
        }
    }

    /// A hot line at the frame's edge or next to it, where a pixel has no neighbours on one side.
    func testAHotEdgeDoesNotHoldTheDrift() throws {
        let good = series(part, dose: 20, noise: true)
        let columns: [[Int]] = [0, 1, 158, 159].map { c in (0..<128).map { $0 * 160 + c } }
        let rows: [[Int]] = [0, 1, 126, 127].map { r in (0..<160).map { r * 160 + $0 } }
        let lines = columns + rows
        for hot in [Float(4095), 65535] {
            for line in lines {
                let m = try DriftSum.measure(FrameSeries(count: part.count, width: 160, height: 128) { k in
                    Self.changed(try good.frame(k)) { p in for i in line { p[i] = hot } }
                })
                assertDrift(m, part, within: 0.5)
                XCTAssertTrue(m.doubted.isEmpty)
            }
        }
    }

    /// One electron on ten or twenty pixels, on a grey ground and on a black one: none of them is a bad pixel, a spike of 200 is.
    func testSparseFramesKeepTheirElectrons() throws {
        for (dose, black, within) in [(0.1, false, 1.5), (0.05, false, 2.2), (0.2, true, 1.5)] {
            let planted = part, side = 384
            let frames = planted.indices.map { k -> CalibratedImage in
                var random = Seeded(state: UInt64(k) + 100)
                let counts = Self.scene(width: side, height: side, moved: planted[k], dose: dose).map { v in
                    UInt16(random.poisson(black ? max(0, v - 0.7 * dose) : v))
                }
                return Self.frame(counts, width: side, height: side, index: k, of: planted.count)
            }
            var pixels = frames[0].pixels
            XCTAssertEqual(OutlierPixels.replaced(pixels, width: side, height: side), pixels, "\(dose)")
            pixels[70 * side + 70] = 200
            XCTAssertLessThan(OutlierPixels.replaced(pixels, width: side, height: side)[70 * side + 70], 2)
            let m = try DriftSum.measure(FrameSeries(count: planted.count, width: side, height: side) { frames[$0] })
            assertDrift(m, planted, within: within)
        }
    }

    /// A dark-field series on a camera that gives 300 units an electron and 10 of readout noise, 0.2 electrons a pixel in the particles, with a
    /// hot column and one spike: the electrons stay, the bad pixels go, the drift is found.
    func testSparseFramesWithReadoutNoise() throws {
        let side = 256
        let frames = part.indices.map { k -> CalibratedImage in
            var random = Seeded(state: UInt64(k) + 100)
            var units = Self.scene(width: side, height: side, moved: part[k], dose: 0.2).map { v -> UInt16 in
                let electrons = random.poisson(max(0, v - 0.14))
                return UInt16(100 + 300 * electrons + Int(random.normal(10).rounded()))
            }
            for r in 0..<side { units[r * side + 90] = k % 2 == 0 ? 65535 : 60000 }
            if k == 2 { units[50 * side + 30] = 65535 }
            return Self.frame(units, width: side, height: side, index: k, of: part.count)
        }
        var bad = BadPixels(width: side, height: side)
        for k in part.indices { bad.add(frames[k].pixels, index: k) }
        let found = bad.found { frames[$0].pixels }
        XCTAssertTrue(Set(found).isSuperset(of: (0..<side).map { $0 * side + 90 }))
        let before = frames[2].pixels, after = OutlierPixels.replaced(before, bad: found, width: side, height: side)
        let electrons = before.indices.filter { before[$0] > 250 && before[$0] < 5000 }
        XCTAssertGreaterThan(electrons.count, 500)
        XCTAssertGreaterThan(electrons.count { after[$0] == before[$0] }, electrons.count * 95 / 100)
        XCTAssertLessThan(after[50 * side + 30], 1000)
        assertDrift(try DriftSum.measure(FrameSeries(count: part.count, width: side, height: side) { frames[$0] }), part, within: 2)
    }

    /// 0.3 electrons a pixel and a column that counts 3 in every frame, ten times the image and yet within one frame's noise; the last frame
    /// is blanked but for that column.
    func testAWeakHotColumnDoesNotHoldTheDrift() throws {
        let planted = (0..<12).map { (x: 1.5 * Double($0), y: 0.8 * Double($0)) }, good = series(planted, width: 256, height: 256, dose: 0.3, noise: true)
        let s = FrameSeries(count: 12, width: 256, height: 256) { k in
            Self.changed(try good.frame(k)) { p in
                if k == 11 { p = [Float](repeating: 0, count: p.count) }
                for r in 0..<256 { p[r * 256 + 120] = 3 }
            }
        }
        let m = try DriftSum.measure(s)
        XCTAssertEqual(m.doubted.map(\.index), [11])
        for k in 0..<11 {
            XCTAssertEqual(m.frames[k].drift.x, planted[k].x, accuracy: 1.5, "frame \(k + 1)")
            XCTAssertEqual(m.frames[k].drift.y, planted[k].y, accuracy: 1.5, "frame \(k + 1)")
        }
    }

    /// More bad pixels than the noise's upper 2 %: three separate hot lines on a frame of 128 pixels, or one pixel in thirty.
    func testManyHotPixelsDoNotHoldTheDrift() throws {
        let planted = (0..<10).map { (x: 1.6 * Double($0), y: -0.9 * Double($0)) }, good = series(planted, width: 128, height: 128, dose: 100, noise: true)
        var random = Seeded(state: 21)
        let lines = [20, 63, 101].flatMap { c in (0..<128).map { $0 * 128 + c } }
        let scattered = (0..<(128 * 128)).filter { _ in Int.random(in: 0..<30, using: &random) == 0 }
        for hot in [lines, scattered] {
            let s = FrameSeries(count: 10, width: 128, height: 128) { k in Self.changed(try good.frame(k)) { p in for i in hot { p[i] = 4095 } } }
            assertDrift(try DriftSum.measure(s), planted, within: 0.5)
        }
    }

    /// The weak column again, with one frame 2.5 times as bright as the others and a spike that outweighs its whole frame in another.
    func testABrightFrameDoesNotHideAHotColumn() throws {
        let planted = (0..<12).map { (x: 1.5 * Double($0), y: 0.8 * Double($0)) }
        let good = series(planted, width: 256, height: 256, dose: 0.3, noise: true), bright = series(planted, width: 256, height: 256, dose: 0.75, noise: true)
        let s = FrameSeries(count: 12, width: 256, height: 256) { k in
            Self.changed(try (k == 6 ? bright : good).frame(k)) { p in
                for r in 0..<256 { p[r * 256 + 120] = 3 }
                if k == 11 { p[9000] = 65535 }
            }
        }
        assertDrift(try DriftSum.measure(s), planted, within: 1.5)
    }

    /// Two sparse frames: electrons that fall on the same pixel in both are not the camera's bad pixels; a hot column is.
    func testTwoSparseFrames() throws {
        for hot in [false, true] {
            let planted: [(x: Double, y: Double)] = hot ? [(0, 0), (3, -2)] : [(0, 0), (0, 0)]
            let good = series(planted, width: 256, height: 256, dose: 0.3, noise: true)
            let s = FrameSeries(count: 2, width: 256, height: 256) { k in
                Self.changed(try good.frame(k)) { p in if hot { for r in 0..<256 { p[r * 256 + 120] = 65535 } } }
            }
            var bad = BadPixels(width: 256, height: 256)
            for k in 0..<2 { bad.add(try s.frame(k).pixels, index: k) }
            XCTAssertEqual(try bad.found { try s.frame($0).pixels }.count, hot ? 256 : 0)
            assertDrift(try DriftSum.measure(s), planted, within: 1)
        }
    }

    /// A single spike in a frame of 24 × 24 pixels.
    func testASpikeInASmallFrame() throws {
        var pixels = try series([(0, 0)], width: 24, height: 24, dose: 20, noise: true).frame(0).pixels
        pixels[100] = 65535
        XCTAssertLessThan(OutlierPixels.replaced(pixels, width: 24, height: 24)[100], 200)
    }

    /// The three places nearest `i` on an axis of `n`.
    private static func three(_ i: Int, of n: Int) -> [Int] {
        if n < 3 { return [i - 1, i, i + 1].map { $0 < 0 ? n - 1 : $0 >= n ? 0 : $0 } }
        let start = min(max(i - 1, 0), n - 3)
        return [start, start + 1, start + 2]
    }

    func testMediansAreThoseOfNinePixels() {
        var random = Seeded(state: 3)
        for (width, height) in [(1, 1), (3, 2), (8, 5), (21, 9)] {
            let p = (0..<(width * height)).map { _ in Float.random(in: 0..<9, using: &random).rounded() }
            var expected: [Float] = []
            for i in p.indices {
                var near: [Float] = []
                // The nearest 3 × 3 block in the frame; a frame of fewer pixels a side repeats some.
                for r in Self.three(i / width, of: height) { for c in Self.three(i % width, of: width) { near.append(p[r * width + c]) } }
                expected.append(near.sorted()[4])
            }
            XCTAssertEqual(OutlierPixels.medians(p, width: width, height: height), expected, "\(width) × \(height)")
        }
    }

    /// A perfect lattice of 10 px that drifts by 3 px a frame, more than three periods in all: only the frame before tells the period, and
    /// the second pass keeps what it told.
    func testALatticeIsFollowedFromFrameToFrame() throws {
        let planted = (0..<12).map { (x: 3 * Double($0), y: 0.0) }
        let s = FrameSeries(count: 12, width: 160, height: 128) { k in
            Self.frame((0..<(160 * 128)).map { i in
                let x = Double(i % 160) - 3 * Double(k), y = Double(i / 160)
                return UInt16(1000 + 300 * cos(2 * .pi * x / 10) + 300 * cos(2 * .pi * y / 10))
            }, width: 160, height: 128, index: k, of: 12)
        }
        assertDrift(try DriftSum.measure(s, settings: .init(reference: .previous)), planted, within: 0.4)
        assertDrift(try DriftSum.measure(s, settings: .init(reference: .previous, refines: false)), planted, within: 0.4)
    }

    /// A drift of more than half the frame, which no single registration against the first frame can give.
    func testALongDriftIsFollowedFromFrameToFrame() throws {
        let planted = (0..<13).map { (x: 8 * Double($0), y: -Double($0)) }
        assertDrift(try DriftSum.measure(series(planted), settings: .init(reference: .previous)), planted, within: 0.5)
    }

    /// An amorphous film (waves of 8 to 20 px in every direction), noisy counts.
    private func film(_ planted: [(x: Double, y: Double)], dose: Double, contrast: Double = 0.03) -> FrameSeries {
        var random = Seeded(state: 11)
        let waves = (0..<80).map { _ -> (x: Double, y: Double, phase: Double) in
            let angle = Double.random(in: 0..<(2 * .pi), using: &random), k = 2 * .pi / Double.random(in: 8..<20, using: &random)
            return (k * cos(angle), k * sin(angle), Double.random(in: 0..<(2 * .pi), using: &random))
        }
        let frames = planted.indices.map { k -> CalibratedImage in
            var noise = Seeded(state: UInt64(k) + 50)
            let counts = (0..<(160 * 128)).map { i -> UInt16 in
                let x = Double(i % 160) - planted[k].x, y = Double(i / 160) - planted[k].y
                var v = 0.0
                for w in waves { v += cos(w.x * x + w.y * y + w.phase) }
                return UInt16(noise.poisson(dose * max(0.05, 1 + contrast * v)))
            }
            return Self.frame(counts, width: 160, height: 128, index: k, of: planted.count)
        }
        return FrameSeries(count: planted.count, width: 160, height: 128) { frames[$0] }
    }

    /// At one count a pixel the frame before gives shifts whose errors add up, and the second pass takes them out.
    func testTheSecondPassIsBetter() throws {
        let planted = (0..<12).map { (x: 0.9 * Double($0), y: 0.4 * Double($0)) }, s = film(planted, dose: 1)
        func error(_ refines: Bool) throws -> Double {
            let m = try DriftSum.measure(s, settings: .init(reference: .previous, refines: refines))
            // How far the frames lie from each other, which is what blurs a sum: an error all of them share moves it as a whole.
            func spread(_ off: [Double]) -> Double {
                let mean = off.reduce(0, +) / Double(off.count)
                return off.reduce(0) { $0 + ($1 - mean) * ($1 - mean) }
            }
            let x = zip(m.frames, planted).map { $0.drift.x - $1.x }, y = zip(m.frames, planted).map { $0.drift.y - $1.y }
            return (spread(x) + spread(y)).squareRoot()
        }
        XCTAssertLessThan(try error(true), try 0.7 * error(false))
    }

    /// The first frame lost: the others line up with each other, and with it left out they share as much as they would without it.
    func testABadFirstFrameIsLeftOut() throws {
        let good = series(part)
        let s = FrameSeries(count: part.count, width: 160, height: 128) { k in
            var random = Seeded(state: 5)
            return k > 0 ? try good.frame(k) : Self.changed(try good.frame(0)) { p in for i in p.indices { p[i] = Float(random.poisson(200)) } }
        }
        let m = try DriftSum.measure(s)
        XCTAssertEqual(m.doubted.map(\.index), [0])
        let result = try DriftSum.sum(s, m, settings: .init(leftOut: [0]))
        XCTAssertGreaterThanOrEqual(result.area.width, 150)
        XCTAssertGreaterThanOrEqual(result.area.height, 122)
        let whole = try DriftSum.sum(s, m, settings: .init(area: .whole, leftOut: [0]))
        XCTAssertTrue(whole.image.pixels.allSatisfy(\.isFinite))
    }

    /// The beam blanked in one frame, with and without the camera's noise: it is doubted, and the others lie on each other as if it were not there.
    func testABlankFrameMisplacesNoOther() throws {
        let planted = (0..<12).map { (x: 3 * Double($0), y: 1.8 * Double($0)) }, good = series(planted, dose: 20, noise: true)
        for reference in DriftSum.Reference.allCases {
            for (blank, noisy) in [(0, false), (5, false), (0, true), (5, true)] {
                var random = Seeded(state: 77)
                let dark = Self.frame((0..<(160 * 128)).map { _ in noisy ? UInt16(100 + random.poisson(4)) : 0 }, width: 160, height: 128, index: blank, of: 12)
                let m = try DriftSum.measure(FrameSeries(count: 12, width: 160, height: 128) { $0 == blank ? dark : try good.frame($0) },
                                             settings: .init(reference: reference))
                XCTAssertEqual(m.doubted.map(\.index), [blank], reference.rawValue)
                // The drift counts from the first frame that shows something, and the blank one is put with its neighbour.
                let origin = planted[blank == 0 ? 1 : 0]
                for k in 0..<12 {
                    let place = planted[k != blank ? k : blank == 0 ? 1 : k - 1]
                    XCTAssertEqual(m.frames[k].drift.x, place.x - origin.x, accuracy: 0.5, "\(reference), blank \(blank), frame \(k)")
                    XCTAssertEqual(m.frames[k].drift.y, place.y - origin.y, accuracy: 0.5, "\(reference), blank \(blank), frame \(k)")
                }
            }
        }
    }

    /// A frame that shows the specimen faintly under a strong even haze is told from noise, but matches far less well than the others.
    func testAPoorFrameIsDoubted() throws {
        let good = series(part)
        let m = try DriftSum.measure(FrameSeries(count: part.count, width: 160, height: 128) { k in
            var random = Seeded(state: 31)
            return k == 3 ? Self.changed(try good.frame(k)) { p in for i in p.indices { p[i] = Float(random.poisson(100 + 0.005 * Double(p[i]))) } } : try good.frame(k)
        })
        XCTAssertEqual(m.doubted.map(\.index), [3])
        XCTAssertEqual(m.doubted.first?.doubt, .weakMatch)
    }

    /// Dirt that only the first and the last frame show, in two places: the last frame does not follow it.
    func testDirtDoesNotMoveAFrame() throws {
        let good = series((0..<6).map { _ in (0, 0) })
        let s = FrameSeries(count: 6, width: 160, height: 128) { k in
            guard k == 0 || k == 5 else { return try good.frame(k) }
            return Self.changed(try good.frame(k)) { p in
                for i in p.indices {
                    let x = Double(i % 160) - (k == 0 ? 70 : 90), y = Double(i / 160) - 64
                    p[i] += Float(1200 * exp(-(x * x + y * y) / 50))
                }
            }
        }
        for refines in [true, false] {
            assertDrift(try DriftSum.measure(s, settings: .init(refines: refines)), (0..<6).map { _ in (0, 0) }, within: 1.5)
        }
    }

    // MARK: - Real series (NOTICE)

    /// The drift found when the window that is looked at moves by `step` a frame over a real series, less the drift found when it stays: `step`
    /// times the frame's number, in every frame.
    private func movedWindow(_ name: String, side: Int, step: (x: Int, y: Int), fromRight: Bool = false,
                             reference: DriftSum.Reference = .earlier) throws -> (errors: [Double], moved: DriftSum.Measurement) {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/drift/\(name).tif").path
        let stack = try XCTUnwrap(ImageStackSource.open(path: path))
        func window(_ step: (x: Int, y: Int)) -> FrameSeries {
            FrameSeries(count: stack.frameCount, width: side, height: side) { k in
                try ImageEdit.crop(row: k * step.y, column: k * step.x, height: side, width: side).applied(to: stack.frame(k))
            }
        }
        let still = try DriftSum.measure(window((0, 0)), settings: .init(reference: reference))
        let moved = try DriftSum.measure(window(step), settings: .init(reference: reference))
        // The specimen goes against the window.
        let errors = zip(still.frames, moved.frames).map { a, b in
            hypot(b.drift.x - a.drift.x + Double(b.index * step.x), b.drift.y - a.drift.y + Double(b.index * step.y))
        }
        return (errors, moved)
    }

    /// Nanocrystals in the TEM, their lattice planes in sight, and a drift of 9.4 px a frame: the last frames show a fifth of what the first
    /// did, and are placed on those between.
    func testALongDriftOverRealNanocrystals() throws {
        for reference in DriftSum.Reference.allCases {
            let (errors, moved) = try movedWindow("nanocrystals-tem", side: 160, step: (8, 5), reference: reference)
            XCTAssertLessThan(try XCTUnwrap(errors.max()), 1, "\(reference): \(errors)")
            XCTAssertTrue(moved.doubted.isEmpty && moved.loose.isEmpty, "\(moved.frames)")
        }
        // In a small window nothing of the first frame is left from the twelfth on.
        let (errors, _) = try movedWindow("nanocrystals-tem", side: 112, step: (11, 8))
        XCTAssertLessThan(try XCTUnwrap(errors.max()), 1.5, "\(errors)")
    }

    /// A STEM scan of a hole that the beam widens in graphene: broad dark contrast, few counts. The drift is followed, and every frame says
    /// that it is held loosely.
    func testAWideHoleHoldsTheFramesLoosely() throws {
        let (errors, moved) = try movedWindow("graphene-hole-stem", side: 192, step: (2, 1))
        XCTAssertLessThan(try XCTUnwrap(errors.max()), 1.5, "\(errors)")
        XCTAssertEqual(moved.loose.count, 20)
        XCTAssertTrue(moved.frames.allSatisfy { $0.spread < 12 }, "\(moved.frames.map(\.spread))")
    }

    /// The straight edge of a film, upright and at a slant, holds the frames across it, not along it; particles hold them both ways.
    func testAStraightEdgeHoldsTheFramesLoosely() throws {
        for slant in [0.0, 1.0] {
            let frames = (0..<5).map { k -> CalibratedImage in
                var random = Seeded(state: UInt64(k) + 30)
                let counts = (0..<(128 * 128)).map { i -> UInt16 in
                    let across = Double(i % 128) + slant * Double(i / 128 - 64)
                    return UInt16(random.poisson(across < Double(60 + 2 * k) ? 40 : 20))
                }
                return Self.frame(counts, width: 128, height: 128, index: k, of: 5)
            }
            let edge = try DriftSum.measure(FrameSeries(count: 5, width: 128, height: 128) { frames[$0] })
            XCTAssertTrue(edge.frames.allSatisfy { $0.spread > 10 }, "\(slant): \(edge.frames.map(\.spread))")
            for frame in edge.frames { XCTAssertEqual(frame.drift.x + slant * frame.drift.y, Double(2 * frame.index), accuracy: 0.7) }
        }
        XCTAssertTrue(try DriftSum.measure(series(part, dose: 2, noise: true)).loose.isEmpty)
    }

    /// A bright field whose light falls off to its corners and stands still, over particles of a tenth of its contrast that drift: the
    /// frames are held by the light, and every one says that it is held loosely.
    func testStillLightHoldsTheFramesLoosely() throws {
        let frames = (0..<6).map { k -> CalibratedImage in
            var random = Seeded(state: UInt64(k) + 90)
            let particles = Self.scene(width: 160, height: 160, moved: (3 * Double(k), 2 * Double(k)), dose: 100)
            var pixels = [UInt16](repeating: 0, count: particles.count)
            for i in pixels.indices {
                let x = Double(i % 160 - 80) / 80, y = Double(i / 160 - 80) / 80
                let light = 1 - 0.35 * (x * x + y * y), specimen = 100 + 0.03 * (particles[i] - 70)
                pixels[i] = UInt16(max(0, specimen * light + random.normal(8)))
            }
            return Self.frame(pixels, width: 160, height: 160, index: k, of: 6)
        }
        XCTAssertEqual(try DriftSum.measure(FrameSeries(count: 6, width: 160, height: 160) { frames[$0] }).loose.count, 6)
    }

    /// A lattice of 10 px that moves by 6 px a frame, and particles on it: the lattice alone fits better 4 px back.
    func testParticlesTellALatticesPeriodsApart() throws {
        let planted = (0..<6).map { (x: 6 * Double($0), y: Double($0)) }
        let frames = planted.indices.map { k -> CalibratedImage in
            var random = Seeded(state: UInt64(k) + 120)
            let particles = Self.scene(width: 160, height: 160, moved: planted[k], dose: 100)
            var counts = [UInt16](repeating: 0, count: particles.count)
            for i in counts.indices {
                let x = Double(i % 160) - planted[k].x, y = Double(i / 160) - planted[k].y
                let lattice: Double = 60 * cos(2 * .pi * x / 10) + 60 * cos(2 * .pi * y / 10)
                let mean: Double = 200 + lattice + 0.4 * (particles[i] - 70)
                counts[i] = UInt16(max(0, mean + random.normal(14)))
            }
            return Self.frame(counts, width: 160, height: 160, index: k, of: 6)
        }
        assertDrift(try DriftSum.measure(FrameSeries(count: 6, width: 160, height: 160) { frames[$0] }), planted, within: 0.5)
    }

    /// Lattice planes at half a count a pixel that drift by several periods in all.
    func testALatticeIsFollowedThroughNoise() throws {
        let planted = (0..<12).map { k in (x: 2.5 * Double(k), y: 1.5 * Double(k)) }
        let frames = planted.indices.map { k -> CalibratedImage in
            var random = Seeded(state: UInt64(k) + 60)
            let counts = (0..<(192 * 192)).map { i -> UInt16 in
                let x = Double(i % 192) - planted[k].x, y = Double(i / 192) - planted[k].y
                return UInt16(random.poisson(0.25 * (2 + cos(2 * .pi * x / 11) + cos(2 * .pi * (0.4 * x + y) / 12))))
            }
            return Self.frame(counts, width: 192, height: 192, index: k, of: 12)
        }
        let m = try DriftSum.measure(FrameSeries(count: 12, width: 192, height: 192) { frames[$0] })
        assertDrift(m, planted, within: 1)
    }

    /// A lattice of 16 × 16 px that drifts by two periods: every period matches alike, so the second pass must correct a frame near the
    /// place the first pass found, not search anew.
    func testTheSecondPassCorrectsNearTheFirst() throws {
        let planted = (0..<24).map { (x: 1.5 * Double($0), y: 0.0) }
        let frames = planted.indices.map { k -> CalibratedImage in
            var random = Seeded(state: UInt64(k) + 9)
            return Self.frame((0..<(160 * 128)).map { i in
                let x = Double(i % 160) - planted[k].x, y = Double(i / 160)
                return UInt16(random.poisson(20 * (1 + 0.3 * cos(2 * .pi * x / 16) + 0.3 * cos(2 * .pi * y / 16))))
            }, width: 160, height: 128, index: k, of: planted.count)
        }
        func worst(_ refines: Bool) throws -> Double {
            let m = try DriftSum.measure(FrameSeries(count: planted.count, width: 160, height: 128) { frames[$0] },
                                         settings: .init(reference: .previous, refines: refines))
            return zip(m.frames, planted).map { hypot($0.drift.x - $1.x, $0.drift.y - $1.y) }.max() ?? .infinity
        }
        let refined = try worst(true), once = try worst(false)
        XCTAssertLessThan(refined, 0.6 * once)
        XCTAssertLessThan(refined, 0.2)
    }

    /// Against one noisy first frame some frames of a film land in the wrong place; matched with the mean of the others they are put right.
    func testTheSecondPassFindsLostFrames() throws {
        let planted = (0..<16).map { (x: 0.9 * Double($0), y: 0.4 * Double($0)) }
        let m = try DriftSum.measure(film(planted, dose: 0.4))
        assertDrift(m, planted, within: 3)
        XCTAssertTrue(m.doubted.isEmpty, "\(m.doubted)")
    }

    /// One pass, the beam blanked in the first frame: the good frames that the blank one led astray are placed in the end.
    func testOnePassAfterABlankStart() throws {
        let planted = (0..<9).map { (x: 2.5 * Double($0), y: 1.5 * Double($0)) }, good = film(planted, dose: 8)
        for seed in UInt64(0)..<4 {
            var random = Seeded(state: 500 + seed)
            let dark = Self.frame((0..<(160 * 128)).map { _ in UInt16(random.poisson(4)) }, width: 160, height: 128, index: 0, of: 9)
            let m = try DriftSum.measure(FrameSeries(count: 9, width: 160, height: 128) { $0 == 0 ? dark : try good.frame($0) }, settings: .init(refines: false))
            XCTAssertEqual(m.doubted.map(\.index), [0])
            for k in 1..<9 {
                XCTAssertEqual(m.frames[k].drift.x, planted[k].x - planted[1].x, accuracy: 1.5, "seed \(seed), frame \(k + 1)")
                XCTAssertEqual(m.frames[k].drift.y, planted[k].y - planted[1].y, accuracy: 1.5, "seed \(seed), frame \(k + 1)")
            }
        }
    }

    /// A column that reads three times too high, only where the beam is, on a film of little contrast, with one frame blanked.
    func testABlankFrameDoesNotHideAGainColumn() throws {
        let planted = (0..<10).map { (x: 1.6 * Double($0), y: -0.9 * Double($0)) }, good = film(planted, dose: 100)
        for blank in [0, 5] {
            var random = Seeded(state: 60)
            let dark = Self.frame((0..<(160 * 128)).map { _ in UInt16(random.poisson(1)) }, width: 160, height: 128, index: blank, of: 10)
            let m = try DriftSum.measure(FrameSeries(count: 10, width: 160, height: 128) { k in
                k == blank ? dark : Self.changed(try good.frame(k)) { p in for r in 0..<128 { p[r * 160 + 75] *= 3 } }
            })
            XCTAssertEqual(m.doubted.map(\.index), [blank])
            let origin = planted[blank == 0 ? 1 : 0]
            for k in 0..<10 where k != blank {
                XCTAssertEqual(m.frames[k].drift.x, planted[k].x - origin.x, accuracy: 1, "blank \(blank + 1), frame \(k + 1)")
                XCTAssertEqual(m.frames[k].drift.y, planted[k].y - origin.y, accuracy: 1, "blank \(blank + 1), frame \(k + 1)")
            }
        }
    }

    /// Three columns that are always hot, more than 2 % of the frame, and one of eight frames blanked: they are found in all eight, not in the
    /// seven without it.
    func testABlankFrameDoesNotHideHotColumns() throws {
        let planted = (0..<8).map { (x: 1.6 * Double($0), y: -0.9 * Double($0)) }, good = film(planted, dose: 100)
        var random = Seeded(state: 61)
        let dark = Self.frame((0..<(160 * 128)).map { _ in UInt16(random.poisson(1)) }, width: 160, height: 128, index: 5, of: 8)
        let m = try DriftSum.measure(FrameSeries(count: 8, width: 160, height: 128) { k in
            Self.changed(k == 5 ? dark : try good.frame(k)) { p in for r in 0..<128 { for c in [20, 63, 101, 140] { p[r * 160 + c] = 3000 } } }
        })
        XCTAssertEqual(m.doubted.map(\.index), [5])
        for k in 0..<8 where k != 5 {
            XCTAssertEqual(m.frames[k].drift.x, planted[k].x, accuracy: 1, "frame \(k + 1)")
            XCTAssertEqual(m.frames[k].drift.y, planted[k].y, accuracy: 1, "frame \(k + 1)")
        }
    }

    /// One pixel in 40 reads three times too high, only where the beam is, and one frame is blanked: they are found in the frames without it.
    func testABlankFrameDoesNotHidePixelsHotInTheBeam() throws {
        let planted = (0..<9).map { (x: 0.7 * Double($0), y: -0.4 * Double($0)) }, good = film(planted, dose: 100, contrast: 0.01)
        var random = Seeded(state: 62)
        let hot = (0..<(160 * 128)).filter { _ in Double.random(in: 0..<1, using: &random) < 0.025 }
        let dark = Self.frame((0..<(160 * 128)).map { _ in UInt16(random.poisson(1)) }, width: 160, height: 128, index: 4, of: 9)
        let m = try DriftSum.measure(FrameSeries(count: 9, width: 160, height: 128) { k in
            k == 4 ? dark : Self.changed(try good.frame(k)) { p in for i in hot { p[i] *= 3 } }
        })
        XCTAssertEqual(m.doubted.map(\.index), [4])
        for k in 0..<9 where k != 4 {
            XCTAssertEqual(m.frames[k].drift.x, planted[k].x, accuracy: 1, "frame \(k + 1)")
            XCTAssertEqual(m.frames[k].drift.y, planted[k].y, accuracy: 1, "frame \(k + 1)")
        }
    }

    /// Few independent values, by a small frame or a wide smoothing: a close match is still one, noise is still none.
    func testSmallFramesAreNotDoubted() throws {
        let planted: [(x: Double, y: Double)] = [(0, 0), (1, 0), (1, 1), (2, 1), (2, 2)]
        for (side, smoothing) in [(24, 2.0), (256, 20)] {
            let settings = DriftSum.MeasureSettings(smoothing: smoothing)
            let m = try DriftSum.measure(series(planted, width: side, height: side, noise: true), settings: settings)
            XCTAssertTrue(m.doubted.isEmpty, "\(side): \(m.doubted)")
            let noise = (0..<5).map { k -> CalibratedImage in
                var random = Seeded(state: UInt64(k))
                return Self.frame((0..<(side * side)).map { _ in UInt16(random.poisson(4)) }, width: side, height: side, index: k, of: 5)
            }
            let none = try DriftSum.measure(FrameSeries(count: 5, width: side, height: side) { noise[$0] }, settings: settings)
            XCTAssertEqual(none.doubted.count, 5, "\(side)")
        }
    }

    /// A strip: its short side is not averaged away.
    func testAStripIsMeasured() throws {
        let planted: [(x: Double, y: Double)] = [(0, 0), (5, 0)]
        assertDrift(try DriftSum.measure(series(planted, width: 6000, height: 20)), planted, within: 0.4)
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
        // On structure, over the whole area too: each pixel is the mean of the frames that show that place.
        let drifting = series(self.whole), measured = try DriftSum.measure(drifting)
        let mean = try DriftSum.sum(drifting, measured, settings: .init(area: .whole, value: .mean)).image, first = try drifting.frame(0)
        XCTAssertLessThan(zip(mean.pixels, first.pixels).map { abs($0 - $1) }.max() ?? .infinity, 2)
        // The frame far away left out, the other two have a common area.
        let two = try DriftSum.sum(s, m, settings: .init(leftOut: [2]))
        XCTAssertEqual(two.framesAdded, [0, 1])
        XCTAssertEqual([two.area.row, two.area.col, two.area.height, two.area.width], [5, 0, 43, 61])
        XCTAssertTrue(two.image.pixels.allSatisfy { $0 == 20 })
        XCTAssertThrowsError(try DriftSum.sum(s, m, settings: .init(leftOut: [1, 2]))) { XCTAssertEqual($0 as? DriftSum.Refusal, .tooFewFrames) }
    }

    // MARK: - Series

    /// Up to nine reads to know the camera, two a frame to measure and one to add, whatever the length: nothing keeps the series in memory.
    func testFramesAreReadOneAtATime() throws {
        let reads = ReadCount(), s = series(whole, reads: reads)
        let fractions = Mutex<[Double]>([])
        let m = try DriftSum.measure(s) { f in fractions.withLock { $0.append(f) } }
        XCTAssertEqual(reads.count.withLock { $0 }, 3 * whole.count)
        XCTAssertEqual(fractions.withLock { $0 }, (1...24).map { Double($0) / 24 })
        _ = try DriftSum.sum(s, m)
        XCTAssertEqual(reads.count.withLock { $0 }, 4 * whole.count)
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
