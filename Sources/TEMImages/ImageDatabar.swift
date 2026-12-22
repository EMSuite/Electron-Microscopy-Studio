//
//  ImageDatabar.swift
//  Role: the databar burnt into an image file (#1315): the strip of instrument text a microscope writes at the bottom, or the top,
//        of a picture. `ImageDatabar.cut` takes it off an image, from the rows the vendor's record names (`SEMImageMetadata`) or,
//        where no record names any, from the pixels (`DatabarDetector`). The strip is kept beside the scan, so the switch in the
//        Calibration section can put it back (`whole(with:)`) without reading the file again. Pure functions of a `CalibratedImage`.
//

import Foundation
import TEMBase

/// The databar of one image: where it sits, how it was found, and its own rows.
package nonisolated struct ImageDatabar: Sendable, Equatable {
    /// The edge of the picture it sits at.
    package enum Edge: String, Sendable { case bottom, top }
    /// Named by the file's record, or found from the pixels.
    package enum Source: String, Sendable { case file, pixels }

    package let edge: Edge
    package let source: Source
    /// The databar's rows as an image of their own, at the file's bit depth and with the file's axes.
    package let strip: CalibratedImage

    package init(edge: Edge, source: Source, strip: CalibratedImage) {
        self.edge = edge; self.source = source; self.strip = strip
    }

    package var rows: Int { strip.height }

    /// The Calibration section's sentence under the switch.
    package func note(leftOut: Bool) -> String {
        "Found at the \(edge.rawValue). " + (leftOut ? "Left out of every measurement." : "Switched off: it is measured as part of the image.")
    }

    /// `whole` parted into the scan and its databar; nil when the record names none and the pixels show none.
    package static func cut(from whole: CalibratedImage, sem: SEMImageMetadata?) -> (scan: CalibratedImage, databar: ImageDatabar)? {
        if let sem, let strip = sem.databar(of: whole) {
            return (sem.cropped(whole), ImageDatabar(edge: .bottom, source: .file, strip: strip))
        }
        guard let found = DatabarDetector.find(in: whole), found.rows > 0, found.rows < whole.height else { return nil }
        let strip = found.edge == .top ? whole.rows(0..<found.rows) : whole.rows((whole.height - found.rows)..<whole.height)
        let databar = ImageDatabar(edge: found.edge, source: .pixels, strip: strip)
        return (databar.scan(of: whole), databar)
    }

    /// `whole`, the file's full picture, without this databar.
    package func scan(of whole: CalibratedImage) -> CalibratedImage {
        guard whole.height > rows else { return whole }
        return edge == .top ? whole.rows(rows..<whole.height) : whole.rows(0..<(whole.height - rows))
    }

    /// The file's full picture again: `scan` with this databar at its edge. The axes, names and notes are the scan's.
    package func whole(with scan: CalibratedImage) -> CalibratedImage {
        guard scan.width == strip.width else { return scan }
        let stored = edge == .top ? strip.stored.appending(scan.stored) : scan.stored.appending(strip.stored)
        return CalibratedImage(width: scan.width, height: scan.height + rows, stored: stored, x: scan.x, y: scan.y,
                               fileName: scan.fileName, source: scan.source, voltage: scan.voltage, notes: scan.notes)
    }

    /// Whether row `y` (a mark's, in pixels, a pixel's centre at whole numbers) of the full picture, `height` rows high, is the databar's.
    package func holds(y: Double, height: Int) -> Bool {
        edge == .top ? y < Double(rows) - 0.5 : y > Double(height - rows) - 0.5
    }
}

