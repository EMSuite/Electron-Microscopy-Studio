//
//  DiffractionStep.swift
//  Role: the Diffraction workspace's steps, the rows under it in the sidebar (#1345, #1312): Calibrate, Index, Thickness for a measured
//        pattern; Crystal, Simulate, Thickness for a Simulation document; Simulate, Thickness for its CBED pattern. Crystal and Simulate
//        are listed in the sidebar's Simulation section (`SimulationStep`, #1311) while the Simulation document is open. A document lists its own steps only, so no row is dimmed for being another
//        kind of document's. Each row carries a tick once the step is done and one short line saying where it stands ("Al [001],
//        poor"), on screen, not on hover.
//
//        A step is one or several of the room's parts (`DiffractionPart`): Tilt Plan and Powder are other views beside the same
//        pattern, so they are chosen inside Index (and Simulate) by a visible control (`DiffractionBesideSection`) and not listed as
//        steps. The part stays what the window shows, the scene keeps and the agent door names; the step is derived from it.
//

import Foundation
import TEMCore
import TEMSession

nonisolated enum DiffractionStep: String, CaseIterable, Identifiable, Sendable {
    case calibrate, index, crystal, simulate, thickness

    var id: String { rawValue }

    /// The part a step opens on; its title, symbol and sidebar identifier are the step's.
    var part: DiffractionPart {
        switch self {
        case .calibrate: .calibrate
        case .index: .index
        case .crystal: .crystal
        case .simulate: .simulate
        case .thickness: .thickness
        }
    }

    /// The parts of the step: what the pane beside the pattern can show in it, the step's own first.
    var parts: [DiffractionPart] {
        switch self {
        case .calibrate, .crystal, .thickness: [part]
        case .index, .simulate: [part, .tiltPlan, .powder]
        }
    }

    /// The steps of a document of `kind`, in the order they are done.
    static func steps(_ kind: DiffractionSections.Kind) -> [DiffractionStep] {
        switch kind {
        case .measured: [.calibrate, .index, .thickness]
        case .simulation: [.crystal, .simulate, .thickness]
        case .cbed: [.simulate, .thickness]
        }
    }

    /// The step of a document of `kind` that `part` belongs to.
    static func containing(_ part: DiffractionPart, kind: DiffractionSections.Kind) -> DiffractionStep {
        let listed = Self.steps(kind)
        return listed.first { $0.parts.contains(part) } ?? listed[0]
    }

    /// A part's name in the control that chooses what is beside the pattern.
    static func besideTitle(_ part: DiffractionPart) -> String {
        switch part {
        case .tiltPlan, .powder: part.title
        case .calibrate, .index, .crystal, .simulate, .thickness: "Crystal"
        }
    }

    /// The views of the step that cannot be shown yet, each with its reason, as the sentence under the control; nil when all can.
    func missingViews(_ facts: DiffractionPart.Facts) -> String? {
        let missing = parts.compactMap { part in
            DiffractionPart.unavailableReason(part, facts: facts).map { "\(Self.besideTitle(part)) \($0.prefix(1).lowercased())\($0.dropFirst())." }
        }
        return missing.isEmpty ? nil : missing.joined(separator: " ")
    }

    // MARK: Where a step stands

    /// Where a step stands: the row's tick and its line.
    struct Standing: Sendable, Equatable {
        var isDone: Bool
        var line: String
    }

    /// Calibrate: the scale in use.
    static func calibrateStanding(deltaQ: Double?, locale: Locale = .autoupdatingCurrent) -> Standing {
        guard let deltaQ else { return Standing(isDone: false, line: "No scale yet") }
        return Standing(isDone: true, line: "\(Num.fixed(deltaQ, 5, locale: locale)) Å⁻¹/px")
    }

    /// Index: the zone axis and, when it is no plain find, the verdict in a word. Done with an orientation that still fits the pattern's
    /// scale, centre and spots (`isStale` false) and that Index does not doubt itself (`NextStep.isDoubtful`, #1375).
    static func indexStanding(_ outcome: PatternIndexing.Outcome?, isRunning: Bool, isStale: Bool, hasScale: Bool,
                              locale: Locale = .autoupdatingCurrent) -> Standing {
        if isRunning { return Standing(isDone: false, line: "Indexing…") }
        guard let outcome else { return Standing(isDone: false, line: hasScale ? "Not indexed yet" : "Needs the scale first") }
        if isStale { return Standing(isDone: false, line: "Pattern changed: index again") }
        var place = outcome.phase
        if let axis = outcome.zoneAxis, let angle = outcome.zoneAxisAngle {
            place = PatternIndexing.place(phase: outcome.phase, zoneAxis: axis, angle: angle, locale: locale)
        }
        // What Index found to check says more than the verdict's word (#1377).
        let check: String? = outcome.scaleHint != nil ? "check the scale" : outcome.centreOffset != nil ? "check the centre" : nil
        let verdict: String? = switch outcome.verdict {
        case .found: outcome.wideTilt == nil ? nil : "tilt uncertain"
        case .poor: "poor"
        case .tied(let count): "\(count) tied"
        case .scaleAtLimit: "check the scale"
        case .oneRow: "only one row of spots"
        case .notFound: "not found"
        }
        let word = check ?? verdict
        return Standing(isDone: outcome.orientation != nil && !NextStep.isDoubtful(outcome), line: word.map { "\(place), \($0)" } ?? place)
    }

    /// Thickness: the measured value, or in a few words why there is none. `isCurrent` false: measured on other inputs.
    static func thicknessStanding(_ outcome: Result<CBEDThickness.Measurement, CBEDThickness.Refusal>?, isRunning: Bool, isCurrent: Bool,
                                  locale: Locale = .autoupdatingCurrent) -> Standing {
        if isRunning { return Standing(isDone: false, line: "Measuring…") }
        guard let outcome else { return Standing(isDone: false, line: "Not measured yet") }
        guard case .success(let measurement) = outcome else { return Standing(isDone: false, line: "Could not be measured") }
        guard isCurrent else { return Standing(isDone: false, line: "Pattern changed: measure again") }
        if measurement.isPoor { return Standing(isDone: false, line: "No two-beam profile") }
        guard let nm = measurement.thicknessNM else { return Standing(isDone: false, line: "Two thicknesses fit") }
        return Standing(isDone: true, line: "\(Num.sig(nm, 3, locale: locale)) nm")
    }
}

