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

    /// The ring and its centre after the line from its centre to its point went from `before` to `line`. When both ends moved alike (an arrow
    /// key, VoiceOver, a finger on the line between them) only the point is meant: the centre is the beam's, and stays.
    package func following(_ line: [CGPoint], from before: [CGPoint]) -> (ring: RingInHand, centre: CGPoint) {
        let isShifted = line[0] != before[0] && abs((line[1].x - before[1].x) - (line[0].x - before[0].x)) < 1e-6
            && abs((line[1].y - before[1].y) - (line[0].y - before[0].y)) < 1e-6
        let centre = isShifted ? before[0] : line[0]
        return (through(line[1], about: centre), centre)
    }

    package func point(about centre: CGPoint) -> CGPoint {
        CGPoint(x: centre.x + radius * cos(angle), y: centre.y + radius * sin(angle))
    }

    /// The same ring held where a finger reaches it: its point turned into the picture where it is outside. As it is when no part of it is inside.
    package func reachable(about centre: CGPoint, in size: CGSize) -> RingInHand {
        let picture = CGRect(origin: .zero, size: size)
        guard !picture.contains(point(about: centre)) else { return self }
        for step in 1...36 {
            for turn in [Double(step), -Double(step)] {
                var turned = self
                turned.angle += turn * .pi / 36
                if picture.contains(turned.point(about: centre)) { return turned }
            }
        }
        return self
    }

    /// The radii between which a fit looks for the ring, to a tenth of a pixel: what the app says is what the fit reads.
    package var annulus: (inner: Double, outer: Double) {
        let reach = reach ?? max(3, radius / 12)
        return ((max(radius - reach, 1) * 10).rounded() / 10, ((radius + reach) * 10).rounded() / 10)
    }
}
