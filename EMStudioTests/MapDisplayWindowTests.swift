//
//  MapDisplayWindowTests.swift
//  The SEM maps open on their 1st to 99th percentile (control placement §11; drive 2026-11-08, where a few outliers drew the Ni mean,
//  ADP and KAM maps almost all white or black), a pattern and an image on its 0.5th to 99.5th, so one hot pixel does not take its
//  contrast: `DisplayWindow.quantileWindow` reads numpy's linear percentiles from a canvas, and an `ImagePresentation` with
//  `defaultQuantiles` takes each new canvas's window until the person sets one, and returns to it on Reset Range. A render and a
//  simulated image keep the full range.
//

import ImagoCore
import XCTest
import ShellMetal
import TEMCore
import TEMSession
@testable import EMStudio

nonisolated final class MapDisplayWindowTests: XCTestCase {
    private static func canvas(_ pixels: [Float]) -> CanvasPixels { CanvasPixels.make(width: pixels.count, height: 1, pixels: pixels) }

    /// numpy: `np.percentile(np.arange(101), [1, 99])` is [1, 99]; with one outlier at −1000 under 0…198, [0.99, 196.01]: the outlier
    /// is outside the window.
    /// Mutation: the min–max window (−1000…198), or a nearest-rank percentile.
    func testTheQuantileWindowIsNumpysLinearPercentile() throws {
        let window = try XCTUnwrap(DisplayWindow.quantileWindow(of: Self.canvas((0...100).map(Float.init)), 0.01...0.99))
        XCTAssertEqual(window.lowerBound, 1, accuracy: 1e-3)
        XCTAssertEqual(window.upperBound, 99, accuracy: 1e-3)
        let outlier = try XCTUnwrap(DisplayWindow.quantileWindow(of: Self.canvas([-1000] + (0...198).map(Float.init)), 0.01...0.99))
        XCTAssertEqual(outlier.lowerBound, 0.99, accuracy: 2e-2)
        XCTAssertEqual(outlier.upperBound, 196.01, accuracy: 2e-2)
        XCTAssertNil(DisplayWindow.quantileWindow(of: Self.canvas([5, 5, 5]), 0.01...0.99), "a constant map has no window")
        XCTAssertNil(DisplayWindow.quantileWindow(of: Self.canvas([.nan, 3]), 0.01...0.99), "one finite pixel has no window")
    }

    /// A map presentation opens on its canvas's quantile window, follows a new canvas while untouched, keeps the person's window, and
    /// Reset Range returns to the quantile window; a plain presentation keeps the full range. Mutation: `show` ignores the quantiles, or
    /// overwrites a window the person set.
    @MainActor func testAMapPresentationOpensOnItsPercentilesAndKeepsAPersonsWindow() throws {
        let map = ImagePresentation()
        map.defaultQuantiles = 0.01...0.99
        map.show(Self.canvas((0...100).map(Float.init)))
        XCTAssertEqual(try XCTUnwrap(map.windowLow), 1, accuracy: 1e-3)
        XCTAssertEqual(try XCTUnwrap(map.windowHigh), 99, accuracy: 1e-3)

        map.show(Self.canvas((0...100).map { Float($0) * 2 }))
        XCTAssertEqual(try XCTUnwrap(map.windowHigh), 198, accuracy: 1e-2, "an untouched window follows the new map")

        map.windowLow = 50
        map.show(Self.canvas((0...100).map { Float($0) * 3 }))
        XCTAssertEqual(map.windowLow, 50, "the person's window stays")
        map.resetWindow()
        XCTAssertEqual(try XCTUnwrap(map.windowLow), 3, accuracy: 1e-2)
        XCTAssertEqual(try XCTUnwrap(map.windowHigh), 297, accuracy: 1e-2)

        let image = ImagePresentation()
        image.show(Self.canvas((0...100).map(Float.init)))
        XCTAssertNil(image.windowLow)
        XCTAssertNil(image.windowHigh)
        image.resetWindow()
        XCTAssertNil(image.windowLow)
    }

    // MARK: Images

    /// 999 pixels of 0…998 and one hot pixel at 60000: the window ends below the hot pixel, so the image is not drawn black.
    private static let withHotPixel: [Float] = (0..<999).map { Float($0) } + [60000]

    /// An image opens without its half percent at each end; the full range is one click on Reset Range away and stays for the next frame
    /// of a stack, and a second click brings Auto back. Mutation: `resetRange` only resets (the first click does nothing), or `show`
    /// takes the full range back.
    @MainActor func testAnImageOpensWithoutItsOutliersAndTheFullRangeIsOneClickAway() throws {
        let image = ImagePresentation()
        image.defaultQuantiles = ImagePresentation.imageQuantiles
        image.show(Self.canvas(Self.withHotPixel))
        XCTAssertEqual(image.contrast, .automatic)
        XCTAssertEqual(try XCTUnwrap(image.windowLow), 4.995, accuracy: 0.05)
        XCTAssertEqual(try XCTUnwrap(image.windowHigh), 994.005, accuracy: 0.05, "the hot pixel is outside the window")
        XCTAssertEqual(image.resetRangeHelp, "Show the full range of values", "the link's tooltip says what the click does")

        image.resetRange()
        XCTAssertEqual(image.contrast, .fullRange)
        XCTAssertEqual(image.displayFractions.low, 0)
        XCTAssertEqual(image.displayFractions.high, 1)
        image.show(Self.canvas(Self.withHotPixel.map { $0 + 1 }))
        XCTAssertEqual(image.contrast, .fullRange, "the next frame keeps the full range the person asked for")
        XCTAssertNil(image.windowHigh)

        image.resetRange()
        XCTAssertEqual(image.contrast, .automatic)
        XCTAssertEqual(try XCTUnwrap(image.windowHigh), 995.005, accuracy: 0.05)

        image.windowHigh = 100
        XCTAssertEqual(image.contrast, .own)
        XCTAssertEqual(image.resetRangeHelp, "Back to Auto, the range without the few extreme pixels")
        image.resetRange()
        XCTAssertEqual(image.contrast, .automatic, "a window set by hand goes back to Auto first")
    }

    /// A mask of zeros and a few ones has no quantile window and is drawn on its full range, not flat; so does an image of one value.
    /// Mutation: a window of 0…0 taken as it is.
    @MainActor func testAMaskOpensOnItsFullRange() {
        let mask = ImagePresentation()
        mask.defaultQuantiles = ImagePresentation.imageQuantiles
        mask.show(Self.canvas([Float](repeating: 0, count: 9999) + [1]))
        XCTAssertEqual(mask.contrast, .automatic)
        XCTAssertNil(mask.windowLow)
        mask.windowHigh = 0.5
        XCTAssertEqual(mask.resetRangeHelp, "Show the full range of values", "there is no other window to go back to")
        mask.windowHigh = nil
        XCTAssertEqual(mask.displayFractions.high, 1)
        mask.resetRange()
        XCTAssertEqual(mask.contrast, .automatic, "there is nothing to open: the full range is shown")
        // The next image of the same presentation has its window again.
        mask.show(Self.canvas(Self.withHotPixel))
        XCTAssertNotNil(mask.windowHigh)
    }

    /// Same contrast for every frame keeps the window shown, also where it is the default one. Mutation: `contrast` reads the window alone,
    /// and the held window follows the next frame.
    @MainActor func testAHeldWindowStaysOnTheNextFrameAlsoWhereItIsTheDefault() throws {
        let stack = ImagePresentation()
        stack.defaultQuantiles = ImagePresentation.imageQuantiles
        stack.show(Self.canvas(Self.withHotPixel))
        let shown = try XCTUnwrap(stack.windowHigh)
        stack.holdCurrentRange()
        XCTAssertEqual(stack.contrast, .own)
        stack.show(Self.canvas(Self.withHotPixel.map { $0 * 2 }))
        XCTAssertEqual(stack.windowHigh, shown)
        stack.resetRange()
        XCTAssertEqual(try XCTUnwrap(stack.windowHigh), 1988.01, accuracy: 0.1)
    }

    /// Letting go of a held window, or of one set by hand, goes back to what was asked for before it: the full range, or Auto. Auto and the
    /// full range are nobody's hold, so nothing happens to them. Mutation: `resetWindow` in its place, which made Auto of the full range.
    @MainActor func testLettingGoOfAWindowGoesBackToWhatWasAskedForBefore() throws {
        let stack = ImagePresentation()
        stack.defaultQuantiles = ImagePresentation.imageQuantiles
        stack.show(Self.canvas(Self.withHotPixel))
        stack.releaseRange()
        XCTAssertEqual(stack.contrast, .automatic)
        stack.holdCurrentRange()
        stack.releaseRange()
        XCTAssertEqual(stack.contrast, .automatic)

        stack.showFullRange()
        stack.releaseRange()
        XCTAssertEqual(stack.contrast, .fullRange, "the full range is not a hold")
        stack.holdCurrentRange()
        XCTAssertEqual(stack.contrast, .own)
        XCTAssertEqual(stack.windowHigh, 60000, "the full range of this frame is held for the next")
        let cold = ImagePresentation()
        cold.keepSettings(of: stack)
        cold.show(Self.canvas(Self.withHotPixel.map { $0 * 2 }))
        for held in [stack, cold] {
            held.releaseRange()
            XCTAssertEqual(held.contrast, .fullRange, "off again: the full range, also after the file was read again")
        }
        stack.windowHigh = 100
        stack.releaseRange()
        XCTAssertEqual(stack.contrast, .fullRange)
        stack.windowHigh = 100
        stack.resetRange()
        XCTAssertEqual(stack.contrast, .automatic, "Reset Range goes to Auto first")
    }

    /// What the FFT room draws from an image follows the image's own rule, and the full range once that was asked for; a window set by hand
    /// is in the image's values and says nothing about theirs. Mutation: the image's window in place of the rule.
    @MainActor func testAPictureMadeFromAnImageOpensAsTheImageDoes() {
        let image = ImagePresentation()
        image.defaultQuantiles = ImagePresentation.imageQuantiles
        image.show(Self.canvas(Self.withHotPixel))
        XCTAssertEqual(image.derivedQuantiles, ImagePresentation.imageQuantiles)
        image.windowHigh = 100
        XCTAssertEqual(image.derivedQuantiles, ImagePresentation.imageQuantiles)
        image.showFullRange()
        XCTAssertNil(image.derivedQuantiles)
        image.resetRange()
        XCTAssertEqual(image.derivedQuantiles, ImagePresentation.imageQuantiles)
        let render = ImagePresentation()
        render.show(Self.canvas(Self.withHotPixel))
        XCTAssertNil(render.derivedQuantiles)
    }

    /// What a file that goes cold takes with it: a window by hand and the full range as they are, the automatic one not (the next read
    /// makes it from the pixels, which may have changed). Mutation: `keepSettings` copies the automatic window, which then reads as the person's.
    @MainActor func testAColdFileKeepsWhereItsContrastCameFrom() throws {
        func cold(_ change: (ImagePresentation) -> Void) -> ImagePresentation {
            let image = ImagePresentation()
            image.defaultQuantiles = ImagePresentation.imageQuantiles
            image.show(Self.canvas(Self.withHotPixel))
            change(image)
            let read = ImagePresentation()
            read.keepSettings(of: image)
            read.show(Self.canvas(Self.withHotPixel.map { $0 * 2 }))
            return read
        }
        let automatic = cold { _ in }
        XCTAssertEqual(automatic.contrast, .automatic)
        XCTAssertEqual(try XCTUnwrap(automatic.windowHigh), 1988.01, accuracy: 0.1)
        XCTAssertEqual(cold { $0.showFullRange() }.contrast, .fullRange)
        let byHand = cold { $0.windowHigh = 100 }
        XCTAssertEqual(byHand.contrast, .own)
        XCTAssertEqual(byHand.windowHigh, 100)
        XCTAssertEqual(cold { $0.holdCurrentRange() }.contrast, .own)
    }

    /// A render, a colour render and a photo keep the contrast they were exported with, and a simulated image its range: 100 % of the
    /// pixels. A detector's image does not. Mutation: every file gets the quantiles.
    func testARenderAndASimulatedImageKeepTheirFullRange() {
        let file = URL(fileURLWithPath: "/data/scan.dm4")
        XCTAssertEqual(ImagePresentation.openingQuantiles(url: file, notes: []), 0.005...0.995)
        XCTAssertEqual(ImagePresentation.openingQuantiles(url: file, notes: ["frame 1 of 20"]), 0.005...0.995)
        for note in [TIFFImageReader.Note.render, TIFFImageReader.Note.colourRender, PictureImageReader.Note.picture] {
            XCTAssertNil(ImagePresentation.openingQuantiles(url: file, notes: [note]), note)
        }
        let simulation = DemoDocuments.simulationURL(1)
        for url in [simulation, DemoDocuments.hrtemURL(of: simulation), DemoDocuments.cbedURL(of: simulation), DemoDocuments.stemURL(of: simulation)] {
            XCTAssertNil(ImagePresentation.openingQuantiles(url: url, notes: []), url.lastPathComponent)
        }
        // Place Beside: the pair holds the measured image's pixels, so it opens as that image does.
        let pair = DemoDocuments.hrtemURL(of: simulation)
        XCTAssertEqual(ImagePresentation.openingQuantiles(url: pair, notes: [], beside: []), 0.005...0.995)
        XCTAssertNil(ImagePresentation.openingQuantiles(url: pair, notes: [], beside: [PictureImageReader.Note.picture]))
    }

    /// The sample walks through every column of a 4096-pixel row: a stride that shares a factor with the width reads the same few
    /// columns of every row. Mutation: the plain `count / sampleCap`, 256, which reads sixteen columns.
    func testTheSampleReadsEveryColumn() {
        for (width, height) in [(4096, 4096), (2048, 2048), (3838, 3710), (1024, 1000)] {
            let stride = DisplayWindow.sampleStride(count: width * height, width: width, sampleCap: 1 << 16)
            let columns = Set((0..<width).map { ($0 * stride) % width })
            XCTAssertEqual(columns.count, width, "\(width) × \(height): a stride of \(stride)")
            XCTAssertGreaterThanOrEqual(stride, width * height / (1 << 16))
        }
        XCTAssertEqual(DisplayWindow.sampleStride(count: 512 * 100, width: 512, sampleCap: 1 << 16), 1, "a small image is read whole")
    }

    /// The sample made with a canvas holds its display values sorted, a masked pixel left out, and a large picture's stays at about 65 536
    /// values, so a window costs no pass over the pixels. Mutation: no sample (every image on its full range), or one of every pixel.
    func testACanvasCarriesItsSortedSample() {
        XCTAssertEqual(Self.canvas([30, .nan, 10, 20]).sample, [0, 0.5, 1])
        let large = CanvasPixels.make(width: 1024, height: 1024, pixels: (0..<1 << 20).map { Float($0 % 1000) })
        XCTAssertLessThanOrEqual(large.sample.count, 1 << 16)
        XCTAssertGreaterThan(large.sample.count, 1 << 15)
        XCTAssertEqual(large.sample, large.sample.sorted())
    }

    /// The Contrast pop-up says how much Auto leaves out, with the picture's own share.
    func testTheContrastHelpNamesTheShareLeftOut() {
        XCTAssertTrue(ImageRoomDisplayRows.contrastHelp(0.01...0.99).contains("brightest 1 % of the pixels"))
        let half = ImageRoomDisplayRows.contrastHelp(ImagePresentation.imageQuantiles)
        XCTAssertTrue(half.contains("0.5 %") || half.contains("0,5 %"), half)
        // A pattern loses nothing at its dark end, so the help does not speak of "0 %".
        let pattern = ImageRoomDisplayRows.contrastHelp(DiffractionViewState.automaticWindow)
        XCTAssertTrue(pattern.contains("the brightest 0.2 %") || pattern.contains("the brightest 0,2 %"), pattern)
        XCTAssertFalse(pattern.contains("darkest"), pattern)
    }

    /// The three SEM map presentations open on their percentiles; a pattern, in both rooms that show one, leaves out half a percent at each
    /// end, in gray; a presentation no file was opened in leaves out nothing. Mutation: the full range back for a pattern (one hot pixel
    /// darkened its bands).
    @MainActor func testTheSEMMapsOptIn() {
        let state = AppState(launch: LaunchOptions(arguments: []))
        XCTAssertEqual(state.ebsd.mapPresentation.defaultQuantiles, 0.01...0.99)
        XCTAssertEqual(state.maps.propertyPresentation.defaultQuantiles, 0.01...0.99)
        XCTAssertEqual(state.indexing.mapPresentation.defaultQuantiles, 0.01...0.99)
        for pattern in [state.ebsd.patternPresentation, state.indexing.patternPresentation] {
            XCTAssertEqual(pattern.defaultQuantiles, 0.005...0.995)
            XCTAssertEqual(pattern.colormap, .gray)
        }
        XCTAssertEqual(state.ebsd.mapPresentation.colormap, .gray, "a pattern-quality map opens in gray")
        XCTAssertNil(ImagePresentation().defaultQuantiles)
    }

    /// A histogram handle dragged past the chart's end puts the edge on the file's lowest or highest value, not beyond it. Mutation: the
    /// fraction taken as it comes, which stored −248 for a press at the far left of a file of 35…60000.
    func testAHandleNeverSetsAnEdgeOutsideTheFilesRange() throws {
        let file = try XCTUnwrap(IntensityHistogram.compute([35, 700, 60000] as [Float]))
        XCTAssertEqual(file.value(at: -0.005), 35)
        XCTAssertEqual(file.value(at: 1.2), 60000)
        XCTAssertEqual(try XCTUnwrap(IntensityHistogram.compute([0, 100] as [Float])).value(at: 0.5), 50)
        // Both apps' handles go through it.
        let root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
        for file in ["EMStudio/UI/ImageRoomDisplay.swift", "EMStudioPad/Image/PadImageSettings.swift"] {
            XCTAssertTrue(try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8).contains("= histogram.value(at: $0) }"), file)
        }
    }

    /// The Stack section says what the frames are drawn on: a window of their own, their whole range, or the one that is held.
    @MainActor func testTheStackNoteSaysWhatTheFramesAreDrawnOn() {
        XCTAssertTrue(ImageRoomStackSection.contrastNote(.automatic).hasPrefix("Each frame gets a contrast window of its own"))
        XCTAssertTrue(ImageRoomStackSection.contrastNote(.fullRange).hasPrefix("Each frame is drawn from its own lowest to its own highest value"))
        XCTAssertTrue(ImageRoomStackSection.contrastNote(.own).hasPrefix("The contrast window stays at the same values"))
    }
}
