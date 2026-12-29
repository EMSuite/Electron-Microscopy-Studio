//
//  MarkFormat.swift
//  Role: what a mark's value reads as in the Image room, on the Mac and on iPad. The units are the FILE's (Velox writes metres): a metre
//        axis is brought to nm, µm or mm (`DisplaySampling`) before it is measured, so every length comes out in the unit it is shown in.
//

import Foundation
import ImagoCore
import TEMBase
import TEMCore

/// What a mark's value reads as, pure so a test pins it. A length is `UnitDisplay.number` at 4
/// significant digits (a profile's at 3), an angle one decimal; the unit label is `UnitDisplay.label`. Every function takes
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

    /// The row's text: "12.43 nm · 50.02 px", or "50.02 px" uncalibrated; "63.2°", with " (pixel grid)" when the angle
    /// was taken on the pixel grid (no common physical unit); "Profile · 25.1 nm" / "Profile · 50 px"; "—" for an angle
    /// with an arm of zero length.
    package static func value(_ mark: ImageMark, x: AxisCalibration?, y: AxisCalibration?, locale: Locale = .autoupdatingCurrent) -> String {
        guard mark.points.count == mark.kind.pointCount else { return "—" }
        let axes = shown(x: x, y: y)
        let p = mark.points
        switch mark.kind {
        case .distance:
            let length = ImageMeasurement.distance(p[0], p[1], x: axes.x, y: axes.y)
            let pixels = "\(UnitDisplay.number(length.pixels, digits: 4, locale: locale)) px"
            guard let physical = length.physical, let unit = length.unit else { return pixels }
            return "\(UnitDisplay.number(physical, digits: 4, locale: locale)) \(UnitDisplay.label(unit)) · \(pixels)"
        case .angle:
            guard let angle = ImageMeasurement.angle(p[0], vertex: p[1], p[2], x: axes.x, y: axes.y) else { return "—" }
            let degrees = UnitDisplay.fixed(angle.degrees, places: 1, locale: locale)
            return angle.plane == .pixel ? "\(degrees)° (pixel grid)" : "\(degrees)°"
        case .profile:
            let length = ImageMeasurement.distance(p[0], p[1], x: axes.x, y: axes.y)
            guard let physical = length.physical, let unit = length.unit else {
                return "Profile · \(UnitDisplay.number(length.pixels, digits: 3, locale: locale)) px"
            }
            return "Profile · \(UnitDisplay.number(physical, digits: 3, locale: locale)) \(UnitDisplay.label(unit))"
        }
    }

    /// The one value beside a mark on the picture: the length in the shown unit, or in pixels without one; the angle, whose doubt
    /// (`angleDoubt`) stands elsewhere.
    package static func short(_ mark: ImageMark, x: AxisCalibration?, y: AxisCalibration?, locale: Locale = .autoupdatingCurrent) -> String {
        let parts = value(mark, x: x, y: y, locale: locale).replacing(" (pixel grid)", with: "").components(separatedBy: " \u{00B7} ")
        return (mark.kind == .profile ? parts.last : parts.first) ?? ""
    }

    /// The value where no other words stand beside it (a list, a copy): as `short`, an angle with its doubt.
    package static func alone(_ mark: ImageMark, x: AxisCalibration?, y: AxisCalibration?, locale: Locale = .autoupdatingCurrent) -> String {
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
    package static func spoken(_ mark: ImageMark, x: AxisCalibration?, y: AxisCalibration?, locale: Locale = .autoupdatingCurrent) -> String {
        let text = value(mark, x: x, y: y, locale: locale)
            .replacing(" · ", with: ", ")
            .replacing(" px", with: " pixels")
        return mark.kind == .profile ? text : "\(kindName(mark.kind)), \(text)"
    }

    /// A profile's positions as charted — in the shown unit, the file's metres brought to nm, µm or mm like every other
    /// length — and the axis label ("px" when the profile is in pixels).
    package static func chartPositions(_ profile: LineProfile, x: AxisCalibration?, y: AxisCalibration?) -> (positions: [Double], unit: String) {
        let axes = shown(x: x, y: y)
        if profile.isPhysical, let unit = axes.unit {
            return (profile.positions.map { $0 * axes.factor }, unit)
        }
        return (profile.positions, profile.isPhysical ? UnitDisplay.label(profile.unit) : "px")
    }

    /// Which of a long profile's samples a chart needs to look the same: the lowest and the highest of every stretch, and both ends, at most
    /// two a column. All of them when there are no more.
    package static func chartedSamples(_ values: [Double], columns: Int) -> [Int] {
        guard columns > 0, values.count > 2 * columns + 2 else { return Array(values.indices) }
        var kept = [0]
        for column in 0..<columns {
            let stretch = (column * values.count / columns)..<((column + 1) * values.count / columns)
            guard let low = stretch.min(by: { values[$0] < values[$1] }), let high = stretch.max(by: { values[$0] < values[$1] }) else { continue }
            for index in [min(low, high), max(low, high)] where index > kept[kept.count - 1] { kept.append(index) }
        }
        if kept.last != values.count - 1 { kept.append(values.count - 1) }
        return kept
    }

    /// The chart's spoken overview: how many samples, how long the line, the lowest and the highest value.
    package static func profileSummary(_ profile: LineProfile, positions: [Double], unit: String,
                               locale: Locale = .autoupdatingCurrent) -> String {
        guard let low = profile.samples.min(), let high = profile.samples.max() else { return "No samples" }
        let length = positions.last ?? 0
        let spokenUnit = unit == "px" ? "pixels" : unit
        return "\(profile.samples.count) samples over \(UnitDisplay.number(length, digits: 3, locale: locale)) \(spokenUnit); "
            + "lowest \(UnitDisplay.number(low, digits: 6, locale: locale)), highest \(UnitDisplay.number(high, digits: 6, locale: locale))"
    }
}
