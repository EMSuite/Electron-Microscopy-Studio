//
//  NextStep.swift
//  Role: the one line above the picture that says what to do next in the room shown (#1347): the verb to press and what it does, or
//        why it cannot run yet; once the step has its result, what came out and the step that follows, with a button that goes there.
//        Every word is on screen, none on hover. What the verb does and what it waits for are the toolbar button's own
//        (`RoomPrimaryAction`), so the line and the button cannot disagree. No line in a room without a verb (but the sum of
//        an image series has its own, #1382), with nothing open, or while something runs: the toolbar shows the run. EDS keeps its line
//        then, because it fits again after every change.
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
    enum Kind: Sendable { case todo, blocked, running, done }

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

    /// The line while the numbers of `subject` are being made.
    static func running(_ text: String, of subject: String) -> NextStep { NextStep(kind: .running, text: text, subject: subject) }

    /// The line of a step that has its result.
    static func done(_ result: String, of subject: String? = nil, warnings: [String] = [], next: Destination? = nil) -> NextStep {
        NextStep(kind: .done, text: result, next: next, subject: subject, warnings: warnings)
    }
}

extension AppState {
    /// The line above the picture for the room shown; nil when there is none.
    var nextStep: NextStep? { nextStep(locale: .autoupdatingCurrent) }

    /// Whether the room shown keeps the line's place, with words in it or not: the step on screen has a verb. A run, a fit or a result
    /// changes the words, never this, so the picture under the line stays where it is (#1397). Only a person changes it, by another step or
    /// by Frozen phonons, which gives an HRTEM image its verb. In the Image room a run elsewhere lends its Stop to the other steps; no line
    /// comes with it. Measure has a line for an image series. The sum of one has its own, which needs no verb: in Measure, and wherever
    /// there is something to doubt about it (#1382).
    var keepsNextStepPlace: Bool {
        if madeSumLine(locale: .autoupdatingCurrent) != nil { return true }
        guard RoomPrimaryAction.current(self)?.title != nil else { return false }
        guard navigation.workspaceArea == .image else { return true }
        return switch imageRoomStep {
        case .simulate, .particles, .columns: true
        case .measure: openItems.selected?.series != nil
        case .fft: false
        }
    }

    /// `nextStep` with the numbers of a result in `locale` (the door's have a decimal point).
    func nextStep(locale: Locale) -> NextStep? {
        guard let line = madeSumLine(locale: locale) else { return roomStep(locale: locale) }
        if isMeasuringOnImage { return line }
        guard var step = roomStep(locale: locale) else { return line }
        step.warnings += line.warnings
        return step
    }

    private func roomStep(locale: Locale) -> NextStep? {
        guard let action = RoomPrimaryAction.current(self), let verb = action.title else { return nil }
        if action.isRunning {
            guard navigation.workspaceArea == .edx, !edx.isOpening else { return nil }
            // The fit on hand is of the region or the elements before: its numbers wait for the new one.
            if edx.isFitting { return .running("Fitting the spectrum…", of: edx.regionName) }
            if edx.isChecking { return .running("Checking the fit for lines of other elements…", of: edx.regionName) }
            // Auto ID picks the elements itself: "Pick at least one element" would be wrong advice meanwhile.
            if edx.fit == nil, case .running = edx.autoID { return .running("Looking for the elements in the spectrum…", of: edx.regionName) }
        }
        return failedStep ?? finishedStep(locale: locale) ?? NextStep.line(verb: verb, isEnabled: action.isEnabled, help: action.help)
    }

    /// The last run of the room shown failed: its own words, until the next run or, for particles, another setting. The verb stays in the toolbar.
    private var failedStep: NextStep? {
        let failure: String? = switch navigation.workspaceArea {
        case .image:
            switch imageRoomStep {
            case .particles: openItems.selected?.particles.failure
            case .columns: openItems.selected?.columns.failure
            case .measure: openItems.selected?.series?.failure
            default: nil
            }
        // Stopped by the person is no failure: the verb is what comes next.
        case .edx: edx.fitFailure == "Stopped." ? nil : edx.fitFailure
        case .diffraction: diffractionPart == .thickness ? thicknessFailure : nil
        // The verb indexes again once a setting changed or by itself: a stale failure is no longer the line.
        case .indexing: indexing.isStale || indexing.result?.method != indexing.method ? nil : indexing.failure
        default: nil
        }
        return failure.map { NextStep(kind: .blocked, text: $0, subject: navigation.workspaceArea == .edx ? edx.regionName : nil) }
    }

    /// Why the thickness could not be measured on the inputs now.
    private var thicknessFailure: String? {
        guard let item = openItems.selected, case .failure(let why)? = item.thickness.outcome,
              item.thickness.isCurrent(try? item.thicknessInputs.get()) else { return nil }
        return why.sentence
    }

