//
//  MarkFormat.swift
//  Role: what a mark's value reads as in the Image room, on the Mac and on iPad. The units are the FILE's (Velox writes metres): a metre
//        axis is brought to nm, µm or mm (`DisplaySampling`) before it is measured, so every length comes out in the unit it is shown in.
//

import Foundation
import ImagoCore
import TEMBase
import TEMCore

/// What a mark's value reads as, pure so a test pins it. A length has the digits its pixels support (`lengthDigits`), an angle one decimal; the unit label is `UnitDisplay.label`. Every function takes
/// the FILE's axes and does the display conversion itself (a metre axis in nm, µm or mm): a caller cannot forget it.
package nonisolated enum MarkFormat {
    /// The file's axes as shown: both in one unit, and the way from the file's unit to it.
    package nonisolated struct ShownAxes {
        package let x: AxisCalibration?
        package let y: AxisCalibration?
        /// Multiply a length in the file's unit by this to read it in `unit`.
        package let factor: Double
        /// The unit lengths are shown in; nil when they are pixels (not both axes calibrated in one unit).
        package let unit: String?
    }

    /// A metre axis pair in the unit one of its pixels reads in (`DisplaySampling.unit(forMetres:)`), the same unit for
    /// both axes: `DisplaySampling.perPixel` picks per axis, so a pair of pixels either side of a unit's boundary (0.9 and
    /// 1.1 µm) would land in two units, which `ImageMeasurement` takes for no common unit and answers in pixels. The
    /// reference is the larger pixel. Any other unit passes through, spelled by `UnitDisplay.label`.
    package static func shown(x: AxisCalibration?, y: AxisCalibration?) -> ShownAxes {
        guard let scales = ImageMeasurement.physicalScales(x: x, y: y) else {
            return ShownAxes(x: x, y: y, factor: 1, unit: nil)
        }
        guard DisplaySampling.isMetres(scales.unit) else {
            return ShownAxes(x: x, y: y, factor: 1, unit: UnitDisplay.label(scales.unit))
        }
        let reference = max(scales.sx, scales.sy)
        let unit = DisplaySampling.unit(forMetres: reference)
        return ShownAxes(x: x.map { ScaleBarMath.shown($0, reference: reference) },
                         y: y.map { ScaleBarMath.shown($0, reference: reference) },
                         factor: unit.perMetre, unit: unit.label)
    }

    /// How many significant digits of a length are shown (#1440): at most four, and no decimal finer than a twentieth of a pixel: that rule
    /// moves a length by a quarter of a pixel at most, and 5.185 nm in pixels of 26 pm reads "5.19 nm". A length in pixels has one decimal at most
    /// (two below one pixel). Two digits are always shown, and whole units are never rounded away for the pixel's sake (a line of 4 px set to 55 nm reads "55 nm").
    /// `value` is in the unit shown, `pixels` the same line's length in pixels. A length along a line drawn on an image takes its digits here,
    /// in the row, on the picture, beside its profile's chart and in the Results tray. Files keep every digit.
    package static func lengthDigits(_ value: Double, pixels: Double) -> Int {
        guard value.isFinite, value != 0, pixels.isFinite, pixels > 0 else { return 4 }
        // The margin is for a pixel of 0.2 computed as 0.2 + 1e-17.
        let finest = (log10(abs(value) / pixels / 20) - 1e-9).rounded(.up)
        let digits = log10(abs(value)).rounded(.down) + 1 + max(0, -finest)
        return Int(min(max(digits, 2), 4))
    }

    /// A length as text, without its unit: `lengthDigits`, in the reader's spelling. The value is taken to twelve digits first: a file in metres is
    /// brought to nm before the line is measured or after it, which differ in the last bit, and 9 px of 0.25 nm lie half way between 2.2 and 2.3.
    package static func lengthNumber(_ value: Double, pixels: Double, locale: Locale = UnitDisplay.reader) -> String {
        let value = value.isFinite ? Double(String(format: "%.12g", value)) ?? value : value
        return UnitDisplay.number(value, digits: lengthDigits(value, pixels: pixels), locale: locale)
    }

    /// The unit a long length reads in, and the way to it from `unit`, the one its image is shown in: four digits write 127,092 nm as "127100 nm", two
    /// figures of which are made up, beside a scale bar in µm. A length of five figures before the point goes on to nm, µm or mm. Only a text and a
    /// chart do: a file keeps one unit for every line of its image.
    package static func long(_ value: Double, unit: String) -> (factor: Double, unit: String) {
        func isLong(_ value: Double) -> Bool { (Double(String(format: "%.3e", abs(value))) ?? 0) >= 10_000 }
        guard value.isFinite, isLong(value), let perUnit = LengthUnit.nanometres(per: unit) else { return (1, unit) }
        let larger = [(1.0, "nm"), (1e-3, "\u{00B5}m"), (1e-6, "mm")].map { (factor: $0.0 * perUnit, unit: $0.1) }.filter { $0.factor < 1 }
        return larger.first { !isLong(value * $0.factor) } ?? larger.last ?? (1, unit)
    }

    /// A line's length with its unit, "25.1 nm": `physical` in the unit its image is shown in, `pixels` the same length in pixels.
    private static func lengthText(_ physical: Double, unit: String, pixels: Double, locale: Locale) -> String {
        let long = long(physical, unit: unit)
        return "\(lengthNumber(physical * long.factor, pixels: pixels, locale: locale)) \(UnitDisplay.label(long.unit))"
    }

    /// The row's text: "12.4 nm · 50 px", or "50 px" uncalibrated; "63.2°", with " (pixel grid)" when the angle
    /// was taken on the pixel grid (no common physical unit); "Profile · 25.1 nm" / "Profile · 50 px"; "—" for an angle
    /// with an arm of zero length.
    package static func value(_ mark: ImageMark, x: AxisCalibration?, y: AxisCalibration?, locale: Locale = UnitDisplay.reader) -> String {
        guard mark.points.count == mark.kind.pointCount else { return "—" }
        let axes = shown(x: x, y: y)
        let p = mark.points
        switch mark.kind {
        case .distance:
            let length = ImageMeasurement.distance(p[0], p[1], x: axes.x, y: axes.y)
            let pixels = "\(lengthNumber(length.pixels, pixels: length.pixels, locale: locale)) px"
            guard let physical = length.physical, let unit = length.unit else { return pixels }
            return "\(lengthText(physical, unit: unit, pixels: length.pixels, locale: locale)) · \(pixels)"
        case .angle:
            guard let angle = ImageMeasurement.angle(p[0], vertex: p[1], p[2], x: axes.x, y: axes.y) else { return "—" }
            let degrees = UnitDisplay.fixed(angle.degrees, places: 1, locale: locale)
            return angle.plane == .pixel ? "\(degrees)° (pixel grid)" : "\(degrees)°"
        case .profile:
            return "Profile · \(length(mark, x: x, y: y, locale: locale))"
        }
    }

    /// The length of a line alone, "25.1 nm" or "50 px": a profile's row says it after the kind, and the selected profile
    /// has it at its end on the picture.
    package static func length(_ mark: ImageMark, x: AxisCalibration?, y: AxisCalibration?, locale: Locale = UnitDisplay.reader) -> String {
        guard mark.points.count == 2 else { return "—" }
        let axes = shown(x: x, y: y)
        let length = ImageMeasurement.distance(mark.points[0], mark.points[1], x: axes.x, y: axes.y)
        guard let physical = length.physical, let unit = length.unit else {
            return "\(lengthNumber(length.pixels, pixels: length.pixels, locale: locale)) px"
        }
        return lengthText(physical, unit: unit, pixels: length.pixels, locale: locale)
    }

    /// The one value beside a mark on the picture: the length in the shown unit, or in pixels without one; the angle, whose doubt
    /// (`angleDoubt`) stands elsewhere.
    package static func short(_ mark: ImageMark, x: AxisCalibration?, y: AxisCalibration?, locale: Locale = UnitDisplay.reader) -> String {
        let parts = value(mark, x: x, y: y, locale: locale).replacing(" (pixel grid)", with: "").components(separatedBy: " \u{00B7} ")
        return (mark.kind == .profile ? parts.last : parts.first) ?? ""
    }

    /// The value where no other words stand beside it (a list, a copy): as `short`, an angle with its doubt.
    package static func alone(_ mark: ImageMark, x: AxisCalibration?, y: AxisCalibration?, locale: Locale = UnitDisplay.reader) -> String {
        mark.kind == .angle ? value(mark, x: x, y: y, locale: locale) : short(mark, x: x, y: y, locale: locale)
    }

    /// What an angle taken on the pixel grid rests on, as a sentence; nil for a length and for an angle between calibrated axes.
    package static func angleDoubt(_ mark: ImageMark, x: AxisCalibration?, y: AxisCalibration?) -> String? {
        guard mark.kind == .angle, mark.points.count == mark.kind.pointCount else { return nil }
        let axes = shown(x: x, y: y), p = mark.points
        guard ImageMeasurement.angle(p[0], vertex: p[1], p[2], x: axes.x, y: axes.y)?.plane == .pixel else { return nil }
        let hasTwoUnits = [x, y].allSatisfy { axis in axis.map { !$0.unit.isEmpty && $0.unit != "px" } ?? false }
        return (hasTwoUnits ? "No common unit" : "Not calibrated") + ": square pixels assumed"
    }

    /// The word for a kind.
    package static func kindName(_ kind: ImageMark.Kind) -> String {
        switch kind {
        case .distance: "Distance"
        case .angle: "Angle"
        case .profile: "Profile"
        }
    }

    /// What VoiceOver says for the row: the kind first (a profile's value starts with it), "px" as "pixels" (read as
    /// letters otherwise), the separator a pause.
    package static func spoken(_ mark: ImageMark, x: AxisCalibration?, y: AxisCalibration?, locale: Locale = UnitDisplay.reader) -> String {
        let text = value(mark, x: x, y: y, locale: locale)
            .replacing(" · ", with: ", ")
            .replacing(" px", with: " pixels")
        return mark.kind == .profile ? text : "\(kindName(mark.kind)), \(text)"
    }

    /// A profile's positions as charted — in the shown unit, the file's metres brought to nm, µm or mm like every other
    /// length, a long line's all in the unit its length reads in (`long`) — and the axis label ("px" when the profile is in pixels).
    package static func chartPositions(_ profile: LineProfile, x: AxisCalibration?, y: AxisCalibration?) -> (positions: [Double], unit: String) {
        let axes = shown(x: x, y: y)
        if profile.isPhysical, let unit = axes.unit {
            let long = long((profile.positions.last ?? 0) * axes.factor, unit: unit), factor = axes.factor * long.factor
            return (profile.positions.map { $0 * factor }, long.unit)
        }
        return (profile.positions, profile.isPhysical ? UnitDisplay.label(profile.unit) : "px")
    }

    /// Which of a long profile's samples a chart needs to look the same: the lowest and the highest of every stretch, and both ends: two a
    /// column. All of them when there are no more. A pixel without a value is neither low nor high; one a column stays as a third, where the
    /// curve breaks.
    package static func chartedSamples(_ values: [Double], columns: Int) -> [Int] {
        guard columns > 0, values.count > 2 * columns + 2 else { return Array(values.indices) }
        var kept = [0]
        for column in 0..<columns {
            let stretch = (column * values.count / columns)..<((column + 1) * values.count / columns)
            let found = stretch.filter { values[$0].isFinite }
            let places = [found.min { values[$0] < values[$1] }, found.max { values[$0] < values[$1] }, stretch.first { !values[$0].isFinite }]
            for index in places.compactMap(\.self).sorted() where index > kept[kept.count - 1] { kept.append(index) }
        }
        if kept.last != values.count - 1 { kept.append(values.count - 1) }
        return kept
    }

    /// A position along `mark`, in the unit of `chartPositions`, with the digits a length of that size has (`lengthDigits`).
    package static func position(_ value: Double, along mark: ImageMark, x: AxisCalibration?, y: AxisCalibration?, locale: Locale = UnitDisplay.reader) -> String {
        guard mark.points.count == 2 else { return UnitDisplay.number(value, digits: 4, locale: locale) }
        let axes = shown(x: x, y: y)
        let line = ImageMeasurement.distance(mark.points[0], mark.points[1], x: axes.x, y: axes.y)
        let charted = line.physical.map { $0 * long($0, unit: line.unit ?? "").factor }
        return lengthNumber(value, pixels: charted.map { value * line.pixels / $0 } ?? value, locale: locale)
    }

    /// The chart's spoken overview: how many samples, how long the line (the row's digits), the lowest and the highest value.
    package static func profileSummary(_ profile: LineProfile, of mark: ImageMark, x: AxisCalibration?, y: AxisCalibration?,
                                       locale: Locale = UnitDisplay.reader) -> String {
        guard let low = profile.samples.min(), let high = profile.samples.max() else { return "No samples" }
        let (positions, unit) = chartPositions(profile, x: x, y: y)
        let length = position(positions.last ?? 0, along: mark, x: x, y: y, locale: locale)
        let spokenUnit = unit == "px" ? "pixels" : unit
        return "\(profile.samples.count) samples over \(length) \(spokenUnit); "
            + "lowest \(UnitDisplay.number(low, digits: 6, locale: locale)), highest \(UnitDisplay.number(high, digits: 6, locale: locale))"
    }
}
