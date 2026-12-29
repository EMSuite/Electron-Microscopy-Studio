//
//  SeriesWordsTests.swift
//  What the screen says of a series' sum: how many frames, how far they drifted, which are left out, doubted or held loosely.
//

import XCTest
import FormatoCore
import ImagoAlignment
import ImagoCore
import ShellExport
import TEMCore
import TEMSession

nonisolated final class SeriesWordsTests: XCTestCase {
    private let us = Locale(identifier: "en_US")
    private let nm = AxisCalibration(scale: 0.2, unit: "nm")

    private func result(_ frames: [DriftSum.Frame], leftOut: Set<Int> = [], value: DriftSum.SumSettings.Value = .sum) -> DriftSum.Result {
        var settings = DriftSum.SumSettings()
        settings.leftOut = leftOut
        settings.value = value
        let image = CalibratedImage(width: 2, height: 1, stored: .uint16([1, 2]), x: nm, y: nm, fileName: "a.tif", source: "", voltage: nil, notes: [])
        return DriftSum.Result(image: image, settings: settings, measurement: .init(settings: .init(), frames: frames),
                               area: PixelCrop(row: 0, col: 0, height: 1, width: 2), framesAdded: frames.map(\.index).filter { !leftOut.contains($0) })
    }

    private func frame(_ k: Int, _ x: Double = 0, _ y: Double = 0, doubt: DriftSum.Doubt? = nil, spread: Double = 1) -> DriftSum.Frame {
        DriftSum.Frame(index: k, shift: PixelShift(row: -y, column: -x), match: 0.9, doubt: doubt, spread: spread)
    }

    func testTheLineCountsTheFramesAndTheDrift() {
        let all = result([frame(0), frame(1, 3, 0), frame(2, 6, 8)])
        XCTAssertEqual(SeriesWords.line(all, x: nm, y: nm, locale: us), "Sum of 3 frames · drift up to 10.0 px (2 nm)")
        XCTAssertEqual(SeriesWords.line(all, x: nil, y: nil, locale: us), "Sum of 3 frames · drift up to 10.0 px")
        XCTAssertEqual(SeriesWords.line(result([frame(0), frame(1, 3, 0), frame(2, 6, 8)], leftOut: [2], value: .mean), x: nil, y: nil, locale: us),
                       "Mean of 2 of 3 frames · drift up to 3.0 px")
        XCTAssertEqual(SeriesWords.line(result([frame(0), frame(1, 3, 4), frame(2, 6, 8)], leftOut: [0]), x: nil, y: nil, locale: us),
                       "Sum of 2 of 3 frames · drift up to 5.0 px", "from the first frame added")
        XCTAssertEqual(SeriesWords.line(result([frame(0), frame(1, 3, 4), frame(2, 60, 80, doubt: .noMatch)]), x: nil, y: nil, locale: us),
                       "Sum of 3 frames · drift up to 5.0 px", "a frame with no place of its own says nothing of the drift")
    }

    func testAPatternsScaleGivesPixelsOnly() {
        let q = AxisCalibration(scale: 0.02, unit: "1/nm")
        XCTAssertEqual(SeriesWords.length((3, 4), x: q, y: q, locale: us), "5.0 px")
        XCTAssertEqual(SeriesWords.length((3, 4), x: nm, y: AxisCalibration(scale: 0.4, unit: "nm"), locale: us), "5.0 px (1.71 nm)", "each axis by its own scale")
    }

    func testTheWarningsNameTheFrames() {
        XCTAssertEqual(SeriesWords.warnings(result([frame(0), frame(1), frame(2)])), [])
        let some = SeriesWords.warnings(result([frame(0), frame(1, doubt: .noMatch), frame(2, doubt: .jumpsOut), frame(3), frame(4)], leftOut: [1]), locale: us)
        XCTAssertEqual(some, ["Frame 2 is left out.", "Frame 3 is in the sum but doubted: it jumps away for this frame alone."])
        let loose = SeriesWords.warnings(result([frame(0, spread: 40), frame(1, spread: 55)]), locale: us)
        XCTAssertEqual(loose.count, 1)
        XCTAssertTrue(loose[0].hasPrefix("The frames are held only loosely, to about 55 px"), loose[0])
        let steps = DriftSum.steps(result([frame(0, spread: 40), frame(1, spread: 55), frame(2, doubt: .jumpsOut)]))
        XCTAssertEqual(steps.last?.settings.suffix(2), [.init(name: "doubted frames in it", value: .text("3")),
                                                        .init(name: "frames held loosely", value: .text("1, 2"))], "the record says it too")
        let free = SeriesWords.warnings(result([frame(0), frame(1, spread: .infinity), frame(2)]), locale: us)
        XCTAssertTrue(free.first?.hasPrefix("Frame 2 is held only loosely, in one direction not at all") == true, "\(free)")
    }

    func testManyFramesAreCounted() {
        XCTAssertEqual(SeriesWords.names([2]), "Frame 3")
        XCTAssertEqual(SeriesWords.names([2, 6]), "Frames 3 and 7")
        XCTAssertEqual(SeriesWords.names(Array(0..<7)), "Frames 1, 2, 3, 4, 5, 6 and 7")
        XCTAssertEqual(SeriesWords.names(Array(0..<15)), "Frames 1, 2, 3, 4, 5, 6 and 9 more")
    }

    func testTheButtonSaysWhyItIsOff() {
        func why(frames: Int = 5, side: Int = 512, running: Bool = false, current: Bool = false) -> String? {
            SeriesWords.blocker(frames: frames, width: 512, height: side, isRunning: running, isCurrent: current)
        }
        XCTAssertNil(why())
        XCTAssertNotNil(why(frames: 1))
        XCTAssertNotNil(why(side: DriftSum.smallestSide - 1))
        XCTAssertNil(why(side: DriftSum.smallestSide))
        XCTAssertNotNil(why(running: true))
        XCTAssertNotNil(why(current: true))
    }
}
