//
//  ParticlePicture.swift
//  Role: the Particles view's picture as a canvas counts it, on iPad: a box as the region that is analysed, an object's outline, the object
//        under a touch, and the one sentence there is to say. A canvas counts from the corner of the first pixel (`PictureCorner`); the
//        outlines are in image coordinates, as the marks. The Mac's overlay draws the same outline and the same tint.
//

import CoreGraphics
import Foundation
import ImagoCore
import ShellUndo
import TEMBase
import TEMCore

/// One gesture on a region's box, from the touch to the lift.
package nonisolated protocol RegionBoxGesture: Sendable {
    /// - Parameters:
    ///   - start: The region before the touch; nil where none is drawn yet.
    ///   - box: Two opposite corners as the canvas has them: the one that stays, then the one in hand.
    init(start: PixelCrop?, box: [CGPoint])

    /// The region the box stands for now; nil where it is none.
    func region(of box: [CGPoint], width: Int, height: Int) -> PixelCrop?
}

extension FFTBoxGesture: RegionBoxGesture {}

package nonisolated extension PixelCrop {
    /// The region's box on a canvas: the edges of its pixels, top left and bottom right.
    var canvasBox: [CGPoint] { [CGPoint(x: col, y: row), CGPoint(x: col + width, y: row + height)] }
}

/// The box of the region to analyse: any shape, on whole pixels, two or more each way.
package nonisolated struct ParticleBoxGesture: RegionBoxGesture, Equatable {
    /// The region while the whole box moves, which keeps its size; nil while it is drawn or resized.
    package let moved: PixelCrop?

    package init(start: PixelCrop?, box: [CGPoint]) {
        guard let start, box.count == 2, abs(abs(box[1].x - box[0].x) - Double(start.width)) < 1e-6,
              abs(abs(box[1].y - box[0].y) - Double(start.height)) < 1e-6 else {
            moved = nil
            return
        }
        moved = start
    }

    package func region(of box: [CGPoint], width: Int, height: Int) -> PixelCrop? {
        guard box.count == 2 else { return nil }
        func edge(_ value: CGFloat, _ limit: Int) -> Int { Int(min(max(value.rounded(), 0), CGFloat(max(limit, 0)))) }
        let left = edge(min(box[0].x, box[1].x), width), top = edge(min(box[0].y, box[1].y), height)
        if let moved {
            guard moved.width <= width, moved.height <= height else { return nil }
            return PixelCrop(row: min(top, height - moved.height), col: min(left, width - moved.width), height: moved.height, width: moved.width)
        }
        let across = edge(max(box[0].x, box[1].x), width) - left, down = edge(max(box[0].y, box[1].y), height) - top
        return across >= 2 && down >= 2 ? PixelCrop(row: top, col: left, height: down, width: across) : nil
    }
}

package nonisolated extension ParticleObject {
    /// The ellipse of the object's moments in image coordinates: 64 steps round its centroid, the long axis turned from +x toward +y. The last
    /// point is the first again.
    var outline: [CGPoint] {
        let a = moments.axisMajorLength / 2, b = moments.axisMinorLength / 2
        let angle = moments.orientationDegrees * .pi / 180, cosine = cos(angle), sine = sin(angle)
        return (0...64).map { step in
            let turn = Double(step) / 64 * 2 * .pi
            let u = a * cos(turn), v = b * sin(turn)
            return CGPoint(x: centroidCol + u * cosine - v * sine, y: centroidRow + u * sine + v * cosine)
        }
    }
}

package nonisolated extension ParticleScale {
    /// The same scale in nanometres where a pixel is far under a micrometre: "78.3 nm", not "0.0783 µm". For lengths and areas a person reads;
    /// the CSV and the density keep the image's own unit.
    var forReading: ParticleScale {
        unit == UnitDisplay.label("um") && perPixel < 0.1 ? ParticleScale(perPixel: perPixel * 1000, unit: UnitDisplay.label("nm")) : self
    }
}

package nonisolated extension ParticleReport {
    /// The object a touch means: the one whose pixel it is, else the one with the nearest middle no farther than `reach`. Nil beside all.
    ///
    /// - Parameters:
    ///   - point: On the canvas.
    ///   - reach: In image pixels, so that it is one distance on screen at every zoom.
    func object(at point: CGPoint, reach: Double) -> ParticleObject? {
        let at = PictureCorner.imagePoint(point), col = Int(at.x.rounded()), row = Int(at.y.rounded())
        if col >= 0, col < labels.width, row >= 0, row < labels.height {
            let label = labels.labels[row * labels.width + col]
            if label != 0, let object = objects.first(where: { $0.id == label }) { return object }
        }
        func distance(_ object: ParticleObject) -> Double { hypot(object.centroidCol - at.x, object.centroidRow - at.y) }
        return objects.min { distance($0) < distance($1) }.flatMap { distance($0) <= reach ? $0 : nil }
    }
}

package nonisolated extension ParticleMask {
    /// The mask as a picture of its own size: red and see-through where it is on, clear elsewhere.
    var tint: CGImage? {
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        for (i, on) in mask.enumerated() where on { rgba[4 * i] = 255; rgba[4 * i + 1] = 60; rgba[4 * i + 2] = 60; rgba[4 * i + 3] = 110 }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData), let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: sRGB,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil,
                       shouldInterpolate: false, intent: .defaultIntent)
    }
}

/// What there is to say about the particles, the most pressing first, for a bottom line that has room for one sentence.
package nonisolated enum ParticleSituation: Equatable {
    case finding
    /// The last run came to no end, and why.
    case failed(String)
    case notFoundYet(ParticleSettings.Polarity)
    /// The particles listed were found with other settings.
    case stale
    case selected(ParticleObject)
    case found(ParticleSummary)
}

package extension ParticleAnalysis {
    var situation: ParticleSituation {
        if isComputing { return .finding }
        if let failure { return .failed(failure) }
        guard let report else { return .notFoundYet(settings.polarity) }
        guard isCurrent else { return .stale }
        if let object = report.objects.first(where: { $0.id == selectedLabel }) { return .selected(object) }
        return .found(report.summary)
    }

    /// One position of a drag on the region's box, which `steps.endDrag()` ends: the whole drag is one step, named after what it did.
    func dragBox(to region: PixelCrop, undoManager: UndoManager?) {
        steps.drag({ before, after in
            guard let old = before.region, let new = after.region else { return .drawRegion }
            return old.width == new.width && old.height == new.height ? .moveRegion : .resizeRegion
        }, in: undoManager) { $0.setRegion(region) }
    }
}
