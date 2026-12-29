//
//  ImageReadout.swift
//  Role: the pixel under a pointer or a finger in words, and what a picture's scale bar measures, on the Mac and on iPad. Pure, so a test pins both.
//

import Foundation
import ImagoCore
import TEMBase
import TEMCore

/// The status line's readout over a picture: the pixel under the pointer and its raw value (the file's numbers, not the display
/// range), in the EDS maps' words ("x 96, y 412 · 9744"). nil off the pixels.
package nonisolated enum ImageReadout {
    package static func text(_ image: CalibratedImage, at q: ImagePoint) -> String? {
        let c = Int(q.x.rounded()), r = Int(q.y.rounded())
        guard c >= 0, c < image.width, r >= 0, r < image.height else { return nil }
        return "x \(c), y \(r) · \(number(image.value(at: r * image.width + c)))"
    }

    /// Five significant digits in the reader's locale; a pixel without a finite value reads as the system writes it ("NaN").
    private static func number(_ value: Float) -> String {
        value.isFinite ? UnitDisplay.number(Double(value), digits: 5) : Double(value).formatted(.number.grouping(.never).precision(.significantDigits(1...5)))
    }

    /// The pixel readout, then the found object under the pointer when there is one: "x 30, y 30 · 100 · object 2: 15.9 × 6.1 nm", its
    /// length and width (ImagoKit's moments) in the scale's unit, "(edge)" when it is cut by the image edge. `particles` nil: the pixel alone.
    package static func text(_ image: CalibratedImage, at q: ImagePoint, particles: ParticleReport?, scale: ParticleScale) -> String? {
        guard let pixel = text(image, at: q) else { return nil }
        guard let report = particles, report.width == image.width, report.height == image.height else { return pixel }
        let c = Int(q.x.rounded()), r = Int(q.y.rounded())
        let label = report.labels.labels[r * report.width + c]
        guard label > 0, let object = report.objects.first(where: { $0.id == label }) else { return pixel }
        let m = object.moments
        let size = "\(ParticleFormat.number(m.lengthPx * scale.perPixel)) × \(ParticleFormat.number(m.widthPx * scale.perPixel)) \(scale.unit)"
        return pixel + " · object \(label): " + size + (object.touchesEdge ? " (edge)" : "")
    }
}

/// What the image pane's scale bar measures, pure so a test pins the pane's own numbers.
package enum ImageScaleBar {
    /// The sampling along the screen horizontal: x's, or pixels when x is not calibrated. A metre axis is measured in
    /// the unit the image's width reads in (`DisplaySampling`), so the bar says "10 nm", not "1e-08 m"; `ScaleBar`
    /// then re-reads its length in the unit that suits it (nm, µm or mm), so this unit is where the bar STARTS.
    package static func sampling(_ image: CalibratedImage) -> (perPixel: Double, label: String) {
        let s = ScaleBarMath.sampling(x: image.x, y: image.y, width: image.width, height: image.height, unitLabel: UnitDisplay.label)
        return (s.perPixel, s.unit)
    }

    /// Physical units per screen point: at zoom 1 the box's width spans the image's `imageWidth` pixels.
    package static func unitsPerPoint(perPixel: Double, imageWidth: Int, boxWidth: CGFloat, zoom: CGFloat) -> Double {
        perPixel * Double(imageWidth) / Double(boxWidth) / Double(zoom)
    }
}
