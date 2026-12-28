//
//  DriftSum.swift
//  Role: a series of frames of one place added up after the drift between them is taken out. `measure` finds each frame's shift, `sum`
//        adds the shifted frames. Frames are read one at a time through `FrameSeries` and let go, so a series of any length needs the
//        memory of a few frames, not of the series.
//
//  THE SHIFT is ImagoKit's `PhaseCorrelation.register` (scikit-image's `phase_cross_correlation`) with the settings HyperSpy's
//  `estimate_shift2D` uses where they matter: the plain cross-correlation, not the phase one, of frames multiplied by a Hann window.
//  In place of HyperSpy's 3 × 3 median and Sobel filters the frames lose their bad pixels, are smoothed with a Gaussian of 2 px and
//  lose their mean.
//  WHY: on planted series (256² frames of particles, a lattice and an amorphous film, 16 frames, known drift) at one count a pixel,
//  HyperSpy's own filters misplace 14 or 15 of the 15 moved frames; this misplaces none of the particles' and the film's and at most 1 of the
//  lattice's. At 20 counts a pixel it misplaces none. `docs/parity.md` has the table.
//
//  BAD PIXELS stay where they are while the specimen moves, and one hot pixel can outweigh the image: the camera's, found in nine frames of the
//  series, and single spikes are compared as the median around them (`OutlierPixels`). The sum adds them as they are.
//
//  TWO PASSES. The first registers each frame against the first frame, or against the one before it. The second (`refines`) registers
//  each frame against the mean of all the OTHER frames as the first pass placed them: less noise than one frame has, and the
//  frame's own noise is not in it, so it cannot hold the frame where it is. It corrects the first pass's shift by up to 2 px, and moves
//  the frame elsewhere only where it matches clearly better. When a frame matches nothing (the beam was blanked), both run again
//  without it.
//
//  THE WINDOW PULLS: it stays while the specimen moves under it, so a long drift comes out too short, HyperSpy's too (3 % on small
//  frames). Each registration is therefore done twice, the second time on the frame already moved (`Measured.follow`).
//
//  DOUBTS. A frame's match is the correlation (Pearson) of the shifted, smoothed frame with that mean. A frame is doubted when the
//  match is no better than noise gives (`noiseSigmas` standard deviations of the correlation of smoothed white noise), when it is under
//  half of the frames' median match, when the frame matches better where it was, or when it alone jumps away and the next one is back.
//  WHAT IT CANNOT SEE: a periodic lattice shifted by a whole period matches as well as the right place does, and when most
//  frames are misplaced (a drift of about half the frame against `first`) a poor match is the usual one. `Reference.previous` helps when each
//  step is under half a period and the frames are not noisy; at low dose its small errors add up and `first` is the better one.
//
//  A frame longer than `measuringSide` is measured on block means, to a tenth of a pixel of the frame all the same.
//
//  THE SUM. Whole pixels (HyperSpy's default): every pixel of the sum is a sum of counts, none interpolated. Part pixels: linear between
//  pixels (`ndimage.shift(order=1)`, HyperSpy's default interpolation), which smooths the noise a little. Common area (HyperSpy's
//  `crop=True`): the pixels every frame covers. Whole area: every pixel of the first frame added, each the mean of the frames that
//  cover it, times the number of frames for a sum.
//

import Foundation
import ImagoAlignment
import ImagoCore
import ImagoFilters
import TEMBase

/// The frames of a series, read one at a time.
package nonisolated struct FrameSeries: Sendable {
    package let count: Int
    package let width: Int
    package let height: Int
    package let frame: @Sendable (Int) throws -> CalibratedImage

    package init(count: Int, width: Int, height: Int, frame: @escaping @Sendable (Int) throws -> CalibratedImage) {
        self.count = count
        self.width = width
        self.height = height
        self.frame = frame
    }

    package init(_ stack: ImageStackSource) {
        self.init(count: stack.frameCount, width: stack.width, height: stack.height) { try stack.frame($0) }
    }

    /// Frame `index`, refused when it is not of the series' size.
    func read(_ index: Int) throws -> CalibratedImage {
        try Task.checkCancellation()
        let image = try frame(index)
        guard image.width == width, image.height == height else { throw DriftSum.Refusal.frameSize(frame: index + 1) }
        return image
    }
}

