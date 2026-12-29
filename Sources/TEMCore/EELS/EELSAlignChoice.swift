// Align's options in the Processing section: the search window for the zero-loss peak (Signal range) and whether the channels a shift left undefined
// are dropped (Crop). They are exSpy align_zero_loss_peak's `signal_range` and `crop`, SpectroKit `ZeroLossAlignmentOptions.signalRangeEV` and `.crop`.
// The kit's other options (calibrate, subpixel, interpolation points) stay at its defaults, and the room offers no row for them; only the subpixel
// pass gets a pixel with a clear peak to compare with (`EELSAlignNotes.referencePixel`), and is left out where there is none (`.coarseOnly`).
import Foundation
import SpectroCore
import SpectroEELS

package nonisolated struct EELSAlignChoice: Codable, Equatable, Sendable {
    /// ±5 eV about 0: over the whole axis a noisy pixel's maximum is anywhere, and its shift empties the cropped axis.
    package static let defaultSignalRangeEV: ClosedRange<Double> = -5...5

    package var signalRangeEV: ClosedRange<Double>
    package var crop: Bool

    package init(signalRangeEV: ClosedRange<Double> = Self.defaultSignalRangeEV, crop: Bool = true) {
        self.signalRangeEV = signalRangeEV; self.crop = crop
    }

    /// The kit's options for a low loss whose axis runs from `axisLowEV` to `axisHighEV`: the window cut to the axis; a window that misses the axis
    /// leaves the kit's whole axis.
    package func kitOptions(axisLowEV: Double, axisHighEV: Double) -> ZeroLossAlignmentOptions {
        var options = ZeroLossAlignmentOptions(crop: crop)
        let lo = max(axisLowEV, signalRangeEV.lowerBound), hi = min(axisHighEV, signalRangeEV.upperBound)
        if lo < hi { options.signalRangeEV = lo...hi }
        return options
    }

    /// The options for `low`. An axis that starts above 0 eV has its zero-loss peak away from 0 eV: where the range of ±5 eV nobody typed holds no peak
    /// of its own, the whole axis is searched, as exSpy does without a range (#1461). A typed range is always the one searched.
    package func kitOptions(for low: LowLossSpectrumImage) -> ZeroLossAlignmentOptions {
        var options = kitOptions(axisLowEV: low.energyOffsetEV, axisHighEV: low.energyOffsetEV + low.energyScaleEV * Double(low.channels - 1))
        if low.energyOffsetEV > low.energyScaleEV / 2, signalRangeEV == Self.defaultSignalRangeEV, options.signalRangeEV != nil,
           !EELSAlignNotes.holdsAPeak(EELSAlignNotes.summed(low), in: EELSAlignNotes.channels(of: low, in: options.signalRangeEV)) {
            options.signalRangeEV = nil
        }
        return options
    }
}

