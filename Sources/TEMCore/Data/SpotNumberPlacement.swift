//
//  SpotNumberPlacement.swift
//  Role: the rings of the spots measured on a transform and where their numbers stand, so that every number can be matched with its ring.
//        Spots a few points apart (a superlattice, a split reflection) had rings of 7 points lying over each other and their numbers in a
//        row far out. A ring now reaches half the way to its nearest neighbour, and a number stands beside its own ring or, where another
//        ring is about as near, a step away with a thin line to its own. Pure: points in, circles, boxes and lines out.
//

import Foundation

package nonisolated enum SpotNumberPlacement {
    /// The radius of a ring with room around it, and the least one: smaller, it is a dot on its own peak. Points.
    package static let largestRadius = 7.0, smallestRadius = 4.0
    /// From a ring to the number beside it, and how much nearer its own ring a number has to be than any other one. Points.
    static let gap = 3.0, lead = 3.0
    /// From a ring to a number that has a line, tried in this order. The first is the shortest line that still reads as one.
    static let lineLengths = [8.0, 13, 19, 26, 34, 43, 53, 64]
    /// The longest line that a number takes to keep off every other ring. Beyond it, a short line across a neighbour's ring reads better.
    static let longestDetour = 34.0
    /// The directions tried about a ring, the way out from the transform's centre first, then to its two sides in turn.
    static let directions = 16

    /// One number: its plate, top-leading `low` to bottom-trailing `high`, and the line from its ring's edge to the plate where it has one.
    package struct Placed: Sendable, Equatable {
        package let low: SIMD2<Double>
        package let high: SIMD2<Double>
        package let line: Line?
    }

    package struct Line: Sendable, Equatable {
        package let from: SIMD2<Double>
        package let to: SIMD2<Double>
    }

    /// Each ring's radius: half the way to the nearest other spot, within the two bounds. Below the least one the rings of the closest spots
    /// still cross, and their centres can be told apart.
    package static func radii(_ points: [SIMD2<Double>]) -> [Double] {
        points.indices.map { i in
            let nearest = points.indices.reduce(Double.infinity) { $1 == i ? $0 : min($0, length(points[$1] - points[i])) }
            return min(max(nearest / 2, smallestRadius), largestRadius)
        }
    }

    /// The place of every number, in the order of `points`; nil for a spot whose ring lies wholly off the picture.
    ///
    /// - Parameters:
    ///   - radii: The rings' radii (`radii(_:)`, or one the caller draws at its own scale).
    ///   - sizes: The size of each number's plate.
    ///   - centre: The transform's centre: a number goes outward from it where it can, away from the bright core.
    ///   - bounds: The picture's size; every plate lies inside it.
    ///   - taken: The plate of the scale bar, and of whatever else stands on the picture before the numbers.
    package static func place(_ points: [SIMD2<Double>], radii: [Double], sizes: [SIMD2<Double>], centre: SIMD2<Double>,
                              in bounds: SIMD2<Double>, taken: [(low: SIMD2<Double>, high: SIMD2<Double>)] = []) -> [Placed?] {
        var placed = [Placed?](repeating: nil, count: points.count)
        guard radii.count == points.count, sizes.count == points.count else { return placed }
        let shown = points.indices.filter { i in
            let p = points[i], r = radii[i]
            return p.x.isFinite && p.y.isFinite && p.x > -r && p.y > -r && p.x < bounds.x + r && p.y < bounds.y + r
        }
        // The freest spot chooses first: the ends of a row take the places beside their own rings, and the ones between get the lines.
        let queue = shown.map { i in
            (index: i, crowding: shown.reduce(0.0) { $1 == i ? $0 : $0 + 1 / max(length(points[$1] - points[i]), 1) })
        }
        let order = queue.sorted { $0.crowding != $1.crowding ? $0.crowding < $1.crowding : $0.index < $1.index }.map(\.index)
        let rings = shown.map { (index: $0, centre: points[$0], radius: radii[$0]) }
        let before = taken.map { Placed(low: $0.low, high: $0.high, line: nil) }
        for i in order {
            let others = rings.filter { $0.index != i }.map { (centre: $0.centre, radius: $0.radius) }
            placed[i] = number(at: points[i], radius: radii[i], size: sizes[i], outward: points[i] - centre, bounds: bounds, others: others,
                               standing: before + placed.compactMap { $0 })
        }
        return placed
    }

    // MARK: - One number

    private static func number(at p: SIMD2<Double>, radius: Double, size: SIMD2<Double>, outward: SIMD2<Double>, bounds: SIMD2<Double>,
                               others: [(centre: SIMD2<Double>, radius: Double)], standing: [Placed]) -> Placed {
        // A spot on the centre itself has no way out: up and to the right, as a value stands beside a mark.
        let first = length(outward) > 0.5 ? atan2(outward.y, outward.x) : -Double.pi / 4
        let ways = (0..<directions).map { k -> SIMD2<Double> in
            let angle = first + Double((k + 1) / 2) * (k % 2 == 0 ? -1 : 1) * 2 * Double.pi / Double(directions)
            return SIMD2(cos(angle), sin(angle))
        }
        func candidate(_ way: SIMD2<Double>, _ reach: Double, line: Bool) -> Placed {
            let half = size / 2, middle = p + way * distance(toBoxOf: half, along: way, clearance: radius + reach)
            let low = middle - half, high = middle + half
            let near = pointwiseMin(pointwiseMax(p, low), high)
            return Placed(low: low, high: high, line: line ? Line(from: p + (near - p) / max(length(near - p), 0.001) * radius, to: near) : nil)
        }
        func isInside(_ box: Placed) -> Bool { box.low.x >= 0 && box.low.y >= 0 && box.high.x <= bounds.x && box.high.y <= bounds.y }
        /// Clear of every plate and line that stands; `air` is what it keeps to another spot's ring.
        func isFree(_ box: Placed, air: Double) -> Bool {
            for other in standing {
                if meet(box, other) { return false }
                if let line = other.line, crosses(line, box) { return false }
                if let line = box.line, crosses(line, other) { return false }
                if let line = box.line, let theirs = other.line, crosses(line, theirs) { return false }
            }
            return others.allSatisfy { distance(from: $0.centre, to: box) - $0.radius >= air }
        }
        for way in ways {
            let box = candidate(way, gap, line: false)
            if isInside(box), isFree(box, air: gap + lead) { return box }
        }
        // First a line that passes every other ring, then one that may cross a ring: inside a group there is no other way out. A line
        // goes far only when neither of the two has a place nearby.
        let near = lineLengths.filter { $0 <= longestDetour }, far = lineLengths.filter { $0 > longestDetour }
        for (reaches, passesRings) in [(near, true), (near, false), (far, true), (far, false)] {
            for reach in reaches {
                for way in ways {
                    let box = candidate(way, reach, line: true)
                    guard isInside(box), isFree(box, air: gap) else { continue }
                    if passesRings, let line = box.line, others.contains(where: { distance(from: $0.centre, to: line) < $0.radius }) { continue }
                    return box
                }
            }
        }
        // No free place: where it covers the least of the other numbers, inside the picture, so that no ring is left without its number.
        let boxes = ([gap] + lineLengths).flatMap { reach in ways.map { candidate($0, reach, line: reach > gap) } }.filter(isInside)
        func covered(_ box: Placed) -> Double {
            standing.reduce(0) { sum, other in
                let shared = pointwiseMin(box.high, other.high) - pointwiseMax(box.low, other.low)
                return shared.x > 0 && shared.y > 0 ? sum + shared.x * shared.y : sum
            }
        }
        if let best = boxes.min(by: { covered($0) < covered($1) }) { return best }
        // A picture smaller than the ring and the number side by side: pulled in.
        let low = pointwiseMax(pointwiseMin(p + SIMD2(radius + 1, -radius - 1 - size.y), bounds - size), .zero)
        return Placed(low: low, high: low + size, line: nil)
    }

    // MARK: - Geometry

    private static func length(_ v: SIMD2<Double>) -> Double { (v * v).sum().squareRoot() }

    /// How far along the unit vector `way` the middle of a box of half-size `half` stands when the box keeps `clearance` from the start.
    static func distance(toBoxOf half: SIMD2<Double>, along way: SIMD2<Double>, clearance: Double) -> Double {
        let a = abs(way.x), b = abs(way.y)
        if a > 0, case let t = (half.x + clearance) / a, b * t <= half.y { return t }
        if b > 0, case let t = (half.y + clearance) / b, a * t <= half.x { return t }
        let along = a * half.x + b * half.y
        return along + max(along * along - (half * half).sum() + clearance * clearance, 0).squareRoot()
    }

    static func distance(from p: SIMD2<Double>, to box: Placed) -> Double { length(pointwiseMin(pointwiseMax(p, box.low), box.high) - p) }

    static func distance(from p: SIMD2<Double>, to line: Line) -> Double {
        let along = line.to - line.from, square = (along * along).sum()
        let t = square > 0 ? min(max(((p - line.from) * along).sum() / square, 0), 1) : 0
        return length(line.from + along * t - p)
    }

    /// Two plates share area or stand less than a point apart.
    static func meet(_ a: Placed, _ b: Placed) -> Bool {
        a.high.x + 1 > b.low.x && b.high.x + 1 > a.low.x && a.high.y + 1 > b.low.y && b.high.y + 1 > a.low.y
    }

    static func crosses(_ a: Line, _ b: Line) -> Bool {
        func side(_ p: SIMD2<Double>, _ q: SIMD2<Double>, _ r: SIMD2<Double>) -> Double {
            (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x)
        }
        return side(a.from, a.to, b.from) * side(a.from, a.to, b.to) < 0 && side(b.from, b.to, a.from) * side(b.from, b.to, a.to) < 0
    }

    /// The line runs through the plate: an end inside it, or one of its two diagonals crossed.
    static func crosses(_ line: Line, _ box: Placed) -> Bool {
        func holds(_ p: SIMD2<Double>) -> Bool { p.x > box.low.x && p.x < box.high.x && p.y > box.low.y && p.y < box.high.y }
        return holds(line.from) || holds(line.to) || crosses(line, Line(from: box.low, to: box.high))
            || crosses(line, Line(from: SIMD2(box.low.x, box.high.y), to: SIMD2(box.high.x, box.low.y)))
    }
}