package nonisolated enum DriftSum {
    /// What the first pass registers a frame against.
    package enum Reference: String, Sendable, Codable, CaseIterable {
        /// The first frame of the series.
        case first
        /// The frame before it; the shifts add up. For a specimen that changes, and for a lattice that drifts by more than a period in
        /// all, both with frames that are not noisy.
        case previous
    }

    /// How the measured shifts are found. Other settings need a new measurement.
    package struct MeasureSettings: Sendable, Equatable, Codable {
        package var reference = Reference.first
        /// Whether each frame is registered a second time, against the mean of the others.
        package var refines = true
        /// The Gaussian the frames are smoothed with before they are compared, in pixels of the frame; 0 for none.
        package var smoothing = 2.0

        package init(reference: Reference = .first, refines: Bool = true, smoothing: Double = 2) {
            self.reference = reference
            self.refines = refines
            self.smoothing = smoothing
        }
    }

    /// How the shifted frames are added. Other settings need a new sum only.
    package struct SumSettings: Sendable, Equatable, Codable {
        package enum Step: String, Sendable, Codable, CaseIterable { case wholePixels, partPixels }
        package enum Area: String, Sendable, Codable, CaseIterable { case common, whole }
        package enum Value: String, Sendable, Codable, CaseIterable { case sum, mean }

        package var step = Step.wholePixels
        package var area = Area.common
        package var value = Value.sum
        /// Frames left out of the sum, from 0. They keep their measured shifts.
        package var leftOut: Set<Int> = []

        package init(step: Step = .wholePixels, area: Area = .common, value: Value = .sum, leftOut: Set<Int> = []) {
            self.step = step
            self.area = area
            self.value = value
            self.leftOut = leftOut
        }
    }

    /// Why a frame's shift is doubted.
    package enum Doubt: String, Sendable, Codable {
        /// It matches the other frames no better than noise would. Its place is not measured: it is put with the last
        /// frame before it that has one, or the first that has one, and left as found when none has.
        case noMatch
        /// It matches the other frames less than half as well as the frames usually do.
        case weakMatch
        /// It matches the other frames better without the shift.
        case betterUnmoved
        /// It jumps away from the frame before it, and the frame after it is back.
        case jumpsOut
    }

    /// One frame's measured shift.
    package struct Frame: Sendable, Equatable {
        /// From 0.
        package let index: Int
        /// The shift that puts the frame onto the first one, in pixels: the specimen moved by its negative.
        package let shift: PixelShift
        /// The correlation of the shifted frame with the mean of the others, −1 to 1; nil for a series of one frame.
        package let match: Double?
        package let doubt: Doubt?

        package init(index: Int, shift: PixelShift, match: Double?, doubt: Doubt?) {
            self.index = index
            self.shift = shift
            self.match = match
            self.doubt = doubt
        }

        /// Where the specimen went since the first frame, in pixels: right and down are positive.
        package var drift: (x: Double, y: Double) { (0 - shift.column, 0 - shift.row) }
        /// How far, in pixels.
        package var distance: Double { (shift.row * shift.row + shift.column * shift.column).squareRoot() }
    }

    package struct Measurement: Sendable, Equatable {
        package let settings: MeasureSettings
        /// The side of the blocks the frames were averaged in before they were compared; 1 for none.
        package let block: Int
        package let frames: [Frame]

        package init(settings: MeasureSettings, block: Int = 1, frames: [Frame]) {
            self.settings = settings
            self.block = block
            self.frames = frames
        }

        package var doubted: [Frame] { frames.filter { $0.doubt != nil } }
        /// The farthest any frame lies from the first, in pixels.
        package var largestDrift: Double { frames.map(\.distance).max() ?? 0 }
    }

    /// The summed image and what it is made of.
    package struct Result: Sendable, Equatable {
        package let image: CalibratedImage
        package let settings: SumSettings
        /// The shifts it was made with.
        package let measurement: Measurement
        /// The part of the first frame added that the image shows.
        package let area: PixelCrop
        /// The frames added, from 0.
        package let framesAdded: [Int]
    }

    package enum Refusal: Error, Equatable, LocalizedError {
        case tooFewFrames
        case tooSmall
        case smoothing
        case frameSize(frame: Int)
        case noCommonArea
        case notMeasured

        package var errorDescription: String? {
            switch self {
            case .tooFewFrames: "A sum needs at least two frames."
            case .tooSmall: "The frames are too small to follow a drift in: they need at least \(DriftSum.smallestSide) px a side."
            case .smoothing: "The smoothing must be from 0 to \(Int(DriftSum.largestSmoothing)) px."
            case .frameSize(let frame): "Frame \(frame) has another size than the series."
            case .noCommonArea:
                "The frames drifted so far apart that no part is in all of them. Leave out the frames farthest away, or sum the whole area."
            case .notMeasured: "The drift was measured on another series. Measure it again."
            }
        }
    }

    package static let smallestSide = 16
    package static let largestSmoothing = 20.0
    /// A frame with a longer side is measured on block means of 2 × 2, 4 × 4, ... pixels that bring it to this.
    package static let measuringSide = 2048
    /// A match below this many standard deviations of noise's own is none: noise's best place among a frame's shifts reaches 4 to 5.
    /// On Fisher's scale (atanh), on which a correlation's deviation does not shrink towards 1: a frame with room for few independent values
    /// must match closely, but can.
    static let noiseSigmas = 6.0
    /// How far the second pass corrects a shift of the first, in the pixels compared.
    static let largestCorrection = 2.0
    /// How much better, in the same measure, a frame must match at another place than near its first shift to be put there.
    static let betterSigmas = 0.5

    // MARK: - Measuring

    /// Every frame's shift onto the first frame that is not lost. `progress` is told the fraction done after each frame read, and goes back once
    /// when a frame is lost and the passes run again; a cancelled task stops between two frames.
    package static func measure(_ series: FrameSeries, settings: MeasureSettings = MeasureSettings(),
                                progress: @Sendable (Double) -> Void = { _ in }) throws -> Measurement {
        guard series.count >= 2 else { throw Refusal.tooFewFrames }
        guard min(series.width, series.height) >= smallestSide else { throw Refusal.tooSmall }
        guard settings.smoothing.isFinite, (0...largestSmoothing).contains(settings.smoothing) else { throw Refusal.smoothing }
        var block = 1
        while max(series.width, series.height) / block > measuringSide, min(series.width, series.height) / (2 * block) >= smallestSide { block *= 2 }
        // The camera's bad pixels, from the first frame and up to eight more over the length of the series.
        let looked = min(series.count, BadPixels.frames), reads = Double(looked + 2 * series.count)
        var badPixels = BadPixels(width: series.width, height: series.height)
        for n in 0..<looked {
            let k = n * (series.count - 1) / (looked - 1)
            badPixels.add(Measured.finite(try series.read(k)), index: k)
            progress(Double(n + 1) / reads)
        }
        let bad = try badPixels.found { Measured.finite(try series.read($0)) }
        let measured = Measured(width: series.width / block, height: series.height / block, block: block,
                                sigma: settings.smoothing / Double(block), bad: bad)
        let window = try measured.window()

        typealias Match = (shifted: Double, unmoved: Double, noise: Double)
        // Both passes over the frames that are not `lost`; the lost ones are registered once the others are placed, with one pass too.
        func passes(without lost: [Bool]) throws -> (shifts: [PixelShift], matches: [Match]) {
            // First pass: each frame against the first or the one before, added up where it lands. A flat frame (the beam was blanked) has no
            // place: it stays with the frame before it, and is no reference for the others.
            var shifts: [PixelShift] = [], reference: [Float]?
            var total = ShiftedTotal(width: measured.width, height: measured.height)
            for k in 0..<series.count {
                var shift = shifts.last ?? .zero
                if !lost[k] {
                    let frame = try measured.filtered(series.read(k))
                    if !Measured.isFlat(frame) {
                        if let reference {
                            let step = try measured.follow(reference, frame, window)
                            if settings.reference == .first { shift = .zero }
                            shift = PixelShift(row: shift.row + step.row, column: shift.column + step.column)
                        }
                        if reference == nil || settings.reference == .previous { reference = frame }
                    }
                    total.add(frame, by: shift, sign: 1)
                }
                shifts.append(shift)
                progress(Double(looked + k + 1) / reads)
            }

            // Second pass: each frame against the mean of the others.
            var matches: [Match] = []
            for k in 0..<series.count {
                let frame = try measured.filtered(series.read(k)), placed = shifts[k]
                if !lost[k] { total.add(frame, by: placed, sign: -1) }
                let others = total.mean()
                if !lost[k] { total.add(frame, by: placed, sign: 1) }
                var match = measured.match(frame, by: placed, with: others)
                if settings.refines || lost[k] {
                    let near = try measured.remainder(others.image, frame, after: placed, within: largestCorrection) ?? placed
                    (shifts[k], match) = (near, measured.match(frame, by: near, with: others))
                    // Another place only when the frame matches clearly better there: on a lattice every period matches alike.
                    let other = try measured.follow(others.image, frame, window), there = measured.match(frame, by: other, with: others)
                    if there.shifted > match.shifted + betterSigmas * match.noise || !match.shifted.isFinite && there.shifted.isFinite {
                        (shifts[k], match) = (other, there)
                    }
                }
                matches.append(match)
                progress(Double(looked + series.count + k + 1) / reads)
            }
            return (shifts, matches)
        }
        func isLost(_ match: Match) -> Bool { !(match.shifted > tanh(noiseSigmas * match.noise)) }
        var (final, matches) = try passes(without: [Bool](repeating: false, count: series.count)), lost = matches.map(isLost)
        // A lost frame (blanked, or nothing but noise) may have been the reference and was in the mean. Once more without it.
        if lost.contains(true), lost.count(where: { !$0 }) >= 2 {
            (final, matches) = try passes(without: lost)
            lost = matches.map(isLost)
        }
        // A frame that stayed where the others were added cannot match better there.
        let moved = final.map { max(abs($0.row), abs($0.column)) >= 1 }
        // The first frame that is not lost is where the shifts count from. A lost one is put with the last frame before it that is not, or with
        // that first one.
        if let first = lost.firstIndex(of: false) {
            var place = final[first]
            for k in final.indices { if lost[k] { final[k] = place } else { place = final[k] } }
        }
        let origin = final[0]
        final = final.map { PixelShift(row: ($0.row - origin.row) * Double(block), column: ($0.column - origin.column) * Double(block)) }
        let found = matches.map(\.shifted).filter(\.isFinite).sorted(), usual = found.isEmpty ? 0 : found[found.count / 2]
        return Measurement(settings: settings, block: block, frames: final.indices.map { k in
            let match = matches[k]
            let doubt: Doubt? = lost[k] ? .noMatch
                : moved[k] && match.shifted <= match.unmoved ? .betterUnmoved
                : match.shifted < usual / 2 ? .weakMatch
                : jumpsOut(k, final, lost: lost) ? .jumpsOut : nil
            return Frame(index: k, shift: final[k], match: match.shifted.isFinite ? match.shifted : nil, doubt: doubt)
        })
    }

    /// Frame `k` alone is away: the steps to it and from it are both long (3 px, and 4 times the median of the other steps) and undo each
    /// other. A stage that jumps and stays is not doubted. Two such frames in a series of about five hide each other. `lost` frames have no
    /// place and are passed over.
    static func jumpsOut(_ k: Int, _ all: [PixelShift], lost: [Bool]) -> Bool {
        guard !lost[k] else { return false }
        let shifts = all.indices.filter { !lost[$0] }.map { all[$0] }, k = lost[..<k].count { !$0 }
        guard k > 0, k < shifts.count - 1 else { return false }
        func distance(_ a: Int, _ b: Int) -> Double {
            let r = shifts[a].row - shifts[b].row, c = shifts[a].column - shifts[b].column
            return (r * r + c * c).squareRoot()
        }
        let steps = (1..<shifts.count).filter { $0 != k && $0 != k + 1 }.map { distance($0, $0 - 1) }.sorted()
        let long = steps.isEmpty ? 3 : max(3, 4 * steps[(steps.count - 1) / 2])
        let there = distance(k, k - 1), back = distance(k + 1, k)
        return there > long && back > long && distance(k + 1, k - 1) < min(there, back) / 2
    }

    // MARK: - Adding

    /// The frames of `series` added at the shifts of `measurement`.
    package static func sum(_ series: FrameSeries, _ measurement: Measurement, settings: SumSettings = SumSettings(),
                            progress: @Sendable (Double) -> Void = { _ in }) throws -> Result {
        guard measurement.frames.count == series.count else { throw Refusal.notMeasured }
        let used = measurement.frames.filter { !settings.leftOut.contains($0.index) }
        guard used.count >= 2 else { throw Refusal.tooFewFrames }
        // The places are the first added frame's: a first frame that is left out has no say in the area.
        let shifts = used.map { frame in
            let shift = PixelShift(row: frame.shift.row - used[0].shift.row, column: frame.shift.column - used[0].shift.column)
            return settings.step == .wholePixels ? shift.rounded : shift
        }
        let whole = PixelCrop(row: 0, col: 0, height: series.height, width: series.width)
        guard let area = settings.area == .whole ? whole : commonArea(of: shifts, height: series.height, width: series.width) else {
            throw Refusal.noCommonArea
        }
        var total = [Double](repeating: 0, count: area.height * area.width)
        // How many frames cover each pixel: every one in the common area.
        var covered = [Int32](repeating: 0, count: settings.area == .whole ? total.count : 0)
        var first: CalibratedImage?
        for (n, frame) in used.enumerated() {
            let image = try series.read(frame.index)
            if first == nil { first = image }
            try add(image, by: shifts[n], in: area, to: &total, covered: &covered)
            progress(Double(n + 1) / Double(used.count))
        }
        guard let first else { throw Refusal.tooFewFrames }
        let count = Double(used.count)
        var pixels = [Float](repeating: 0, count: total.count)
        for i in pixels.indices {
            let mean = total[i] / (covered.isEmpty ? count : Double(covered[i]))
            // A pixel no frame covers holds no value.
            pixels[i] = Float(settings.value == .mean ? mean : covered.isEmpty ? total[i] : mean * count)
        }
        let words = "\(settings.value == .sum ? "sum" : "mean") of \(used.count) frames, drift taken out"
        // The notes of a frame ("frame 1 of 20") are not the sum's.
        let notes = first.notes.filter { !$0.hasPrefix("frame ") } + [words]
        let image = CalibratedImage(width: area.width, height: area.height, stored: .float32(pixels),
                                    x: first.x?.movedOrigin { $0 - Double(area.col) }, y: first.y?.movedOrigin { $0 - Double(area.row) },
                                    fileName: first.fileName, source: words, voltage: first.voltage, notes: notes)
        return Result(image: image, settings: settings, measurement: measurement, area: area, framesAdded: used.map(\.index))
    }

    /// The sum of the frames as they are, over the same area as `result`: what the drift would have blurred, to look at beside it.
    package static func unalignedSum(_ series: FrameSeries, like result: Result, progress: @Sendable (Double) -> Void = { _ in }) throws -> CalibratedImage {
        let still = Measurement(settings: MeasureSettings(), frames: (0..<series.count).map { Frame(index: $0, shift: .zero, match: nil, doubt: nil) })
        let leftOut = Set(0..<series.count).subtracting(result.framesAdded)
        let sum = try sum(series, still, settings: SumSettings(area: .whole, value: result.settings.value, leftOut: leftOut), progress: progress).image
        let area = result.area
        let cut = try ImageEdit.crop(row: area.row, column: area.col, height: area.height, width: area.width).applied(to: sum)
        let words = "\(result.settings.value == .sum ? "sum" : "mean") of \(result.framesAdded.count) frames as recorded"
        return CalibratedImage(width: cut.width, height: cut.height, stored: cut.stored, x: cut.x, y: cut.y, fileName: cut.fileName, source: words,
                               voltage: cut.voltage, notes: cut.notes.dropLast() + [words])
    }

    /// The pixels of the first of the frames that every one of them covers once shifted; nil when there are none.
    static func commonArea(of shifts: [PixelShift], height: Int, width: Int) -> PixelCrop? {
        var rows = 0..<height, columns = 0..<width
        for shift in shifts {
            guard let r = covers(height, shift.row), let c = covers(width, shift.column) else { return nil }
            rows = rows.clamped(to: r)
            columns = columns.clamped(to: c)
        }
        guard !rows.isEmpty, !columns.isEmpty else { return nil }
        return PixelCrop(row: rows.lowerBound, col: columns.lowerBound, height: rows.count, width: columns.count)
    }

    /// The output indices i of an axis of `n` pixels whose source i − shift lies on the axis, [0, n − 1]; nil when there are none.
    static func covers(_ n: Int, _ shift: Double) -> Range<Int>? {
        let low = max(0, shift.rounded(.up)), high = min(Double(n - 1), (Double(n - 1) + shift).rounded(.down))
        return low <= high ? Int(low)..<(Int(high) + 1) : nil
    }

    /// Adds `image` shifted by `shift` to the pixels of `area`, and counts it where it covers them.
    private static func add(_ image: CalibratedImage, by shift: PixelShift, in area: PixelCrop, to total: inout [Double],
                            covered: inout [Int32]) throws {
        guard let r = covers(image.height, shift.row), let c = covers(image.width, shift.column) else { return }
        let rows = r.clamped(to: area.row..<(area.row + area.height)), columns = c.clamped(to: area.col..<(area.col + area.width))
        guard !rows.isEmpty, !columns.isEmpty else { return }
        let source: StoredPixels, down: Int, across: Int
        if shift == shift.rounded {
            (source, down, across) = (image.stored, Int(shift.row), Int(shift.column))
        } else {
            (source, down, across) = (.float32(try ImageShift.shift(image.micrograph, by: shift, order: .linear).pixels), 0, 0)
        }
        for row in rows {
            let target = (row - area.row) * area.width + columns.lowerBound - area.col
            total.withUnsafeMutableBufferPointer { sums in
                source.forEach(from: (row - down) * image.width + columns.lowerBound - across, count: columns.count) { k, v in
                    sums[target + k] += Double(v)
                }
            }
            if !covered.isEmpty { for k in 0..<columns.count { covered[target + k] += 1 } }
        }
    }
}

