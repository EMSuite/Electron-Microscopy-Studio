//
//  HandScale.swift
//  Role: a pixel size set by hand (#1317): a line of `pixels` over a known `length` in `unit` gives `length / pixels` per pixel,
//        the same on x and y, as ImageJ's Set Scale does. Pure: the arithmetic, the axis it gives an image, the sentence the
//        exports and the record carry, and its node in the session lineage (kind `set_scale`), so the scale travels with the
//        image's sidecar. The file's own calibration is never changed: the session keeps it beside the image.
//
//  THE NODE (kind `set_scale`): parameters `pixels`, `length` (each a `SessionLineage.coordinateString`), `unit` (pm, nm, µm
//  or mm) and `object` (the opened image's); results `scale` (the pixel size) and `unit`. A lineage holds at most one live
//  node of the kind for an object: setting the scale again replaces it, Use the File's Calibration removes it.
//

import Foundation
import ImagoCore
import TEMBase

package nonisolated struct HandScale: Sendable, Equatable {
    /// The units Set Scale offers, smallest first.
    package static let units = ["pm", "nm", "µm", "mm"]
    package static let nodeKind = "set_scale"

    /// The line's length in image pixels.
    package let pixels: Double
    /// The length the line is known to span, in `unit`.
    package let length: Double
    package let unit: String

    /// Nil unless both numbers are finite and above zero and the unit is one of `units`.
    package init?(pixels: Double, length: Double, unit: String) {
        guard pixels.isFinite, length.isFinite, pixels > 0, length > 0, Self.units.contains(unit), (length / pixels).isFinite,
              length / pixels > 0 else { return nil }
        self.pixels = pixels
        self.length = length
        self.unit = unit
    }

    /// The pixel size, `unit` per pixel.
    package var perPixel: Double { length / pixels }

    /// The axis both directions of the image take.
    package var axis: AxisCalibration { AxisCalibration(scale: perPixel, unit: unit, origin: 0) }

    /// The length in pixels of a line between two image points (a pixel's centre at integers).
    package static func pixels(from a: ImagePoint, to b: ImagePoint) -> Double {
        ((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y)).squareRoot()
    }

    /// "Pixel size set by hand from a line of 741.3 px = 100 µm": the sentence an export's header, the methods record and the
    /// Info panel carry. Locale-free (a point), as every written record is.
    package var sentence: String {
        "Pixel size set by hand from a line of \(UnitDisplay.number(pixels, digits: 6, locale: UnitDisplay.point)) px = "
            + "\(UnitDisplay.number(length, digits: 6, locale: UnitDisplay.point)) \(unit)"
    }

    // MARK: The lineage node

    package func parameters(object: String) -> [String: String] {
        ["pixels": SessionLineage.coordinateString(pixels), "length": SessionLineage.coordinateString(length), "unit": unit,
         "object": object]
    }

    package var results: [String: String] {
        ["scale": SessionLineage.coordinateString(perPixel), "unit": unit]
    }

    /// The scale a node records, or nil: another kind, a removed node, or numbers and a unit `init` refuses.
    package init?(node: SessionLineage.Node) {
        guard node.kind == Self.nodeKind, node.removed == nil,
              let pixels = node.parameters["pixels"].flatMap(SessionLineage.coordinate(from:)),
              let length = node.parameters["length"].flatMap(SessionLineage.coordinate(from:)),
              let unit = node.parameters["unit"] else { return nil }
        self.init(pixels: pixels, length: length, unit: unit)
    }

    /// The scale `lineage` holds for `object`: its last live `set_scale` node that reads, with the node's id.
    package static func latest(in lineage: SessionLineage, object: String) -> (id: String, scale: HandScale)? {
        for node in lineage.nodes.reversed() where node.parameters["object"] == object {
            if let scale = HandScale(node: node) { return (node.id, scale) }
        }
        return nil
    }
}

extension CalibratedImage {
    /// This image measured with `scale` on both axes, the same pixels: its notes say so, so every export of it does.
    package func withHandScale(_ scale: HandScale) -> CalibratedImage {
        CalibratedImage(width: width, height: height, stored: stored, x: scale.axis, y: scale.axis, fileName: fileName, source: source,
                        voltage: voltage, notes: notes + [scale.sentence])
    }
}