/// Finds a databar from the pixels alone, whoever made the microscope. A databar is, all at once:
/// - a flat ground, one level (black, white or grey) in at least half of every row, across the full width;
/// - glyphs of high contrast on it and next to nothing between the two levels; several strokes side by side in a few rows, as text has;
/// - bounded by a border that is sharp from one row to the next across the width;
/// - at the bottom or the top edge, at most four rows in from it (SmartSEM draws its data zone just inside the scan), and at most a
///   quarter of the picture high.
/// A flat dark band without text has the ground and not the glyphs, and is left in the picture; so is one with a ragged border.
package nonisolated enum DatabarDetector {
    package struct Found: Equatable, Sendable {
        package let edge: ImageDatabar.Edge
        /// The rows from the picture's edge to the databar's border.
        package let rows: Int
        package init(edge: ImageDatabar.Edge, rows: Int) { self.edge = edge; self.rows = rows }
    }

    /// The outermost rows the ground's level is read from; also the least a databar is high.
    static let probeRows = 10
    static let minimumWidth = 64
    /// Rows of the picture that may lie outside the databar.
    static let marginRows = 4
    /// A line drawn across the databar is at most this many rows thick.
    static let lineRows = 4
    /// A databar takes at most one part in this many of the picture.
    static let largestShare = 4

    package static func find(in image: CalibratedImage) -> Found? {
        for edge in [ImageDatabar.Edge.bottom, .top] {
            for margin in 0...marginRows {
                if let rows = strip(of: image, edge: edge, margin: margin) { return Found(edge: edge, rows: rows + margin) }
            }
        }
        return nil
    }

    /// What one row holds: the shares of its pixels on the ground and on the glyphs' level, and how many strokes it crosses.
    private struct Row {
        let ground: Double
        let ink: Double
        let strokes: Int
        /// Half ground at least and few pixels between the levels, or a frame line drawn across the width.
        var isDatabar: Bool { isLine || (ground >= 0.5 && 1 - ground - ink <= 0.2) }
        var isLine: Bool { ink >= 0.9 }
        func isUniform(_ share: Double) -> Bool { max(ground, ink) >= share }

        init(_ values: [Float], level: Float, groundWithin: Float, inkFrom: Float) {
            var onGround = 0, onInk = 0, strokes = 0, inStroke = false
            for v in values {
                let d = abs(v - level)
                if d <= groundWithin { onGround += 1 }
                let isInk = d >= inkFrom
                if isInk {
                    onInk += 1
                    if !inStroke { strokes += 1 }
                }
                inStroke = isInk
            }
            ground = Double(onGround) / Double(values.count)
            ink = Double(onInk) / Double(values.count)
            self.strokes = strokes
        }
    }

    /// The height of the databar that starts `margin` rows in from `edge`; nil when there is none.
    private static func strip(of image: CalibratedImage, edge: ImageDatabar.Edge, margin: Int) -> Int? {
        let width = image.width, height = image.height - margin
        let limit = height / largestShare
        guard width >= minimumWidth, limit > probeRows else { return nil }
        // Row `n` counted from the edge inwards.
        func row(_ n: Int) -> [Float] {
            let r = edge == .top ? margin + n : image.height - 1 - margin - n
            return image.stored.slice((r * width)..<((r + 1) * width)).floats()
        }
        // The ground is the median of the outermost rows, and at least half of them are on it: a picture's own edge ends here.
        let probe = (0..<probeRows).flatMap { row($0) }
        guard probe.allSatisfy(\.isFinite) else { return nil }
        let sorted = probe.sorted()
        let level = sorted[sorted.count / 2]
        let span = sorted[sorted.count - 1] - sorted[0]
        if span > 0, 2 * probe.count(where: { abs($0 - level) <= 0.05 * span }) < probe.count { return nil }
        // The contrast is the farthest level from the ground where a databar may be: its glyphs are at the end of the range.
        var contrast: Float = 0
        for n in 0...limit {
            for v in row(n) where v.isFinite { contrast = max(contrast, abs(v - level)) }
        }
        guard contrast > 0, contrast.isFinite else { return nil }
        // The ground's own spread (a JPEG's ringing), never under 1.5 % of the contrast.
        let spread = probe.map { abs($0 - level) }.sorted()[probe.count * 5 / 8]
        let groundWithin = max(0.015 * contrast, 2 * spread)
        guard groundWithin <= 0.1 * contrast else { return nil }

        var rows: [Row] = []
        var line = 0
        while rows.count <= limit {
            let next = Row(row(rows.count), level: level, groundWithin: groundWithin, inkFrom: 0.5 * contrast)
            guard next.isDatabar else { break }
            rows.append(next)
            line = next.isLine ? line + 1 : 0
            guard line > lineRows else { continue }
            // Too thick for a line: the picture itself, all of it on the glyphs' side of the ground (a dark picture over a white
            // databar). Of these rows only a line of one level right at the border is the databar's.
            let border = rows.count - line
            var drawn = 0
            while drawn < lineRows, isEven(row(border + drawn), within: groundWithin) { drawn += 1 }
            rows.removeLast(line - (drawn == lineRows ? 0 : drawn))
            break
        }
        guard rows.count >= probeRows, rows.count <= limit, let outer = rows.first, let inner = rows.last else { return nil }
        // The border: uniform rows on the databar's side, a picture that is not its ground on the other.
        guard outer.isUniform(0.98), inner.isUniform(0.9) else { return nil }
        let above = (rows.count..<min(rows.count + 4, height)).flatMap { row($0) }
        guard Double(above.count(where: { abs($0 - level) <= groundWithin })) <= 0.4 * Double(above.count) else { return nil }
        // The glyphs: sparse, and in at least four rows five strokes or more side by side.
        let written = rows.filter { !$0.isLine }
        guard written.count(where: { $0.strokes >= 5 }) >= 4,
              written.reduce(0, { $0 + $1.ink }) <= 0.4 * Double(written.count) else { return nil }
        return rows.count
    }

    /// Whether nearly every value of a row is at one level.
    private static func isEven(_ values: [Float], within: Float) -> Bool {
        guard values.allSatisfy(\.isFinite) else { return false }
        let middle = values.sorted()[values.count / 2]
        return Double(values.count(where: { abs($0 - middle) <= within })) >= 0.98 * Double(values.count)
    }
}
