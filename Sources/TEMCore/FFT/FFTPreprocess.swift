// What the FFT room does to the transformed pixels before the transform, on ImagoKit: Gaussian smoothing (`SeparableFilters.gaussianFilter`),
// a band-pass (`BandpassFilters.differenceOfGaussians` or `.butterworth`) and a window (`WindowFunction.window2D`, scikit-image's
// `filters.window`) that tapers the region's edges so they stop streaking the spectrum. The filters and the window values are the kit's;
// the product with the pixels is `WindowFunction.apply`.
import Foundation
import ImagoCore
import ImagoFFT
import ImagoFilters

package nonisolated struct FFTPreprocess: Equatable, Sendable {
    package enum Window: String, CaseIterable, Sendable, Identifiable {
        case none, hann, hamming, blackman, tukey
        package var id: String { rawValue }
        package var title: String { rawValue.capitalized }
        /// scikit-image's `filters.window` families; Tukey at SciPy's default taper fraction.
        var type: WindowType? {
            switch self {
            case .none: nil
            case .hann: .hann
            case .hamming: .hamming
            case .blackman: .blackman
            case .tukey: .tukey(alpha: 0.5)
            }
        }
    }

    package enum Smoothing: Equatable, Sendable {
        case none
        /// Gaussian σ in pixels, the same along both axes.
        case gaussian(sigma: Double)
    }

    package enum Bandpass: Equatable, Sendable {
        case none
        /// `difference_of_gaussians` with the high σ at 1.6 × the low one (scikit-image's default).
        case differenceOfGaussians(lowSigma: Double)
        /// `butterworth` at this cutoff frequency ratio (0 to 0.5, exclusive of 0), order 2.
        case butterworth(cutoff: Double, highPass: Bool)
    }

    package var window = Window.none
    package var smoothing = Smoothing.none
    package var bandpass = Bandpass.none

    package init(window: Window = .none, smoothing: Smoothing = .none, bandpass: Bandpass = .none) {
        self.window = window; self.smoothing = smoothing; self.bandpass = bandpass
    }

    package var isNone: Bool { window == .none && smoothing == .none && bandpass == .none }

    /// "Hann window, Gaussian σ 2 px, difference of Gaussians (low σ 3 px)": what the Region view and the footer say.
    package var summary: String {
        var parts: [String] = []
        if case .gaussian(let s) = smoothing { parts.append("Gaussian \u{03C3} \(Self.num(s)) px") }
        switch bandpass {
        case .none: break
        case .differenceOfGaussians(let s): parts.append("difference of Gaussians (low \u{03C3} \(Self.num(s)) px)")
        case .butterworth(let c, let high): parts.append("Butterworth \(high ? "high" : "low")-pass at \(Self.num(c)) \(Self.cutoffUnit)")
        }
        if window != .none { parts.append("\(window.title) window") }
        return parts.isEmpty ? "none" : parts.joined(separator: ", ")
    }

    /// The Butterworth cutoff's unit (#1220): scikit-image's `cutoff_frequency_ratio`, a frequency in cycles per pixel, where 0.5 is
    /// Nyquist. The field read "× Nyquist", which is twice the fraction typed.
    package static let cutoffUnit = "cycles/px"
    package static let cutoffHelp = "The half-power frequency in cycles per pixel, as scikit-image's cutoff_frequency_ratio: 0.5 is Nyquist, 0.25 half of Nyquist."

    private static func num(_ v: Double) -> String { String(format: "%.3g", v) }

    /// The micrograph the transform sees: smoothed, band-passed, then windowed (the order a person reads the list in the inspector).
    package func apply(_ m: Micrograph) throws -> Micrograph {
        if isNone { return m }
        var px = m.pixels
        let rows = m.height, columns = m.width
        if case .gaussian(let sigma) = smoothing, sigma > 0 {
            px = try SeparableFilters.gaussianFilter(px, rows: rows, columns: columns, sigma: (row: sigma, column: sigma))
        }
        switch bandpass {
        case .none: break
        case .differenceOfGaussians(let low):
            px = try BandpassFilters.differenceOfGaussians(px, rows: rows, columns: columns, lowSigma: (row: low, column: low))
        case .butterworth(let cutoff, let highPass):
            px = try BandpassFilters.butterworth(px, rows: rows, columns: columns, cutoffFrequencyRatio: cutoff, highPass: highPass)
        }
        if let type = window.type {
            px = try WindowFunction.apply(type, to: px, rows: rows, columns: columns)
        }
        return try Micrograph(width: columns, height: rows, pixels: px, x: m.x, y: m.y)
    }
}

