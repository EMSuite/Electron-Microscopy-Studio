//
//  ImagePresentation.swift
//  Role: the one owner of how one open file is drawn — the display-normalised pixels the canvas uploads, the
//        colormap, the contrast window, the gamma and whether the scale bar shows. Never a scientific number:
//        nothing here is measured, exported or saved, and no measurement reads the canvas (the measuring tools read the image's own
//        pixels). The intensity histogram the Display section draws is computed once with the canvas, off the main
//        actor, from the RAW pixels (`IntensityHistogram`; ImagoKit ImagoCore with an app default-bins extension; gated against numpy).
//        A diffraction pattern's canvas is the file's own pixels (`CanvasPixels.pattern`); its log display is the view's shader
//        transfer (`MetalImageView.DisplayTransfer.log`, macEM#580), with no log copy of the pixels, and its range and its
//        histogram are of the log values drawn.
//

import ShellMetal
import Foundation
import Observation
import ImagoCore
import TEMCore

/// What the canvas uploads: the image normalised to [0, 1] over its finite range, with non-finite pixels at
/// `FloatImage.invalidDisplayValue` (drawn as the masked colour). Built off the main actor at open.
///
/// A canvas of raw pixels (`make`) keeps the raw values themselves, shared with the image (no copy), and the view normalises
/// them on upload (`MetalImageView.PixelScale.raw`): a full-size normalised copy beside them cost 1.5 GB for a 19433 × 19320
/// SEM TIFF (macTEM#562). Draw it with `values` and `scale`; read one display value with `normalizedValue(at:)`. `normalized`
/// builds the whole normalised array, a full-size copy for a raw canvas: only for a one-off (an export), never in a view's body.
package nonisolated struct CanvasPixels: Sendable, Equatable {
    package let width: Int
    package let height: Int
    /// The pixels the view draws, as `scale` says: display values in [0, 1] (masked < 0), or the raw values over `rawRange`.
    /// Empty when `native` holds them.
    package let values: [Float]
    /// The raw pixels of an 8- or 16-bit image at their own bit depth, shared with the image (#566): drawn in place of `values`
    /// (`metalNative`), one or two bytes a pixel in the app and on the GPU. nil for every other canvas.
    package let native: StoredPixels?
    package let scale: MetalImageView.PixelScale
    /// How the view maps a raw pixel to a display value: linear over the raw range, or a pattern's log10(1 + max(v, 0)) over
    /// the same of it (`pattern(image:log:)`), drawn in the shader. `.linear` for every canvas but a log pattern's.
    package let transfer: MetalImageView.DisplayTransfer
    /// Changes exactly when the drawn pixels do (`MetalImageView.contentVersion`); the view re-uploads on it.
    package let contentVersion: Int
    /// The finite raw range the display values span (0 maps to its lower bound, 1 to its upper); nil when the image
    /// holds no finite value, and every pixel is drawn masked.
    package let rawRange: ClosedRange<Float>?
    /// The histogram of the image's finite RAW pixels (`IntensityHistogram`: 96 bins over `rawRange`, widened for a
    /// constant image, no bins where numpy refuses the range); nil when none is finite.
    package let histogram: IntensityHistogram?
    /// Display values of about 65 536 pixels, sorted (`DisplayWindow.sortedSample`): what a quantile window is read from. Made with the
    /// canvas, so off the main actor, where a window then costs two look-ups while a stack is scrubbed or a pane is drawn again.
    package private(set) var sample: [Float] = []
    /// How many pixels an 8- or 16-bit image drawn as it is has at each whole number of `rawRange`. The histogram draws any part of the range
    /// from it: around the contrast window where one hot pixel stretches the range, and without the gaps that 256 levels leave between 96
    /// bars. Empty for every other canvas, whose histogram draws a part of the range from `sample`. A display, never a number.
    package private(set) var levelCounts: [UInt32] = []

    /// A canvas of display values already normalised.
    package init(width: Int, height: Int, normalized: [Float], contentVersion: Int, rawRange: ClosedRange<Float>?,
                 histogram: IntensityHistogram? = nil) {
        self.init(width: width, height: height, values: normalized, scale: .normalized, contentVersion: contentVersion,
                  rawRange: rawRange, histogram: histogram)
        sample = sortedSample()
    }

    private init(width: Int, height: Int, values: [Float], native: StoredPixels? = nil, scale: MetalImageView.PixelScale,
                 transfer: MetalImageView.DisplayTransfer = .linear, contentVersion: Int, rawRange: ClosedRange<Float>?,
                 histogram: IntensityHistogram?) {
        self.width = width
        self.height = height
        self.values = values
        self.native = native
        self.scale = scale
        self.transfer = transfer
        self.contentVersion = contentVersion
        self.rawRange = rawRange
        self.histogram = histogram
    }

    private func sortedSample() -> [Float] {
        DisplayWindow.sortedSample(count: count, width: width, value: normalizedValue(at:))
    }

    /// This canvas with its sample made.
    private func sampled() -> CanvasPixels {
        var canvas = self
        canvas.sample = sortedSample()
        return canvas
    }

    /// This canvas with its `levelCounts` of the stored `values`, which its `rawRange` spans.
    private func countingLevels(_ values: [some FixedWidthInteger & UnsignedInteger]) -> CanvasPixels {
        guard let rawRange else { return self }
        let low = Int(rawRange.lowerBound)
        var counts = [UInt32](repeating: 0, count: Int(rawRange.upperBound) - low + 1)
        for value in values { counts[Int(value) - low] += 1 }
        var canvas = self
        canvas.levelCounts = counts
        return canvas
    }

    /// The canvas of raw `pixels`: the pixels themselves (shared, not copied), their finite range, the version and the
    /// histogram. Built off the main actor at open (`AppState.canvas(for:)`, the Patterns room's map and pattern).
    package static func make(width: Int, height: Int, pixels: [Float]) -> CanvasPixels {
        // `minMax` answers 0…1 for an image with no finite value; that is not a range the data holds.
        let minMax = FloatImage(width: width, height: height, pixels: pixels).minMax
        let range: ClosedRange<Float>? = pixels.contains(where: \.isFinite) ? minMax.0...minMax.1 : nil
        // The range is a function of the pixels, so the raw pixels' hash versions what is drawn.
        return CanvasPixels(width: width, height: height, values: pixels, scale: .raw(range: range),
                            contentVersion: MetalImageView.contentVersion(of: pixels, width: width, height: height),
                            rawRange: range, histogram: IntensityHistogram.compute(pixels)).sampled()
    }

    /// The canvas of an image: its raw pixels at their own bit depth for an 8- or 16-bit image (`native`; their range, the
    /// histogram of the stored values and a version hashed from their bytes), else `make(width:height:pixels:)` of its Float32
    /// pixels. Off the main actor (`AppState.canvas(for:)`).
    package static func make(image: CalibratedImage) -> CanvasPixels {
        let w = image.width, h = image.height
        switch image.stored {
        case .uint8(let v):
            let range = Float(v.min() ?? 0)...Float(v.max() ?? 0)
            return CanvasPixels(width: w, height: h, values: [], native: image.stored, scale: .raw(range: range),
                                contentVersion: nativeVersion(v, width: w, height: h), rawRange: range,
                                histogram: IntensityHistogram.compute(stored: v)).sampled().countingLevels(v)
        case .uint16(let v):
            let range = Float(v.min() ?? 0)...Float(v.max() ?? 0)
            return CanvasPixels(width: w, height: h, values: [], native: image.stored, scale: .raw(range: range),
                                contentVersion: nativeVersion(v, width: w, height: h), rawRange: range,
                                histogram: IntensityHistogram.compute(stored: v)).sampled().countingLevels(v)
        case .float32(let v):
            return make(width: w, height: h, pixels: v)
        }
    }

    /// The levels of a display canvas: 1…65535 over a value range, 0 masked. Two bytes a pixel in the app and on the GPU.
    package static let displayLevels: ClosedRange<Float> = 1...65_535

    /// A presentation-only canvas of `values` (an FFT spectrum's log power, NaN masked) at 16 bits: each finite value becomes
    /// 1 + round((v − low) / (high − low) · 65534) over the finite range, a non-finite one 0, which the view draws masked (the
    /// shader masks a value below its range). Half the bytes of a Float32 display copy and of its GPU buffer (the 375 MP alite
    /// SEM image's spectrum settled 2.9 GB above the image with both in Float32, macEM#579). A level is 1/65534 of the range,
    /// below what a screen or the eye resolves; `rawRange` and `histogram` stay those of the values themselves, so the
    /// Display section's window and histogram read in the values' own units. Nothing measured reads it.
    package static func displayLevels(_ values: [Float], width: Int, height: Int, contentVersion: Int,
                                      histogram: IntensityHistogram?) -> CanvasPixels {
        var low = Float.infinity, high = -Float.infinity
        for v in values where v.isFinite { low = min(low, v); high = max(high, v) }
        let range: ClosedRange<Float>? = low <= high ? low...high : nil
        let span = range.map { $0.upperBound - $0.lowerBound } ?? 0
        let steps = displayLevels.upperBound - displayLevels.lowerBound
        let levels = [UInt16](unsafeUninitializedCapacity: values.count) { out, count in
            for i in values.indices {
                let v = values[i]
                if !v.isFinite { out[i] = 0; continue }
                out[i] = span > 0 ? UInt16(1 + ((v - low) / span * steps).rounded()) : 1
            }
            count = values.count
        }
        return CanvasPixels(width: width, height: height, values: [], native: .uint16(levels), scale: .raw(range: displayLevels),
                            contentVersion: contentVersion, rawRange: range, histogram: histogram).sampled()
    }

    /// FNV-1a over the stored bytes and the size: changes when the pixels do, as `MetalImageView.contentVersion` does for Float32.
    private static func nativeVersion<T>(_ values: [T], width: Int, height: Int) -> Int {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for v in [UInt64(width), UInt64(height), UInt64(MemoryLayout<T>.size)] { hash = (hash ^ v) &* 0x0000_0100_0000_01b3 }
        values.withUnsafeBytes { bytes in
            for byte in bytes { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        }
        return Int(bitPattern: UInt(truncatingIfNeeded: hash))
    }

    /// The pixels the view takes at their own bit depth (`MetalImageView.nativePixels`), nil unless `native`.
    package var metalNative: MetalImageView.NativePixels? {
        switch native {
        case .uint8(let v): .uint8(v)
        case .uint16(let v): .uint16(v)
        default: nil
        }
    }

    /// Pixels in the canvas.
    package var count: Int { native?.count ?? values.count }

    /// The display value of pixel `index` (row-major): what the view draws there, [0, 1] or the masked sentinel. Value for
    /// value `DisplayNormalization.normalized` for a raw canvas.
    package func normalizedValue(at index: Int) -> Float {
        let v = native?[index] ?? values[index]
        guard case .raw(let range) = scale else { return v }
        // Below the range is masked: a display canvas's 0 (`displayLevels`); a raw image's range is its own minimum.
        guard let range, v.isFinite, v >= range.lowerBound else { return FloatImage.invalidDisplayValue }
        if transfer == .log {
            // ImagoKit's `DisplayNormalization.normalizedLog`, one pixel: log10(1 + max(v, 0)) in Double, rounded to Float32,
            // over the same of the raw range (the log is monotonic, so those are the finite log values' extremes).
            func log(_ x: Float) -> Float { Float(log10(1.0 + Double(max(x, 0)))) }
            let low = log(range.lowerBound), span = log(range.upperBound) - low
            return span > 0 ? (log(v) - low) / span : 0
        }
        let span = range.upperBound - range.lowerBound
        return span > 0 ? (v - range.lowerBound) / span : 0
    }

    /// Every display value, row-major. A raw canvas builds them, a full-size copy: for a one-off only (an export).
    package var normalized: [Float] {
        guard case .raw = scale else { return values }
        return (0..<count).map(normalizedValue(at:))
    }

    /// The sidebar thumbnail: `Thumbnail.make` of the display values, without the full-size copy for a raw canvas (each
    /// box sums the same display values in the same order, so it is the same thumbnail, value for value).
    package func thumbnail(maxSide: Int = Thumbnail.defaultMaxSide) -> Thumbnail? {
        guard case .raw = scale else { return Thumbnail.make(normalized: values, width: width, height: height, maxSide: maxSide) }
        guard width >= 1, height >= 1, maxSide >= 1, count == width * height else { return nil }
        let long = max(width, height)
        if long <= maxSide { return Thumbnail(width: width, height: height, normalized: normalized) }
        func scaled(_ side: Int) -> Int {
            side == long ? maxSide : max(1, Int((Double(side) * Double(maxSide) / Double(long)).rounded()))
        }
        let w = scaled(width), h = scaled(height)
        let invalid = DisplayNormalization.invalidValue
        var colBox = [Int](repeating: 0, count: width)
        var i = 0
        for x in 0..<width {
            while (i + 1) * width / w <= x { i += 1 }
            colBox[x] = i
        }
        var rowBox = [Int](repeating: 0, count: height)
        var j = 0
        for y in 0..<height {
            while (j + 1) * height / h <= y { j += 1 }
            rowBox[y] = j
        }
        var sums = [Double](repeating: 0, count: w * h)
        var counts = [Int32](repeating: 0, count: w * h)
        for y in 0..<height {
            let rowBase = rowBox[y] * w, srcBase = y * width
            for x in 0..<width {
                let v = normalizedValue(at: srcBase + x)
                if v.isFinite && v != invalid {
                    let k = rowBase + colBox[x]
                    sums[k] += Double(v)
                    counts[k] += 1
                }
            }
        }
        var out = [Float](repeating: invalid, count: w * h)
        for k in 0..<(w * h) where counts[k] > 0 { out[k] = Float(sums[k] / Double(counts[k])) }
        return Thumbnail(width: w, height: h, normalized: out)
    }

    /// The canvas of a diffraction pattern: the file's own pixels, shared with the image at their stored depth (`make(image:)`),
    /// never a copy (macEM#580: a log Float32 copy and its texture held 2.5 GB for the 375 MP alite TIFF; GMS takes the log in
    /// the display). Linear, it is the Image room's canvas. Log (a pattern spans decades), the view draws log10(1 + max(I, 0))
    /// in its shader (`transfer`), value for value ImagoKit's `DisplayNormalization.normalizedLog` for a finite pixel (a
    /// non-finite one is drawn masked); the range is then 0…1 and the histogram is of those log values, so the Display
    /// section's handles move what the eye sees. The histogram reads at most `histogramSampleCap` pixels, evenly strided, and
    /// the pattern's two extremes (0 and 1): every pixel of a pattern up to that size. Built off the main actor
    /// (`DiffractionViewState.show`).
    package static func pattern(image: CalibratedImage, log: Bool) -> CanvasPixels {
        let raw = make(image: image)
        guard log else { return raw }
        func logCanvas(histogram: IntensityHistogram?) -> CanvasPixels {
            CanvasPixels(width: raw.width, height: raw.height, values: raw.values, native: raw.native, scale: raw.scale,
                         transfer: .log, contentVersion: raw.contentVersion ^ logVersionSalt,
                         rawRange: raw.rawRange.map { _ in 0...1 }, histogram: histogram)
        }
        return logCanvas(histogram: logCanvas(histogram: nil).logHistogram()).sampled()
    }

    /// The pixels a log pattern's histogram reads at most (4 MB of Float32 for the moment it is built).
    package static let histogramSampleCap = 1 << 20

    /// Mixed into a log canvas's version: the same pixels drawn log are another picture, and the view uploads again.
    private static let logVersionSalt = 0x6c6f_675f_7472_616e

    /// The histogram of the display values (`normalizedValue(at:)`) of every pixel, or of `histogramSampleCap` of them evenly
    /// strided with the extremes 0 and 1 beside them.
    private func logHistogram() -> IntensityHistogram? {
        let stride = max(1, (count + Self.histogramSampleCap - 1) / Self.histogramSampleCap)
        var sample: [Float] = []
        sample.reserveCapacity(count / stride + 3)
        var i = 0
        while i < count {
            let v = normalizedValue(at: i)
            if v != FloatImage.invalidDisplayValue { sample.append(v) }
            i += stride
        }
        if stride > 1, rawRange != nil { sample += [0, 1] }
        return IntensityHistogram.compute(sample)
    }
}

/// The contrast window the shader takes: fractions of the canvas's raw range, since the canvas is normalised over it.
package nonisolated enum DisplayWindow {
    /// `low…high` (raw values; nil is the full range) as fractions of `rawRange`, low < high. The fractions are not held to 0…1
    /// (#1218): a window pinned on another frame of a stack may lie beside this frame's range or reach past it, and the frame is then
    /// drawn on that window (dark, bright or flat, as it is), never stretched over its own range. The shader clamps the value it
    /// draws. An empty or inverted window, or no finite range (every pixel masked), is the full range.
    package static func fractions(low: Float?, high: Float?, rawRange: ClosedRange<Float>?) -> (low: Float, high: Float) {
        guard let rawRange, rawRange.upperBound > rawRange.lowerBound else { return (0, 1) }
        let span = rawRange.upperBound - rawRange.lowerBound
        let lo = ((low ?? rawRange.lowerBound) - rawRange.lowerBound) / span
        let hi = ((high ?? rawRange.upperBound) - rawRange.lowerBound) / span
        return lo < hi && lo.isFinite && hi.isFinite ? (lo, hi) : (0, 1)
    }

    /// The `quantiles` (fractions, linear between ranks as numpy's `percentile` does) of the canvas's finite pixels, in raw values: the
    /// default window of a map that opens on its 1st to 99th percentile (control placement §11) and of an image that opens on its 0.5th
    /// to 99.5th. Read from the canvas's `sample` (a display default, never a number). Nil with fewer than two finite pixels or no span: a
    /// mask whose ones are rarer than the quantile.
    package static func quantileWindow(of canvas: CanvasPixels, _ quantiles: ClosedRange<Double>) -> ClosedRange<Float>? {
        let sample = canvas.sample
        guard let raw = canvas.rawRange, raw.upperBound > raw.lowerBound, sample.count >= 2 else { return nil }
        func at(_ q: Double) -> Float {
            let position = min(max(q, 0), 1) * Double(sample.count - 1)
            let below = Int(position.rounded(.down)), above = min(below + 1, sample.count - 1)
            let t = Float(position - Double(below))
            return sample[below] + (sample[above] - sample[below]) * t
        }
        let span = raw.upperBound - raw.lowerBound
        let low = raw.lowerBound + at(quantiles.lowerBound) * span, high = raw.lowerBound + at(quantiles.upperBound) * span
        return low < high ? low...high : nil
    }

    /// The finite display values of about `sampleCap` of `count` pixels, strided through every column (`sampleStride`) and sorted. `value`
    /// answers for one pixel, below 0 for a masked one, which is left out.
    package static func sortedSample(count: Int, width: Int, sampleCap: Int = 1 << 16, value: (Int) -> Float) -> [Float] {
        let stride = sampleStride(count: count, width: width, sampleCap: sampleCap)
        var sample: [Float] = []
        sample.reserveCapacity(count / stride + 1)
        var i = 0
        while i < count {
            let v = value(i)
            if v.isFinite, v >= 0, v <= 1 { sample.append(v) }
            i += stride
        }
        sample.sort()
        return sample
    }

    /// Every how many pixels the sample takes one: `count / sampleCap`, or the next number that shares no factor with the row's width, so
    /// the sample walks through every column. A stride of 256 on rows of 4096 read the same sixteen columns of every row, and a camera's
    /// dark or bright tile border on one of them would have set the contrast of the whole image.
    package static func sampleStride(count: Int, width: Int, sampleCap: Int) -> Int {
        func shareFactor(_ a: Int, _ b: Int) -> Bool {
            var (a, b) = (a, b)
            while b != 0 { (a, b) = (b, a % b) }
            return a > 1
        }
        var stride = max(1, count / max(sampleCap, 2))
        while stride > 1, width > 1, shareFactor(stride, width) { stride += 1 }
        return stride
    }
}

@Observable
package final class ImagePresentation {
    package private(set) var canvas: CanvasPixels?
    /// Gray is the TEM convention; mac4DSTEM's diffraction panes default to viridis.
    package var colormap: ColormapKind = .gray
    /// The contrast window's edges in the image's raw values; nil is the edge of the finite range (every value the file holds is shown).
    /// Where a picture starts is `defaultQuantiles`.
    package var windowLow: Float?
    package var windowHigh: Float?
    /// The display gamma, 0.2–5; 1 is linear.
    package var gamma: Double = 1
    /// Whether the pane draws its scale bar, and where Export Image's scale-bar choice starts. The calibration is never hidden. An open
    /// image's first read (`OpenItem.publish`) sets it by `startsWithScaleBar(notes:)`; after that it is the person's, kept while
    /// the file is cold.
    package var showsScaleBar = true

    /// Whether a file whose reader wrote `notes` opens with the scale bar shown: every file but a render (`TIFFImageReader.Note.render`,
    /// a TIFF of equal red, green and blue read as 8-bit grey). A render is a picture its acquisition software exported, not the
    /// counts: Velox and GMS burn their scale bar into it when the user asks for one at export, and nothing in the file says
    /// whether they did. On the renders of #110 Velox put it bottom left, where macTEM draws its own on screen and in Export Image,
    /// so the two overlapped. On a render the bar therefore starts hidden, and Show Scale Bar brings it back (docs/decisions.md,
    /// 2026-11-11). Display only: no number changes.
    package nonisolated static func startsWithScaleBar(notes: [String]) -> Bool {
        !notes.contains(TIFFImageReader.Note.render) && !notes.contains(PictureImageReader.Note.picture)
    }

    /// What the Display section says under Show Scale Bar on a render (`startsWithScaleBar(notes:)`): why the bar starts hidden.
    package nonisolated static let renderScaleBarNote =
        "A render: any scale bar it shows was drawn into its pixels at export, so \(AppName.display)'s starts hidden."

    /// The window as the shader takes it (`DisplayWindow.fractions`).
    package var displayFractions: (low: Float, high: Float) {
        DisplayWindow.fractions(low: windowLow, high: windowHigh, rawRange: canvas?.rawRange)
    }

    /// Takes `other`'s settings — colormap, contrast window, gamma, scale bar — and none of its pixels: an item that goes cold is drawn as
    /// it was when it is read again. A window that was still the default is not carried over: the next read makes it from the pixels.
    package func keepSettings(of other: ImagePresentation) {
        colormap = other.colormap
        let isAutomatic = other.contrast == .automatic
        windowLow = isAutomatic ? nil : other.windowLow
        windowHigh = isAutomatic ? nil : other.windowHigh
        isPinned = other.isPinned
        asksFullRange = !isAutomatic && (other.asksFullRange || other.contrast == .fullRange)
        defaultQuantiles = other.defaultQuantiles
        gamma = other.gamma
        showsScaleBar = other.showsScaleBar
    }

    /// Pins the window at the one the canvas is drawn on (an edge without a value is the range's own): the window is in raw values, so
    /// the next frame of a stack is drawn on the same scale instead of on its own. Nothing without a finite range.
    package func holdCurrentRange() {
        guard let range = canvas?.rawRange else { return }
        if windowLow == nil { windowLow = range.lowerBound }
        if windowHigh == nil { windowHigh = range.upperBound }
        isPinned = true
    }

    /// The quantiles a picture opens on, as fractions; nil opens on the full range. An image of a detector passes `imageQuantiles`
    /// (`openingQuantiles(url:notes:)`), the SEM scan and property maps 0.01…0.99: a few outliers (a dark speck, a dust spot, one high
    /// KAM) otherwise drew the rest of a mean, IQ, ADP or KAM map white or black (drive 2026-11-08). Display only: no number and no
    /// readout reads the window; a picture exported "as shown" is drawn on it and states it in its metadata.
    package var defaultQuantiles: ClosedRange<Double>?
    /// The default window of the canvas shown; nil without `defaultQuantiles`, or when the quantiles are one value.
    private var defaultWindow: ClosedRange<Float>?
    /// The window was held for every frame (`holdCurrentRange`), so it is the person's also where it equals the default one.
    private var isPinned = false
    /// The person asked for the full range, which stays through a new canvas and under a window held or set by hand after it.
    private var asksFullRange = false

    /// What an image opens on, on the iPad as well (`OpeningContrast`).
    package nonisolated static let imageQuantiles = OpeningContrast.quantiles

    /// The quantiles the file at `url`, whose reader wrote `notes`, opens on. nil, the full range, for a picture whose contrast was
    /// chosen when it was exported (`OpeningContrast.isRendered`) and for an image the app computed (it has no outliers, and its range is a
    /// result). `beside` holds the notes of the measured image that stands in one picture with a computed one (Place Beside): the pair
    /// opens as that image does, since its hot pixels are in the picture and would draw both halves dark.
    package nonisolated static func openingQuantiles(url: URL, notes: [String], beside: [String]? = nil) -> ClosedRange<Double>? {
        if let beside { return OpeningContrast.isRendered(notes: beside) ? nil : imageQuantiles }
        return OpeningContrast.isRendered(notes: notes) || DemoDocuments.isSimulated(url) ? nil : imageQuantiles
    }

    /// The quantiles a picture computed from this one is drawn on (the FFT room's Region, Masked Inverse, ABSF and Wiener): this one's
    /// own, or none once the full range was asked for. A window set by hand is in this picture's values and says nothing about theirs.
    package var derivedQuantiles: ClosedRange<Double>? { drawsEveryValue ? nil : defaultQuantiles }

    /// Whether the person asked for the full range, under a window set by hand after it too. A picture that opens on its full range (a
    /// render, a simulated image) has not been asked for anything: a strain map made of it opens on its own range.
    package var drawsEveryValue: Bool { asksFullRange || contrast == .fullRange }

    /// Where the contrast window comes from: the picture's own default, the whole range because the person asked for it, or the person.
    package nonisolated enum Contrast: String, Sendable { case automatic, fullRange, own }

    package var contrast: Contrast {
        if isPinned { return .own }
        if windowLow == nil, windowHigh == nil, asksFullRange || defaultWindow != nil { return .fullRange }
        return windowLow == defaultWindow?.lowerBound && windowHigh == defaultWindow?.upperBound ? .automatic : .own
    }

    /// Back to the default: the quantile window of a picture that opens on one, else the full range.
    package func resetWindow() {
        isPinned = false
        asksFullRange = false
        windowLow = defaultWindow?.lowerBound
        windowHigh = defaultWindow?.upperBound
    }

    /// Lets go of a window held or set by hand: back to the full range if that was asked for before it, else to the default. The default
    /// and the full range are nobody's hold and stay.
    package func releaseRange() {
        guard contrast == .own else { return }
        if asksFullRange { showFullRange() } else { resetWindow() }
    }

    /// Every value the picture holds, from its lowest to its highest, on this canvas and the next.
    package func showFullRange() {
        isPinned = false
        asksFullRange = true
        windowLow = nil
        windowHigh = nil
    }

    /// The histogram's Reset Range: a window set by hand goes back to the default, and the default opens to the full range, so the link
    /// always does something and the whole range is one click away from an image as it opened.
    package func resetRange() {
        if contrast == .automatic, defaultWindow != nil { showFullRange() } else { resetWindow() }
    }

    /// What `resetRange` does next, for the link's tooltip.
    package var resetRangeHelp: String {
        contrast == .automatic || defaultWindow == nil ? "Show the full range of values" : "Back to Auto, the range without the few extreme pixels"
    }

    package init() {}

    /// Lets go of the canvas; the settings stay. The object may outlive its file (a SwiftUI binding held by a control, as the gamma
    /// slider's, can keep it: measured on the closed 375 MB SEM TIFF, #562), so the pixels must not live as long as it does.
    package func releaseCanvas() {
        canvas = nil
    }

    /// Shows `canvas`. A picture with `defaultQuantiles` gets the new canvas's quantile window while its window is still the default one
    /// (a new map, a new tile, the next frame of a stack); a window the person set, and the full range they asked for, stay.
    package func show(_ canvas: CanvasPixels) {
        let isAutomatic = contrast == .automatic
        self.canvas = canvas
        defaultWindow = defaultQuantiles.flatMap { DisplayWindow.quantileWindow(of: canvas, $0) }
        if isAutomatic { resetWindow() }
    }
}
