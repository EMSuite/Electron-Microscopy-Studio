//
//  ImageEdit.swift
//  Role: the basic edits of an image: crop, quarter turns, flips, a turn by any angle, binning and Gaussian smoothing. An edit makes a
//        new `CalibratedImage`; the file and the image it was made from stay as they are, and a list of edits applied in order
//        (`ImageEdit.apply(_:to:)`) gives the same image every time, so undoing one is applying the list without it.
//
//  THE PIXELS: a crop, a flip and a quarter turn move pixels and change none (`StoredPixels.gathered`: 8 and 16 bit stay so). A turn by
//  an angle, a bin and a smoothing compute new values, in Float32.
//
//  THE CALIBRATION goes with the pixels: a quarter turn swaps the axes, a bin of n multiplies the pixel size by n and puts the zero
//  at the same place in the specimen (HyperSpy's `rebin` offset), a crop keeps every pixel's coordinate (HyperSpy's `isig` offset). A
//  zero the file states (a pattern's centre, inside the image or cropped out of it) turns and flips with the pixels; a plain image's zero,
//  its first pixel, stays (`statesZero`). A turn by an angle needs square pixels, and is refused without them.
//
//  REFERENCES: NumPy's slices, `rot90`, `fliplr`, `flipud`; HyperSpy's `rebin` (sum) and scikit-image's `block_reduce` (mean);
//  `scipy.ndimage.rotate(order=1)` and `scipy.ndimage.gaussian_filter` (mode "nearest", scikit-image's `gaussian`) by ImagoKit.
//

import Foundation
import ImagoAlignment
import ImagoCore
import ImagoFilters
import TEMBase