    /// The thickness measured on the inputs now; nil without one, or while it is measured again.
    private var currentThickness: CBEDThickness.Measurement? {
        guard let item = openItems.selected, !item.thickness.isMeasuring, case .success(let measurement)? = item.thickness.outcome,
              item.thickness.isCurrent(try? item.thicknessInputs.get()) else { return nil }
        return measurement
    }

    /// Whether the line above the picture says the found particles' sizes and warnings now. In another step, or once a setting changed, it does
    /// not: the objects' table says the sizes and the inspector the warning.
    var lineSaysParticleSizes: Bool {
        navigation.workspaceArea == .image && imagingStep == .particles && currentParticles != nil && nextStep != nil
    }

    /// The result the line above the picture says of the atom columns now; nil while it says something else.
    var columnsLine: String? {
        guard navigation.workspaceArea == .image, imagingStep == .columns, let step = nextStep,
              // A sum's own warnings stand behind the columns' (`nextStep`): the line says the columns' result all the same.
              step.text == currentColumns(locale: .autoupdatingCurrent)?.text else { return nil }
        return step.text
    }

    /// The Atom Columns step's line; nil without columns of the settings now, or while they are found again.
    private func currentColumns(locale: Locale) -> NextStep? {
        guard let item = openItems.selected, let image = item.session.image else { return nil }
        return ResultHeader.columns(item.columns, notes: image.notes, locale: locale)
    }

    /// The objects found at the settings now, none of them included; nil without a count, or while they are found again.
    private var currentParticles: ParticleReport? {
        guard let analysis = openItems.selected?.particles, analysis.isCurrent, !analysis.isComputing, analysis.failure == nil else { return nil }
        return analysis.report
    }

    /// The line of the room shown when its result is there and belongs to the settings now; nil otherwise.
    private func finishedStep(locale: Locale) -> NextStep? {
        switch navigation.workspaceArea {
        case .diffraction:
            let step = diffractionStep
            guard let standing = diffractionStanding(step, locale: locale) else { return nil }
            // An answer Index itself doubts, or none, is no reason to go on, and has no tick. While the verb cannot run, its reason is
            // the line.
            if step == .index, !standing.isDone, let item = openItems.selected, let outcome = item.diffraction.indexOutcome,
               NextStep.isDoubtful(outcome), !item.diffraction.indexAnswerIsStale,
               let image = item.session.image, item.diffraction.indexBlocker(image: image) == nil {
                return NextStep(kind: .blocked, text: indexText(standing, outcome: outcome, locale: locale),
                                warnings: ResultHeader.index(outcome, locale: locale))
            }
            // A measurement without one thickness to use says why, and what to do about it.
            if step == .thickness, !standing.isDone, let measurement = currentThickness {
                return NextStep(kind: .blocked, text: measurement.sentence, warnings: ResultHeader.thickness(measurement))
            }
            guard standing.isDone else { return nil }
            let next = nextDiffractionStep(after: step).map { NextStep.Destination.diffraction($0.part) }
            if step == .index, let outcome = openItems.selected?.diffraction.indexOutcome {
                return .done(indexText(standing, outcome: outcome, locale: locale), warnings: ResultHeader.index(outcome, locale: locale), next: next)
            }
            return .done("\(step.part.title): \(standing.line)",
                         warnings: step == .thickness ? currentThickness.map(ResultHeader.thickness) ?? [] : [], next: next)
        case .patterns:
            guard ebsd.processed != nil, ebsd.firstStaleStage == nil else { return nil }
            return .done("The patterns are processed.", next: .room(.indexing))
        case .indexing:
            guard let result = indexing.result, indexing.showsFinishedRun else { return nil }
            return .done(ResultHeader.indexing(result, locale: locale), of: "Whole scan",
                         warnings: ResultHeader.leftOut(indexing.shownRun?.unusable ?? []),
                         next: indexing.openInMapsRefusal == nil ? .indexingInMaps : nil)
        case .maps:
            guard let analysis = maps.analysis, !maps.analysisIsStale else { return nil }
            // Every phase of the list: `shares` keeps those with points, by the counts the session holds.
            let text = ResultHeader.maps(analysis, phases: maps.map?.phases.entries.map { ($0.id, $0.phase) } ?? [],
                                         counts: maps.phasePointCounts, locale: locale)
            // The grains of a run that Indexing has moved on from have no tick.
            if let stale = mapsStaleness { return NextStep(kind: .blocked, text: text, subject: "Whole map", warnings: [stale]) }
            return .done(text, of: "Whole map")
        case .edx:
            guard let fit = edx.fit else { return nil }
            let elements = ResultHeader.elements(fit.rows)
            guard edx.intensitiesOnly == nil else {
                // Why there is no at% is the line itself.
                return .done("The line intensities are computed and follow every change. An SEM spectrum gives no composition here.",
                             of: edx.regionName, warnings: ResultHeader.eds(refusal: nil, caveat: nil, absorption: .off, elements: elements,
                                                                            warnings: fit.warnings))
            }
            return .done(ResultHeader.composition(elements, locale: locale) ?? "The lines are fitted.", of: edx.regionName,
                         warnings: ResultHeader.eds(refusal: fit.abundanceRefusal, caveat: fit.abundanceCaveat, absorption: fit.absorption,
                                                    elements: elements, warnings: fit.warnings))
        case .eels:
            // Run has nothing left to do; a fit that waits for something is said, the other stages being current.
            guard !eels.canRun else { return nil }
            let subject = eels.selectedRegionName
            // Nothing the person can do about a file without a core loss: its result is the thickness.
            if eels.hasLowLoss, eels.workingCoreLoss == nil {
                return ResultHeader.eelsThickness(eels.settledThickness, of: subject, locale: locale)
            }
            if let blocker = eels.fitBlocker { return NextStep(kind: .blocked, text: blocker) }
            // A region's rows from before the last change stay in the panel while they are made again: not the numbers of the line.
            guard eels.selectedPin == nil || eels.pinRowsFitCurrent else {
                return eels.isRefreshingRegions ? .running("Fitting the region…", of: subject)
                    : NextStep(kind: .blocked, text: "This region has no fit yet.", subject: subject)
            }
            let refusal = eels.selectedPin.flatMap { pin in eels.pinRows.first { $0.id == pin.id }?.edgesUnavailable }
            return ResultHeader.edges(eels.resultRows, refusal: refusal, notes: (eels.mapWarning.map { [$0] } ?? []) + eels.fitNotes,
                                      of: subject, locale: locale)
        case .image, .fft:
            // The steps are jobs of their own, not a sequence, so none is offered as the next.
            if imagingStep == .measure, let item = openItems.selected, let series = item.series, series.isCurrent, let sum = series.result {
                return ResultHeader.sum(sum, x: item.session.image?.x, y: item.session.image?.y, locale: locale)
            }
            if imagingStep == .particles, let report = currentParticles, let image = openItems.selected?.session.image {
                let scale = ParticleCompute.scale(of: image)
                // None counted is no result: the line says why, without a tick.
                return NextStep(kind: report.summary.counted > 0 ? .done : .blocked,
                                text: ResultHeader.particles(report.summary, scale: scale, locale: locale), subject: ResultHeader.covers(report),
                                warnings: ResultHeader.particleWarnings(report, scale: scale, notes: image.notes))
            }
            if imagingStep == .columns { return currentColumns(locale: locale) }
            guard let standing = imagingStanding(imagingStep), standing.isDone else { return nil }
            return .done("\(imagingStep.title): \(standing.line)")
        }
    }

