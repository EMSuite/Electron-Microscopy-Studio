//
//  PadPatternIndex.swift
//  Role: the Index step on iPad: what it still needs, its verb and its sentence. The answer, and every word that says how good it is, are the
//        Mac's (`DiffractionAnalysis`, `PatternIndexing`).
//

import Foundation
import ShellControls
import ShellPad
import TEMCore
import TEMSession

/// What Index waits for, in the order the Mac names it (`DiffractionAnalysis.indexBlocker`): there the words point at the Mac's sections.
nonisolated enum PadIndexNeed: Equatable {
    case centre, scale, voltage, phase
    case crystal(String)

    var title: String {
        switch self {
        case .centre: "No centre yet"
        case .scale: "The pattern has no scale"
        case .voltage: "The file names no voltage"
        case .phase: "Which crystal is it?"
        case .crystal: "The crystal cannot be used"
        }
    }

    var detail: String {
        switch self {
        case .centre: "Index measures from the direct beam."
        case .scale: "Index compares spacings: calibrate the pattern first."
        case .voltage: "Type the microscope\u{2019}s voltage in Settings."
        case .phase: "Choose its phase, or let Find Phases compare several."
        case .crystal(let why): why.asSentence
        }
    }
}

/// The settings an Index run read that leave its answer on screen when they change.
nonisolated struct PadIndexSetup: Equatable {
    let fitScale: Bool
    let tolerancePercent: Double
    let volts: Double?
}

nonisolated enum PadIndexWords {
    /// Index's answer in the Mac's words: what it is in bold, then how much of the pattern it explains and what to check.
    /// - Parameter line: `DiffractionAnalysis.indexHeaderLine`, which begins with the place or the phase.
    static func answer(_ outcome: PatternIndexing.Outcome, line: String, byHand: String?, locale: Locale) -> (title: String, detail: String) {
        var title = outcome.phase
        if let axis = outcome.zoneAxis, let angle = outcome.zoneAxisAngle {
            title = PatternIndexing.place(phase: outcome.phase, zoneAxis: axis, angle: angle, locale: locale)
        }
        let rest = (line.hasPrefix(title) ? String(line.dropFirst(title.count)) : line).trimmingPrefix(" \u{00B7} ")
        let detail = (byHand.map { "Drawn at \($0) \u{00B7} " } ?? "") + rest
        return (title, detail.uppercasedFirst)
    }

    /// Whether the answer is to be looked at before it is used.
    static func isDoubtful(_ outcome: PatternIndexing.Outcome) -> Bool {
        outcome.verdict != .found || PatternIndexing.checkWord(outcome) != nil || PatternIndexing.tiltWord(outcome) != nil
    }

    static func spot(_ row: PatternIndexing.SpotRow) -> PadSentence {
        let measured = "\(DiffractionSpotFormat.cell(.d, row)) Å"
        guard row.hkl != nil else {
            return PadSentence(.check, "Spot \(row.number) is not explained", detail: "Its spacing is \(measured).")
        }
        let expected = row.dExpected == nil ? "" : ", expected \(DiffractionSpotFormat.cell(.dExpected, row)) Å"
        let difference = row.deltaPercent == nil ? "" : " (\(DiffractionSpotFormat.cell(.delta, row)) %)"
        return PadSentence(.result, "Spot \(row.number): \(row.hklText)", detail: "Measured \(measured)\(expected)\(difference)",
                           spokenTitle: "Spot \(row.number): \(DiffractionSpotFormat.spokenHKL(row))")
    }

    /// What Index will read.
    static func ready(_ spots: [MeasuredSpot]) -> String {
        let fitted = spots.filter { $0.row != nil && $0.column != nil }
        if fitted.isEmpty { return "The spots are found by themselves." }
        let count = "\(fitted.count) marked \(fitted.count == 1 ? "spot is" : "spots are") read"
        return fitted.contains { $0.intensity == nil } ? "\(count). Spots marked by hand give the zone axis only." : "\(count)."
    }
}