/// What the kit's alignment does not say of itself, found in the same pass.
package nonisolated struct EELSAlignNotes: Equatable, Sendable {
    /// The pixels left as they are: no counts in the Signal range, so no zero-loss peak to align.
    package var emptyPixels = 0
    /// Crop cut channels inside the zero-loss peak, which takes counts from I₀ at every pixel.
    package var cropCutsThePeak = false
    /// Why the subpixel pass, which would follow the coarse one, was left out; nil when it ran.
    package var coarseOnly: CoarseOnly?
    /// Where the map's strongest peak lies, eV, when the Signal range has none of its own: Align then lined up something else than the zero-loss peak.
    package var peakOutsideEV: Double?

    /// The peak was looked for on the whole axis, not in the Signal range (`EELSAlignChoice.kitOptions(for:)`).
    package var searchedWholeAxis = false
    /// What Align took for the zero-loss peak, eV, when it searched the whole axis and the map is highest away from 0 eV: a guess to be checked, since
    /// it can be a plasmon, or the start of a falling background.
    package var takenForPeakEV: Double?

    /// What the subpixel pass cannot work with, in the readout's words.
    package enum CoarseOnly: String, Sendable {
        /// It compares every pixel with one of them.
        case noClearPeak = "no pixel has a clear zero-loss peak to compare the others with"
        /// It looks in the Signal range as typed, after the coarse pass has put the peak at 0 eV.
        case rangeWithoutZero = "the Signal range holds no channel at 0 eV"
    }

    package init(emptyPixels: Int = 0, cropCutsThePeak: Bool = false, coarseOnly: CoarseOnly? = nil, peakOutsideEV: Double? = nil,
                 searchedWholeAxis: Bool = false, takenForPeakEV: Double? = nil) {
        self.emptyPixels = emptyPixels; self.cropCutsThePeak = cropCutsThePeak; self.coarseOnly = coarseOnly; self.peakOutsideEV = peakOutsideEV
        self.searchedWholeAxis = searchedWholeAxis; self.takenForPeakEV = takenForPeakEV
    }

    /// "2 px without counts in the Signal range not aligned"; nil with none.
    package var emptyWords: String? { emptyPixels > 0 ? "\(emptyPixels) px without counts in the Signal range not aligned" : nil }

    /// What the readout says after the shifts: where the peak was looked for, the pixels left alone and the pass left out.
    package var words: [String] {
        (searchedWholeAxis ? ["the whole axis was searched for the peak"] : []) + (emptyWords.map { [$0] } ?? []) + (coarseOnly.map { ["aligned to whole channels only: \($0.rawValue)"] } ?? [])
    }

    package var warning: String? {
        if let energy = takenForPeakEV {
            return "Align took the highest point of the spectra, at about \(Self.wholeEV(energy)) eV, for the zero-loss peak. "
                + "If it is not, type a Signal range around the right one and run again."
        }
        if let energy = peakOutsideEV {
            return "The strongest peak lies at about \(Self.wholeEV(energy)) eV, outside the Signal range, and the range holds no peak: "
                + "widen the range to hold the zero-loss peak and run Align again."
        }
        return cropCutsThePeak ? "Crop cut into the zero-loss peak, so t/λ can come out too high: turn Crop off and run again." : nil
    }

    private static func wholeEV(_ energy: Double) -> String { (energy.rounded() < 0 ? "−" : "") + "\(Int(abs(energy).rounded()))" }

    /// The map's spectra added up.
    package static func summed(_ low: LowLossSpectrumImage) -> [Double] {
        let n = low.channels
        var sums = [Double](repeating: 0, count: n)
        for p in 0..<low.pixelCount { low.storedCounts.withRow(start: p * n, count: n) { row in for k in 0..<n { sums[k] += row[k] } } }
        return sums
    }

    /// Whether the channels of `window` have a peak of their own: it stands at least twice as high as the window's ends and is no less than a twentieth
    /// of the highest point (all above the lowest channel). A thick sample's plasmon can be higher than its zero-loss peak, which still stands out.
    package static func holdsAPeak(_ sums: [Double], in window: Range<Int>) -> Bool {
        guard let lowest = sums.min(), let highest = sums.max(), highest > lowest, let own = sums[window].max() else { return false }
        let ends = max(sums[window.lowerBound], sums[window.upperBound - 1]) - lowest
        return own - lowest >= 2 * ends && (own - lowest) * 20 >= highest - lowest
    }

    /// The energy of the map's highest point where Align may have missed the zero-loss peak: outside a Signal range that holds no peak of its own, or,
    /// with the whole axis searched, further from 0 eV than the default range reaches. Nil where nothing speaks against the alignment.
    package static func highestAway(_ low: LowLossSpectrumImage, signalRangeEV range: ClosedRange<Double>?) -> Double? {
        let window = channels(of: low, in: range), sums = summed(low)
        guard let highest = sums.indices.max(by: { sums[$0] < sums[$1] }), sums[highest] > (sums.min() ?? 0) else { return nil }
        let energy = low.energyOffsetEV + low.energyScaleEV * Double(highest)
        if range == nil { return EELSAlignChoice.defaultSignalRangeEV.contains(energy) ? nil : energy }
        return window.contains(highest) || holdsAPeak(sums, in: window) ? nil : energy
    }

    /// Each pixel's highest count in the window: what the kit takes for its zero-loss peak.
    package static func peaks(_ low: LowLossSpectrumImage, signalRangeEV: ClosedRange<Double>?) -> [Double] {
        let window = channels(of: low, in: signalRangeEV), counts = low.storedCounts, n = low.channels
        return (0..<low.pixelCount).map { p in counts.withRow(start: p * n + window.lowerBound, count: window.count) { $0.max() ?? 0 } }
    }

    /// exSpy's `mask` for the alignment: true for a pixel without a count in the window; nil when every pixel has one. The kit takes the
    /// first channel of such a pixel for its zero-loss peak: its shift moves the mean every other pixel is aligned to, and Crop cuts what it
    /// leaves undefined from the whole map (#1392).
    package static func mask(_ peaks: [Double]) -> [Bool]? {
        let empty = peaks.map { !($0 > 0) }
        return empty.contains(true) ? empty : nil
    }

    /// The least count of a clear zero-loss peak: a tenth of the 90th percentile of the pixels with counts. Below it a peak may be the noise of
    /// a dark pixel; the 90th percentile stays a real peak's when most of the map is dark. nil without a count.
    private static func clearPeak(_ peaks: [Double]) -> Double? {
        let counted = peaks.filter { $0 > 0 }.sorted()
        return counted.isEmpty ? nil : counted[((counted.count - 1) * 9 + 9) / 10] / 10
    }

    /// The pixel the kit's subpixel pass compares every other with (exSpy's `reference_indices`, there the first one): the first with a clear peak;
    /// nil without one. A pixel of noise, or of nothing, moves every other by a chance amount: the peak must be a clear one among the map's, and
    /// stand out of its own window by five times its counting noise (which says nothing in a map whose brightest peak is 25 or less: its counts are
    /// few, or normalised).
    package static func referencePixel(_ low: LowLossSpectrumImage, signalRangeEV range: ClosedRange<Double>?, peaks: [Double]) -> Int? {
        guard let clear = clearPeak(peaks) else { return nil }
        let window = channels(of: low, in: range), isCounted = (peaks.max() ?? 0) > 25
        return peaks.indices.first { p in
            guard peaks[p] >= clear else { return false }
            guard isCounted else { return true }
            let middle = low.storedCounts.withRow(start: p * low.channels + window.lowerBound, count: window.count) { $0.sorted()[$0.count / 2] }
            return peaks[p] - middle > 5 * peaks[p].squareRoot()
        }
    }

    /// Why the kit's subpixel pass must be left out; nil when it can run. It needs a pixel to compare the others with (`referencePixel`).
    /// A Signal range without a channel at 0 eV holds something else than the peak once the coarse pass has put that at 0 eV; the kit's window
    /// ends before the channel nearest its upper bound.
    package static func coarseOnly(_ low: LowLossSpectrumImage, signalRangeEV range: ClosedRange<Double>?, reference: Int?) -> CoarseOnly? {
        guard low.pixelCount > 1 else { return nil }
        if let range, range.lowerBound > 0 || range.upperBound <= low.energyScaleEV / 2 { return .rangeWithoutZero }
        return reference == nil ? .noClearPeak : nil
    }

    /// Whether Crop cut the channels up to or into the zero-loss peak: the aligned peak of the pixels that have a clear one lies before the first
    /// channel kept, or the map's summed counts there are more than a tenth of the highest's, both above the lowest up to 5 eV past the peak
    /// (at a tenth, about 2 % of the peak's counts are cut). The peak's place is taken from those pixels, not from the aligned axis' zero, which
    /// is the mean over noise too. `offsetEV` is the unaligned axis'.
    package static func cropCutsThePeak(_ result: ZeroLossAlignment, options: ZeroLossAlignmentOptions, peaks: [Double], offsetEV: Double) -> Bool {
        guard options.crop, result.keptChannels.lowerBound > 0, let clear = clearPeak(peaks) else { return false }
        let places = peaks.indices.compactMap { p -> Double? in
            guard peaks[p] >= clear, let centre = result.initialCentreEV[p], let shift = result.shiftEV[p] else { return nil }
            return centre + shift
        }.sorted()
        guard !places.isEmpty else { return false }
        let low = result.aligned, n = low.channels
        // From the first channel kept to the peak, in channels.
        let peak = (places[places.count / 2] - offsetEV) / low.energyScaleEV - Double(result.keptChannels.lowerBound)
        if peak < 0.5 { return true }
        let end = min(n, Int((peak + 5 / low.energyScaleEV).rounded(.up)) + 1)
        var sums = [Double](repeating: 0, count: end)
        for p in 0..<low.pixelCount {
            low.storedCounts.withRow(start: p * n, count: end) { row in for k in 0..<end { sums[k] += row[k] } }
        }
        // Above the lowest there: a detector's dark level under the whole spectrum is no peak.
        guard let first = sums.first, let highest = sums.max(), let lowest = sums.min(), highest > lowest else { return false }
        return first - lowest > (highest - lowest) / 10
    }

    /// The channels of HyperSpy's `isig[a:b]` (each bound to its nearest channel, halfway to the lower one from 0 eV on and to the upper one
    /// below; the end exclusive); the whole axis without a window on it.
    fileprivate static func channels(of low: LowLossSpectrumImage, in range: ClosedRange<Double>?) -> Range<Int> {
        guard let range else { return 0..<low.channels }
        func channel(_ energy: Double) -> Int {
            let at = (energy - low.energyOffsetEV) / low.energyScaleEV
            return Int(min(max(energy >= 0 ? (at - 0.5).rounded(.up) : (at + 0.5).rounded(.down), 0), Double(low.channels)))
        }
        let lower = channel(range.lowerBound), upper = channel(range.upperBound)
        return lower < upper ? lower..<upper : 0..<low.channels
    }
}