extension AppState {
    /// The steps the sidebar lists for the document in front.
    var diffractionSteps: [DiffractionStep] { DiffractionStep.steps(diffractionPartFacts?.kind ?? .measured) }

    /// The step the window's Diffraction workspace is in.
    var diffractionStep: DiffractionStep {
        DiffractionStep.containing(diffractionPart, kind: diffractionPartFacts?.kind ?? .measured)
    }

    /// Where `step` stands for the document in front; for a step that cannot be entered, its reason. Nil with no document.
    func diffractionStanding(_ step: DiffractionStep, locale: Locale = .autoupdatingCurrent) -> DiffractionStep.Standing? {
        guard let item = openItems.selected else { return nil }
        if let reason = diffractionPartUnavailableReason(step.part) { return DiffractionStep.Standing(isDone: false, line: reason) }
        let analysis = item.diffraction
        let deltaQ = analysis.calibration(for: item.session.imageOrBlank)?.deltaQ
        switch step {
        case .calibrate:
            return DiffractionStep.calibrateStanding(deltaQ: deltaQ, locale: locale)
        case .index:
            return DiffractionStep.indexStanding(analysis.indexOutcome, isRunning: analysis.isIndexing,
                                                 isStale: analysis.indexAnswerIsStale,
                                                 hasScale: deltaQ != nil, locale: locale)
        case .crystal, .simulate:
            // A diffraction pattern is live: nothing to finish, so no tick; what is simulated. A CBED pattern is computed by its verb.
            guard let phase = analysis.simulatedPhase else { return DiffractionStep.Standing(isDone: false, line: "No phase yet") }
            var isDone = false
            if let simulation = simulationDocument(ofCBED: item), !simulation.cbed.isComputing, case .success(let run) = cbedRun(of: simulation) {
                isDone = simulation.cbed.isCurrent(run.key)
            }
            return DiffractionStep.Standing(isDone: isDone, line: "\(phase.name) \(PatternIndexing.zoneText(analysis.simulation.zoneAxis))")
        case .thickness:
            let model = item.thickness
            // The inputs are read only with an answer to hold them against.
            let isCurrent = model.outcome != nil && model.isCurrent(try? item.thicknessInputs.get())
            return DiffractionStep.thicknessStanding(model.outcome, isRunning: model.isMeasuring, isCurrent: isCurrent, locale: locale)
        }
    }
}

extension DiffractionAnalysis {
    /// Index's answer no longer fits the pattern: its scale, centre or spots changed since.
    var indexAnswerIsStale: Bool { indexIsStale || indexCentreMoved || indexSpotsChanged }
}