extension PadPatternPage {
    var indexNeed: PadIndexNeed? {
        guard let image, analysis.indexBlocker(image: image) != nil else { return nil }
        if analysis.centre == nil { return .centre }
        if calibration == nil { return .scale }
        if analysis.volts(for: image) == nil { return .voltage }
        if analysis.phaseBlocker != nil { return .phase }
        return .crystal(analysis.crystalFailure ?? "It has no list of reflections")
    }

    var indexSetup: PadIndexSetup {
        PadIndexSetup(fitScale: analysis.fitScale, tolerancePercent: analysis.tolerancePercent, volts: image.flatMap { analysis.volts(for: $0) })
    }

    /// Whether Index would read something else now than it did for the answer on screen.
    var indexIsOutdated: Bool {
        analysis.indexIsStale || analysis.indexCentreMoved || analysis.indexSpotsChanged || (indexedWith.map { $0 != indexSetup } ?? false)
    }

    var indexSelected: PatternIndexing.SpotRow? { analysis.indexSpotRows.first { $0.id == view.selection } }

    var indexSentence: PadSentence {
        let locale = UnitDisplay.reader
        if analysis.isIndexing { return PadSentence(.working(nil), "Indexing \(analysis.crystal.name)\u{2026}") }
        // A CIF that was refused leaves the crystal before it in use.
        if let refused = analysis.cifRefusal { return PadSentence(.check, "The CIF was not read", detail: refused.asSentence) }
        if let refusal { return PadSentence(.check, refusal.title, detail: refusal.reason.asSentence) }
        if let row = indexSelected { return PadIndexWords.spot(row) }
        if let outcome = analysis.indexOutcome, let line = analysis.indexHeaderLine(locale: locale) {
            let words = PadIndexWords.answer(outcome, line: line, byHand: analysis.orientationHeaderLine(locale: locale), locale: locale)
            // The analysis names what else changed since; Fit Scale, the tolerance and the voltage it does not follow.
            let changed = indexedWith.map { $0 != indexSetup } ?? false
            return PadSentence(indexIsOutdated || PadIndexWords.isDoubtful(outcome) ? .check : .result, words.title,
                               detail: words.detail + (changed ? " \u{00B7} the settings changed since: Index again" : ""))
        }
        if let need = indexNeed {
            if case .crystal = need { return PadSentence(.check, need.title, detail: need.detail) }
            return PadSentence(.empty, need.title, detail: need.detail)
        }
        return PadSentence(.empty, "Ready to index \(analysis.crystal.name)", detail: PadIndexWords.ready(analysis.spots))
    }

    /// Finds the spots, or reads the marked ones, and fits the crystal's orientation to them.
    func index() {
        guard let image, !analysis.isIndexing else { return }
        goOn()
        view.selection = nil
        let setup = indexSetup, frame = item.frame
        guard let running = analysis.index(image: image, undoManager: stepsUndoManager) else { return }
        Task {
            await running.value
            // Dropped where the scale, the centre or the spots changed meanwhile.
            if analysis.indexOutcome != nil, !analysis.isIndexing, setup == indexSetup { indexedWith = setup }
            noteFrames(on: frame)
            refresh()
        }
    }

    /// The found spot nearest to a touch, within a finger's reach; nil on empty ground.
    func indexSpot(at pixel: CGPoint, reach: Double) -> UUID? {
        analysis.spots.compactMap { spot -> (id: UUID, distance: Double)? in
            guard let row = spot.row, let column = spot.column else { return nil }
            let at = PictureCorner.canvasPoint(ImagePoint(x: column, y: row))
            return (spot.id, hypot(at.x - pixel.x, at.y - pixel.y))
        }
        .filter { $0.distance <= reach }
        .min { $0.distance < $1.distance }?.id
    }
}
