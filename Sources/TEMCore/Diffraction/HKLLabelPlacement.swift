//
//  HKLLabelPlacement.swift
//  Role: where the hkl labels of the simulated spots go so they never overprint (#1045). With 52 spots after Index every spot carried
//        a label and they collided across the picture. Strongest walks the strongest spots from the highest intensity down and names each
//        that has room, up to `strongestCap`; All does the same with every spot. A label stands above its mark, centred, where a reader
//        looks for it; where that is taken, below it, then at a corner (below right first, #782's place), then in the middle between four
//        spots of a dense net. It covers no other label, no drawn mark, no found spot's ring (#1030) and not the central beam's mark: near
//        the direct beam, where the spots crowd, a label waits for a zoom. It stays inside the picture, and off the annulus where there is
//        another place. The strongest spot is named at the picture's edge too, its label moved in; where a label could be read as another
//        spot's there is none. Pure: points in, boxes out; the room, the figure and the agent's picture all place their labels here.
//

import Foundation

/// The `hkl labels` row's three choices (#1045).
package nonisolated enum HKLLabelMode: String, CaseIterable, Sendable {
    case strongest, all, off

    /// The pop-up's title.
    package var title: String {
        switch self {
        case .strongest: "Strongest"
        case .all: "All"
        case .off: "None"
        }
    }
}

