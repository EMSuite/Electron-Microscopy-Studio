//
//  EELSAlignOptionsTests.swift
//  Align's Signal range and Crop as real controls (SpectroKit `ZeroLossAlignmentOptions.signalRangeEV` and `.crop`).
//
//  THE TRUTH: the kit's own `EELSAlignment.alignZeroLossPeak` called directly on the planted cubes. At the defaults (±5 eV about 0, cut to the axis; Crop on)
//  the room's alignment is the one it made before the controls existed, value for value; with other options it is the kit's with those options.
//

import XCTest
import AppKit
import SwiftUI
import SpectroEELS
import TEMCore
import TEMSession
@testable import EMStudio

nonisolated final class EELSAlignOptionsTests: XCTestCase {

    /// The options the room passed before this change, written out as they were: the window ±5 eV cut to the axis, the kit's defaults otherwise.
    private static func todaysOptions(_ low: LowLossSpectrumImage) -> ZeroLossAlignmentOptions {
        let axisHigh = low.energyOffsetEV + low.energyScaleEV * Double(low.channels - 1)
        var options = ZeroLossAlignmentOptions()
        let lo = max(low.energyOffsetEV, -5), hi = min(axisHigh, 5)
        if lo < hi { options.signalRangeEV = lo...hi }
        return options
    }

    private func assertSame(_ a: ZeroLossAlignment, _ b: ZeroLossAlignment, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.aligned.counts, b.aligned.counts, what, file: file, line: line)
        XCTAssertEqual(a.aligned.channels, b.aligned.channels, what, file: file, line: line)
        XCTAssertEqual(a.aligned.energyOffsetEV, b.aligned.energyOffsetEV, what, file: file, line: line)
        XCTAssertEqual(a.shiftEV, b.shiftEV, what, file: file, line: line)
        XCTAssertEqual(a.initialCentreEV, b.initialCentreEV, what, file: file, line: line)
        XCTAssertEqual(a.keptChannels, b.keptChannels, what, file: file, line: line)
        XCTAssertEqual(a.alsoAligned.map(\.counts), b.alsoAligned.map(\.counts), what, file: file, line: line)
        XCTAssertEqual(a.alsoAligned.map(\.energyOffsetEV), b.alsoAligned.map(\.energyOffsetEV), what, file: file, line: line)
    }

    /// The default choice gives the kit what the room gave it before: ±5 eV cut to the axis, Crop on. A window that misses the axis leaves the kit's whole axis.
    /// Red under: no `EELSAlignChoice`.
    func testTheDefaultChoiceIsTodaysOptions() throws {
        let choice = EELSAlignChoice()
        XCTAssertEqual(choice.signalRangeEV, -5...5)
        XCTAssertTrue(choice.crop)
        let shifted = try EELSOpeningTests.shiftedImage()
        XCTAssertEqual(choice.kitOptions(for: shifted), Self.todaysOptions(shifted))
        XCTAssertEqual(choice.kitOptions(axisLowEV: -2, axisHighEV: 100).signalRangeEV, -2...5, "cut to the axis")
        XCTAssertNil(choice.kitOptions(axisLowEV: 10, axisHighEV: 100).signalRangeEV, "a window off the axis: the whole axis, as before")
        let other = EELSAlignChoice(signalRangeEV: -2...3, crop: false).kitOptions(axisLowEV: -5, axisHighEV: 100)
        XCTAssertEqual(other.signalRangeEV, -2...3)
        XCTAssertFalse(other.crop)
        XCTAssertEqual(other.calibrate, ZeroLossAlignmentOptions().calibrate)
        XCTAssertEqual(other.subpixel, ZeroLossAlignmentOptions().subpixel)
        XCTAssertEqual(other.interpolationPoints, ZeroLossAlignmentOptions().interpolationPoints)
    }

    /// At the defaults the room's alignment equals the kit's with today's options, value for value: the low loss and the core loss aligned with it, on both
    /// planted files. No number moves.
    @MainActor func testAtTheDefaultsNoNumberMoves() async throws {
        for loaded in [LoadedEELS(fileName: "shifted.dm4", image: try EELSOpeningTests.shiftedImage(), beamEnergyKeV: nil, convergenceMrad: 0, collectionMrad: 10,
                                  origin: "planted"),
                       try EELSRoomStatesTests.loaded(single: false)] {
            let session = EELSSession()
            await session.bind(loaded).value
            await session.settled()
            await session.align()?.value
            let room = try XCTUnwrap(session.alignment, session.failure ?? "no alignment")
            let kit = try EELSAlignment.alignZeroLossPeak(loaded.image, alsoAlign: loaded.coreLoss.map { [$0] } ?? [], options: Self.todaysOptions(loaded.image))
            assertSame(room, kit, loaded.fileName)
            XCTAssertEqual(session.alignState, .current)
        }
    }

    /// Other options reach the kit: a narrower window and Crop off give the kit's alignment with those options (Crop off keeps every channel). A change of
    /// option stales Align (and the Processing title) until it runs again. Red under: the controls change nothing.
    @MainActor func testTheOptionsReachTheKitAndStaleAlign() async throws {
        let loaded = try EELSRoomStatesTests.loaded(single: false)
        let session = EELSSession()
        await session.bind(loaded).value
        await session.settled()
        await session.align()?.value
        XCTAssertEqual(session.alignState, .current)

        session.setAlignSignalRange(fromEV: -2, toEV: 3)
        XCTAssertEqual(session.alignState, .stale, "the alignment on screen was made with the old window")
        XCTAssertEqual(session.processingState, .stale)
        session.setAlignCrop(false)
        await session.align()?.value
        XCTAssertEqual(session.alignState, .current)
        let room = try XCTUnwrap(session.alignment, session.failure ?? "no alignment")
        var options = ZeroLossAlignmentOptions(); options.signalRangeEV = -2...3; options.crop = false
        let kit = try EELSAlignment.alignZeroLossPeak(loaded.image, alsoAlign: loaded.coreLoss.map { [$0] } ?? [], options: options)
        assertSame(room, kit, "-2…3 eV, no crop")
        XCTAssertEqual(room.aligned.channels, loaded.image.channels, "Crop off keeps the size")

        session.setAlignCrop(true)
        XCTAssertEqual(session.alignState, .stale)
        session.setAlignSignalRange(fromEV: -5, toEV: 5)
        XCTAssertEqual(session.alignState, .stale, "the window is back, Crop still differs from the run")
        session.setAlignCrop(false)
        session.setAlignSignalRange(fromEV: -2, toEV: 3)
        XCTAssertEqual(session.alignState, .current, "back to the options it ran with")

        // The shifted file (pixels 0, 0.5 and 1 eV off): the options change the numbers, and the room's are the kit's.
        let shifted = LoadedEELS(fileName: "shifted.dm4", image: try EELSOpeningTests.shiftedImage(), beamEnergyKeV: nil, convergenceMrad: 0, collectionMrad: 10,
                                 origin: "planted")
        let other = EELSSession()
        await other.bind(shifted).value
        await other.settled()
        other.setAlignSignalRange(fromEV: -2, toEV: 3)
        other.setAlignCrop(false)
        await other.align()?.value
        let moved = try XCTUnwrap(other.alignment, other.failure ?? "no alignment")
        assertSame(moved, try EELSAlignment.alignZeroLossPeak(shifted.image, options: options), "shifted, -2…3 eV, no crop")
        XCTAssertEqual(moved.aligned.channels, shifted.image.channels)
        let atDefaults = try EELSAlignment.alignZeroLossPeak(shifted.image, options: Self.todaysOptions(shifted.image))
        XCTAssertLessThan(atDefaults.aligned.channels, shifted.image.channels, "the default crops this file")
    }

    /// A window that does not start below its end is refused with a sentence and changes nothing; a good one clears the sentence. A new file starts at the
    /// defaults. Red under: an empty window passed on to the kit.
    @MainActor func testAnEmptyWindowIsRefused() async throws {
        let session = EELSSession()
        await session.bind(try EELSRoomStatesTests.loaded(single: false)).value
        await session.settled()
        session.setAlignSignalRange(fromEV: 3, toEV: 3)
        XCTAssertEqual(session.alignChoice, EELSAlignChoice())
        XCTAssertEqual(session.alignNotice, "The signal range must start below its end; it is still \(EELSRoomFormat.eV(-5)) to \(EELSRoomFormat.eV(5)) eV.")
        session.setAlignSignalRange(fromEV: -3, toEV: 4)
        XCTAssertNil(session.alignNotice)
        XCTAssertEqual(session.alignChoice.signalRangeEV, -3...4)
        session.setAlignCrop(false)
        await session.bind(try EELSRoomStatesTests.loaded(single: false)).value
        XCTAssertEqual(session.alignChoice, EELSAlignChoice(), "a new file starts at the defaults")
    }

    /// The Processing section with its Signal range fields and Crop switch, after an Align whose options were then changed (Align stale), rendered offscreen.
    /// Writes `macTEM-98c1.png` when MACEM_SHOT_DIR is set; otherwise only checks that it renders.
    @MainActor func testTheProcessingSectionRendersOffscreen() async throws {
        let session = EELSSession()
        await session.bind(try EELSRoomStatesTests.loaded(single: false)).value
        await session.settled()
        await session.align()?.value
        session.setAlignSignalRange(fromEV: -2, toEV: 3)
        let canvas = NSSize(width: 320, height: 520)
        let view = ScrollView { EELSProcessingSection(session: session).padding(.horizontal, 12) }
            .frame(width: canvas.width, height: canvas.height).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, .light)
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: canvas), styleMask: [.borderless], backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: canvas)
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        XCTAssertGreaterThan(rep.pixelsWide, 0)
        guard let dir = ProcessInfo.processInfo.environment["MACEM_SHOT_DIR"] else { return }
        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("macTEM-98c1.png"))
    }

    // MARK: Pixels without counts (#1392)

    /// The planted map with Crop on and one pixel without counts, the last or the first: that pixel is left alone and every other keeps its planted
    /// t/λ. Red before: 1.23, 1.65 and 2.01 for 0.50, 0.75 and 1.00, and with the first pixel empty about 3 everywhere, without a word.
    @MainActor func testAPixelWithoutCountsLeavesTheOthersAlone() async throws {
        for empty in [11, 0] {
            let session = EELSSession()
            await session.bind(try EELSRoomTests.loaded(unavailablePixel: empty)).value
            session.setThreshold(.fixed(2.5))
            await session.settled()
            XCTAssertTrue(session.alignChoice.crop, "at the defaults")
            await session.run().value
            await session.settled()
            let alignment = try XCTUnwrap(session.alignment, session.failure ?? "no alignment")
            XCTAssertNil(alignment.shiftEV[empty])
            XCTAssertEqual(alignment.keptChannels, 0..<EELSRoomTests.channels, "nothing is cut")
            let map = try XCTUnwrap(session.map, session.failure ?? "no map")
            for k in 0..<map.pixels.count where k != empty {
                XCTAssertEqual(try XCTUnwrap(map.pixels[k].tOverLambda), EELSRoomTests.planted(k), accuracy: 1e-9, "pixel \(k), empty \(empty)")
            }
            XCTAssertNil(map.pixels[empty].tOverLambda)
            XCTAssertEqual(session.alignmentNotes, EELSAlignNotes(emptyPixels: 1, coarseOnly: empty == 0 ? .weakFirstPixel : nil))
            let words = " · 1 px without counts in the Signal range not aligned"
                + (empty == 0 ? " · aligned to whole channels only: the first pixel's peak is too weak to compare the others with" : "")
            XCTAssertTrue(session.alignmentReadout?.hasSuffix(words) ?? false,
                          session.alignmentReadout ?? "no readout")
            XCTAssertNil(session.alignmentWarning)
            let record = try XCTUnwrap(session.methodJSON)
            XCTAssertTrue(record.contains("\"masked_pixels_without_counts\" : 1"), record)
            XCTAssertTrue(record.contains("\"subpixel\" : \(empty != 0)"), record)
        }
    }

    /// The planted map whose pixel `at` holds one stray count near the start of the axis and nothing else.
    private static func strayCount(at pixel: Int) throws -> LoadedEELS {
        let planted = try EELSRoomTests.image(unavailablePixel: pixel)
        var counts = planted.counts
        counts[pixel * planted.channels + 1] = 2
        let image = try LowLossSpectrumImage(nx: planted.nx, ny: planted.ny, channels: planted.channels, counts: counts,
                                             energyOffsetEV: planted.energyOffsetEV, energyScaleEV: planted.energyScaleEV)
        return LoadedEELS(fileName: "stray.dm4", image: image, beamEnergyKeV: nil, convergenceMrad: 0, collectionMrad: 10, origin: "planted")
    }

    /// A pixel with stray counts has a "peak" like any other, and Crop then cuts the map's zero-loss peak: the room says so, in the inspector, the result
    /// line, the results list and the pixel table, until Crop is off. Red before: nothing said it.
    @MainActor func testACropThatCutsTheZeroLossPeakIsSaid() async throws {
        for stray in [11, 0] {
            let session = EELSSession()
            await session.bind(try Self.strayCount(at: stray)).value
            session.setThreshold(.fixed(2.5))
            await session.settled()
            await session.run().value
            await session.settled()
            let warning = "Crop cut into the zero-loss peak, so t/λ can come out too high: turn Crop off and run again."
            XCTAssertEqual(session.alignmentWarning, warning, "stray counts in pixel \(stray)")
            XCTAssertEqual(session.settledThickness?.warnings.first, warning)
            XCTAssertTrue(session.diagnosticsCSV?.contains("; \(warning)\nx,y,") ?? false)
            let results = try XCTUnwrap(ResultsLedger.EELSResults.settled(session), session.failure ?? "no results")
            XCTAssertEqual(results.thicknessCaveat, warning)
            let row = ResultRow.eelsWholeMapThickness(id: "t", map: try XCTUnwrap(results.map), lambdaSource: nil, caveat: results.thicknessCaveat)
            XCTAssertEqual(row.entry("caveat")?.text, warning)

            // As the warning says. With the stray count in the first pixel the subpixel pass has nothing to compare with and is left out: red before,
            // every t/λ was still wrong with Crop off, without a word.
            session.setAlignCrop(false)
            await session.run().value
            await session.settled()
            XCTAssertNil(session.alignmentWarning)
            XCTAssertNil(session.settledThickness?.warnings.first { $0.contains("Crop") })
            XCTAssertEqual(session.alignmentNotes.coarseOnly, stray == 0 ? .weakFirstPixel : nil)
            let map = try XCTUnwrap(session.map)
            for k in 0..<map.pixels.count where k != stray {
                XCTAssertEqual(try XCTUnwrap(map.pixels[k].tOverLambda), EELSRoomTests.planted(k), accuracy: 0.02, "pixel \(k), stray counts in \(stray)")
            }
        }
    }

    /// Align alone changes the cube and leaves the thickness map: the map keeps the warning of the cube it was made from, or its lack of one, in the
    /// pixel table and the result line. Red under: the warning of the last alignment on whatever map was there.
    @MainActor func testTheWarningStaysWithTheMapItIsAbout() async throws {
        let session = EELSSession()
        await session.bind(try Self.strayCount(at: 11)).value
        session.setThreshold(.fixed(2.5))
        await session.settled()
        XCTAssertNotNil(session.map, "the map of the cube as stored")
        await session.align()?.value
        await session.settled()
        XCTAssertNotNil(session.alignmentWarning)
        XCTAssertEqual(session.thicknessState, .stale)
        XCTAssertNil(session.mapWarning, "the map was made before Align")
        XCTAssertFalse(session.diagnosticsCSV?.contains("Crop cut") ?? true)
        XCTAssertFalse(session.settledThickness?.warnings.contains { $0.contains("Crop") } ?? true)

        await session.run().value
        await session.settled()
        XCTAssertNotNil(session.mapWarning)
        session.setAlignCrop(false)
        await session.align()?.value
        await session.settled()
        XCTAssertNil(session.alignmentWarning)
        XCTAssertEqual(session.thicknessState, .stale)
        XCTAssertNotNil(session.mapWarning, "the map on screen is still the cut one")
        XCTAssertTrue(session.diagnosticsCSV?.contains("Crop cut") ?? false)
        XCTAssertTrue(session.settledThickness?.warnings.contains { $0.contains("Crop") } ?? false)
    }

    /// One dark pixel whose noise lies at the start of the axis takes the crop up to the others' peak, two channels before it: said. With its noise
    /// a little further on the crop ends clear of the peak: not said, nor with a detector's dark level under every channel.
    func testACropUpToThePeakIsSaidAndOneClearOfItIsNot() throws {
        func cut(noise at: [Int: Double], darkLevel: Double = 0) throws -> (first: Int, said: Bool) {
            let nx = 4, ny = 2, n = 200
            var counts = [Double](repeating: darkLevel, count: nx * ny * n)
            for p in 0..<(nx * ny - 1) {
                for (k, v) in [(19, 300.0), (20, 1400), (21, 300)] { counts[p * n + k] += v }
                for k in 80..<120 { counts[p * n + k] += 200 }
            }
            for (k, v) in at { counts[(nx * ny - 1) * n + k] += v }
            let image = try LowLossSpectrumImage(nx: nx, ny: ny, channels: n, counts: counts, energyOffsetEV: -5, energyScaleEV: 0.25)
            let options = EELSAlignChoice().kitOptions(for: image)
            let result = try EELSAlignment.alignZeroLossPeak(image, options: options)
            let peaks = EELSAlignNotes.peaks(image, signalRangeEV: options.signalRangeEV)
            return (result.keptChannels.lowerBound, EELSAlignNotes.cropCutsThePeak(result, options: options, peaks: peaks, offsetEV: -5))
        }
        let near = try cut(noise: [0: 2.9, 1: 2.9, 2: 2.9, 3: 3])
        XCTAssertEqual(near.first, 17)
        XCTAssertTrue(near.said)
        let clear = try cut(noise: [4: 3, 5: 2.9, 6: 2.9, 7: 2.9])
        XCTAssertEqual(clear.first, 14)
        XCTAssertFalse(clear.said)
        XCTAssertFalse(try cut(noise: [4: 3, 5: 2.9, 6: 2.9, 7: 2.9], darkLevel: 90).said)
    }

    /// The Signal range is typed for the file's axis: with the peak at -6 eV and a range around it that does not hold 0 eV, the coarse pass alone aligns
    /// the map, the peak ends at 0 eV and nothing is warned of. Red before: the kit's subpixel pass, and exSpy's, looked in the typed range after the
    /// peak had moved to 0 eV, and every pixel was shifted by another -2 eV without a word.
    @MainActor func testASignalRangeWithoutZeroAlignsToTheChannel() async throws {
        let planted = try EELSRoomTests.image()
        var counts = planted.counts
        for k in counts.indices { counts[k] += 1 }
        // One pixel two channels off, so that Crop cuts something.
        let n = planted.channels
        counts.replaceSubrange(3 * n..<4 * n, with: [1, 1] + counts[3 * n..<(4 * n - 2)])
        let image = try LowLossSpectrumImage(nx: planted.nx, ny: planted.ny, channels: n, counts: counts, energyOffsetEV: -11, energyScaleEV: planted.energyScaleEV)
        // The kit's window ends before the channel nearest its upper bound: -10 to 0 eV does not hold 0 eV either.
        for upper in [-2.0, 0] {
            let session = EELSSession()
            await session.bind(LoadedEELS(fileName: "away.dm4", image: image, beamEnergyKeV: nil, convergenceMrad: 0, collectionMrad: 10, origin: "planted")).value
            session.setAlignSignalRange(fromEV: -10, toEV: upper)
            await session.align()?.value
            await session.settled()
            let alignment = try XCTUnwrap(session.alignment, session.failure ?? "no alignment")
            XCTAssertGreaterThan(alignment.keptChannels.lowerBound, 0, "Crop cut channels")
            XCTAssertEqual(session.alignmentNotes, EELSAlignNotes(coarseOnly: .rangeWithoutZero))
            XCTAssertTrue(session.alignmentReadout?.hasSuffix(" · aligned to whole channels only: the Signal range holds no channel at 0 eV") ?? false,
                          session.alignmentReadout ?? "no readout")
            XCTAssertNil(session.alignmentWarning)
            for (pixel, centre) in try EELSAlignment.zeroLossPeakCentre(alignment.aligned, signalRangeEV: -3...3).enumerated() {
                XCTAssertEqual(try XCTUnwrap(centre), 0, accuracy: 1e-9, "pixel \(pixel), range to \(upper) eV")
            }
        }
    }

    /// A map with counts in every pixel has no mask, so the kit's call is the one before; the window is the Signal range's, not the whole axis.
    func testTheMaskIsThePixelsWithoutCountsInTheWindow() throws {
        func mask(_ image: LowLossSpectrumImage, _ range: ClosedRange<Double>?) -> [Bool]? {
            EELSAlignNotes.mask(EELSAlignNotes.peaks(image, signalRangeEV: range))
        }
        let full = try EELSRoomTests.image()
        XCTAssertNil(mask(full, -5...5))
        XCTAssertNil(mask(full, nil))
        let one = try EELSRoomTests.image(unavailablePixel: 3)
        XCTAssertEqual(mask(one, -5...5), (0..<full.pixelCount).map { $0 == 3 })
        // From 5 to 9 eV the planted map is empty everywhere: channels 20 to 27.
        XCTAssertEqual(mask(full, 5...9), [Bool](repeating: true, count: full.pixelCount))
    }

    /// The subpixel pass runs only where the first pixel's peak can be compared with: clear among the map's, and out of its own noise.
    func testTheSubpixelPassNeedsAFirstPixelWithAPeak() throws {
        // A 40-channel window over 0 eV, each pixel a flat level with one channel at its peak.
        func reason(_ peaks: [Double], level: Double = 0, range: ClosedRange<Double>? = -5...5) throws -> EELSAlignNotes.CoarseOnly? {
            let n = 60
            let counts = peaks.flatMap { peak in (0..<n).map { $0 == 20 ? peak : min(level, peak) } }
            let image = try LowLossSpectrumImage(nx: peaks.count, ny: 1, channels: n, counts: counts, energyOffsetEV: -5, energyScaleEV: 0.25)
            return EELSAlignNotes.coarseOnly(image, signalRangeEV: range, peaks: EELSAlignNotes.peaks(image, signalRangeEV: range))
        }
        XCTAssertNil(try reason([900, 1400, 1400, 0]))
        XCTAssertNil(try reason([5]), "one pixel is compared with none")
        XCTAssertNil(try reason([900, 1400], range: nil))
        // A dark corner's noise is no peak: a hundredth of the others', and also when most of the map is dark.
        for peaks in [[0, 0], [2, 1400, 1400, 0], [20, 1400, 1400, 1400], [Double](repeating: 20, count: 6) + [1400, 1400, 1400, 1400]] {
            XCTAssertEqual(try reason(peaks), .weakFirstPixel, "\(peaks)")
        }
        // Of two or three pixels the brightest says what a peak is.
        XCTAssertEqual(try reason([20, 1400]), .weakFirstPixel)
        XCTAssertEqual(try reason([20, 20, 1400]), .weakFirstPixel)
        // A few counts are noise even where nearly every pixel is as dark; so is a detector's dark level under a pixel without a peak.
        XCTAssertEqual(try reason([4] + [Double](repeating: 4, count: 20) + [1400]), .weakFirstPixel)
        XCTAssertEqual(try reason([1080, 5500, 5500], level: 1000), .weakFirstPixel)
        XCTAssertNil(try reason([5400, 5500, 5500], level: 1000))
        XCTAssertEqual(try reason([900, 1400], range: 1...5), .rangeWithoutZero)
        XCTAssertEqual(try reason([900, 1400], range: -5...0), .rangeWithoutZero)
        XCTAssertNil(try reason([900, 1400], range: -5...0.25))
        // Normalised counts: the same peaks, whose square roots say nothing.
        XCTAssertNil(try reason([0.6, 1, 1]))
        XCTAssertEqual(try reason([0.01, 1, 1]), .weakFirstPixel)
    }
}
