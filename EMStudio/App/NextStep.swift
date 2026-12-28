//
//  NextStep.swift
//  Role: the one line above the picture that says what to do next in the room shown (#1347): the verb to press and what it does, or
//        why it cannot run yet; once the step has its result, what came out and the step that follows, with a button that goes there.
//        Every word is on screen, none on hover. What the verb does and what it waits for are the toolbar button's own
//        (`RoomPrimaryAction`), so the line and the button cannot disagree. No line in a room without a verb, with nothing open, or
//        while something runs: the toolbar shows the run.
//        A finished step's line is its result's header (#1348): what the numbers cover (the whole scan or a region, `subject`), the
//        numbers a person came for, and below them every warning in the kit's own words (`warnings`).
//

import Foundation
import ShellEDXModel
import ShellLayout
import ShellSpectroscopy
import SpectroEDX
import TEMCore
import TEMSession

nonisolated struct NextStep: Equatable, Sendable {
    enum Kind: Sendable { case todo, blocked, done }

    /// Where the line's button goes.
    enum Destination: Equatable, Sendable {
        case diffraction(DiffractionPart)
        case room(WorkspaceArea)
        /// The Indexing room's Open in Maps: the run shown there, without a file.
        case indexingInMaps

        var title: String {
            switch self {
            case .diffraction(let part): part.title
            case .room(let room): room.title
            case .indexingInMaps: "Open in Maps"
            }
        }
    }

    /// What the line's numbers can be switched to: a region, or the whole map (nil its id).
    struct Subject: Equatable, Sendable, Identifiable {
        let id: UUID?
        let name: String
    }

    let kind: Kind
    let text: String
    var next: Destination?
    /// What the numbers cover: "Whole map", "Region 1", "Whole scan"; nil when the line has none.
    var subject: String?
    /// What to know before the numbers are used, a sentence each, the kit's own.
    var warnings: [String] = []

    /// The line of a verb: what to press and what it does, or what it waits for. `help` is the button's own.
    static func line(verb: String, isEnabled: Bool, help: String) -> NextStep {
        guard isEnabled else { return NextStep(kind: .blocked, text: help) }
        return NextStep(kind: .todo, text: help.isEmpty ? "Next: \(verb)" : "Next: \(verb). \(help)")
    }

    /// Whether Index's answer says to look again before going on: its verdict, or a centre or a scale it found to check (a tie at half
    /// the right scale is no answer).
    static func isDoubtful(_ outcome: PatternIndexing.Outcome) -> Bool {
        outcome.scaleHint != nil || outcome.centreOffset != nil || isDoubtful(outcome.verdict)
    }

    /// Whether Index's own verdict says so.
    static func isDoubtful(_ verdict: PatternIndexing.Verdict) -> Bool {
        switch verdict {
        case .found, .tied: false
        default: true
        }
    }

    /// The line of a step that has its result.
    static func done(_ result: String, of subject: String? = nil, warnings: [String] = [], next: Destination? = nil) -> NextStep {
        NextStep(kind: .done, text: result, next: next, subject: subject, warnings: warnings)
    }
}

extension AppState {
    /// The line above the picture for the room shown; nil when there is none.
    var nextStep: NextStep? {
        guard let action = RoomPrimaryAction.current(self), let verb = action.title, !action.isRunning else { return nil }
        return failedStep ?? finishedStep ?? NextStep.line(verb: verb, isEnabled: action.isEnabled, help: action.help)
    }

    /// The last run of the room shown failed: its own words, until the next run. The verb stays in the toolbar.
    private var failedStep: NextStep? {
        let failure: String? = switch navigation.workspaceArea {
        case .image: imageRoomStep == .particles ? openItems.selected?.particles.failure : nil
        // Stopped by the person is no failure: the verb is what comes next.
        case .edx: edx.fitFailure == "Stopped." ? nil : edx.fitFailure
        case .diffraction: diffractionPart == .thickness ? thicknessFailure : nil
        // The verb indexes again once a setting changed or by itself: a stale failure is no longer the line.
        case .indexing: indexing.isStale || indexing.result?.method != indexing.method ? nil : indexing.failure
        default: nil
        }
        return failure.map { NextStep(kind: .blocked, text: $0) }
    }

    /// Why the thickness could not be measured on the inputs now.
    private var thicknessFailure: String? {
        guard let item = openItems.selected, case .failure(let why)? = item.thickness.outcome,
              item.thickness.isCurrent(try? item.thicknessInputs.get()) else { return nil }
        return why.sentence
    }

