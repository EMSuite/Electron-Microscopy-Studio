//
//  PadImageModel.swift
//  Role: the iPad Image workspace's state and geometry. A first slice: one picture opened from Files through ImageIO (TIFF, PNG,
//        JPEG), shown fitted, zoomed and moved, with one measured line and a pixel size set by hand (Set Scale). The microscope formats, the file's calibration and
//        the display window come with FormatoKit and ImagoKit on iPadOS; this file is then replaced by the shared model.
//  SPDX-License-Identifier: GPL-3.0-only
//

import CoreGraphics
import Foundation
import ImageIO
import Observation

/// A measured line, in image pixels (x right, y down, the corner of the first pixel at 0, 0).
nonisolated struct PadMeasure: Equatable, Sendable {
    var start: CGPoint
    var end: CGPoint

    var lengthInPixels: Double {
        let dx = Double(end.x - start.x), dy = Double(end.y - start.y)
        return (dx * dx + dy * dy).squareRoot()
    }
}

/// A pixel size set by hand (#1323): a line of `pixels` spans `length` in `unit`, the same on both axes, as the Mac's Set Scale
/// (`HandScale` in TEMCore). The app's own package does not build for iPadOS yet (FormatoKit); delete at FormatoKit on iOS.
nonisolated struct PadScale: Equatable, Sendable {
    static let units = ["pm", "nm", "µm", "mm"]

    let pixels: Double
    let length: Double
    let unit: String

    /// Nil unless both numbers are finite and above zero and the unit is one of `units`.
    init?(pixels: Double, length: Double, unit: String) {
        guard pixels.isFinite, length.isFinite, pixels > 0, length > 0, Self.units.contains(unit), (length / pixels).isFinite,
              length / pixels > 0 else { return nil }
        self.pixels = pixels
        self.length = length
        self.unit = unit
    }

    /// `unit` per pixel.
    var perPixel: Double { length / pixels }

    private static let nanometresPerUnit: [String: Double] = ["pm": 1e-3, "nm": 1, "µm": 1e3, "mm": 1e6]

    /// A length of `value` in `unit` as a readout shows it: at most `digits` significant figures, in the unit where the rounded
    /// number is below `below` (100 for a pixel size, the Mac's `UnitDisplay.pixelSize`, #1314: "0.164 µm", "44.6 pm"; 1000 for a
    /// length, so a 100 µm scale bar reads "100 µm" as on the Mac, not "0.1 mm").
    static func words(_ value: Double, unit: String, digits: Int = 3, below: Double = 100) -> String {
        guard value.isFinite, value != 0, let perUnit = nanometresPerUnit[unit] else { return "0 \(unit)" }
        let nanometres = value * perUnit
        for candidate in units {
            let shown = nanometres / (nanometresPerUnit[candidate] ?? 1)
            let text = shown.formatted(.number.precision(.significantDigits(1...digits)).grouping(.never))
            let rounded = Double(shown.formatted(.number.precision(.significantDigits(1...digits)).grouping(.never)
                .locale(Locale(identifier: "en_US_POSIX")))) ?? shown
            if abs(rounded) < below || candidate == "mm" { return "\(text) \(candidate)" }
        }
        return "\(value) \(unit)"
    }

    /// "0.164 µm/px".
    var pixelSizeWords: String { Self.words(perPixel, unit: unit) + "/px" }

    /// A length of `pixels` image pixels: "100 µm".
    func lengthWords(pixels: Double) -> String { Self.words(pixels * perPixel, unit: unit, digits: 4, below: 1000) }

    /// The typed length, or nil while the text is not a number: a comma is read in the reader's locale, a point as written.
    static func typedLength(_ text: String, locale: Locale = .autoupdatingCurrent) -> Double? {
        let typed = text.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty else { return nil }
        if typed.contains(","), let value = try? FloatingPointFormatStyle<Double>.number.locale(locale).parseStrategy.parse(typed) {
            return value
        }
        return Double(typed)
    }
}

/// Where the picture lies in its pane: fitted at zoom 1, larger above it, moved by `pan` (points).
nonisolated struct PadImageGeometry: Equatable, Sendable {
    let image: CGSize
    let box: CGSize
    let zoom: CGFloat
    let pan: CGSize

    /// Points per image pixel.
    var scale: CGFloat {
        guard image.width > 0, image.height > 0, box.width > 0, box.height > 0 else { return 1 }
        return min(box.width / image.width, box.height / image.height) * zoom
    }

    /// The picture's rectangle in the pane. The picture never leaves the pane: along an axis where it fits it stays centred, and
    /// where it is larger it moves only until its edge meets the pane's (a drag at Fit used to push an edge out of view).
    var frame: CGRect {
        let width = image.width * scale, height = image.height * scale
        let reachX = max(0, (width - box.width) / 2), reachY = max(0, (height - box.height) / 2)
        let x = min(max(pan.width, -reachX), reachX), y = min(max(pan.height, -reachY), reachY)
        return CGRect(x: (box.width - width) / 2 + x, y: (box.height - height) / 2 + y, width: width, height: height)
    }

    func point(ofPixel pixel: CGPoint) -> CGPoint {
        CGPoint(x: frame.minX + pixel.x * scale, y: frame.minY + pixel.y * scale)
    }

    /// The image position under a point of the pane, held inside the picture.
    func pixel(at point: CGPoint) -> CGPoint {
        CGPoint(x: min(max((point.x - frame.minX) / scale, 0), image.width),
                y: min(max((point.y - frame.minY) / scale, 0), image.height))
    }
}

