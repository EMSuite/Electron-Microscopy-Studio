//
//  ResultHeader.swift
//  Role: the words of a finished step's line above the picture (#1348): the numbers a person ran the step for, and what to know before
//        they are used. Every sentence is the kit's or the room's own; nothing is computed here but a share in percent.
//        Pure functions of the results; `AppState.nextStep` picks the one of the room shown.
//

import Foundation
import SpectroEDX
import TEMCore
import TEMSession

nonisolated enum ResultHeader {
    // MARK: Composition (EDS and EELS)

    /// One element of a composition: its at% with 1σ where the fit gives one, whether it was seen at all, and why it has no amount.
    struct Element: Equatable, Sendable {
        var symbol: String
        var atomicPercent: Double?
        var sigma: Double?
        var isDetected = true
        var failure: String?
    }

    /// "Al 48.1 ± 1.2 · Cu 30.2 ± 0.9 at%", the largest first, each with its 1σ as the results table writes it, past the fourth "and 2 more";
    /// an element not detected or without an at% is left out (`undetected`, `failures` name it). Nil when no element has an at%.
    static func composition(_ elements: [Element], locale: Locale = .autoupdatingCurrent) -> String? {
        let known = elements.compactMap { e in e.isDetected ? e.atomicPercent.flatMap { $0.isFinite ? (e.symbol, $0, e.sigma) : nil } : nil }
            .sorted { $0.1 > $1.1 }
        guard !known.isEmpty else { return nil }
        let shown = known.prefix(4).map { "\($0.0) \(EELSRoomFormat.percent($0.1, $0.2, locale: locale))" }.joined(separator: " · ")
        return shown + " at%" + (known.count > 4 ? " and \(known.count - 4) more" : "")
    }

    /// The elements of the EELS edge rows, each once: two edges of an element share its at%.
    static func elements(_ rows: [EELSEdgeRow]) -> [Element] {
        var out: [Element] = []
        for row in rows where !row.fitOnly && !row.belowDetection && !row.notDetected {
            let symbol = String(row.title.prefix { $0 != " " })
            if !out.contains(where: { $0.symbol == symbol }) {
                out.append(Element(symbol: symbol, atomicPercent: row.atomicPercent, sigma: row.atomicSigma))
            }
        }
        return out
    }

    /// The elements of an EDS fit. One the fit holds at 0 is not detected: its number is no amount.
    static func elements(_ rows: [PooledQuantification.Row]) -> [Element] {
        rows.map { Element(symbol: $0.element, atomicPercent: $0.atomicPercent, sigma: $0.atomicSigma, isDetected: !$0.atBound, failure: $0.failure) }
    }

    /// What the EDS fit says about its numbers: why there is no at%, or what the at% leaves out and that absorption was asked for and not
    /// corrected; the elements without an amount; then the fit's own warnings.
    static func eds(refusal: String?, caveat: String?, absorption: PooledQuantification.AbsorptionStatus, elements: [Element],
                    warnings: [String]) -> [String] {
        var out: [String] = []
        if let refusal {
            out.append("at% not computed: \(refusal)")
        } else {
            if let caveat { out.append("at%: \(caveat)") }
            if case .refused(let why) = absorption { out.append("Absorption is not corrected: \(why)") }
        }
        let undetected = elements.filter { !$0.isDetected && $0.failure == nil }.map(\.symbol)
        if !undetected.isEmpty { out.append(undetected.joined(separator: ", ") + " not detected") }
        out += elements.compactMap { e in e.failure.map { "\(e.symbol): \($0)" } }
        return out + warnings
    }

    // MARK: Particles

    /// "97 counted · median length 18.2 nm · mean length 19.6 nm · mean width 5.9 nm"; with no size, the count alone.
    static func particles(_ summary: ParticleSummary, scale: ParticleScale, locale: Locale = .autoupdatingCurrent) -> String {
        let counted = "\(summary.counted) counted"
        return summary.medianLengthPx == nil ? counted : counted + " · " + ParticleFormat.sizes(summary, scale: scale, locale: locale)
    }

    /// What was searched: "Region", else "Whole image", "Image without databar" when one was left out.
    static func covers(_ report: ParticleReport) -> String {
        if ParticleRegion.clamped(report.settings.region, width: report.width, height: report.height) != nil { return "Region" }
        return report.databarRows > 0 ? "Image without databar" : "Whole image"
    }

    /// Why no size is given, sizes in pixels, a picture whose labels count as objects until a region leaves them out.
    static func particleWarnings(_ report: ParticleReport, scale: ParticleScale, notes: [String]) -> [String] {
        let summary = report.summary
        let isWhole = ParticleRegion.clamped(report.settings.region, width: report.width, height: report.height) == nil
        return [summary.medianLengthPx == nil ? ParticleFormat.sizes(summary, scale: scale) : ParticleFormat.uncalibratedNote(scale),
                isWhole ? ParticleFormat.renderNote(notes: notes) : nil].compactMap(\.self)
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

    /// "102 grains · mean ECD 3.14 µm · ASTM 14.2 · Ferrite 92.4 %, Austenite 7.6 % of indexed points · 5 points not indexed": the shares with
    /// two phases or more.
    static func maps(_ analysis: MapAnalysis, phases: [(id: Int, phase: CrystalPhase)], counts: [Int: Int],
                     locale: Locale = .autoupdatingCurrent) -> String {
        [MapsRoomFormat.grainSummary(analysis, locale: locale), shares(phases, counts: counts, locale: locale), notIndexed(counts)]
            .compactMap(\.self).joined(separator: " · ")
    }

    /// Each phase's share of the indexed points, the largest first, past the third "and 2 more"; nil for a single phase.
    static func shares(_ phases: [(id: Int, phase: CrystalPhase)], counts: [Int: Int], locale: Locale = .autoupdatingCurrent) -> String? {
        let indexed = MapsRoomFormat.indexedPoints(counts)
        let present = phases.filter { $0.id != PhaseList.notIndexedID && (counts[$0.id] ?? 0) > 0 }
            .sorted { (counts[$0.id] ?? 0) > (counts[$1.id] ?? 0) }
        guard present.count > 1 else { return nil }
        let shown = present.prefix(3).compactMap { entry in
            MapsRoomFormat.phasePercent(counts[entry.id] ?? 0, of: indexed).map {
                "\(MapsRoomFormat.phaseName(entry.phase, id: entry.id)) \(UnitDisplay.fixed($0, places: 1, locale: locale)) %"
            }
        }
        return shown.joined(separator: ", ") + " of indexed points" + (present.count > 3 ? " and \(present.count - 3) more phases" : "")
    }

    /// "5 points not indexed"; nil when every point is.
    static func notIndexed(_ counts: [Int: Int]) -> String? {
        let count = counts[PhaseList.notIndexedID] ?? 0
        return count > 0 ? UnitDisplay.count(count, "point", "points") + " not indexed" : nil
    }

    // MARK: Diffraction

    /// What Index's answer says about itself: its verdict when it is no plain find, what to check (the centre, the scale), how well the tilt
    /// is known, clicked spots.
    static func index(_ outcome: PatternIndexing.Outcome, locale: Locale = .autoupdatingCurrent) -> [String] {
        let tilt = outcome.wideTilt.map { PatternIndexing.tiltText($0, locale: locale) }
        let clicked = outcome.zoneAxisOnly && outcome.orientation != nil ? PatternIndexing.zoneAxisOnlyNote : nil
        return [PatternIndexing.verdictSentence(outcome, locale: locale)].compactMap(\.self) + PatternIndexing.checks(outcome, locale: locale)
            + [tilt, clicked].compactMap(\.self)
    }

    /// How well Index's answer fits: "22 of 24 spots explained · misfit 0.07 %"; nil without an orientation.
    static func indexFit(_ outcome: PatternIndexing.Outcome, locale: Locale = .autoupdatingCurrent) -> String? {
        guard outcome.orientation != nil else { return nil }
        let misfit = outcome.misfitPercent.map { "misfit \(UnitDisplay.fixed($0, places: 2, locale: locale)) %" }
        return ["\(outcome.explained) of \(outcome.indexed) spots explained", misfit].compactMap(\.self).joined(separator: " · ")
    }

    /// A long warning's first clause, for the line; the whole of it opens with Show All. A short one is itself.
    static func short(_ words: String) -> String {
        guard words.count > 160 else { return words }
        let end = [" (", "; ", ". "].compactMap { words.range(of: $0)?.lowerBound }
            .filter { words.distance(from: words.startIndex, to: $0) >= 40 }.min()
        return end.map { String(words[..<$0]) } ?? words
    }

    /// A sentence as the line writes it: the first letter large, except a term that is written small ("at%").
    static func sentence(_ words: String) -> String {
        words.hasPrefix("at%") ? words : words.prefix(1).uppercased() + words.dropFirst()
    }
}
