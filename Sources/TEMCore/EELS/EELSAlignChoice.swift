// Align's options in the Processing section: the search window for the zero-loss peak (Signal range) and whether the channels a shift left undefined
// are dropped (Crop). They are exSpy align_zero_loss_peak's `signal_range` and `crop`, SpectroKit `ZeroLossAlignmentOptions.signalRangeEV` and `.crop`.
// The kit's other options (calibrate, subpixel, interpolation points) stay at its defaults: the room offers no row for them.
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

    package func kitOptions(for low: LowLossSpectrumImage) -> ZeroLossAlignmentOptions {
        kitOptions(axisLowEV: low.energyOffsetEV, axisHighEV: low.energyOffsetEV + low.energyScaleEV * Double(low.channels - 1))
    }
}

/// What the kit's alignment does not say of itself, found in the same pass.
package nonisolated struct EELSAlignNotes: Equatable, Sendable {
    /// The pixels left as they are: no counts in the Signal range, so no zero-loss peak to align.
    package var emptyPixels = 0
    /// Crop cut channels inside the zero-loss peak, which takes counts from I₀ at every pixel.
    package var cropCutsThePeak = false
    /// The subpixel pass ran after the coarse one.
    package var subpixel = true

    package init(emptyPixels: Int = 0, cropCutsThePeak: Bool = false, subpixel: Bool = true) {
        self.emptyPixels = emptyPixels; self.cropCutsThePeak = cropCutsThePeak; self.subpixel = subpixel
    }

    /// "2 px without counts in the Signal range not aligned"; nil with none.
    package var emptyWords: String? { emptyPixels > 0 ? "\(emptyPixels) px without counts in the Signal range not aligned" : nil }

    package var warning: String? {
        cropCutsThePeak ? "Crop cut into the zero-loss peak, so t/λ comes out too high: turn Crop off and run again." : nil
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

    /// Whether the first pixel can be what the subpixel pass compares every other pixel with: one of noise, or of nothing, moves them all
    /// by a chance amount. A peak of less than a hundredth of the median pixel's is noise beside it.
    package static func firstPixelHasAPeak(_ peaks: [Double]) -> Bool {
        let counted = peaks.filter { $0 > 0 }.sorted()
        guard let first = peaks.first, !counted.isEmpty else { return false }
        return first >= counted[counted.count / 2] / 100
    }

    /// Whether the aligned axis starts inside the zero-loss peak because Crop cut the channels before: at or past the peak's place, 0 eV, or
    /// where the map's summed counts are more than a twentieth of the highest up to 5 eV. The aligned axis has its zero at the peak, so the
    /// Signal range, typed for the file's own axis, says nothing here.
    package static func cropCutsThePeak(_ result: ZeroLossAlignment, options: ZeroLossAlignmentOptions) -> Bool {
        guard options.crop, options.calibrate, result.keptChannels.lowerBound > 0 else { return false }
        let low = result.aligned, n = low.channels
        if low.energyOffsetEV >= 0 { return true }
        let end = channels(of: low, in: low.energyOffsetEV...5).upperBound
        var sums = [Double](repeating: 0, count: end)
        for p in 0..<low.pixelCount {
            low.storedCounts.withRow(start: p * n, count: end) { row in for k in 0..<end { sums[k] += row[k] } }
        }
        guard let first = sums.first, let highest = sums.max(), highest > 0 else { return false }
        return first > highest / 20
    }

    /// The channels of HyperSpy's `isig[a:b]` (each bound to its nearest channel, halfway to the lower one from 0 eV on and to the upper one
    /// below; the end exclusive); the whole axis without a window on it.
    private static func channels(of low: LowLossSpectrumImage, in range: ClosedRange<Double>?) -> Range<Int> {
        guard let range else { return 0..<low.channels }
        func channel(_ energy: Double) -> Int {
            let at = (energy - low.energyOffsetEV) / low.energyScaleEV
            return Int(min(max(energy >= 0 ? (at - 0.5).rounded(.up) : (at + 0.5).rounded(.down), 0), Double(low.channels)))
        }
        let lower = channel(range.lowerBound), upper = channel(range.upperBound)
        return lower < upper ? lower..<upper : 0..<low.channels
    }
}
