//
//  MarkDrawing.swift
//  Role: the shape of a measured mark, one for the screen (`ImageMarksOverlay`), the PNG (`ImageExport.drawMarks`) and the figure
//        (`FigureExport.markLayers`): the marks' yellow, the ticks across the ends of a distance or a profile, and where a value sits
//        beside its mark. Geometry only, in the unit the caller draws in (screen points, export pixels, figure points).
//

import CoreGraphics

package nonisolated enum MarkDrawing {
    /// The marks' yellow in sRGB: EMSuiteUI's `MarkInk.measure`, which this module cannot import (`MarkDrawingTests` holds the two
    /// together).
    package static let yellow = (red: 1.0, green: 214.0 / 255, blue: 10.0 / 255)

    /// The length of the short line across each end of a distance or a profile, in screen points: it shows where the measured line ends,
    /// which a ring round the end covered.
    package static let tick: CGFloat = 10
    /// How far a value stands off its line, in screen points: clear of a tick.
    package static let labelGap: CGFloat = 7

    /// The ticks across both ends of the line from `a` to `b`, each as its two ends; none for a line without a length.
    package static func ticks(from a: CGPoint, to b: CGPoint, length: CGFloat) -> [(CGPoint, CGPoint)] {
        let dx = b.x - a.x, dy = b.y - a.y, line = hypot(dx, dy)
        guard line > 0 else { return [] }
        let nx = -dy / line * length / 2, ny = dx / line * length / 2
        return [a, b].map { (CGPoint(x: $0.x - nx, y: $0.y - ny), CGPoint(x: $0.x + nx, y: $0.y + ny)) }
    }

    /// The point a mark's value belongs to, and the direction (of length 1) in which it leaves the mark: from the middle of a line to its
    /// side, from the vertex of an angle to its outside. nil without two or three points.
    package static func labelAnchor(_ points: [CGPoint]) -> (at: CGPoint, away: CGVector)? {
        switch points.count {
        case 2:
            return (CGPoint(x: (points[0].x + points[1].x) / 2, y: (points[0].y + points[1].y) / 2), side(of: points[0], points[1]))
        case 3:
            let a = direction(from: points[1], to: points[0]), c = direction(from: points[1], to: points[2])
            let inside = CGVector(dx: a.dx + c.dx, dy: a.dy + c.dy), length = hypot(inside.dx, inside.dy)
            // Two arms on one line have no outside: beside them, as beside a line.
            guard length > 1e-3 else { return (points[1], side(of: points[0], points[2])) }
            return (points[1], CGVector(dx: -inside.dx / length, dy: -inside.dy / length))
        default:
            return nil
        }
    }

    /// The box of a label of `size` that leaves `anchor` in the direction `away`, `gap` clear of the mark, and stays `margin` inside a
    /// picture of `bounds`, so a mark near an edge still shows its value.
    package static func labelBox(of size: CGSize, at anchor: CGPoint, away: CGVector, gap: CGFloat, margin: CGFloat, in bounds: CGSize) -> CGRect {
        // Half the box's extent along `away`: the nearest corner or side is then `gap` from the line through the anchor.
        let reach = abs(away.dx) * size.width / 2 + abs(away.dy) * size.height / 2 + gap
        let x = anchor.x + away.dx * reach - size.width / 2, y = anchor.y + away.dy * reach - size.height / 2
        return CGRect(x: min(max(x, margin), max(bounds.width - size.width - margin, margin)),
                      y: min(max(y, margin), max(bounds.height - size.height - margin, margin)), width: size.width, height: size.height)
    }

    /// The side of a line its value stands on: above a flat one, to the right of a steep one.
    private static func side(of a: CGPoint, _ b: CGPoint) -> CGVector {
        let along = direction(from: a, to: b)
        let across = CGVector(dx: along.dy, dy: -along.dx)
        let turned = abs(across.dx) > abs(across.dy) ? across.dx < 0 : across.dy > 0
        return turned ? CGVector(dx: -across.dx, dy: -across.dy) : across
    }

    /// From `a` to `b` with length 1; to the right for two equal points.
    private static func direction(from a: CGPoint, to b: CGPoint) -> CGVector {
        let dx = b.x - a.x, dy = b.y - a.y, length = hypot(dx, dy)
        return length > 0 ? CGVector(dx: dx / length, dy: dy / length) : CGVector(dx: 1, dy: 0)
    }
}
