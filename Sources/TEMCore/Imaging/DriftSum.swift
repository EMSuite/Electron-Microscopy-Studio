//
//  DriftSum.swift
//  Role: a series of frames of one place added up after the drift between them is taken out. `measure` finds each frame's shift, `sum`
//        adds the shifted frames. Frames are read one at a time through `FrameSeries` and let go, so a series of any length needs the
//        memory of a few frames, not of the series.
//
//  THE SHIFT is where a frame matches the others best: the highest correlation over the pixels both cover, looked for around the peaks of
//  the cross-correlation HyperSpy's `estimate_shift2D` takes (ImagoKit's `PhaseCorrelation.register`, scikit-image's
//  `phase_cross_correlation`, of frames multiplied by a Hann window). In place of HyperSpy's 3 × 3 median and Sobel filters the frames lose
//  their bad pixels, are smoothed with a Gaussian of 2 px and lose their mean.
//  WHY: on planted series (256² frames of particles, a lattice and an amorphous film, 16 frames, known drift) HyperSpy's own settings
//  misplace most frames at one count a pixel and fewer; this misplaces none, down to 0.2 counts. `docs/parity.md` has the table.
//
//  BAD PIXELS stay where they are while the specimen moves, and one hot pixel can outweigh the image: the camera's, found in nine frames of the
//  series, and single spikes are compared as the median around them (`OutlierPixels`). The sum adds them as they are.
//
//  THE SEARCH. The peak of a cross-correlation is only a first guess: a window that stays while the specimen moves under it pulls the peak
//  towards no shift, by 3 % for small particles and altogether for one large dark hole, HyperSpy's too. So the place is the one where the two
//  frames correlate best (Pearson, over the pixels both cover, so no window weighs in): climbed to from the last frame's place, and from the
//  peak of the cross-correlation. Another place than the nearest is taken only when it matches clearly better (`betterSigmas`): on a lattice
//  every period matches alike, and the drift goes on where it was.
//
//  TWO PASSES. The first places each frame on the mean of the frames before it, or on the one before it. The second (`refines`) places
//  each frame on the mean of all the OTHERS as the first pass placed them: less noise than one frame has, and the frame's own noise is not
//  in it, so it cannot hold the frame where it is. That mean grows as the frames drift (`Mosaic`), so one that shows nothing of what the first
//  did still lies on those between. When a frame matches nothing (the beam was blanked), both run again without it.
//
//  DOUBTS. A frame's match is the correlation (Pearson) of the shifted, smoothed frame with that mean. A frame is doubted when the
//  match is no better than noise gives (`noiseSigmas` standard deviations of the correlation of smoothed white noise), when it is under
//  half of the frames' median match, or when it alone jumps away and the next one is back.
//  A frame's `spread` is how far it can go before its match falls by the noise's one standard deviation. It is large where only broad
//  contrast (a hole, the edge of a film) or a single straight edge holds the frame, and such a frame's place is `loose`.
//  WHAT IT CANNOT SEE: a periodic lattice that moves by more than half a period between two frames matches one period off as well as at the
//  right place, unless something else in the frame tells the two apart. Light that stands still while the specimen moves (the beam's edge,
//  a strong fall-off) holds the frames where they are when the specimen's contrast is weaker; they are mostly loose then.
//  `Reference.previous` is for a specimen that changes, with frames that are not noisy; at low dose its small errors add up.
//
//  A frame longer than `measuringSide` is measured on block means, and placed to a part of such a block.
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
        /// The mean of the frames before it, as they were placed.
        case earlier
        /// The one frame before it; the shifts add up. For a specimen that changes, with frames that are not noisy.
        case previous
    }

    /// How the measured shifts are found. Other settings need a new measurement.
    package struct MeasureSettings: Sendable, Equatable, Codable {
        package var reference = Reference.earlier
        /// Whether each frame is registered a second time, against the mean of the others.
        package var refines = true
        /// The Gaussian the frames are smoothed with before they are compared, in pixels of the frame; 0 for none.
        package var smoothing = 2.0

        package init(reference: Reference = .earlier, refines: Bool = true, smoothing: Double = 2) {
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
        /// It matches the other frames no better than noise would, or shows too little of what they show. Its place is not measured: it is put with the last
        /// frame before it that has one, or the first that has one, and left as found when none has.
        case noMatch
        /// It matches the other frames less than half as well as the frames usually do.
        case weakMatch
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
        /// How far the frame can go before it matches clearly less, in pixels, the way it is held least. Infinite when nothing holds it.
        package let spread: Double

        package init(index: Int, shift: PixelShift, match: Double?, doubt: Doubt?, spread: Double = 0) {
            self.index = index
            self.shift = shift
            self.match = match
            self.doubt = doubt
            self.spread = spread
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
        /// The frames whose place is known to a few pixels only. Often all of them, so not a doubt about one.
        package var loose: [Frame] { frames.filter { $0.doubt != .noMatch && $0.spread > DriftSum.looseSpread * Double(block) } }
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

        package init(image: CalibratedImage, settings: SumSettings, measurement: Measurement, area: PixelCrop, framesAdded: [Int]) {
            self.image = image
            self.settings = settings
            self.measurement = measurement
            self.area = area
            self.framesAdded = framesAdded
        }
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
    /// How much better, in the same measure, a frame must match at another place than at the one nearest to where it was looked for. At 2 the
    /// best of a noisy lattice's many periods wins now and then, at 6 a lattice's few particles no longer tell its periods apart.
    static let betterSigmas = 4.0
    /// A frame that can go farther than this, in the pixels compared, before it matches clearly less is loose. The planted particles and
    /// lattices, from 0.2 counts a pixel on, mostly stay under 2.4, a film's hole under the beam reaches 3.6 to 8.
    static let looseSpread = 3.0
    /// The part of the frame that must lie on the frames it is compared with.
    static let leastOverlap = 0.25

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

        typealias Match = (r: Double, noise: Double)
        // Both passes over the frames that are not `lost`; the lost ones are looked for once the others are placed, with one pass too.
        func passes(without lost: [Bool]) throws -> (shifts: [PixelShift], spreads: [Double], matches: [Match]) {
            // First pass: each frame against the ones before it, added up where it lands. A flat frame (the beam was blanked) has no place: it
            // stays with the frame before it, and is no reference for the others.
            var shifts: [PixelShift] = [], spreads = [Double](repeating: 0, count: series.count), added = [Bool](repeating: false, count: series.count)
            var others = Mosaic(width: measured.width, height: measured.height), previous: Mosaic?
            for k in 0..<series.count {
                var shift = shifts.last ?? .zero
                if !lost[k] {
                    let frame = try measured.filtered(series.read(k))
                    if !Measured.isFlat(frame) {
                        added[k] = true
                        if let previous {
                            // The step from the frame before starts at none, the place on the frames before at the last frame's.
                            let last = shift, step = try measured.place(frame, on: previous, from: .zero, window)
                            shift = PixelShift(row: last.row + step.shift.row, column: last.column + step.shift.column)
                            spreads[k] = step.spread
                            added[k] = step.found
                        } else if !others.isEmpty {
                            let place = try measured.place(frame, on: others, from: shift, window)
                            (shift, spreads[k], added[k]) = (place.shift, place.spread, place.found)
                        }
                        if added[k] {
                            others.add(frame, by: shift, sign: 1)
                            if settings.reference == .previous {
                                previous = Mosaic(width: measured.width, height: measured.height)
                                previous?.add(frame, by: .zero, sign: 1)
                            }
                        }
                    }
                }
                shifts.append(shift)
                progress(Double(looked + k + 1) / reads)
            }

            // Second pass: each frame against the mean of the others.
            var matches: [Match] = []
            for k in 0..<series.count {
                let frame = try measured.filtered(series.read(k)), placed = shifts[k]
                if added[k] { others.add(frame, by: placed, sign: -1) }
                var match = measured.match(frame, by: placed, with: others)
                if settings.refines || !added[k] {
                    let place = try measured.place(frame, on: others, from: placed, window)
                    (shifts[k], spreads[k]) = (place.shift, place.spread)
                    match = place.found ? measured.match(frame, by: place.shift, with: others) : (.nan, .infinity)
                }
                if added[k] { others.add(frame, by: placed, sign: 1) }
                matches.append(match)
                progress(Double(looked + series.count + k + 1) / reads)
            }
            return (shifts, spreads, matches)
        }
        func isLost(_ match: Match) -> Bool { !(match.r > tanh(noiseSigmas * match.noise)) }
        var (final, spreads, matches) = try passes(without: [Bool](repeating: false, count: series.count)), lost = matches.map(isLost)
        // A lost frame (blanked, or nothing but noise) may have been the reference and was in the mean. Once more without it.
        if lost.contains(true), lost.count(where: { !$0 }) >= 2 {
            (final, spreads, matches) = try passes(without: lost)
            lost = matches.map(isLost)
        }
        // The first frame that is not lost is where the shifts count from. A lost one is put with the last frame before it that is not, or with
        // that first one.
        if let first = lost.firstIndex(of: false) {
            var place = final[first]
            for k in final.indices { if lost[k] { final[k] = place } else { place = final[k] } }
        }
        let origin = final[0]
        final = final.map { PixelShift(row: ($0.row - origin.row) * Double(block), column: ($0.column - origin.column) * Double(block)) }
        let found = matches.map(\.r).filter(\.isFinite).sorted(), usual = found.isEmpty ? 0 : found[found.count / 2]
        return Measurement(settings: settings, block: block, frames: final.indices.map { k in
            let match = matches[k]
            let doubt: Doubt? = lost[k] ? .noMatch
                : match.r < usual / 2 ? .weakMatch
                : jumpsOut(k, final, lost: lost) ? .jumpsOut : nil
            return Frame(index: k, shift: final[k], match: match.r.isFinite ? match.r : nil, doubt: doubt, spread: spreads[k] * Double(block))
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

    /// The shift that puts `frame` where it correlates best with `reference`, looked for from `start` on: the nearest such place, or another
    /// that matches clearly better. And how far from there the match falls by one standard deviation of the noise's. Nil when the match
    /// still rises where too little of the two overlaps, or when they overlap too little at `start`.
    func place(_ frame: [Float], on reference: Mosaic, from start: PixelShift, _ window: [Double]) throws -> (found: Bool, shift: PixelShift, spread: Double) {
        var matches = Matches(frame: frame, reference: reference)
        var best = matches.climb(from: start)
        // The cross-correlation with what lies under the frame at `start`.
        let row = start.row.rounded(), column = start.column.rounded()
        let left = try register(windowed(reference.part(row: Int(row), column: Int(column)), window), windowed(frame, window))
        let other = matches.climb(from: PixelShift(row: row + left.row, column: column + left.column))
        // On Fisher's scale, up to 0.995: closer than that no frame matches that lies between whole pixels.
        func scale(_ match: Double) -> Double { atanh(min(match, 0.995)) }
        if best.match <= -1 || scale(other.match) > scale(best.match) + DriftSum.betterSigmas * noise(independent: matches.overlap(other.row, other.column)) {
            best = other
        }
        guard best.match > -1, let bend = matches.leastBend(best.row, best.column) else { return (false, start, .infinity) }
        let noise = noise(independent: matches.overlap(best.row, best.column))
        return (true, matches.top(best.row, best.column), bend > 0 ? (2 * noise / bend).squareRoot() : .infinity)
    }

    func register(_ reference: Micrograph, _ moving: Micrograph) throws -> PixelShift {
        try PhaseCorrelation.register(reference: reference, moving: moving, normalization: .unnormalized).shift
    }

    /// The correlation of `frame`, shifted, with the others' mean over the pixels both cover, and the standard deviation
    /// that correlation has between two frames of nothing but noise: smoothing by σ leaves one independent value every 2πσ² pixels.
    func match(_ frame: [Float], by shift: PixelShift, with others: Mosaic) -> (r: Double, noise: Double) {
        var sums = PairSums()
        others.forEach(of: frame, at: shift) { i, v in
            guard others.known[i] > 0 else { return }
            let u = Double(others.image[i])
            sums.n += 1; sums.a += v; sums.b += u; sums.aa += v * v; sums.bb += u * u; sums.ab += v * u
        }
        return (sums.correlation, noise(independent: Int(sums.n)))
    }

    private func noise(independent pixels: Int) -> Double {
        let values = Double(pixels) / max(1, 2 * .pi * sigma * sigma)
        return values > 0 ? 1 / values.squareRoot() : .infinity
    }
}

/// Frames laid beside and over each other at their places, as the mean of those that cover each pixel; it grows as they drift, so a frame far
/// from the first still lies on the ones before it. A frame can be taken out again.
private nonisolated struct Mosaic {
    /// It grows to at most this many times a frame's area.
    static let largest = 6
    /// A frame's size.
    let width: Int
    let height: Int
    /// The pixels held, in those of a frame at no shift.
    private(set) var rows: Range<Int>
    private(set) var columns: Range<Int>
    /// The mean, and 1 where a frame covers the pixel; both 0 elsewhere (0 is every frame's own mean).
    private(set) var image: [Float]
    private(set) var known: [Float]
    private var sums: [Double]
    private var counts: [Int32]
    private(set) var isEmpty = true

    init(width: Int, height: Int) {
        (self.width, self.height) = (width, height)
        (rows, columns) = (0..<height, 0..<width)
        image = [Float](repeating: 0, count: width * height)
        known = image
        sums = [Double](repeating: 0, count: width * height)
        counts = [Int32](repeating: 0, count: width * height)
    }

    mutating func add(_ frame: [Float], by shift: PixelShift, sign: Int32) {
        isEmpty = false
        if sign > 0 { grow(toHold: shift) }
        var sums: [Double] = [], counts: [Int32] = [], image: [Float] = [], known: [Float] = []
        swap(&sums, &self.sums)
        swap(&counts, &self.counts)
        swap(&image, &self.image)
        swap(&known, &self.known)
        forEach(of: frame, at: shift) { i, v in
            sums[i] += Double(sign) * v
            counts[i] += sign
            image[i] = counts[i] > 0 ? Float(sums[i] / Double(counts[i])) : 0
            known[i] = counts[i] > 0 ? 1 : 0
        }
        (self.sums, self.counts, self.image, self.known) = (sums, counts, image, known)
    }

    private mutating func grow(toHold shift: PixelShift) {
        let row = Int(shift.row.rounded(.down)), column = Int(shift.column.rounded(.down))
        let newRows = min(rows.lowerBound, row)..<max(rows.upperBound, row + height + 1)
        let newColumns = min(columns.lowerBound, column)..<max(columns.upperBound, column + width + 1)
        guard newRows != rows || newColumns != columns, newRows.count * newColumns.count <= Self.largest * width * height else { return }
        func moved<T>(_ old: [T], _ zero: T) -> [T] {
            var new = [T](repeating: zero, count: newRows.count * newColumns.count)
            for r in rows {
                let from = (r - rows.lowerBound) * columns.count, to = (r - newRows.lowerBound) * newColumns.count + columns.lowerBound - newColumns.lowerBound
                new.replaceSubrange(to..<(to + columns.count), with: old[from..<(from + columns.count)])
            }
            return new
        }
        (image, known, sums, counts) = (moved(image, 0), moved(known, 0), moved(sums, 0), moved(counts, 0))
        (rows, columns) = (newRows, newColumns)
    }

    /// What lies under a frame whose first pixel is at `row` and `column`.
    func part(row: Int, column: Int) -> [Float] {
        var out = [Float](repeating: 0, count: width * height)
        let across = (column..<(column + width)).clamped(to: columns)
        guard !across.isEmpty else { return out }
        for r in (row..<(row + height)).clamped(to: rows) {
            let from = (r - rows.lowerBound) * columns.count + across.lowerBound - columns.lowerBound
            let to = (r - row) * width + across.lowerBound - column
            for i in 0..<across.count { out[to + i] = image[from + i] }
        }
        return out
    }

    /// `ndimage.shift(order=1)` visited pixel by pixel, over the pixels held that the shifted frame covers.
    @inline(__always)
    func forEach(of frame: [Float], at shift: PixelShift, _ body: (Int, Double) -> Void) {
        let row = Int(shift.row.rounded(.down)), column = Int(shift.column.rounded(.down))
        let fy = shift.row - Double(row), fx = shift.column - Double(column)
        // A pixel of the mosaic lies between two of the frame's, which reaches from its first to its last pixel.
        let down = (row + (fy > 0 ? 1 : 0)..<(row + height)).clamped(to: rows), across = (column + (fx > 0 ? 1 : 0)..<(column + width)).clamped(to: columns)
        guard !down.isEmpty, !across.isEmpty else { return }
        frame.withUnsafeBufferPointer { p in
            for r in down {
                let y1 = r - row, y0 = fy > 0 ? y1 - 1 : y1, target = (r - rows.lowerBound) * columns.count - columns.lowerBound
                for c in across {
                    let x1 = c - column, x0 = fx > 0 ? x1 - 1 : x1
                    let top = Double(p[y0 * width + x0]) * fx + Double(p[y0 * width + x1]) * (1 - fx)
                    let bottom = Double(p[y1 * width + x0]) * fx + Double(p[y1 * width + x1]) * (1 - fx)
                    body(target + c, top * fy + bottom * (1 - fy))
                }
            }
        }
    }
}

/// The sums a correlation is made of.
private nonisolated struct PairSums {
    var n = 0.0, a = 0.0, b = 0.0, aa = 0.0, bb = 0.0, ab = 0.0

    var correlation: Double {
        n > 1 ? (ab - a * b / n) / ((aa - a * a / n) * (bb - b * b / n)).squareRoot() : .nan
    }
}

/// The correlation of a frame with a reference over the pixels both cover, at shifts of whole pixels: no value is interpolated, which would
/// smooth the noise and make the places between pixels match better than they do.
private nonisolated struct Matches {
    let frame: [Float]
    let reference: Mosaic
    private var seen: [Int: (r: Double, count: Int)] = [:]

    init(frame: [Float], reference: Mosaic) {
        self.frame = frame
        self.reference = reference
    }

    /// Up the correlation in steps of 1 and 3 px until no step is better. A match of −1 where too little overlaps.
    mutating func climb(from start: PixelShift) -> (match: Double, row: Int, column: Int) {
        let row = Int(start.row.rounded()), column = Int(start.column.rounded())
        var best = (match: at(row, column), row: row, column: column)
        while true {
            let here = best
            for (r, c) in [(-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (1, 1), (-1, 1), (1, -1), (-3, 0), (3, 0), (0, -3), (0, 3)] {
                let there = at(here.row + r, here.column + c)
                if there > best.match { best = (there, here.row + r, here.column + c) }
            }
            if best.row == here.row, best.column == here.column { return best }
        }
    }

    /// The top of the parabolas through the correlations beside a best place.
    mutating func top(_ row: Int, _ column: Int) -> PixelShift {
        func offset(_ before: Double, _ here: Double, _ after: Double) -> Double {
            let bend = before - 2 * here + after
            return before > -1 && after > -1 && bend < 0 ? max(-0.5, min(0.5, (before - after) / (2 * bend))) : 0
        }
        let here = at(row, column)
        return PixelShift(row: Double(row) + offset(at(row - 1, column), here, at(row + 1, column)),
                          column: Double(column) + offset(at(row, column - 1), here, at(row, column + 1)))
    }

    /// How fast the correlation falls from a best place the way it falls least: the smaller curvature of the surface through the places
    /// 3 px around it. Nil when too little overlaps at one of them.
    mutating func leastBend(_ row: Int, _ column: Int) -> Double? {
        var near: [Double] = []
        for r in [-3, 0, 3] { for c in [-3, 0, 3] { near.append(at(row + r, column + c)) } }
        guard near.allSatisfy({ $0 > -1 }) else { return nil }
        let down = (near[1] + near[7] - 2 * near[4]) / 9, across = (near[3] + near[5] - 2 * near[4]) / 9
        let mixed = (near[0] + near[8] - near[2] - near[6]) / 36
        return -(down + across) / 2 - ((down - across) * (down - across) / 4 + mixed * mixed).squareRoot()
    }

    /// How many pixels are compared at a shift looked at before.
    func overlap(_ row: Int, _ column: Int) -> Int { seen[key(row, column)]?.count ?? 0 }

    private func key(_ row: Int, _ column: Int) -> Int { row << 32 + column }

    private mutating func at(_ row: Int, _ column: Int) -> Double {
        if let known = seen[key(row, column)] { return known.r }
        let sums = sums(row, column), r = sums.correlation
        let enough = sums.n >= DriftSum.leastOverlap * Double(reference.width * reference.height)
        seen[key(row, column)] = (enough && r.isFinite ? r : -1, Int(sums.n))
        return enough && r.isFinite ? r : -1
    }

    private func sums(_ down: Int, _ across: Int) -> PairSums {
        var out = PairSums()
        let width = reference.width, rows = (down..<(down + reference.height)).clamped(to: reference.rows)
        let columns = (across..<(across + width)).clamped(to: reference.columns), count = columns.count
        guard count > 0 else { return out }
        frame.withUnsafeBufferPointer { f in reference.image.withUnsafeBufferPointer { g in reference.known.withUnsafeBufferPointer { known in
            for r in rows {
                let i = (r - reference.rows.lowerBound) * reference.columns.count + columns.lowerBound - reference.columns.lowerBound
                let j = (r - down) * width + columns.lowerBound - across
                // Eight pixels at a time; a row's sums in single precision, the frame's in double.
                var n = SIMD8<Float>(), a = n, b = n, aa = n, bb = n, ab = n, c = 0
                func add(_ v: SIMD8<Float>, _ u: SIMD8<Float>, _ m: SIMD8<Float>) {
                    let v = v * m
                    n += m; a += v; b += u; aa += v * v; bb += u * u; ab += v * u
                }
                while c + 8 <= count {
                    add(SIMD8(UnsafeBufferPointer(rebasing: f[(j + c)..<(j + c + 8)])), SIMD8(UnsafeBufferPointer(rebasing: g[(i + c)..<(i + c + 8)])),
                        SIMD8(UnsafeBufferPointer(rebasing: known[(i + c)..<(i + c + 8)])))
                    c += 8
                }
                while c < count {
                    add([f[j + c], 0, 0, 0, 0, 0, 0, 0], [g[i + c], 0, 0, 0, 0, 0, 0, 0], [known[i + c], 0, 0, 0, 0, 0, 0, 0])
                    c += 1
                }
                out.n += Double(n.sum()); out.a += Double(a.sum()); out.b += Double(b.sum())
                out.aa += Double(aa.sum()); out.bb += Double(bb.sum()); out.ab += Double(ab.sum())
            }
        } } }
        return out
    }
}
