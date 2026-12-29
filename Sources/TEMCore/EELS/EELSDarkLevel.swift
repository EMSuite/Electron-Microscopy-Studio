// The counts that lie under a whole low loss: a detector's dark level that was not subtracted, or too much of one. They count into the total
// intensity and into I₀, so t/λ is wrong without a word (#1479). The room measures them before the zero-loss peak, where a spectrum has no
// electrons, and says what they do to t/λ. Nothing is subtracted here: the map takes the counts as they are, as exSpy's `estimate_thickness` does.
import Foundation
import SpectroEELS

package nonisolated struct EELSDarkLevel: Equatable, Sendable {
    /// Counts in each channel of a pixel, the mean over the map; below zero where too much was subtracted.
    package let countsPerChannel: Double
    /// What they add to t/λ, from the pixel at the 5th percentile to the one at the 95th: too high where the sample is thin and, with a level above
    /// zero, less so or too low where it is thick. nil where most pixels have no t/λ because of the level, or would have none without it.
    package let addsToTOverLambda: ClosedRange<Double>?

    package init(countsPerChannel: Double, addsToTOverLambda: ClosedRange<Double>?) {
        self.countsPerChannel = countsPerChannel; self.addsToTOverLambda = addsToTOverLambda
    }

    /// The level of `low`, the cube `map` was made from, when it matters: when it changes t/λ by more than 0.02 and by more than a twentieth, or
    /// takes it away, in a tenth of the pixels. nil otherwise, and where no level can be measured (`plateau`).
    package static func measured(_ low: LowLossSpectrumImage, map: ThicknessMap) -> EELSDarkLevel? {
        guard low.pixelCount == map.pixels.count, low.pixelCount > 0, let sum = plateau(EELSAlignNotes.summed(low)) else { return nil }
        let level = sum / Double(low.pixelCount)
        // Each pixel's t/λ without the level, at the threshold it has: a level moves the sums, not where the spectrum bends.
        var added: [Double] = [], changed = 0, asked = 0
        for pixel in map.pixels {
            guard let i0 = pixel.i0, let stop = pixel.thresholdChannel else { continue }
            let zeroLoss = i0 - Double(stop) * level, total = pixel.iTotal - Double(low.channels) * level
            let without = zeroLoss > 0 && total > 0 ? log(total / zeroLoss) : nil
            guard pixel.tOverLambda != nil || without != nil else { continue }
            asked += 1
            if let with = pixel.tOverLambda, let without {
                added.append(with - without)
                if abs(with - without) > max(0.02, abs(without) / 20) { changed += 1 }
            } else {
                changed += 1
            }
        }
        guard asked > 0, changed * 10 >= asked else { return nil }
        guard added.count * 2 > asked else { return EELSDarkLevel(countsPerChannel: level, addsToTOverLambda: nil) }
        added.sort()
        let lowest = EELSThicknessStats.quantile(sorted: added, 0.05), highest = EELSThicknessStats.quantile(sorted: added, 0.95)
        return EELSDarkLevel(countsPerChannel: level, addsToTOverLambda: lowest...max(lowest, highest))
    }

    /// The height of the flat stretch before the peak of `sums`: the mean over the first half of the channels before the counts rise, when a line
    /// through them is seen to climb (or fall) by less than half of that mean (an eighth, on fewer than eight channels), its error counted. nil with fewer than eight channels before the
    /// rise, with counts lost in their own scatter, and where the climb is the peak's own tail, which more than doubles over that stretch.
    package static func plateau(_ sums: [Double]) -> Double? {
        // Dead channels at the start are no part of the spectrum.
        guard let start = sums.firstIndex(where: { $0 != 0 }), let peak = sums.indices.max(by: { sums[$0] < sums[$1] }), peak > start else { return nil }
        let middle = EELSThicknessStats.quantile(sorted: sums[start..<peak].sorted(), 0.5)
        guard sums[peak] > middle, let rise = sums[start...peak].firstIndex(where: { $0 - middle > (sums[peak] - middle) / 20 }),
              rise - start >= 8 else { return nil }
        let part = sums[start..<(start + (rise - start) / 2)], n = Double(part.count), centre = (n - 1) / 2
        let mean = part.reduce(0, +) / n, spread = n * (n * n - 1) / 12
        let slope = part.enumerated().reduce(0) { $0 + (Double($1.offset) - centre) * ($1.element - mean) } / spread
        let left = part.enumerated().reduce(0) { sum, at in
            let off = at.element - mean - slope * (Double(at.offset) - centre)
            return sum + off * off
        }
        let climbError = (left / (n - 2) / spread).squareRoot() * n
        // A handful of channels tells its own scatter badly: there the line must be flatter still.
        guard abs(slope) * n + climbError < abs(mean) / (part.count < 8 ? 8 : 2) else { return nil }
        return mean
    }

    /// "Before the zero-loss peak each pixel has a count of about 12 in every channel, where there should be none. If that is the detector's dark
    /// level, t/λ comes out 0.31 to 0.35 too high, depending on the pixel: …"
    package func warning(locale: Locale = UnitDisplay.reader) -> String {
        func words(_ value: Double) -> String { EELSRoomFormat.sig(abs(value), 2, locale: locale) }
        let isBelow = countsPerChannel < 0
        let seen = isBelow ? "Before the zero-loss peak the counts of each pixel lie about \(words(countsPerChannel)) below zero in every channel."
            : "Before the zero-loss peak each pixel has a count of about \(words(countsPerChannel)) in every channel, where there should be none."
        let cause = isBelow ? "too much dark level was subtracted" : "that is the detector's dark level"
        return "\(seen) If \(cause), \(effect(words)): correct it in the file and open it again."
    }

    private func effect(_ words: (Double) -> String) -> String {
        guard let adds = addsToTOverLambda else { return "t/λ says nothing about the thickness" }
        // An end under 0.02 is none: it does not turn "too high" into "too low".
        let low = abs(adds.lowerBound) < 0.02 ? 0 : adds.lowerBound, high = abs(adds.upperBound) < 0.02 ? 0 : adds.upperBound
        if low < 0, high > 0 { return "t/λ comes out up to \(words(high)) too high and up to \(words(low)) too low, depending on the pixel" }
        let side = high > 0 ? "high" : "low", small = high > 0 ? low : high, large = high > 0 ? high : low
        if small == 0 { return "t/λ comes out up to \(words(large)) too \(side)" }
        if words(small) == words(large) { return "t/λ comes out about \(words(large)) too \(side)" }
        return "t/λ comes out \(words(small)) to \(words(large)) too \(side), depending on the pixel"
    }
}