nonisolated extension PixelShift {
    /// To whole pixels, a half away from zero.
    var rounded: PixelShift { PixelShift(row: row.rounded(), column: column.rounded()) }
}

// MARK: - The frames as they are compared

/// The size and the smoothing the frames of one series are compared at.
private nonisolated struct Measured {
    let width: Int
    let height: Int
    /// The side of the block of the frame's pixels that is one pixel here.
    let block: Int
    /// In these pixels.
    let sigma: Double
    /// The camera's bad pixels, places in the frame.
    let bad: [Int]

    func window() throws -> [Double] {
        let down = try WindowFunction.window1D(.hann, count: height), across = try WindowFunction.window1D(.hann, count: width)
        var out = [Double](repeating: 0, count: width * height)
        for r in 0..<height { for c in 0..<width { out[r * width + c] = down[r] * across[c] } }
        return out
    }

    /// A frame that `filtered` found the same everywhere.
    static func isFlat(_ filtered: [Float]) -> Bool { filtered.allSatisfy { $0 == 0 } }

    /// The frame without its bad pixels, on block means, smoothed, its mean taken off; all 0 when nothing is in it.
    func filtered(_ image: CalibratedImage) throws -> [Float] {
        var pixels = OutlierPixels.replaced(Self.finite(image), bad: bad, width: image.width, height: image.height)
        if block > 1 {
            pixels = try ImageEdit.binned(image.edited(width: image.width, height: image.height, stored: .float32(pixels), x: nil, y: nil),
                                          factor: block, method: .mean).pixels
        }
        if pixels.allSatisfy({ $0 == pixels[0] }) { return [Float](repeating: 0, count: pixels.count) }
        let level = Self.mean(pixels)
        for i in pixels.indices { pixels[i] -= level }
        guard sigma > 0 else { return pixels }
        return try SeparableFilters.gaussianFilter(pixels, rows: height, columns: width, sigma: (row: sigma, column: sigma), mode: .nearest)
    }

    /// The frame's pixels, one that is not a number as the frame's mean.
    static func finite(_ image: CalibratedImage) -> [Float] {
        var pixels = image.pixels
        guard !pixels.allSatisfy(\.isFinite) else { return pixels }
        let mean = mean(pixels)
        for i in pixels.indices where !pixels[i].isFinite { pixels[i] = mean }
        return pixels
    }

    private static func mean(_ pixels: [Float]) -> Float {
        var sum = 0.0, count = 0
        for v in pixels where v.isFinite { sum += Double(v); count += 1 }
        return Float(count > 0 ? sum / Double(count) : 0)
    }

    func windowed(_ pixels: [Float], _ window: [Double]) throws -> Micrograph {
        var out = pixels
        for i in out.indices { out[i] = Float(Double(pixels[i]) * window[i]) }
        return try Micrograph(width: width, height: height, pixels: out)
    }

    /// The shift of `frame` onto `reference`. The window stays where it is while the specimen moves under it, which pulls the correlation's
    /// peak towards no shift: by 3 % on 160 × 128 px particles. So the frame is moved by the shift found and registered once more for what
    /// is left; a remainder too large to be that pull (2 px, or a tenth of the shift) is noise and is not added.
    func follow(_ reference: [Float], _ frame: [Float], _ window: [Double]) throws -> PixelShift {
        let found = try register(windowed(reference, window), windowed(frame, window))
        guard found != .zero else { return found }
        let length = (found.row * found.row + found.column * found.column).squareRoot()
        return try remainder(reference, frame, after: found, within: max(DriftSum.largestCorrection, 0.1 * length)) ?? found
    }

    /// `shift` with what is left of it once the frame is moved by it; nil when that is more than `limit`, or the two hardly overlap. Both
    /// are compared where they overlap, under a window of that size without their means there: the frame's window would weigh one side of
    /// a small overlap more and pull the peak that way.
    func remainder(_ reference: [Float], _ frame: [Float], after shift: PixelShift, within limit: Double) throws -> PixelShift? {
        guard let rows = DriftSum.covers(height, shift.row), let columns = DriftSum.covers(width, shift.column),
              min(rows.count, columns.count) >= DriftSum.smallestSide else { return nil }
        var moved = [Float](repeating: 0, count: frame.count)
        LinearShift(width: width, height: height, shift: shift).forEach(frame) { i, v in moved[i] = Float(v) }
        let down = try WindowFunction.window1D(.hann, count: rows.count), across = try WindowFunction.window1D(.hann, count: columns.count)
        func overlap(_ pixels: [Float]) throws -> Micrograph {
            var sum = 0.0
            for r in rows { for c in columns { sum += Double(pixels[r * width + c]) } }
            let mean = sum / Double(rows.count * columns.count)
            var out = [Float](repeating: 0, count: pixels.count)
            for (j, r) in rows.enumerated() {
                for (i, c) in columns.enumerated() { out[r * width + c] = Float((Double(pixels[r * width + c]) - mean) * down[j] * across[i]) }
            }
            return try Micrograph(width: width, height: height, pixels: out)
        }
        let left = try register(overlap(reference), overlap(moved))
        guard (left.row * left.row + left.column * left.column).squareRoot() <= limit else { return nil }
        return PixelShift(row: shift.row + left.row, column: shift.column + left.column)
    }

    /// To a tenth of a pixel of the frame.
    func register(_ reference: Micrograph, _ moving: Micrograph) throws -> PixelShift {
        try PhaseCorrelation.register(reference: reference, moving: moving, upsampleFactor: 10 * block, normalization: .unnormalized).shift
    }

    /// The correlation of `frame`, shifted and where it was, with the others' mean over the pixels both cover, and the standard deviation
    /// that correlation has between two frames of nothing but noise: smoothing by σ leaves one independent value every 2πσ² pixels.
    func match(_ frame: [Float], by shift: PixelShift, with others: (image: [Float], known: [Bool])) -> (shifted: Double, unmoved: Double, noise: Double) {
        let shifted = correlation(frame, by: shift, with: others), unmoved = correlation(frame, by: .zero, with: others)
        let independent = Double(shifted.count) / max(1, 2 * .pi * sigma * sigma)
        return (shifted.r, unmoved.r, independent > 0 ? 1 / independent.squareRoot() : .infinity)
    }

    private func correlation(_ frame: [Float], by shift: PixelShift, with others: (image: [Float], known: [Bool])) -> (r: Double, count: Int) {
        var n = 0, a = 0.0, b = 0.0, aa = 0.0, bb = 0.0, ab = 0.0
        LinearShift(width: width, height: height, shift: shift).forEach(frame) { i, v in
            guard others.known[i] else { return }
            let u = Double(others.image[i])
            n += 1; a += v; b += u; aa += v * v; bb += u * u; ab += v * u
        }
        guard n > 1 else { return (.nan, n) }
        let count = Double(n)
        return ((ab - a * b / count) / ((aa - a * a / count) * (bb - b * b / count)).squareRoot(), n)
    }
}

