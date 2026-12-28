//
//  LengthReading.swift
//  Role: a distance on an image as the app writes it, for every platform: ImagoKit's `ImageMeasurement.distance` over the axes in force, a
//        metre axis in the unit one of its pixels reads in (`ScaleBarMath.shown`), four significant digits (`UnitDisplay`). The Mac's Image
//        room writes the same words through `MarkFormat.value`; `LengthReadingTests` holds the two together.
//

import Foundation
import ImagoCore

package nonisolated enum LengthReading {
    /// `x` and `y` as lengths are shown: a metre pair in nm, µm or mm, one unit for both, chosen by the larger pixel; any other pair as it is.
    package static func axes(x: AxisCalibration?, y: AxisCalibration?) -> (x: AxisCalibration?, y: AxisCalibration?) {
        guard let scales = ImageMeasurement.physicalScales(x: x, y: y) else { return (x, y) }
        let reference = max(scales.sx, scales.sy)
        return (x.map { ScaleBarMath.shown($0, reference: reference) }, y.map { ScaleBarMath.shown($0, reference: reference) })
    }

    /// "12.43 nm · 50.02 px", or "50.02 px" when the axes state no common unit.
    package static func words(from a: PixelPoint, to b: PixelPoint, x: AxisCalibration?, y: AxisCalibration?,
                              locale: Locale = .autoupdatingCurrent) -> String {
        let shown = axes(x: x, y: y)
        let length = ImageMeasurement.distance(a, b, x: shown.x, y: shown.y)
        let pixels = "\(UnitDisplay.number(length.pixels, digits: 4, locale: locale)) px"
        guard let physical = length.physical, let unit = length.unit else { return pixels }
        return "\(UnitDisplay.number(physical, digits: 4, locale: locale)) \(UnitDisplay.label(unit)) · \(pixels)"
    }
}