/// "Find spots" for the d-spacing readout: the spots the image's noise does not explain (`aboveNoise`, ImagoKit's `SpectrumSpots.find`),
/// or as many as asked for of the strongest local maxima of the spectrum's display, off the centre (`find`: ImagoKit's `PeakLocalMax.find`
/// on the log of the power, ranked by how much each stands out as a point, `contrast`), which are noise where the lattice gives fewer.
/// The room measures each with the existing spot estimator.
package nonisolated enum FFTSpotFinder {
    package enum Method: String, CaseIterable, Sendable, Identifiable {
        case noise, strongest
        package var id: String { rawValue }
        package var title: String { self == .noise ? "Above Noise" : "Strongest" }
    }

    /// With `.noise`: how many spots are expected in the transforms of 100 images of noise alone.
    package static let falseSpotsInHundredImages = 1

    package struct Settings: Equatable, Sendable {
        package var method = Method.noise
        /// The least distance between two peaks, in bins.
        package var minDistance = 8
        /// With `.strongest`: a peak must exceed this fraction of the display's range above its minimum (0 to 1), the range taken off the centre (#1184).
        package var thresholdFraction = 0.75
        /// The most spots to put on the spectrum.
        package var count = 6
        /// Peaks within this many bins of the centre are the transform's own bright core, not reflections.
        package var centreExclusion = 6
        package init() {}
    }

    /// One peak the finder kept: its bin, and what speaks for it.
    package struct Found: Equatable, Sendable {
        package let row: Int
        package let column: Int
        /// How far the peak stands out as a point (`contrast`, display units): a sharp reflection does, a broad hump (a non-periodic
        /// feature's low-frequency power) and a streak through the centre (the image edges' transform) do not.
        /// nil with `.noise`.
        package let contrast: Float?
        /// How many spots this strong the noise alone would give in the whole transform; nil with `.strongest`.
        package let falseAlarms: Double?

        package init(row: Int, column: Int, contrast: Float? = nil, falseAlarms: Double? = nil) {
            self.row = row; self.column = column; self.contrast = contrast; self.falseAlarms = falseAlarms
        }
    }

    /// The spots of the transform of `region` that its noise does not explain, the least likely to be noise first. The transform is made here,
    /// of the region less its mean under `window` alone: smoothing and a band-pass change the noise the spots are judged by.
    package static func aboveNoise(_ region: Micrograph, window: FFTPreprocess.Window, settings: Settings) throws -> [Found] {
        let rows = region.height, columns = region.width
        var pixels = region.pixels
        var sum = 0.0, count = 0
        for v in pixels where v.isFinite { sum += Double(v); count += 1 }
        guard count > 0 else { return [] }
        let mean = Float(sum / Double(count))
        for i in pixels.indices { pixels[i] = pixels[i].isFinite ? pixels[i] - mean : 0 }
        var taper: (rows: [Double], columns: [Double])?
        if let type = window.type {
            let values = try WindowFunction.window2D(type, rows: rows, columns: columns)
            pixels = try WindowFunction.apply(window: values, to: pixels)
            // The 2D window is a function of the distance from the centre: along each axis neighbouring bins are as alike as under the
            // root of its squares summed over the other axis.
            var down = [Double](repeating: 0, count: rows), across = [Double](repeating: 0, count: columns)
            for r in 0..<rows { for c in 0..<columns {
                let square = values[r * columns + c] * values[r * columns + c]
                down[r] += square; across[c] += square
            } }
            taper = (down.map { $0.squareRoot() }, across.map { $0.squareRoot() })
        }
        try Task.checkCancellation()
        let power = switch try PowerSpectrum.compute(Micrograph(width: columns, height: rows, pixels: pixels, x: nil, y: nil)).power {
        case .float32(let p): p.map(Double.init)
        case .float64(let p): p
        }
        try Task.checkCancellation()
        return try SpectrumSpots.find(power: power, rows: rows, columns: columns, settings: .init(
            falseAlarmRate: Double(falseSpotsInHundredImages) / 100, spacing: settings.minDistance, excludedRadius: settings.centreExclusion), taper: taper)
            .prefix(max(settings.count, 0)).map { Found(row: $0.row, column: $0.column, falseAlarms: $0.falseAlarms) }
    }

    /// The ring a peak's contrast is taken against, in bins: from `minDistance` to twice it, outside a reflection's own skirt. The
    /// 2.6.0 ring of 3 to 6 bins sat on the skirt of a real micrograph's lattice reflections (about ten bins wide), so they ranked below
    /// single-bin noise maxima (#1184).
    package static func ringRadii(minDistance: Int) -> (inner: Int, outer: Int) {
        let inner = max(minDistance, 3)
        return (inner, 2 * inner)
    }

    /// How far a ring bin may lie off the line through the centre and the peak, in bins, to count as on it: a streak through the centre
    /// (the transform of the image's edges) runs along that line.
    package static let radialLineHalfWidth = 0.5

    /// The peaks as bins of the spectrum, highest contrast first (`Found.contrast`; equal contrasts keep the kit's order, strongest
    /// first). `values` are the display's, row-major `width` x `height`; a spectrum is centrosymmetric, so a peak and its mirror are both
    /// found: only the half-plane with the larger (row, column) is kept. Every peak above the threshold is ranked before the cut to
    /// `count`, so a bright hump cannot crowd out a sharper reflection. The threshold's range is the display's off the centre-exclusion
    /// disk: the masked centre reads as the display's floor and stretched the range down (a 0.75 acted as about 0.5, #1184).
    package static func find(values: [Float], width: Int, height: Int, settings: Settings) throws -> [Found] {
        guard width > 0, height > 0, values.count == width * height else { return [] }
        let centreRow = height / 2, centreColumn = width / 2
        let exclusion2 = settings.centreExclusion * settings.centreExclusion
        var lo = Float.infinity, hi = -Float.infinity
        for r in 0..<height {
            for c in 0..<width {
                let dr = r - centreRow, dc = c - centreColumn
                guard dr * dr + dc * dc > exclusion2 else { continue }
                let v = values[r * width + c]
                guard v.isFinite else { continue }
                lo = min(lo, v); hi = max(hi, v)
            }
        }
        guard lo.isFinite, hi.isFinite, hi > lo else { return [] }
        let clean = values.map { $0.isFinite ? $0 : lo }
        // The centre exclusion and one of each mirror pair (the half-plane dy > 0, or dy == 0 with dx > 0) are the kit's `SpectrumSymmetry`.
        let symmetry = SpectrumSymmetry(centreRow: centreRow, centreColumn: centreColumn, excludedRadius: settings.centreExclusion)
        let peaks = try PeakLocalMax.find(clean, rows: height, columns: width, minDistance: settings.minDistance,
                                          thresholdAbs: Double(lo) + settings.thresholdFraction * Double(hi - lo),
                                          numPeaks: nil, symmetry: symmetry)
        let ring = ringRadii(minDistance: settings.minDistance)
        let found = peaks.map { Found(row: $0.row, column: $0.column,
                                      contrast: contrast(clean, width: width, height: height, row: $0.row, column: $0.column,
                                                         ring: ring, centreExclusion: settings.centreExclusion)) }
        let ranked = found.enumerated().sorted { a, b in
            let (x, y) = (a.element.contrast ?? 0, b.element.contrast ?? 0)
            return x > y || (x == y && a.offset < b.offset)
        }
        return ranked.prefix(max(settings.count, 0)).map(\.element)
    }

    /// The value at (`row`, `column`) less the higher of two medians of the ring around it (`ring`, in bins; bins inside the centre's
    /// `centreExclusion` disk left out): the whole ring's, and that of its bins on the line through the centre and the peak (within
    /// `radialLineHalfWidth`, towards and away from the centre together). A point reflection stands above both; a bin of a streak through
    /// the centre has the streak's own bins on that line, as high as itself.
    /// The lower middle of an even count; 0 when the ring holds no bin inside the spectrum.
    package static func contrast(_ values: [Float], width: Int, height: Int, row: Int, column: Int,
                                 ring: (inner: Int, outer: Int) = ringRadii(minDistance: Settings().minDistance),
                                 centreExclusion: Int = Settings().centreExclusion) -> Float {
        let (inner, outer) = ring
        let centreRow = height / 2, centreColumn = width / 2
        let radial = (row: Double(row - centreRow), column: Double(column - centreColumn))
        let radialLength = (radial.row * radial.row + radial.column * radial.column).squareRoot()
        let exclusion2 = centreExclusion * centreExclusion
        var all: [Float] = [], line: [Float] = []
        for dr in -outer...outer {
            for dc in -outer...outer {
                let d2 = dr * dr + dc * dc
                guard d2 >= inner * inner, d2 <= outer * outer else { continue }
                let r = row + dr, c = column + dc
                guard r >= 0, r < height, c >= 0, c < width else { continue }
                let fr = r - centreRow, fc = c - centreColumn
                guard fr * fr + fc * fc > exclusion2 else { continue }
                let v = values[r * width + c]
                all.append(v)
                if radialLength > 0 {
                    let offLine = abs(Double(dr) * radial.column - Double(dc) * radial.row) / radialLength
                    if offLine <= radialLineHalfWidth { line.append(v) }
                }
            }
        }
        guard !all.isEmpty else { return 0 }
        let background = max(lowerMedian(all), line.isEmpty ? -Float.infinity : lowerMedian(line))
        return values[row * width + column] - background
    }

    private static func lowerMedian(_ values: [Float]) -> Float {
        let sorted = values.sorted()
        return sorted[(sorted.count - 1) / 2]
    }
}