package nonisolated enum HKLLabelPlacement {
    /// Strongest's cap: at most this many labels.
    package static let strongestCap = 16
    /// How many of the strongest spots Strongest looks at for them. A label without room is replaced by one nearly as strong; before, the
    /// free places at the rim went to spots a hundred times weaker while the strongest had no name.
    package static let strongestTried = 24
    /// The gap between a spot's mark and a label above or below it, points; the line's own air comes on top.
    package static let labelOffset = 1.0
    /// The gap on each axis to a label at a corner of its mark, points.
    package static let cornerOffset = 2.0
    /// The half-side of the central beam's mark (the centre's cross), points.
    package static let beamMarkHalfSide = 8.0

    /// The size of the words on a picture, points, which `estimatedLabelSize` measures in (EMSuiteUI's `PictureLook.labelFont`).
    package static let captionSize = 11.0

    /// A label's box in that type, semibold, points: 7.25 a digit (an index's bar rides on it), and from the bar to the foot of the digits.
    /// Digits have no descenders, so the box is lower than a line of text; a caller centres the word in it.
    package static func estimatedLabelSize(_ label: String) -> SIMD2<Double> { SIMD2(7.25 * Double(label.count), 12) }

    /// How near the picture's edge a label may stand, points.
    package static let edgeMargin = 1.0
    /// Half the width of a circle's line with its dark edge, points: what a label keeps from it.
    static let circleHalfWidth = 1.5

    /// A label's box, top-leading corner to bottom-trailing.
    package typealias Box = (low: SIMD2<Double>, high: SIMD2<Double>)

    /// A found spot's ring, in points. No label crosses one. Only the ring of a spot that Index explained carries the name of the
    /// prediction in it: over a spot Index refused, the name would read as its index.
    package struct FoundRing: Sendable, Equatable {
        package let centre: SIMD2<Double>
        package let radius: Double
        package let isExplained: Bool

        package init(centre: SIMD2<Double>, radius: Double, isExplained: Bool) {
            self.centre = centre
            self.radius = radius
            self.isExplained = isExplained
        }
    }

    /// A circle drawn over the pattern, in points: an edge of the Ring tool's annulus.
    package struct Circle: Sendable, Equatable {
        package let centre: SIMD2<Double>
        package let radius: Double

        package init(centre: SIMD2<Double>, radius: Double) {
            self.centre = centre
            self.radius = radius
        }
    }

    /// One placed label: the spot it names and its box, top-leading `low` to bottom-trailing `high`, in points.
    package struct Placed: Sendable, Equatable {
        package let spot: ZoneAxisOverlay.Spot
        package let low: SIMD2<Double>
        package let high: SIMD2<Double>
        /// The middle of the box, where the word is centred.
        package var middle: SIMD2<Double> { (low + high) / 2 }
    }

    /// Whether two boxes share any area.
    package static func meet(_ a: Box, _ b: Box) -> Bool {
        !(a.high.x <= b.low.x || a.low.x >= b.high.x || a.high.y <= b.low.y || a.low.y >= b.high.y)
    }

    /// The labels of `spots` that `mode` draws, strongest first, each where its box meets no label placed before it and not the central
    /// beam's mark at `beam` (nil: no centre).
    ///
    /// - Parameters:
    ///   - point: A spot's place in points.
    ///   - radius: How far a spot's mark reaches from it.
    ///   - found: The found spots' rings. No label crosses one, and a prediction in an explained one has its label about the ring, where the
    ///     eye is.
    ///   - circles: The annulus' edges. A label crosses one only where every other place is taken; the line then stops at it.
    ///   - taken: The boxes of words that stand already.
    ///   - picture: The picture's size in points: a spot outside it is not named, and every label stands whole inside it. nil: no edge.
    package static func place(_ spots: [ZoneAxisOverlay.Spot], mode: HKLLabelMode, point: (ZoneAxisOverlay.Spot) -> SIMD2<Double>,
                              radius: (ZoneAxisOverlay.Spot) -> Double, beam: SIMD2<Double>?, found: [FoundRing] = [], circles: [Circle] = [],
                              taken: [Box] = [], picture: SIMD2<Double>?,
                              labelSize: (String) -> SIMD2<Double> = HKLLabelPlacement.estimatedLabelSize) -> [Placed] {
        guard mode != .off else { return [] }
        let shown = picture.map { size in spots.filter { contains((low: SIMD2(repeating: 0), high: size), point($0)) } } ?? spots
        let ordered = shown.enumerated().sorted { a, b in
            a.element.intensity != b.element.intensity ? a.element.intensity > b.element.intensity : a.offset < b.offset
        }.map(\.element)
        let beamBox = beam.map { (low: $0 - SIMD2(repeating: beamMarkHalfSide), high: $0 + SIMD2(repeating: beamMarkHalfSide)) }
        let marks = spots.map { (spot: $0, centre: point($0), radius: radius($0)) }
        var placed: [Placed] = []
        for spot in mode == .strongest ? ordered.prefix(strongestTried) : ordered[...] {
            if mode == .strongest, placed.count == strongestCap { break }
            let own = point(spot)
            let ring = found.filter { $0.isExplained && square($0.centre - own) < $0.radius * $0.radius }
                .min { square($0.centre - own) < square($1.centre - own) }
            // A prediction in the ring of a spot that Index refused, and in no explained one, has no name: over the ring or beside it, it would
            // be read as that spot's. One in an explained ring too (a split reflection) has its name beside both.
            if ring == nil, found.contains(where: { !$0.isExplained && square($0.centre - own) < $0.radius * $0.radius }) { continue }
            let tried = places(about: ring?.centre ?? own, reach: ring?.radius ?? radius(spot), size: labelSize(spot.label))
            // Beside the picture's edge the name stands over its mark, moved sideways, rather than off at a corner.
            let boxes = picture.map { size in
                (tried.prefix(2).map { slid($0, into: size) } + tried.dropFirst(2)).filter { isInside($0, size) }
            } ?? tried
            func isFree(_ box: Box) -> Bool {
                !placed.contains { meet(box, ($0.low, $0.high)) } && !taken.contains { meet(box, $0) } && !(beamBox.map { meet(box, $0) } ?? false)
            }
            func isClear(_ box: Box) -> Bool {
                isFree(box) && marks.allSatisfy { $0.spot == spot || clears(box, $0.centre, $0.radius) }
                    && found.allSatisfy { clears(box, $0.centre, $0.radius) }
            }
            var chosen = boxes.first { box in !circles.contains { crosses(box, $0) } && isClear(box) }
            if chosen == nil, !circles.isEmpty { chosen = boxes.first(where: isClear) }
            // At the picture's edge the strongest spot keeps its name too: one of its places moved into the picture, over its own mark where it
            // must be, but not over another spot's.
            if chosen == nil, placed.isEmpty, let picture {
                chosen = tried.map { moved($0, into: picture) }.first { box in
                    isFree(box) && marks.allSatisfy { $0.spot == spot || clears(box, $0.centre, $0.radius) }
                        && found.allSatisfy { $0 == ring || clears(box, $0.centre, $0.radius) }
                }
            }
            guard let chosen else { continue }
            placed.append(Placed(spot: spot, low: chosen.low, high: chosen.high))
        }
        return placed
    }

    /// Where the numbers of the found spots stand, one box for each of `found`, in its order, once the names have their places: right of its
    /// ring, where no name stands; else left of it or at one of a label's own places, the first that meets no word, no ring and no dot. In a
    /// net too dense for that a number may lie on the edge of another ring, never on a word. With no place at all it stands right of its ring
    /// all the same: every ring has its number.
    ///
    /// - Parameters:
    ///   - sizes: The size of each number's plate, points.
    ///   - dots: The predicted spots' marks.
    ///   - taken: The boxes of the words that stand already.
    ///   - picture: The picture's size in points: every number stands whole inside it.
    package static func placeNumbers(of found: [FoundRing], sizes: [SIMD2<Double>], dots: [(centre: SIMD2<Double>, radius: Double)] = [],
                                     taken: [Box] = [], picture: SIMD2<Double>) -> [Box] {
        let marks = found.map { (centre: $0.centre, radius: $0.radius) } + dots
        var placed: [Box] = []
        for (ring, size) in zip(found, sizes) {
            let half = size / 2, beside = SIMD2(ring.radius + labelOffset + half.x, 0)
            let right: Box = (low: ring.centre + beside - half, high: ring.centre + beside + half)
            let left: Box = (low: ring.centre - beside - half, high: ring.centre - beside + half)
            let words = taken + placed
            let free = ([right, left] + places(about: ring.centre, reach: ring.radius, size: size)).filter { box in
                isInside(box, picture) && !words.contains { meet(box, $0) }
            }
            // The share of a mark's reach that the number keeps from it.
            func first(_ share: Double) -> Box? { free.first { box in marks.allSatisfy { clears(box, $0.centre, $0.radius * share) } } }
            placed.append(first(1) ?? first(0.5) ?? moved(right, into: picture))
        }
        return placed
    }

    /// The boxes a label of `size` tries about a mark at `p` that reaches `reach`, in order: above it and below it, centred; its four
    /// corners, below right first; then, for a dense net, centred on each diagonal as near as the mark allows, which is the middle between
    /// four spots of a square net.
    static func places(about p: SIMD2<Double>, reach: Double, size: SIMD2<Double>) -> [Box] {
        let half = size / 2, edge = reach + labelOffset, corner = reach + cornerOffset
        // The smallest d at which a box centred at (d, d) keeps `reach` from the mark: past its side, else past its corner.
        let short = min(half.x, half.y), long = max(half.x, half.y)
        let diagonal = (reach + short <= long ? reach + short
            : (half.x + half.y + max(2 * reach * reach - (long - short) * (long - short), 0).squareRoot()) / 2) + 0.01
        let middles = [SIMD2(0, -(edge + half.y)), SIMD2(0, edge + half.y),
                       SIMD2(corner + half.x, corner + half.y), SIMD2(corner + half.x, -corner - half.y),
                       SIMD2(-corner - half.x, corner + half.y), SIMD2(-corner - half.x, -corner - half.y),
                       SIMD2(diagonal, -diagonal), SIMD2(-diagonal, -diagonal), SIMD2(diagonal, diagonal), SIMD2(-diagonal, diagonal)]
        return middles.map { (low: p + $0 - half, high: p + $0 + half) }
    }

    /// The boxes that touch a mark at `p` that reaches `reach`: above it and below it, centred and moved sideways in from the picture's edge,
    /// then right and left of it.
    static func places(nextTo p: SIMD2<Double>, reach: Double, size: SIMD2<Double>, in picture: SIMD2<Double>) -> [Box] {
        let half = size / 2, aside = SIMD2(reach + labelOffset + half.x, 0)
        let sides = [aside, -aside].map { (low: p + $0 - half, high: p + $0 + half) }
        return places(about: p, reach: reach, size: size).prefix(2).map { slid($0, into: picture) } + sides
    }

    /// The boxes the d of a fitted ring tries, `ring` its outline in points: beside the line at the outline's first point, on the right and a
    /// little above it as in the room; then outside the line at sixteen places around the ring, the nearest to the first one first; then
    /// inside it at the same places, for a ring that leaves the picture.
    static func places(aroundRing ring: [SIMD2<Double>], size: SIMD2<Double>) -> [Box] {
        guard let first = ring.first else { return [] }
        let middle = ring.reduce(SIMD2(repeating: 0), +) / Double(ring.count), half = size / 2, gap = 3.0
        let beside = first + SIMD2(gap, -2 - size.y)
        var outside: [Box] = [], inside: [Box] = []
        // 0, 1, -1, 2, -2 … steps of a sixteenth of the way round.
        for step in [0] + (1 ... 7).flatMap({ [$0, -$0] }) + [8] {
            let at = ring[(step * ring.count / 16 + ring.count) % ring.count], out = at - middle
            let radius = square(out).squareRoot()
            guard radius > 0 else { continue }
            let direction = out / radius, toward = SIMD2(direction.x.magnitude, direction.y.magnitude)
            // Past the line by the box's reach towards it, so the ring never runs through its own word; inside, by what the line curves too.
            let reach = gap + (toward * half).sum(), across = toward.y * half.x + toward.x * half.y
            let outer = at + direction * reach, inner = at - direction * (reach + across * across / (2 * radius))
            outside.append((low: outer - half, high: outer + half))
            inside.append((low: inner - half, high: inner + half))
        }
        return [(low: beside, high: beside + size)] + outside + inside
    }

    private static func square(_ v: SIMD2<Double>) -> Double { (v * v).sum() }

    /// Whether a box keeps `radius` from `centre`.
    package static func clears(_ box: Box, _ centre: SIMD2<Double>, _ radius: Double) -> Bool {
        square(pointwiseMin(pointwiseMax(centre, box.low), box.high) - centre) >= radius * radius
    }

    /// How far a box is from `point`: 0 inside it.
    package static func distance(_ box: Box, _ point: SIMD2<Double>) -> Double {
        square(pointwiseMin(pointwiseMax(point, box.low), box.high) - point).squareRoot()
    }

    /// Whether a circle's line runs through a box: its nearest point lies within the circle, its farthest corner beyond it.
    package static func crosses(_ box: Box, _ circle: Circle) -> Bool {
        let near = pointwiseMin(pointwiseMax(circle.centre, box.low), box.high) - circle.centre
        let far = pointwiseMax(circle.centre - box.low, box.high - circle.centre)
        let inner = max(circle.radius - circleHalfWidth, 0), outer = circle.radius + circleHalfWidth
        return square(near) < outer * outer && square(far) > inner * inner
    }

    /// Whether `box` stands whole in a picture of `size`, `edgeMargin` from its edges.
    package static func isInside(_ box: Box, _ size: SIMD2<Double>) -> Bool {
        box.low.x >= edgeMargin && box.low.y >= edgeMargin && box.high.x <= size.x - edgeMargin && box.high.y <= size.y - edgeMargin
    }

    /// `box` moved into a picture of `size`; at its leading or its top edge where the picture is smaller.
    static func moved(_ box: Box, into size: SIMD2<Double>) -> Box {
        let edge = SIMD2(repeating: edgeMargin), extent = box.high - box.low
        let low = pointwiseMax(pointwiseMin(box.low, size - edge - extent), edge)
        return (low: low, high: low + extent)
    }

    /// `box` moved sideways into a picture of `size`.
    private static func slid(_ box: Box, into size: SIMD2<Double>) -> Box {
        let x = moved(box, into: size).low.x
        return (low: SIMD2(x, box.low.y), high: SIMD2(x + box.high.x - box.low.x, box.high.y))
    }

    private static func contains(_ box: Box, _ point: SIMD2<Double>) -> Bool {
        point.x >= box.low.x && point.y >= box.low.y && point.x <= box.high.x && point.y <= box.high.y
    }
}
