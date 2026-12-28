//
//  HKLLabelPlacement.swift
//  Role: where the hkl labels of the simulated spots go so they never overprint (#1045). With 52 spots after Index every spot carried
//        a label and they collided across the picture. Strongest walks the strongest spots from the highest intensity down and names each
//        that has room, up to `strongestCap`; All does the same with every spot. A label stands above its mark, centred, where a reader
//        looks for it; where that is taken, below it, then at a corner (below right first, #782's place), then in the middle between four
//        spots of a dense net. It covers no other label, no drawn mark, no found spot's ring (#1030) and not the central beam's mark: near
//        the direct beam, where the spots crowd, a label waits for a zoom. The strongest spot is always named. Pure: points in, boxes out;
//        the room, the figure and the agent's picture all place their labels here.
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

    /// One placed label: the spot it names and its box, top-leading `low` to bottom-trailing `high`, in points.
    package struct Placed: Sendable, Equatable {
        package let spot: ZoneAxisOverlay.Spot
        package let low: SIMD2<Double>
        package let high: SIMD2<Double>
        /// The middle of the box, where the word is centred.
        package var middle: SIMD2<Double> { (low + high) / 2 }
    }

    /// Whether two boxes share any area.
    package static func meet(_ a: (low: SIMD2<Double>, high: SIMD2<Double>), _ b: (low: SIMD2<Double>, high: SIMD2<Double>)) -> Bool {
        !(a.high.x <= b.low.x || a.low.x >= b.high.x || a.high.y <= b.low.y || a.low.y >= b.high.y)
    }

    /// The labels of `spots` that `mode` draws, strongest first, each where its box meets no label placed before it and not the central
    /// beam's mark at `beam` (nil: no centre). `point` is a spot's place in points and `radius` how far its mark reaches; `found` are the
    /// rings of the found spots, which no label crosses either, and `taken` the boxes of words that stand already. A spot in a found ring
    /// has its label beside the ring, where the eye is.
    package static func place(_ spots: [ZoneAxisOverlay.Spot], mode: HKLLabelMode, point: (ZoneAxisOverlay.Spot) -> SIMD2<Double>,
                              radius: (ZoneAxisOverlay.Spot) -> Double, beam: SIMD2<Double>?,
                              found: [(centre: SIMD2<Double>, radius: Double)] = [],
                              taken: [(low: SIMD2<Double>, high: SIMD2<Double>)] = [],
                              labelSize: (String) -> SIMD2<Double> = HKLLabelPlacement.estimatedLabelSize) -> [Placed] {
        guard mode != .off else { return [] }
        let ordered = spots.enumerated().sorted { a, b in
            a.element.intensity != b.element.intensity ? a.element.intensity > b.element.intensity : a.offset < b.offset
        }.map(\.element)
        let beamBox = beam.map { (low: $0 - SIMD2(repeating: beamMarkHalfSide), high: $0 + SIMD2(repeating: beamMarkHalfSide)) }
        let marks = spots.map { (spot: $0, centre: point($0), radius: radius($0)) }
        var placed: [Placed] = []
        for spot in mode == .strongest ? ordered.prefix(strongestTried) : ordered[...] {
            if mode == .strongest, placed.count == strongestCap { break }
            let own = point(spot)
            let ring = found.filter { square($0.centre - own) < $0.radius * $0.radius }.min { square($0.centre - own) < square($1.centre - own) }
            let boxes = places(about: ring?.centre ?? own, reach: ring?.radius ?? radius(spot), size: labelSize(spot.label))
            func isFree(_ box: (low: SIMD2<Double>, high: SIMD2<Double>)) -> Bool {
                !placed.contains { meet(box, ($0.low, $0.high)) } && !taken.contains { meet(box, $0) } && !(beamBox.map { meet(box, $0) } ?? false)
            }
            let clear = boxes.first { box in
                isFree(box) && marks.allSatisfy { $0.spot == spot || clears(box, $0.centre, $0.radius) }
                    && found.allSatisfy { clears(box, $0.centre, $0.radius) }
            }
            // The strongest spot is always named: the first box clear of the beam's mark, else its first place.
            let chosen = clear ?? (placed.isEmpty ? (boxes.first(where: isFree) ?? boxes[0]) : nil)
            guard let chosen else { continue }
            placed.append(Placed(spot: spot, low: chosen.low, high: chosen.high))
        }
        return placed
    }

    /// The boxes a label of `size` tries about a mark at `p` that reaches `reach`, in order: above it and below it, centred; its four
    /// corners, below right first; then, for a dense net, centred on each diagonal as near as the mark allows, which is the middle between
    /// four spots of a square net.
    static func places(about p: SIMD2<Double>, reach: Double, size: SIMD2<Double>) -> [(low: SIMD2<Double>, high: SIMD2<Double>)] {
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

    private static func square(_ v: SIMD2<Double>) -> Double { (v * v).sum() }

    /// Whether a box keeps `radius` from `centre`.
    static func clears(_ box: (low: SIMD2<Double>, high: SIMD2<Double>), _ centre: SIMD2<Double>, _ radius: Double) -> Bool {
        square(pointwiseMin(pointwiseMax(centre, box.low), box.high) - centre) >= radius * radius
    }
}