    /// The line of a series' sum on screen: how many frames, how far they drifted, and what to doubt; nil where nothing of it is said. A sum
    /// has no verb of its own in Measure, and what to doubt about it is said in every room that measures on it. Its lengths are the series'
    /// own, whatever the sum was binned to since.
    private func madeSumLine(locale: Locale) -> NextStep? {
        guard [.image, .fft, .diffraction].contains(navigation.workspaceArea), let made = openItems.selected?.made, let sum = made.sum else { return nil }
        let line = ResultHeader.sum(sum, x: made.edits.original.x, y: made.edits.original.y, locale: locale)
        return isMeasuringOnImage || !line.warnings.isEmpty ? line : nil
    }

    private var isMeasuringOnImage: Bool { navigation.workspaceArea == .image && imageRoomStep == .measure }

    /// "Index: Al [001] · 22 of 24 spots explained · misfit 0.07 %".
    private func indexText(_ standing: DiffractionStep.Standing, outcome: PatternIndexing.Outcome, locale: Locale) -> String {
        ["\(DiffractionStep.index.part.title): \(standing.line)", ResultHeader.indexFit(outcome, locale: locale)].compactMap(\.self)
            .joined(separator: " · ")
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

    /// The region the numbers shown are of; nil for the whole map.
    var nextStepSubjectID: UUID? {
        switch navigation.workspaceArea {
        case .edx: edx.selectedPin?.id
        case .eels: eels.selectedPin?.id
        default: nil
        }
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

extension IndexingSession {
    /// The run on screen is whole and of the settings now, with nothing left for the verb (Refine on and not run is): its count is the line
    /// above the picture, and the map's header leaves it out.
    var showsFinishedRun: Bool {
        guard let result, result.method == method, result.isComplete, !isStale, failure == nil else { return false }
        return !(method == .dictionary && refinesAfterIndexing && shownRun?.refinement == nil)
    }
}