package nonisolated enum ImageEdit: Sendable, Equatable, Codable {
    /// `height` rows from `row` and `width` columns from `column`.
    case crop(row: Int, column: Int, height: Int, width: Int)
    /// A quarter turn counter-clockwise on the screen.
    case turnLeft
    /// A quarter turn clockwise on the screen.
    case turnRight
    /// Half a turn.
    case turnAround
    /// Left and right swapped.
    case flipHorizontal
    /// Top and bottom swapped.
    case flipVertical
    /// A turn by `degrees`, counter-clockwise on the screen, linear between pixels. `corners`: what becomes of the empty corners.
    case rotate(degrees: Double, corners: Corners)
    /// Blocks of `factor` × `factor` pixels as one pixel. Rows and columns left over at the bottom and right are cut.
    case bin(factor: Int, method: BinMethod)
    /// A Gaussian of `sigma` pixels.
    case smooth(sigma: Double)

    package enum Corners: String, Sendable, Codable, CaseIterable {
        /// The largest upright rectangle that holds measured pixels only.
        case cut
        /// The whole turned image, its empty corners 0.
        case zero
    }

    package enum BinMethod: String, Sendable, Codable, CaseIterable {
        /// The block's counts added, as a camera bins.
        case sum
        case mean
    }

    /// The largest bin factor and smoothing taken.
    package static let largestBin = 64
    package static let largestSigma = 100.0

    /// Why an edit is not made, as a sentence for the person who asked for it.
    package enum Refusal: Error, Equatable, LocalizedError {
        case cropOutside(width: Int, height: Int)
        case binTooLarge(factor: Int, width: Int, height: Int)
        case binFactor
        case sigma
        case angle
        case pixelsNotSquare
        case nothingLeft

        package var errorDescription: String? {
            switch self {
            case .cropOutside(let width, let height): "The crop reaches outside the image, which is \(width) × \(height) px."
            case .binTooLarge(let factor, let width, let height): "A bin of \(factor) is larger than the image, which is \(width) × \(height) px."
            case .binFactor: "The bin must be a whole number from 2 to \(ImageEdit.largestBin)."
            case .sigma: "The smoothing must be above 0 and at most \(Int(ImageEdit.largestSigma)) px."
            case .angle: "The angle must be a number from −360 to 360 degrees."
            case .pixelsNotSquare: "The image's two sides have different scales, so turning it by an angle would shear it. Quarter turns work."
            case .nothingLeft: "Nothing would be left of the image."
            }
        }
    }

    /// Whether a place in the image is somewhere else after the edit, so marks drawn on it would not fit.
    package var movesPixels: Bool { if case .smooth = self { false } else { true } }

    // MARK: - Applying

    /// `image` after `edits` in their order; `image` itself for none. Stops between two edits when the task is cancelled.
    package static func apply(_ edits: [ImageEdit], to image: CalibratedImage) throws -> CalibratedImage {
        try edits.reduce(image) { current, edit in
            try Task.checkCancellation()
            return try edit.applied(to: current)
        }
    }

    package func applied(to image: CalibratedImage) throws -> CalibratedImage {
        let w = image.width, h = image.height
        switch self {
        case .crop(let row, let column, let height, let width):
            guard row >= 0, column >= 0, height > 0, width > 0, height <= h, width <= w, row <= h - height, column <= w - width else {
                throw Refusal.cropOutside(width: w, height: h)
            }
            return image.edited(width: width, height: height,
                                stored: image.stored.gathered(rows: height, columns: width, start: row * w + column, rowStep: w, columnStep: 1),
                                x: image.x?.movedOrigin(to: { $0 - Double(column) }), y: image.y?.movedOrigin(to: { $0 - Double(row) }))
        case .turnLeft:   // NumPy's rot90(a): output (r, c) is input (c, w − 1 − r).
            return image.edited(width: h, height: w,
                                stored: image.stored.gathered(rows: w, columns: h, start: w - 1, rowStep: -1, columnStep: w),
                                x: image.y, y: image.x?.mirrored(count: w))
        case .turnRight:   // rot90(a, −1): output (r, c) is input (h − 1 − c, r).
            return image.edited(width: h, height: w,
                                stored: image.stored.gathered(rows: w, columns: h, start: (h - 1) * w, rowStep: 1, columnStep: -w),
                                x: image.y?.mirrored(count: h), y: image.x)
        case .turnAround:
            return image.edited(width: w, height: h,
                                stored: image.stored.gathered(rows: h, columns: w, start: h * w - 1, rowStep: -w, columnStep: -1),
                                x: image.x?.mirrored(count: w), y: image.y?.mirrored(count: h))
        case .flipHorizontal:
            return image.edited(width: w, height: h,
                                stored: image.stored.gathered(rows: h, columns: w, start: w - 1, rowStep: w, columnStep: -1),
                                x: image.x?.mirrored(count: w), y: image.y)
        case .flipVertical:
            return image.edited(width: w, height: h,
                                stored: image.stored.gathered(rows: h, columns: w, start: (h - 1) * w, rowStep: -w, columnStep: 1),
                                x: image.x, y: image.y?.mirrored(count: h))
        case .rotate(let degrees, let corners):
            return try Self.rotated(image, degrees: degrees, corners: corners)
        case .bin(let factor, let method):
            return try Self.binned(image, factor: factor, method: method)
        case .smooth(let sigma):
            guard sigma.isFinite, sigma > 0, sigma <= Self.largestSigma else { throw Refusal.sigma }
            let values = try SeparableFilters.gaussianFilter(image.pixels, rows: h, columns: w, sigma: (row: sigma, column: sigma), mode: .nearest)
            return image.edited(width: w, height: h, stored: .float32(values), x: image.x, y: image.y)
        }
    }

    /// Blocks summed or averaged in Double, a row of blocks at a time.
    static func binned(_ image: CalibratedImage, factor: Int, method: BinMethod) throws -> CalibratedImage {
        guard (2...largestBin).contains(factor) else { throw Refusal.binFactor }
        let w = image.width / factor, h = image.height / factor
        guard w > 0, h > 0 else { throw Refusal.binTooLarge(factor: factor, width: image.width, height: image.height) }
        let scale = method == .sum ? 1 : 1 / Double(factor * factor)
        var out = [Float](repeating: 0, count: w * h)
        var line = [Double](repeating: 0, count: w)
        for r in 0..<h {
            for c in 0..<w { line[c] = 0 }
            for k in 0..<factor {
                line.withUnsafeMutableBufferPointer { sums in
                    image.stored.forEach(from: (r * factor + k) * image.width, count: w * factor) { i, v in sums[i / factor] += Double(v) }
                }
            }
            for c in 0..<w { out[r * w + c] = Float(line[c] * scale) }
        }
        // The centre of the first block is (factor − 1) / 2 of the old pixels in from the first.
        func axis(_ a: AxisCalibration?) -> AxisCalibration? {
            a.map { AxisCalibration(scale: $0.scale * Double(factor), unit: $0.unit, origin: ($0.origin - Double(factor - 1) / 2) / Double(factor)) }
        }
        return image.edited(width: w, height: h, stored: .float32(out), x: axis(image.x), y: axis(image.y))
    }

    private static func rotated(_ image: CalibratedImage, degrees: Double, corners: Corners) throws -> CalibratedImage {
        guard degrees.isFinite, abs(degrees) <= 360 else { throw Refusal.angle }
        // Whole quarter turns move pixels and compute none.
        let quarters = degrees / 90
        if quarters == quarters.rounded() {
            switch ((Int(quarters) % 4) + 4) % 4 {
            case 1: return try ImageEdit.turnLeft.applied(to: image)
            case 2: return try ImageEdit.turnAround.applied(to: image)
            case 3: return try ImageEdit.turnRight.applied(to: image)
            default: return image
            }
        }
        // Two axes without a scale (DigitalMicrograph writes scale 1 and no unit) are as square as two equal ones; float32 headers (MRC) state
        // equal scales that differ in the eighth digit.
        let scales = [image.x, image.y].map { $0.flatMap { $0.isCalibrated ? $0 : nil } }
        if let a = scales[0], let b = scales[1] {
            guard a.unit == b.unit, abs(a.scale - b.scale) <= 1e-6 * a.scale else { throw Refusal.pixelsNotSquare }
        } else if scales[0] != nil || scales[1] != nil { throw Refusal.pixelsNotSquare }
        let turned = try ImageResampling.rotate(image.micrograph, degrees: degrees, order: .linear)
        let radians = degrees * .pi / 180
        let h = Double(image.height), w = Double(image.width)
        // Where a point of the image goes: about the two centres, the inverse of the rotation the kit samples with.
        func moved(row: Double, column: Double) -> (row: Double, column: Double) {
            let r = row - (h - 1) / 2, c = column - (w - 1) / 2
            return (cos(radians) * r - sin(radians) * c + Double(turned.height - 1) / 2, sin(radians) * r + cos(radians) * c + Double(turned.width - 1) / 2)
        }
        var x = image.x, y = image.y
        if let ax = x, let ay = y, ax.statesZero || ay.statesZero {
            let zero = moved(row: ay.origin, column: ax.origin)
            x = ax.movedOrigin { _ in zero.column }
            y = ay.movedOrigin { _ in zero.row }
        }
        let whole = image.edited(width: turned.width, height: turned.height, stored: .float32(turned.pixels), x: x, y: y)
        guard corners == .cut else { return whole }
        guard let inside = insideRectangle(height: image.height, width: image.width, degrees: degrees, turnedHeight: turned.height,
                                           turnedWidth: turned.width) else { throw Refusal.nothingLeft }
        return try ImageEdit.crop(row: inside.row, column: inside.col, height: inside.height, width: inside.width).applied(to: whole)
    }

    /// The largest upright rectangle about the centre of an image turned by `degrees` that holds no empty corner: its half sides (a, b)
    /// satisfy a·|cos| + b·|sin| ≤ (w − 1)/2 and a·|sin| + b·|cos| ≤ (h − 1)/2, the distances between pixel centres. Nil when no pixel fits.
    static func insideRectangle(height: Int, width: Int, degrees: Double, turnedHeight: Int, turnedWidth: Int) -> PixelCrop? {
        let c = abs(cos(degrees * .pi / 180)), s = abs(sin(degrees * .pi / 180))
        let p = Double(width - 1) / 2, q = Double(height - 1) / 2
        // The area a·b is largest where the two sides meet, or at the middle of the one that alone bounds it.
        let short = min(p, q)
        let a: Double, b: Double
        if short <= 2 * s * c * max(p, q) || abs(c * c - s * s) < 1e-12 {
            (a, b) = p <= q ? (short / (2 * c), short / (2 * s)) : (short / (2 * s), short / (2 * c))
        } else {
            (a, b) = ((p * c - q * s) / (c * c - s * s), (q * c - p * s) / (c * c - s * s))
        }
        // Whole pixels about the turned image's centre, at pixel centres (or half-way between two, for an even side).
        func side(_ half: Double, _ count: Int) -> (first: Int, count: Int)? {
            let centre = Double(count - 1) / 2
            let first = Int((centre - half + 1e-9).rounded(.up)), last = Int((centre + half - 1e-9).rounded(.down))
            return first <= last && first >= 0 && last < count ? (first, last - first + 1) : nil
        }
        guard let rows = side(b, turnedHeight), let columns = side(a, turnedWidth) else { return nil }
        return PixelCrop(row: rows.first, col: columns.first, height: rows.count, width: columns.count)
    }

    // MARK: - Words

    /// What the edit did, for the list of edits, the exported file and the methods record. Locale-free, as every written record is.
    package var title: String { title(locale: UnitDisplay.point) }

    /// The same for the list on screen, which passes the reader's locale.
    package func title(locale: Locale) -> String {
        func n(_ v: Double) -> String { UnitDisplay.number(v, digits: 4, locale: locale) }
        switch self {
        case .crop(let row, let column, let height, let width): return "Cropped to \(width) × \(height) px from column \(column), row \(row)"
        case .turnLeft: return "Turned 90° left"
        case .turnRight: return "Turned 90° right"
        case .turnAround: return "Turned 180°"
        case .flipHorizontal: return "Flipped left to right"
        case .flipVertical: return "Flipped top to bottom"
        case .rotate(let degrees, let corners):
            return "Turned \(n(abs(degrees)))° \(degrees < 0 ? "right" : "left"), \(corners == .cut ? "empty corners cut" : "empty corners 0")"
        case .bin(let factor, let method): return "Binned \(factor) × \(factor), \(method == .sum ? "summed" : "averaged")"
        case .smooth(let sigma): return "Smoothed with a Gaussian of \(n(sigma)) px"
        }
    }
}