    /// The line of the room shown when its result is there and belongs to the settings now; nil otherwise.
    private var finishedStep: NextStep? {
        switch navigation.workspaceArea {
        case .diffraction:
            let step = diffractionStep
            guard let standing = diffractionStanding(step) else { return nil }
            // An answer Index itself doubts, or none, is no reason to go on, and has no tick. While the verb cannot run, its reason is
            // the line.
            if step == .index, !standing.isDone, let item = openItems.selected, let outcome = item.diffraction.indexOutcome,
               NextStep.isDoubtful(outcome), !item.diffraction.indexAnswerIsStale,
               let image = item.session.image, item.diffraction.indexBlocker(image: image) == nil {
                return NextStep(kind: .blocked, text: "\(step.part.title): \(standing.line)", warnings: indexWarnings)
            }
            guard standing.isDone else { return nil }
            return .done("\(step.part.title): \(standing.line)", warnings: step == .index ? indexWarnings : [],
                         next: nextDiffractionStep(after: step).map { .diffraction($0.part) })
        case .patterns:
            guard ebsd.processed != nil, ebsd.firstStaleStage == nil else { return nil }
            return .done("The patterns are processed.", next: .room(.indexing))
        case .indexing:
            guard let result = indexing.result, result.method == indexing.method, result.isComplete, !indexing.isStale else { return nil }
            // Refine is on and has not run: the verb refines next.
            if indexing.method == .dictionary, indexing.refinesAfterIndexing, indexing.shownRun?.refinement == nil { return nil }
            return .done(ResultHeader.indexing(result), of: "Whole scan", warnings: ResultHeader.leftOut(indexing.shownRun?.unusable ?? []),
                         next: indexing.openInMapsRefusal == nil ? .indexingInMaps : nil)
        case .maps:
            guard let analysis = maps.analysis, !maps.analysisIsStale else { return nil }
            return .done(ResultHeader.maps(analysis, phases: maps.map?.phasesInData.entries.map { ($0.id, $0.phase) } ?? [], counts: maps.phasePointCounts),
                         of: "Whole map")
        case .edx:
            guard let fit = edx.fit else { return nil }
            guard edx.intensitiesOnly == nil else {
                return .done("The line intensities are computed and follow every change. An SEM spectrum gives no composition here.",
                             of: edx.regionName, warnings: fit.warnings)
            }
            let composition = ResultHeader.composition(fit.rows.map { ($0.element, $0.atomicPercent) })
            return .done(composition ?? "The lines are fitted.", of: edx.regionName,
                         warnings: ResultHeader.eds(refusal: fit.abundanceRefusal, caveat: fit.abundanceCaveat, warnings: fit.warnings))
        case .eels:
            // Run has nothing left to do; a fit that waits for something is said, the other stages being current.
            guard !eels.canRun else { return nil }
            // Nothing the person can do about a file without a core loss.
            if eels.hasLowLoss, eels.workingCoreLoss == nil { return .done("The low loss is processed. This file holds no core loss to fit.") }
            if let blocker = eels.fitBlocker { return NextStep(kind: .blocked, text: blocker) }
            guard !eels.isFittingSelectedRegion else { return .done("The region is being fitted.", of: eels.selectedRegionName) }
            return .done(ResultHeader.composition(ResultHeader.elements(eels.resultRows)) ?? "Every stage is current.",
                         of: eels.selectedRegionName, warnings: eels.fitNotes)
        case .image, .fft:
            // The steps are jobs of their own, not a sequence, so none is offered as the next.
            guard let standing = imagingStanding(imagingStep), standing.isDone else { return nil }
            if imagingStep == .particles, let item = openItems.selected, let image = item.session.image, let report = item.particles.report {
                let scale = ParticleCompute.scale(of: image)
                return .done("\(imagingStep.title): \(ResultHeader.particles(report.summary, scale: scale))", of: ResultHeader.covers(report),
                             warnings: ResultHeader.particleWarnings(report, scale: scale, notes: image.notes))
            }
            return .done("\(imagingStep.title): \(standing.line)")
        }
    }

    /// What Index's answer says to check, in its own words.
    private var indexWarnings: [String] {
        openItems.selected?.diffraction.indexOutcome.map { ResultHeader.index($0) } ?? []
    }

    /// The regions the line's numbers can be switched between, the whole map first (nil its id); empty where there is nothing to switch.
    var nextStepSubjects: [NextStep.Subject] {
        let pins: [EDXPin] = switch navigation.workspaceArea {
        case .edx: edx.pins
        case .eels: eels.pins
        default: []
        }
        return pins.isEmpty ? [] : [NextStep.Subject(id: nil, name: "Whole map")] + pins.map { NextStep.Subject(id: $0.id, name: $0.name) }
    }

    /// Shows the numbers of the region `id`, nil for the whole map: the selection a click on the map makes.
    func selectNextStepSubject(_ id: UUID?) {
        switch navigation.workspaceArea {
        case .edx: EDXRegionBridge.select(id, in: edx, state: edxRoom)
        case .eels: EELSRegionBridge.select(id, in: eels, state: eelsRoom)
        default: break
        }
    }

    /// The first step after `step` that is not done and can be entered.
    private func nextDiffractionStep(after step: DiffractionStep) -> DiffractionStep? {
        diffractionSteps.drop(while: { $0 != step }).dropFirst().first {
            diffractionPartUnavailableReason($0.part) == nil && diffractionStanding($0)?.isDone != true
        }
    }

    /// The line's button.
    func go(to destination: NextStep.Destination) {
        switch destination {
        case .diffraction(let part): selectDiffractionPart(part)
        case .room(let room): selectWorkspace(room)
        case .indexingInMaps: openIndexingInMaps()
        }
    }
}
