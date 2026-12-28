//
//  DiffractionLabels.swift
//  Role: what the pattern's words are once Index has run (#1045, Paul's design review of 25 Nov 2026). After Index on silicon [110]
//        every found spot carried "d 1,045 Å · (511)+(333)" and every simulated spot its hkl: 52 spots of labels collided across the
//        picture, and nothing on it said what its marks were. Now the found spots' d labels are drawn for the selected row and the
//        spot under the pointer only (the table under the pattern lists them all; the rings keep theirs, there are few), the hkl
//        labels follow the `hkl labels` pop-up (`HKLLabelPlacement`), and the key of the marks stands in the pattern's header, beside the
//        scale's summary, while the predicted spots are drawn. Pure, so the tests read the policy as data.
//

import Foundation
import ShellControls
import SwiftUI
import TEMCore

/// Which measured marks carry their d label.
nonisolated enum DiffractionMarkLabels {
    /// How near the pointer a found spot's centre must be for its label, points: the ring and a little.
    static let hoverReach = 10.0
    /// From a fitted ring's line, and from a found spot's own ring, to the word beside it, points.
    static let ringOffset: CGFloat = 6
    static let spotOffset: CGFloat = SpotMark.ringRadius + 4

    /// The marks whose label is drawn: every ring, the selected spot, and the spot nearest the pointer within `hoverReach`.
    static func labelled(rings: [UUID], spots: [(id: UUID, point: SIMD2<Double>)], selection: UUID?,
                         pointer: SIMD2<Double>?) -> Set<UUID> {
        var out = Set(rings)
        if let selection, spots.contains(where: { $0.id == selection }) { out.insert(selection) }
        if let pointer {
            let near = spots.map { spot -> (id: UUID, distance: Double) in
                let d = spot.point - pointer
                return (spot.id, (d * d).sum().squareRoot())
            }
            .filter { $0.distance <= hoverReach }
            .min { $0.distance < $1.distance }
            if let near { out.insert(near.id) }
        }
        return out
    }

    /// Where a word of `width` sits beside a mark at `at` (#1090): `offset` to its right, or as far to its left, ending there, where it
    /// would run past the pattern's right edge (`limit`), so "d 2.355 Å · {111}" is never cut by the edge.
    static func beside(_ at: CGPoint, width: CGFloat, within limit: CGFloat, offset: CGFloat = ringOffset) -> (point: CGPoint, anchor: UnitPoint) {
        if at.x + offset + width <= limit { return (CGPoint(x: at.x + offset, y: at.y - 8), .leading) }
        return (CGPoint(x: at.x - offset, y: at.y - 8), .trailing)
    }
}

/// The key of the marks on the pattern, in its header: which entries there are, and what goes first when the header is narrow.
nonisolated enum DiffractionLegend {
    nonisolated struct Entry: Equatable, Sendable {
        let mark: SpotMark
        let text: String
        /// The entry in full, for the tooltip and VoiceOver: "ring: a found spot".
        let spoken: String
    }

    static let foundWord = "found"
    static let unexplainedWord = "unexplained"

    /// The marks Index left unexplained: the found spots whose row in Index's table has no hkl.
    static func unexplained(in rows: [PatternIndexing.SpotRow]) -> Set<UUID> {
        Set(rows.filter { $0.hkl == nil }.map(\.id))
    }

    /// The key's entries: none while no predicted spot is drawn; the found ring when spots were found, the unexplained one when Index left
    /// any, then the predicted dot with the phase's name.
    static func entries(overlayShown: Bool, phase: String, hasFound: Bool, hasUnexplained: Bool) -> [Entry] {
        guard overlayShown else { return [] }
        var entries: [Entry] = []
        if hasFound { entries.append(Entry(mark: .found, text: foundWord, spoken: "ring: a found spot")) }
        if hasFound, hasUnexplained {
            entries.append(Entry(mark: .unexplained, text: unexplainedWord, spoken: "dashed orange ring: a found spot that Index did not explain"))
        }
        entries.append(Entry(mark: .predicted, text: phase, spoken: "dot: a spot predicted for \(phase), hidden where a found ring stands on it"))
        return entries
    }

    /// The key at each length, the longest first: "found" goes first (a plain ring about a spot says it), then the phase (the header's
    /// verdict names it), last "unexplained"; then no key at all. An entry goes whole, never a cut word.
    static func levels(_ entries: [Entry]) -> [[Entry]] {
        var out = [entries]
        for mark in [SpotMark.found, .predicted, .unexplained] {
            guard let last = out.last, last.contains(where: { $0.mark == mark }) else { continue }
            out.append(last.filter { $0.mark != mark })
        }
        return out
    }

    /// The whole key in words, one line an entry.
    static func spoken(_ entries: [Entry]) -> String { entries.map(\.spoken).joined(separator: "\n") }
}

/// The readout slot of the pattern's header: the scale's summary and the key of the marks as one list of alternatives, the longest first; the
/// header shows the first that fits. One list, because as two views they gave way each by its own rule, and the key left the scale, the
/// tool's line and the panel's name 41 of 500 points.
nonisolated enum DiffractionHeaderReadout {
    nonisolated struct Level: Equatable, Sendable {
        /// The scale's summary, empty once it has gone.
        let scale: String
        /// The key's entries still shown.
        let key: [DiffractionLegend.Entry]
    }

    /// The whole summary with the whole key, then the key entry by entry (`DiffractionLegend.levels`), then the summary's shorter forms
    /// (`scale`, longest first, "" last) without a key. The key goes first: the marks still differ on the pattern, but nothing else there
    /// says where its scale came from.
    static func levels(scale: [String], entries: [DiffractionLegend.Entry]) -> [Level] {
        let whole = scale.first ?? ""
        return DiffractionLegend.levels(entries).map { Level(scale: whole, key: $0) } + scale.dropFirst().map { Level(scale: $0, key: []) }
    }
}

/// The `hkl labels` pop-up's words.
nonisolated enum DiffractionLabelWords {
    static let modeHelp = "Which simulated spots carry their hkl: Strongest labels up to \(HKLLabelPlacement.strongestCap) of the "
        + "\(HKLLabelPlacement.strongestTried) brightest, All every spot with room for it, None none. A label never covers another, a mark or the centre's"
}