@Observable
final class PadImageModel {
    static let zoomRange: ClosedRange<CGFloat> = 1...64

    private(set) var image: CGImage?
    private(set) var name = ""
    var failure: String?
    /// 1 is the whole picture fitted in the pane.
    private(set) var zoom: CGFloat = 1
    var pan: CGSize = .zero
    var measure: PadMeasure?
    /// The pixel size set by hand; nil while every length is in pixels (a picture read through ImageIO states no calibration).
    private(set) var scale: PadScale?

    /// What Undo goes back to: the measured line and the scale, one entry per finished step (a drag, Clear, Set Scale).
    private struct Step: Equatable {
        var measure: PadMeasure?
        var scale: PadScale?
    }
    private var history: [Step] = []
    /// What Redo goes forward to: the steps Undo took back, emptied by the next new step.
    private var undone: [Step] = []
    private var recorded = Step()

    var canUndo: Bool { !history.isEmpty }
    var canRedo: Bool { !undone.isEmpty }

    /// A step ended (a drag was let go, Clear, a scale was set or taken back): Undo returns to the state before it.
    func record() {
        let now = Step(measure: measure, scale: scale)
        guard now != recorded else { return }
        history.append(recorded)
        undone = []
        recorded = now
    }

    func undo() {
        guard let last = history.popLast() else { return }
        undone.append(recorded)
        measure = last.measure
        scale = last.scale
        recorded = last
    }

    func redo() {
        guard let next = undone.popLast() else { return }
        history.append(recorded)
        measure = next.measure
        scale = next.scale
        recorded = next
    }

    func clearMeasure() {
        measure = nil
        record()
    }

    /// Set Scale: the measured line spans `length` in `unit`. False, changing nothing, without a line or for a length that is not one.
    @discardableResult
    func setScale(length: Double, unit: String) -> Bool {
        guard let measure, let new = PadScale(pixels: measure.lengthInPixels, length: length, unit: unit) else { return false }
        scale = new
        record()
        return true
    }

    /// Use the File's Calibration: the hand scale goes (a picture read through ImageIO has none of its own, so back to pixels).
    func useFileCalibration() {
        scale = nil
        record()
    }

    /// Opens the picture at `url` (a file picked in Files, read inside its security scope).
    func open(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let picture = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            failure = "\(url.lastPathComponent) could not be read as a picture."
            return
        }
        image = picture
        name = url.lastPathComponent
        failure = nil
        measure = nil
        scale = nil
        history = []
        undone = []
        recorded = Step()
        fit()
    }

    func fit() {
        zoom = 1
        pan = .zero
    }

    func setZoom(_ value: CGFloat) {
        zoom = min(max(value, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        if zoom == 1 { pan = .zero }
    }

    var zoomWords: String {
        zoom == 1 ? "Fit" : "\(Self.number(Double(zoom), digits: 1))×"
    }

    /// "Length 100 µm · 604.5 px", or "Length 604.5 px" without a scale; empty with no line.
    var lengthWords: String {
        guard let measure else { return "" }
        let pixels = "\(Self.number(measure.lengthInPixels, digits: 1)) px"
        guard let scale else { return "Length \(pixels)" }
        return "Length \(scale.lengthWords(pixels: measure.lengthInPixels)) · \(pixels)"
    }

    /// "0.164 µm/px by hand", or "Not calibrated".
    var calibrationWords: String {
        scale.map { "\($0.pixelSizeWords) by hand" } ?? "Not calibrated"
    }

    /// "2560 × 1920 px · Not calibrated": the picture's size and its calibration, always shown. The zoom stands beside its buttons.
    var pictureWords: String {
        guard let image else { return "" }
        return "\(image.width) × \(image.height) px · \(calibrationWords)"
    }

    /// What VoiceOver reads for the picture: the length when there is one, then the picture's line and the zoom.
    var readout: String {
        [lengthWords, pictureWords, zoomWords].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    static func number(_ value: Double, digits: Int) -> String {
        value.formatted(.number.precision(.fractionLength(digits)).grouping(.never))
    }
}
