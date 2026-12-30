//
//  STEMDial.swift
//  Role: the STEM detector as a picture a finger can hold: the angles collected as a disc, the ring's two edges on it, which edge a finger
//        means and where a drag puts it, and how bright each angle is. Geometry and numbers only; the view draws them.
//

import CoreGraphics
import Foundation
import TEMCore

package nonisolated struct STEMDial: Equatable, Sendable {
    package enum Edge: CaseIterable, Sendable { case inner, outer }

    /// The largest angle collected, mrad: the disc's edge.
    package let collectedMrad: Double
    /// The side of the square it is drawn in, points.
    package let side: Double
    /// The part of the square the disc fills: a handle on its edge stays on the picture.
    private static let filled = 0.9

    package init(collectedMrad: Double, side: Double) {
        self.collectedMrad = max(collectedMrad, STEMSettings.ringMrad)
        self.side = max(side, 1)
    }

    package var pointsPerMrad: Double { side / 2 * Self.filled / collectedMrad }
    package var centre: CGPoint { CGPoint(x: side / 2, y: side / 2) }

    package func radius(_ mrad: Double) -> Double { mrad * pointsPerMrad }

    package func mrad(at point: CGPoint) -> Double { hypot(point.x - centre.x, point.y - centre.y) / pointsPerMrad }

    /// Where the handle of `edge` stands: the two on different sides, so a thin ring's do not cover each other.
    package func handle(_ edge: Edge, of band: STEMBand) -> CGPoint {
        let r = radius(edge == .inner ? band.inner : band.outer)
        return edge == .inner ? CGPoint(x: centre.x - r, y: centre.y) : CGPoint(x: centre.x + r * 0.5.squareRoot(), y: centre.y + r * 0.5.squareRoot())
    }

    /// The edge a finger at `point` takes hold of, anywhere round the ring: the nearer one within `reach`; nil in the open, where a touch
    /// means neither. Of two edges too close for a finger it is the one whose handle is nearer, and for a small disc the outer one.
    package func edge(at point: CGPoint, of band: STEMBand, reach: Double) -> Edge? {
        let fromCentre = hypot(point.x - centre.x, point.y - centre.y)
        let inner = abs(fromCentre - radius(band.inner)), outer = abs(fromCentre - radius(band.outer))
        guard min(inner, outer) <= reach else { return nil }
        guard radius(band.outer) - radius(band.inner) < reach / 2 else { return inner < outer ? .inner : .outer }
        func toHandle(_ edge: Edge) -> Double {
            let handle = handle(edge, of: band)
            return hypot(point.x - handle.x, point.y - handle.y)
        }
        return band.inner > 0 && toHandle(.inner) < toHandle(.outer) ? .inner : .outer
    }

    /// `band` as it was when the finger came down, with `edge` moved by as many mrad as the finger went in or out since. The edges keep a
    /// ring's width between them and stay inside the angles collected.
    package func dragging(_ edge: Edge, of band: STEMBand, from start: CGPoint, to now: CGPoint) -> STEMBand {
        moving(edge, of: band, by: mrad(at: now) - mrad(at: start))
    }

    package func moving(_ edge: Edge, of band: STEMBand, by mrad: Double) -> STEMBand {
        var moved = band
        switch edge {
        case .inner: moved.inner = min(max(band.inner + mrad, 0), band.outer - STEMSettings.ringMrad)
        case .outer: moved.outer = max(min(band.outer + mrad, collectedMrad), band.inner + STEMSettings.ringMrad)
        }
        return moved.snapped()
    }

    /// How bright each angle is drawn, 0 to 1, from the profile's intensity in each ring: per area of the pattern, on a log scale from the
    /// darkest ring to the brightest, over a thousand at least. A ring nothing reached is black.
    package static func shades(angles: [Double], intensities: [Double]) -> [Double] {
        // Rings are equally wide, so a ring's area goes with its angle.
        var perArea: [Double] = []
        for (angle, intensity) in zip(angles, intensities) {
            let isReached = angle > 0 && intensity > 0
            perArea.append(isReached ? log10(intensity / angle) : -Double.infinity)
        }
        let reached = perArea.filter { $0.isFinite }
        guard let top = reached.max(), let least = reached.min() else { return perArea.map { _ in 0 } }
        let floor = min(least, top - 3), span = top - floor
        return perArea.map { value -> Double in value.isFinite ? (value - floor) / span : 0 }
    }
}
