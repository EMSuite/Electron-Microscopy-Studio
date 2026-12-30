//
//  ResultHeader.swift
//  Role: the words of a finished step's line above the picture (#1348): the numbers a person ran the step for, and what to know before
//        they are used. Every sentence is the kit's or the room's own; nothing is computed here but a share in percent.
//        Pure functions of the results; `AppState.nextStep` picks the one of the room shown.
//

import Foundation
import ImagoCore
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
    /// an element not detected or without an at% is left out (the warnings of `eds` and the EELS fit's notes name it). Nil when none has an at%.
    static func composition(_ elements: [Element], locale: Locale = UnitDisplay.reader) -> String? {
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
    /// corrected; the elements without an amount, each reason once; then the fit's own warnings.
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
        let said = [refusal].compactMap(\.self) + warnings
        out += elements.compactMap { e in e.failure.flatMap { why in said.contains { $0.contains(why) } ? nil : "\(e.symbol): \(why)" } }
        return out + warnings
    }

    /// The line of an EELS edge fit: the composition; without one, that no picked edge was detected, or that the fit has no number (`refusal`:
    /// why the region's own fit was refused), which is no finished step.
    static func edges(_ rows: [EELSEdgeRow], refusal: String?, notes: [String], of subject: String, locale: Locale = UnitDisplay.reader) -> NextStep {
        if rows.isEmpty, let refusal {
            return NextStep(kind: .blocked, text: "The edges could not be fitted here. \(refusal)", subject: subject, warnings: notes)
        }
        if !rows.isEmpty, rows.allSatisfy({ $0.intensity == nil }) {
            return NextStep(kind: .blocked, text: "No picked edge could be fitted here.", subject: subject, warnings: notes)
        }
        if let composition = composition(elements(rows), locale: locale) { return .done(composition, of: subject, warnings: notes) }
        let picked = rows.filter { !$0.fitOnly }
        let undetected = !picked.isEmpty && picked.allSatisfy { $0.intensity == nil || $0.notDetected || $0.belowDetection }
        return .done(rows.isEmpty ? "Every stage is current." : undetected ? "No picked edge is detected here." : "The edges are fitted.",
                     of: subject, warnings: notes)
    }

    /// The line of a file with a low loss alone: its thickness (`thickness` nil while the numbers are being made, not finished yet), which is no
    /// finished step where no pixel has a t/λ.
    static func eelsThickness(_ thickness: EELSSession.SettledThickness?, of subject: String, locale: Locale = UnitDisplay.reader) -> NextStep {
        let noCore = "This file holds no core loss to fit."
        guard let thickness else { return .running("Reading the thickness…", of: subject) }
        guard thickness.stats != nil else {
            return NextStep(kind: .blocked, text: "No pixel here has a t/λ. " + noCore, subject: subject, warnings: thickness.warnings)
        }
        return .done(thickness.line(locale: locale) + " · " + noCore, of: subject, warnings: thickness.warnings)
    }

    // MARK: Particles

    /// "97 counted · median length 18.2 nm · mean length 19.6 nm · mean width 5.9 nm"; with no size, the count alone; with none counted, why.
    static func particles(_ summary: ParticleSummary, scale: ParticleScale, locale: Locale = UnitDisplay.reader) -> String {
        guard summary.counted > 0 else { return ParticleFormat.sizes(summary, scale: scale, locale: locale) }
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
        // With none counted the line itself says why.
        let size: String? = if summary.counted == 0 { nil } else if summary.medianLengthPx == nil { ParticleFormat.sizes(summary, scale: scale) } else {
            ParticleFormat.uncalibratedNote(scale)
        }
        return [size, isWhole ? ParticleFormat.renderNote(notes: notes) : nil].compactMap(\.self)
    }

    // MARK: Atom columns

    /// "1007 columns · shortest repeat 0.277 nm · positions good to ± 6 pm", or the rows' distances or strain, whichever is on the picture. Columns
    /// that repeat in no direction, or of which more than one fit in twenty failed, are no finished step; nor is a view with nothing to show.
    @MainActor static func columns(_ analysis: ColumnAnalysis, notes: [String], locale: Locale = UnitDisplay.reader) -> NextStep? {
        guard let report = analysis.report, analysis.isCurrent, !analysis.isComputing, analysis.failure == nil else { return nil }
        let warnings = ColumnFormat.warnings(report, notes: notes)
        if let failure = analysis.viewFailure { return NextStep(kind: .blocked, text: failure, warnings: warnings) }
        // The numbers of the direction, the reference or the view before wait for the new ones.
        if analysis.isMeasuring { return NextStep(kind: .running, text: analysis.show == .strain ? "Measuring the strain…" : "Measuring the distances…") }
        let text: String? = switch analysis.show {
        // The column selected is said beside its numbers, in the inspector and the table: the line stays the result's.
        case .columns: ColumnFormat.headline(report, locale: locale)
        case .distances, .strain: analysis.words(locale: locale)?.title
        }
        return text.map { NextStep(kind: ColumnFormat.isSound(report) ? .done : .blocked, text: $0, warnings: warnings) }
    }

    // MARK: An image series

    /// "Sum of 18 of 20 frames · drift up to 12.3 px (2.46 nm)", with the frames left out, doubted or held loosely below it. A sum with a
    /// doubted frame in it has no tick.
    static func sum(_ sum: DriftSum.Result, x: AxisCalibration?, y: AxisCalibration?, locale: Locale = UnitDisplay.reader) -> NextStep {
        NextStep(kind: SeriesWords.holdsDoubted(sum) ? .blocked : .done, text: SeriesWords.line(sum, x: x, y: y, locale: locale),
                 warnings: SeriesWords.warnings(sum, locale: locale))
    }

    // MARK: EBSD

    /// "4120 of 4125 indexed · mean CI 0.62 · mean fit 0.84°".
    static func indexing(_ result: IndexingResult, locale: Locale = UnitDisplay.reader) -> String {
        IndexingInfoFormat.mapCount(result, stopped: false, locale: locale)
    }

    /// The patterns no processing stage could take, so not indexed: "2 patterns not usable, the first at row 3, column 7".
    static func leftOut(_ positions: [EBSDPosition]) -> [String] {
        let words = EBSDSession.unusableWords(positions).trimmingCharacters(in: CharacterSet(charactersIn: " ·"))
        return words.isEmpty ? [] : [words]
    }

    /// "102 grains · mean ECD 3.14 µm · ASTM 14.2 · 5 points not indexed (0.1 %) · Ferrite 92.3 %, Austenite 7.6 % of all points": the
    /// phases' shares with two phases or more, and last, being the longest.
    static func maps(_ analysis: MapAnalysis, phases: [(id: Int, phase: CrystalPhase)], counts: [Int: Int],
                     locale: Locale = UnitDisplay.reader) -> String {
        [MapsRoomFormat.grainSummary(analysis, locale: locale), notIndexed(counts, locale: locale), shares(phases, counts: counts, locale: locale)]
            .compactMap(\.self).joined(separator: " · ")
    }

    /// Each phase's share of all the map's points, as the Phases rows have it, the largest first, past the third "and 2 more"; nil for a
    /// single phase.
    static func shares(_ phases: [(id: Int, phase: CrystalPhase)], counts: [Int: Int], locale: Locale = UnitDisplay.reader) -> String? {
        let total = counts.values.reduce(0, +)
        let present = phases.filter { $0.id != PhaseList.notIndexedID && (counts[$0.id] ?? 0) > 0 }
            .sorted { (counts[$0.id] ?? 0) > (counts[$1.id] ?? 0) }
        guard present.count > 1 else { return nil }
        let shown = present.prefix(3).compactMap { entry in
            MapsRoomFormat.share(counts[entry.id] ?? 0, of: total, locale: locale).map { "\(MapsRoomFormat.phaseName(entry.phase, id: entry.id)) \($0)" }
        }
        return shown.joined(separator: ", ") + " of all points" + (present.count > 3 ? " and \(present.count - 3) more phases" : "")
    }

    /// "5 points not indexed (0.1 %)"; nil when every point is.
    static func notIndexed(_ counts: [Int: Int], locale: Locale = UnitDisplay.reader) -> String? {
        let count = counts[PhaseList.notIndexedID] ?? 0
        guard count > 0, let share = MapsRoomFormat.share(count, of: counts.values.reduce(0, +), locale: locale) else { return nil }
        return "\(UnitDisplay.count(count, "point", "points")) not indexed (\(share))"
    }

    // MARK: Diffraction

    /// What to know before a measured thickness is used: the number of a poor fit, and an extinction distance at the edge of its window.
    static func thickness(_ measurement: CBEDThickness.Measurement) -> [String] {
        [measurement.unreliableThicknessLine, measurement.windowEdgeWarning].compactMap(\.self)
    }

    /// What Index's answer says about itself: its verdict when it is no plain find, what to check (the centre, the scale), how well the tilt
    /// is known, clicked spots.
    static func index(_ outcome: PatternIndexing.Outcome, locale: Locale = UnitDisplay.reader) -> [String] {
        let tilt = outcome.wideTilt.map { PatternIndexing.tiltText($0, locale: locale) }
        let clicked = outcome.zoneAxisOnly && outcome.orientation != nil ? PatternIndexing.zoneAxisOnlyNote : nil
        return [PatternIndexing.verdictSentence(outcome, locale: locale)].compactMap(\.self) + PatternIndexing.checks(outcome, locale: locale)
            + [tilt, clicked].compactMap(\.self)
    }

    /// How well Index's answer fits: "22 of 24 spots explained · misfit 0.07 %"; nil without an orientation.
    static func indexFit(_ outcome: PatternIndexing.Outcome, locale: Locale = UnitDisplay.reader) -> String? {
        guard outcome.orientation != nil else { return nil }
        let misfit = outcome.misfitPercent.map { "misfit \(UnitDisplay.fixed($0, places: 2, locale: locale)) %" }
        return ["\(outcome.explained) of \(outcome.indexed) spots explained", misfit].compactMap(\.self).joined(separator: " · ")
    }

    /// A long warning's first clause, for the line, or its first words when no clause ends in time; always with "…", so a cut list never reads as
    /// the whole one. The whole of it opens with Show All. A short one is itself.
    static func short(_ words: String) -> String {
        guard words.count > longest else { return words }
        let limit = words.index(words.startIndex, offsetBy: longest)
        let clause = [" (", "; ", ". "].compactMap { words.range(of: $0)?.lowerBound }
            .filter { words.distance(from: words.startIndex, to: $0) >= 30 && $0 <= limit }.min()
        return String(words[..<(clause ?? words[..<limit].lastIndex(of: " ") ?? limit)]) + "…"
    }

    /// The longest warning the line writes whole; where its one row is narrower, the row cuts it and Show All has every word.
    private static let longest = 120

    /// A region's name as the line's menu shows it, so a long one leaves the numbers their room.
    static func subjectName(_ name: String) -> String { name.count > 28 ? name.prefix(27) + "…" : name }

    /// A sentence as the line writes it: the first letter large, except a term that is written small ("at%").
    static func sentence(_ words: String) -> String {
        words.hasPrefix("at%") ? words : words.prefix(1).uppercased() + words.dropFirst()
    }
}
