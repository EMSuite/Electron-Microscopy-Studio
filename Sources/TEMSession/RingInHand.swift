//
//  RingInHand.swift
//  Role: the ring a finger drags over a diffraction pattern before it is fitted, held at the pattern's centre and at one point of the ring:
//        its radius, where that point stands, and the annulus in which a fit looks for the real ring.
//

import CoreGraphics
import Foundation

/// Lengths in the pattern's pixels. Nothing here is a measurement: the numbers come from the fit (`DiffractionAnalysis.fitRing`).
package nonisolated struct RingInHand: Equatable, Sendable {
    package var radius: Double
    /// Where the point stands on the ring, from the picture's horizontal towards its lower edge, radians.
    package var angle: Double
    /// How far to each side of the ring a fit looks; nil: a twelfth of the radius, at least three pixels.
    package var reach: Double?

    /// The ring a pattern opens with: a fifth of its shorter side, its point to the lower right.
    package init(in size: CGSize) {
        radius = (min(size.width, size.height) / 5).rounded()
        angle = .pi / 4
    }

    /// The ring through `point` about `centre`. Under two pixels there is no ring, only the beam.
    package func through(_ point: CGPoint, about centre: CGPoint) -> RingInHand {
        let dx = point.x - centre.x, dy = point.y - centre.y
        var ring = self
        ring.radius = max(hypot(dx, dy), 2)
        ring.angle = atan2(dy, dx)
        return ring
    }

    package func point(about centre: CGPoint) -> CGPoint {
        CGPoint(x: centre.x + radius * cos(angle), y: centre.y + radius * sin(angle))
    }

    /// The radii between which a fit looks for the ring, to a tenth of a pixel: what the app says is what the fit reads.
    package var annulus: (inner: Double, outer: Double) {
        let reach = reach ?? max(3, radius / 12)
        return ((max(radius - reach, 1) * 10).rounded() / 10, ((radius + reach) * 10).rounded() / 10)
    }
}
