//
//  ResultHeader.swift
//  Role: the words of a finished step's line above the picture (#1348): the numbers a person ran the step for, and what to know before
//        they are used. Every sentence is the kit's or the room's own; nothing is computed here but a share in percent.
//        Pure functions of the results; `AppState.nextStep` picks the one of the room shown.
//

import Foundation
import TEMCore
import TEMSession

nonisolated enum ResultHeader {
    // MARK: Composition (EDS and EELS)

    /// "Al 48.1 · Cu 30.2 · O 21.7 at%", the largest first, past the fourth "and 2 more"; nil when no element has an at%.
    static func composition(_ elements: [(element: String, atomicPercent: Double?)], locale: Locale = .autoupdatingCurrent) -> String? {
        let known = elements.compactMap { e in e.atomicPercent.flatMap { $0.isFinite ? (e.element, $0) : nil } }.sorted { $0.1 > $1.1 }
        guard !known.isEmpty else { return nil }
        let shown = known.prefix(4).map { "\($0.0) \(UnitDisplay.fixed($0.1, places: 1, locale: locale))" }.joined(separator: " · ")
        return shown + " at%" + (known.count > 4 ? " and \(known.count - 4) more" : "")
    }

    /// The elements of the EELS edge rows, each once: two edges of an element share its at%.
    static func elements(_ rows: [EELSEdgeRow]) -> [(element: String, atomicPercent: Double?)] {
        var out: [(element: String, atomicPercent: Double?)] = []
        for row in rows where !row.fitOnly && !row.belowDetection && !row.notDetected {
            let element = row.title.prefix { $0 != " " }
            if !out.contains(where: { $0.element == element }) { out.append((String(element), row.atomicPercent)) }
        }
        return out
    }

    /// What the EDS fit says about its numbers: why there is no at%, or what the at% leaves out, then the fit's own warnings.
    static func eds(refusal: String?, caveat: String?, warnings: [String]) -> [String] {
        [refusal.map { "at% not computed: \($0)" }, refusal == nil ? caveat.map { "at%: \($0)" } : nil].compactMap(\.self) + warnings
    }

    // MARK: Particles

    /// "97 counted · median length 18.2 nm · mean length 19.6 nm · mean width 5.9 nm"; with no size, the count alone.
    static func particles(_ summary: ParticleSummary, scale: ParticleScale, locale: Locale = .autoupdatingCurrent) -> String {
        let counted = "\(summary.counted) counted"
        return summary.medianLengthPx == nil ? counted : counted + " · " + ParticleFormat.sizes(summary, scale: scale, locale: locale)
    }

    /// "Whole image" or "Region": what was searched.
    static func covers(_ report: ParticleReport) -> String {
        ParticleRegion.clamped(report.settings.region, width: report.width, height: report.height) == nil ? "Whole image" : "Region"
    }

    /// Why no size is given, sizes in pixels, a picture whose labels count as objects.
    static func particleWarnings(_ report: ParticleReport, scale: ParticleScale, notes: [String]) -> [String] {
        let summary = report.summary
        return [summary.medianLengthPx == nil ? ParticleFormat.sizes(summary, scale: scale) : ParticleFormat.uncalibratedNote(scale),
                ParticleFormat.renderNote(notes: notes)].compactMap(\.self)
    }

    // MARK: EBSD

    /// "4120 of 4125 indexed · mean CI 0.62 · mean fit 0.84°".
    static func indexing(_ result: IndexingResult, locale: Locale = .autoupdatingCurrent) -> String {
        IndexingInfoFormat.mapCount(result, stopped: false, locale: locale)
    }

    /// The patterns no processing stage could take, so not indexed: "2 patterns not usable, the first at row 3, column 7".
    static func leftOut(_ positions: [EBSDPosition]) -> [String] {
        let words = EBSDSession.unusableWords(positions).trimmingCharacters(in: CharacterSet(charactersIn: " ·"))
        return words.isEmpty ? [] : [words]
    }

    /// The grains' headline and, with two phases or more, each phase's share of the indexed points: "… · Ferrite 92.4 % · Austenite 7.6 %".
    static func maps(_ analysis: MapAnalysis, phases: [(id: Int, phase: CrystalPhase)], counts: [Int: Int],
                     locale: Locale = .autoupdatingCurrent) -> String {
        ([MapsRoomFormat.grainHeadline(analysis, locale: locale)] + shares(phases, counts: counts, locale: locale)).joined(separator: " · ")
    }

    /// Each phase's share of the indexed points, the largest first; empty for a single phase.
    static func shares(_ phases: [(id: Int, phase: CrystalPhase)], counts: [Int: Int], locale: Locale = .autoupdatingCurrent) -> [String] {
        let indexed = MapsRoomFormat.indexedPoints(counts)
        let present = phases.filter { $0.id != PhaseList.notIndexedID && (counts[$0.id] ?? 0) > 0 }
            .sorted { (counts[$0.id] ?? 0) > (counts[$1.id] ?? 0) }
        guard present.count > 1 else { return [] }
        return present.compactMap { entry in
            MapsRoomFormat.phasePercent(counts[entry.id] ?? 0, of: indexed).map {
                "\(MapsRoomFormat.phaseName(entry.phase, id: entry.id)) \(UnitDisplay.fixed($0, places: 1, locale: locale)) %"
            }
        }
    }

    // MARK: Diffraction

    /// What Index's answer says to check: the centre, the scale, how well the tilt is known, clicked spots.
    static func index(_ outcome: PatternIndexing.Outcome, locale: Locale = .autoupdatingCurrent) -> [String] {
        let tilt = outcome.wideTilt.map { PatternIndexing.tiltText($0, locale: locale) }
        let clicked = outcome.zoneAxisOnly && outcome.orientation != nil ? PatternIndexing.zoneAxisOnlyNote : nil
        return PatternIndexing.checks(outcome, locale: locale) + [tilt, clicked].compactMap(\.self)
    }

    /// A sentence as the line writes it: the first letter large, except a term that is written small ("at%").
    static func sentence(_ words: String) -> String {
        words.hasPrefix("at%") ? words : words.prefix(1).uppercased() + words.dropFirst()
    }
}
