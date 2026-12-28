#if os(macOS)
//
//  NextStep.swift
//  Role: the one line above the picture that says what to do next in the room shown (#1347): the verb to press and what it does, or
//        why it cannot run yet; once the step has its result, what came out and the step that follows, with a button that goes there.
//        Every word is on screen, none on hover. What the verb does and what it waits for are the toolbar button's own
//        (`RoomPrimaryAction`), so the line and the button cannot disagree. No line in a room without a verb, with nothing open, or
//        while something runs: the toolbar shows the run.
//

import ShellEDXModel
import ShellLayout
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

    let kind: Kind
    let text: String
    var next: Destination?

    /// The line of a verb: what to press and what it does, or what it waits for. `help` is the button's own.
    static func line(verb: String, isEnabled: Bool, help: String) -> NextStep {
        guard isEnabled else { return NextStep(kind: .blocked, text: help) }
        return NextStep(kind: .todo, text: help.isEmpty ? "Next: \(verb)" : "Next: \(verb). \(help)")
    }

    /// The line of a step that has its result.
    static func done(_ result: String, next: Destination? = nil) -> NextStep { NextStep(kind: .done, text: result, next: next) }
}

extension AppState {
    /// The line above the picture for the room shown; nil when there is none.
    var nextStep: NextStep? {
        guard let action = RoomPrimaryAction.current(self), let verb = action.title, !action.isRunning else { return nil }
        return finishedStep ?? NextStep.line(verb: verb, isEnabled: action.isEnabled, help: action.help)
    }

    /// The line of the room shown when its result is there and belongs to the settings now; nil otherwise.
    private var finishedStep: NextStep? {
        switch navigation.workspaceArea {
        case .diffraction:
            let step = diffractionStep
            guard let standing = diffractionStanding(step), standing.isDone else { return nil }
            return .done("\(step.part.title): \(standing.line)", next: nextDiffractionStep(after: step).map { .diffraction($0.part) })
        case .patterns:
            guard ebsd.processed != nil, ebsd.firstStaleStage == nil else { return nil }
            return .done("The patterns are processed.", next: .room(.indexing))
        case .indexing:
            guard let result = indexing.result, result.method == indexing.method, result.isComplete, !indexing.isStale else { return nil }
            return .done("\(result.indexedCount) of \(result.pointCount) patterns indexed.",
                         next: indexing.openInMapsRefusal == nil ? .indexingInMaps : nil)
        case .maps:
            guard maps.analysis != nil, !maps.analysisIsStale else { return nil }
            return .done("The grains are found: their table and maps are for these settings.")
        case .edx:
            return edx.fit == nil ? nil : .done("The composition is computed and follows every change.")
        case .eels:
            // Run has nothing left to do; a fit that waits for something is said, the other stages being current.
            guard !eels.canRun else { return nil }
            return eels.fitBlocker.map { NextStep(kind: .blocked, text: $0) } ?? .done("Every stage is current.")
        case .image, .fft:
            // The steps are jobs of their own, not a sequence, so none is offered as the next.
            guard let standing = imagingStanding(imagingStep), standing.isDone else { return nil }
            return .done("\(imagingStep.title): \(standing.line)")
        case .results:
            return nil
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
#endif // os(macOS) whole file
