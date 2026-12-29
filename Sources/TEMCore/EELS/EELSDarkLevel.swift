// The counts that lie under a whole low loss: a detector's dark level that was not subtracted, or subtracted twice. They count into the total
// intensity and into I₀, so t/λ is wrong without a word (#1479). The room measures them before the zero-loss peak, where a spectrum has no
// electrons, and says what they do to t/λ. Nothing is subtracted here: exSpy's `estimate_thickness` takes the counts as they are, and so does the map.
import Foundation
import SpectroEELS

package nonisolated struct EELSDarkLevel: Equatable, Sendable {
    /// Counts in each channel of a pixel, the mean over the map; below zero where too much was subtracted.
    package let countsPerChannel: Double
    /// By how much they raise t/λ, the median over the map's pixels; nil where they are most of what the zero-loss sum holds.
    package let addsToTOverLambda: Double?

    package init(countsPerChannel: Double, addsToTOverLambda: Double?) {
        self.countsPerChannel = countsPerChannel; self.addsToTOverLambda = addsToTOverLambda
    }

    /// The level of `low`, the cube `map` was made from, when it changes t/λ by more than 0.02 and by more than a twentieth; nil otherwise, and
    /// where the axis starts too close to the peak to see one.
    package static func measured(_ low: LowLossSpectrumImage, map: ThicknessMap) -> EELSDarkLevel? {
        guard low.pixelCount == map.pixels.count, low.pixelCount > 0, let sum = plateau(EELSAlignNotes.summed(low)) else { return nil }
        let level = sum / Double(low.pixelCount)
        // Each pixel's t/λ without the level, at the threshold it has: a level moves the sums, not where the spectrum bends.
        var without: [Double] = [], added: [Double] = []
        for pixel in map.pixels {
            guard let t = pixel.tOverLambda, let i0 = pixel.i0, let stop = pixel.thresholdChannel else { continue }
            let zeroLoss = i0 - Double(stop) * level, total = pixel.iTotal - Double(low.channels) * level
            if zeroLoss > 0, total > 0 {
                let rest = log(total / zeroLoss)
                without.append(rest); added.append(t - rest)
            } else {
                without.append(0); added.append(.infinity)
            }
        }
        guard !added.isEmpty else { return nil }
        let shift = median(added)
        guard shift.isFinite else { return EELSDarkLevel(countsPerChannel: level, addsToTOverLambda: nil) }
        guard abs(shift) > max(0.02, abs(median(without)) / 20) else { return nil }
        return EELSDarkLevel(countsPerChannel: level, addsToTOverLambda: shift)
    }

    /// The height of the flat stretch before the peak of `sums`: the first half of the channels before the counts rise, when they are level and stand
    /// clear of their own scatter. nil where there are fewer than eight channels before the rise, and where the counts climb towards the peak: that
    /// is the peak's own tail.
    package static func plateau(_ sums: [Double]) -> Double? {
        guard let highest = sums.indices.max(by: { sums[$0] < sums[$1] }), let lowest = sums[...highest].min(), sums[highest] > lowest else { return nil }
        let rise = sums[...highest].firstIndex { $0 - lowest > (sums[highest] - lowest) / 20 } ?? highest
        let quarter = rise / 4
        guard rise >= 8 else { return nil }
        func meanAndSpread(_ part: ArraySlice<Double>) -> (mean: Double, error: Double) {
            let mean = part.reduce(0, +) / Double(part.count)
            let variance = part.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(max(part.count - 1, 1))
            return (mean, (variance / Double(part.count)).squareRoot())
        }
        let far = meanAndSpread(sums[0..<quarter]), near = meanAndSpread(sums[quarter..<(2 * quarter)])
        let level = (far.mean + near.mean) / 2, error = (far.error * far.error + near.error * near.error).squareRoot()
        // Few channels tell their scatter badly, so there the level must stand clearer of it. `error` is the difference's, twice the mean's.
        guard abs(level) > (quarter < 4 ? 10 : 5) * error / 2, abs(near.mean - far.mean) <= abs(level) / 5 + 3 * error else { return nil }
        return level
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted(), n = sorted.count
        return n % 2 == 1 ? sorted[n / 2] : (sorted[n / 2 - 1] + sorted[n / 2]) / 2
    }

    /// "Before the zero-loss peak every channel holds a count of about 12, where there should be none. If that is the detector's dark level, t/λ comes
    /// out about 0.35 too high: …"
    package func warning(locale: Locale = UnitDisplay.reader) -> String {
        func about(_ value: Double) -> String { "about " + EELSRoomFormat.sig(abs(value), 2, locale: locale) }
        let isBelow = countsPerChannel < 0
        let seen = isBelow ? "Before the zero-loss peak the counts lie \(about(countsPerChannel)) below zero in every channel."
            : "Before the zero-loss peak every channel holds a count of \(about(countsPerChannel)), where there should be none."
        let cause = isBelow ? "too much dark level was subtracted" : "that is the detector's dark level"
        let effect = addsToTOverLambda.map { "\(about($0)) too \($0 > 0 ? "high" : "low")" } ?? "far too high"
        return "\(seen) If \(cause), t/λ comes out \(effect): correct it in the file and open it again."
    }
}