/// Frames added at their shifts, so one can be taken out again.
private nonisolated struct ShiftedTotal {
    let width: Int
    let height: Int
    private var sums: [Double]
    private var counts: [Int32]

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        sums = [Double](repeating: 0, count: width * height)
        counts = [Int32](repeating: 0, count: width * height)
    }

    mutating func add(_ frame: [Float], by shift: PixelShift, sign: Int32) {
        let scale = Double(sign)
        LinearShift(width: width, height: height, shift: shift).forEach(frame) { i, v in
            sums[i] += scale * v
            counts[i] += sign
        }
    }

    /// The mean of the frames that cover each pixel, 0 (every frame's own mean) where none does.
    func mean() -> (image: [Float], known: [Bool]) {
        var image = [Float](repeating: 0, count: sums.count), known = [Bool](repeating: false, count: sums.count)
        for i in sums.indices where counts[i] > 0 {
            image[i] = Float(sums[i] / Double(counts[i]))
            known[i] = true
        }
        return (image, known)
    }
}

/// `ndimage.shift(order=1)` visited pixel by pixel, over the pixels the shifted frame covers only.
private nonisolated struct LinearShift {
    let width: Int
    let height: Int
    let shift: PixelShift

    @inline(__always)
    func forEach(_ frame: [Float], _ body: (Int, Double) -> Void) {
        guard let rows = DriftSum.covers(height, shift.row), let columns = DriftSum.covers(width, shift.column) else { return }
        frame.withUnsafeBufferPointer { p in
            for r in rows {
                let y = Double(r) - shift.row, y0 = min(Int(y), height - 1), y1 = min(y0 + 1, height - 1), fy = y - Double(y0)
                for c in columns {
                    let x = Double(c) - shift.column, x0 = min(Int(x), width - 1), x1 = min(x0 + 1, width - 1), fx = x - Double(x0)
                    let top = Double(p[y0 * width + x0]) * (1 - fx) + Double(p[y0 * width + x1]) * fx
                    let bottom = Double(p[y1 * width + x0]) * (1 - fx) + Double(p[y1 * width + x1]) * fx
                    body(r * width + c, top * (1 - fy) + bottom * fy)
                }
            }
        }
    }
}