nonisolated extension CalibratedImage {
    /// This image with other pixels and axes, the same file, source, voltage and notes.
    func edited(width: Int, height: Int, stored: StoredPixels, x: AxisCalibration?, y: AxisCalibration?) -> CalibratedImage {
        CalibratedImage(width: width, height: height, stored: stored, x: x, y: y, fileName: fileName, source: source, voltage: voltage,
                        notes: notes)
    }
}

nonisolated extension AxisCalibration {
    /// The axis of the pixels from `first` on: every pixel keeps its coordinate.
    package func cropped(from first: Int) -> AxisCalibration { movedOrigin { $0 - Double(first) } }

    func movedOrigin(to moved: (Double) -> Double) -> AxisCalibration {
        AxisCalibration(scale: scale, unit: unit, origin: moved(origin))
    }

    /// Whether the zero is a place in the specimen or the pattern: inside the image, or outside it on an axis that is not a length (a cropped
    /// pattern's centre). The zero of a plain image is its first pixel, and a crop or a bin of one moves it to or before that pixel.
    var statesZero: Bool { origin >= 0.5 || origin <= -0.5 && LengthUnit.nanometres(per: unit) == nil }

    /// The axis of `count` pixels in the other direction: a stated zero goes with its pixel, any other stays.
    func mirrored(count: Int) -> AxisCalibration { statesZero ? movedOrigin { Double(count - 1) - $0 } : self }
}
