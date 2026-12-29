//
//  SetScale.swift
//  Role: Set Scale before Apply (#1317), on the Mac and on iPad: the length as typed and its unit, the line it uses, the scale the two
//        give and the words shown. Pure, so a test pins them. The scale itself is `HandScale` (TEMCore), its step `ScaleUndo`.
//

import Foundation
import ImagoCore
import TEMBase
import TEMCore

/// What Set Scale's panel holds before Apply. The length is the text as typed, read on every change, so Apply follows the
/// typing without Return (#1322).
package nonisolated struct ScaleEntry: Equatable {
    package var text: String
    package var unit: String

    /// The typed length, or nil while the text is not a number. A comma is a decimal sign like a point: an iPad's number pad has only one of
    /// them, a keyboard both. Of the two together the last one is it; a comma alone parts thousands only before three digits ("1,500") and
    /// where the reader's own decimal sign is the point.
    package func length(locale: Locale = .autoupdatingCurrent) -> Double? {
        let typed = text.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty else { return nil }
        guard let comma = typed.lastIndex(of: ",") else { return Double(typed) }
        let isDecimal = if let point = typed.lastIndex(of: ".") {
            point < comma
        } else {
            locale.decimalSeparator == "," || typed.wholeMatch(of: /[1-9]\d{0,2}(,\d{3})+/) == nil
        }
        return Double(isDecimal ? typed.replacing(".", with: "").replacing(",", with: ".") : typed.replacing(",", with: ""))
    }

    /// Where the last unit Set Scale applied is kept, so the next Set Scale on an image without a calibration starts in it.
    package static let unitKey = "image.scale.unit"

    package init(text: String, unit: String) {
        self.text = text
        self.unit = unit
    }

    /// Set Scale as it opens: no length, and the image's own unit when it is one Set Scale offers, else the last one applied, else nm.
    package init(imageUnit: String?, defaults: UserDefaults = .standard) {
        let known: [Double: String] = [1e-3: "pm", 1: "nm", 1e3: "µm", 1e6: "mm"]
        let last = defaults.string(forKey: Self.unitKey).flatMap { HandScale.units.contains($0) ? $0 : nil }
        self.init(text: "", unit: imageUnit.flatMap { LengthUnit.nanometres(per: $0) }.flatMap { known[$0] } ?? last ?? "nm")
    }
}

/// Set Scale's line, arithmetic and words, pure so a test pins them.
package enum SetScaleFormat {
    /// The length in pixels of the line Set Scale uses: the selected distance mark, else the last distance drawn; nil without one
    /// or for a line of no length.
    package static func linePixels(_ measurements: ImageMeasurements) -> Double? {
        let selected = measurements.mark(measurements.selection).flatMap { $0.kind == .distance ? $0 : nil }
        guard let mark = selected ?? measurements.marks.last(where: { $0.kind == .distance }), mark.points.count == 2 else { return nil }
        let pixels = HandScale.pixels(from: mark.points[0], to: mark.points[1])
        return pixels > 0 ? pixels : nil
    }

    package static func scale(pixels: Double?, entry: ScaleEntry) -> HandScale? {
        guard let pixels, let length = entry.length() else { return nil }
        return HandScale(pixels: pixels, length: length, unit: entry.unit)
    }

    /// "0.164 µm/px": the pixel size Apply would set, in the readout's three figures (#1314).
    package static func preview(_ scale: HandScale, locale: Locale = .autoupdatingCurrent) -> String {
        let size = UnitDisplay.pixelSize(scale.perPixel, unit: scale.unit, locale: locale)
        return "\(size.number) \(size.unit)/px"
    }

    /// Whether the line Set Scale uses is the selected mark; else it is the last distance drawn.
    package static func usesSelection(_ measurements: ImageMeasurements) -> Bool { measurements.mark(measurements.selection)?.kind == .distance }

    /// The panel's one sentence: what is still missing, or which line counts. `hidesDatabar`: the file has a databar, where a microscope
    /// draws its scale bar, and the picture is shown without it.
    package static func hint(hasLine: Bool, hasLength: Bool, usesSelection: Bool = true, hidesDatabar: Bool = false) -> String {
        if !hasLine {
            return hidesDatabar ? "Drag a line on the image over a known length. For the scale bar in the databar, show the databar first."
                : "Drag a line on the image over a known length, such as the scale bar in the picture."
        }
        let line = usesSelection ? "the selected line" : "the last distance drawn"
        if !hasLength { return "Type the length \(line) spans. Drag a new line to replace it." }
        return "Uses \(line); drag a new one to replace it."
    }
}
