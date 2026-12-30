//
//  DriftSumModelTests.swift
//  The run a screen drives: what a change of settings costs in reads, Stop, a failure in words, and the drift written out.
//

import XCTest
import FormatoCore
import ImagoCore
import ShellExport
import Synchronization
import TEMCore
import TEMSession

nonisolated final class DriftSumModelTests: XCTestCase {
    private nonisolated final class Reads: Sendable { let count = Mutex(0) }

    /// Six frames of three blobs that move by (2, 1) pixels a frame; frame `lost` holds something else.
    private func series(_ reads: Reads = Reads(), lost: Int? = nil, bad: Int? = nil) -> FrameSeries {
        FrameSeries(count: 6, width: 96, height: 80) { k in
            reads.count.withLock { $0 += 1 }
            var pixels = [UInt16](repeating: 0, count: 96 * 80)
            let blobs = k == lost ? [] : [(30.0, 25.0), (55.0, 48.0), (22.0, 57.0)]
            for r in 0..<80 {
                for c in 0..<96 {
                    var v = Double((r &* 7919 &+ c &* 104_729 &+ (k + 1) &* 1_299_709) % 97) / 10
                    for (x, y) in blobs { v += 400 * exp(-(pow(Double(c) - x - 2 * Double(k), 2) + pow(Double(r) - y - Double(k), 2)) / 40) }
                    pixels[r * 96 + c] = UInt16(v)
                }
            }
            let axis = AxisCalibration(scale: 0.5, unit: "nm")
            let side = k == bad ? 40 : 80
            return CalibratedImage(width: 96, height: side, stored: .uint16(Array(pixels.prefix(96 * side))), x: axis, y: axis, fileName: "s.tif",
                                   source: "frame \(k + 1) of 6", voltage: nil, notes: ["frame \(k + 1) of 6"])
        }
    }

    @MainActor func testARunMeasuresOnceAndAddsAgain() async throws {
        let reads = Reads(), model = DriftSumModel(series: series(reads))
        XCTAssertFalse(model.isCurrent)
        await model.run()
        XCTAssertNil(model.failure)
        XCTAssertTrue(model.isCurrent)
        XCTAssertFalse(model.isRunning)
        XCTAssertEqual(reads.count.withLock { $0 }, 24, "a read a frame to know the camera, two to measure, one to add")
        let last = try XCTUnwrap(model.measurement?.frames.last)
        XCTAssertEqual(last.drift.x, 10, accuracy: 0.2)
        XCTAssertEqual(last.drift.y, 5, accuracy: 0.2)

        XCTAssertTrue(model.setLeftOut(3, true))
        XCTAssertFalse(model.isCurrent)
        XCTAssertNotNil(model.result, "the last sum stays on screen")
        await model.run()
        XCTAssertEqual(reads.count.withLock { $0 }, 29, "only the five frames added are read")
        XCTAssertEqual(model.result?.framesAdded, [0, 1, 2, 4, 5])

        XCTAssertTrue(model.changeMeasure { $0.reference = .previous })
        XCTAssertFalse(model.isCurrent)
        await model.run()
        XCTAssertEqual(reads.count.withLock { $0 }, 52)
        XCTAssertTrue(model.isCurrent)
    }

    /// A sum stopped after a new measurement: the image on screen is the old one, and says so.
    @MainActor func testAnOldSumIsNotCurrent() async throws {
        let reads = Reads(), base = series(reads), stopAt = Mutex<(@Sendable () -> Void)?>(nil)
        let model = DriftSumModel(series: FrameSeries(count: 6, width: 96, height: 80) { k in
            if reads.count.withLock({ $0 }) == 44 { stopAt.withLock { $0?() } }   // in the second run's sum
            return try base.frame(k)
        })
        await model.run()
        let old = try XCTUnwrap(model.result)
        model.changeMeasure { $0.smoothing = 3 }
        let run = Task { await model.run() }
        stopAt.withLock { $0 = { Task { @MainActor in model.stop() }; Thread.sleep(forTimeInterval: 0.2) } }
        await run.value
        XCTAssertEqual(model.measurement?.settings.smoothing, 3, "the measurement had finished")
        XCTAssertEqual(model.result, old)
        XCTAssertFalse(model.isCurrent)
        XCTAssertEqual(model.result?.measurement.settings.smoothing, 2, "an export still says how this sum was made")
        await model.run()
        XCTAssertTrue(model.isCurrent)
    }

    @MainActor func testADoubtedFrameIsLeftOut() async throws {
        let model = DriftSumModel(series: series(lost: 2))
        await model.run()
        XCTAssertEqual(model.doubted.map(\.index), [2])
        XCTAssertTrue(model.leaveOutDoubted())
        XCTAssertEqual(model.sumSettings.leftOut, [2])
        await model.run()
        XCTAssertEqual(model.result?.framesAdded, [0, 1, 3, 4, 5])
    }

    @MainActor func testSettingsOutOfRangeAreNotKept() {
        let model = DriftSumModel(series: series())
        XCTAssertFalse(model.changeMeasure { $0.smoothing = 21 })
        XCTAssertFalse(model.changeMeasure { $0.smoothing = .nan })
        XCTAssertFalse(model.changeSum { $0.leftOut = [0, 1, 2, 3, 4] }, "one frame is no sum")
        XCTAssertFalse(model.setLeftOut(6, true))
        XCTAssertEqual(model.measureSettings, .init())
        XCTAssertEqual(model.sumSettings, .init())
    }

    @MainActor func testAFailureIsSaidAndStopIsNotOne() async {
        let broken = DriftSumModel(series: series(bad: 4))
        await broken.run()
        XCTAssertEqual(broken.failure, "Frame 5 has another size than the series.")
        XCTAssertNil(broken.result)
        XCTAssertFalse(broken.isRunning)

        let reads = Reads(), model = DriftSumModel(series: series(reads))
        let run = Task { await model.run() }
        while !model.isRunning { await Task.yield() }
        await model.run()   // a second Align while one goes does nothing
        model.stop()
        await run.value
        XCTAssertNil(model.failure)
        XCTAssertNil(model.result)
        XCTAssertFalse(model.isRunning)
        XCTAssertLessThan(reads.count.withLock { $0 }, 18)
        await model.run()
        XCTAssertTrue(model.isCurrent, "a stopped run can be started again")
    }

    @MainActor func testTheDriftAsCSVAndInTheRecord() async throws {
        let model = DriftSumModel(series: series(lost: 2))
        await model.run()
        model.leaveOutDoubted()
        await model.run()
        let measurement = try XCTUnwrap(model.measurement), result = try XCTUnwrap(model.result)
        let axis = AxisCalibration(scale: 0.5, unit: "nm")
        let source = ExportSource(software: "app 1.0", fileName: "s.tif", object: "", width: 96, height: 80, x: axis, y: axis, notes: ["frame 1 of 6"])
        let lines = DriftSum.csv(measurement, sum: model.sumSettings, source: source).split(separator: "\n").map(String.init)
        let data = lines.filter { !$0.hasPrefix("#") }
        XCTAssertEqual(data.count, 7)
        XCTAssertEqual(data[0], "frame,drift_x_px,drift_y_px,drift_x,drift_y,match,held_within_px,doubt,in_sum")
        let sixth = data[6].components(separatedBy: ",")
        XCTAssertEqual(try XCTUnwrap(Double(sixth[3])), try XCTUnwrap(Double(sixth[1])) / 2, accuracy: 1e-12)
        XCTAssertEqual(sixth.last, "yes")
        XCTAssertTrue(data[3].hasSuffix(",no"), data[3])
        XCTAssertFalse(lines.contains { $0.contains("frame 1 of 6") })

        let unsummed = DriftSum.csv(measurement, sum: nil, source: source).split(separator: "\n").map(String.init)
        XCTAssertTrue(unsummed.contains { $0.hasPrefix("# sum: none") })
        XCTAssertTrue(unsummed.last?.hasSuffix(",") == true, "no frame is said to be in a sum that was not made")

        let steps = DriftSum.steps(result) + ImageEdit.steps([.turnLeft, .smooth(sigma: 1)])
        XCTAssertEqual(steps.map(\.name), ["Drift measurement", "Sum", "Turned 90° left", "Smoothed with a Gaussian of 1 px"])
        XCTAssertEqual(steps[1].settings.last, .init(name: "frames left out", value: .text("3")))
        let record = MethodsRecord(app: .init(name: "app", version: "1.0"), room: "image", exportKind: "image-tiff", kits: [], steps: steps)
        XCTAssertEqual(try MethodsRecord.decode(record.json()), record)
    }
}
