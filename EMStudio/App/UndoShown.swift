//
//  UndoShown.swift
//  Role: an undo is seen (#1408). A window has one Edit > Undo for all its files, so ⌘Z can reach a step of a file, a room or a part that is not
//        on screen: the window goes there, as a text view scrolls to what an undo changed. A step that no longer fits changed nothing, so the
//        window stays and the status line says why.
//

import Foundation
import ShellUndo
import TEMCore
import TEMSession

extension AppState {
    /// `OpenItems.onStep`: a step of `item` was undone or redone in `model`.
    func showStep(of item: OpenItem, in model: OpenItem.StepModel, _ outcome: UndoOutcome) {
        let window = steppingWindow
        guard outcome.ran else { return window.report(event: outcome.sentence + ".", in: nil) }
        guard openItems.item(item.id) != nil else { return }
        var stopped = Self.stoppedLines(item, model: model)
        if DemoDocuments.isSimulation(item.url) {
            // The pattern's voltage is the image's too.
            if item.multislice.followUndo(kV: item.diffraction.typedBeamKV, crystal: item.diffraction.simulatedPhase,
                                          zoneAxis: item.diffraction.simulation.zoneAxis) {
                stopped.append("Simulate on \(Self.fileName(of: item)) stopped: an undo or redo changed what it works from.")
            }
            showKeptRuns(of: item, after: model)
        }
        if let step = Self.simulationStep(of: model, step: outcome.name) {
            return window.show(step, of: item, saying: stopped.isEmpty ? outcome.sentence + "." : stopped.joined(separator: " "),
                               isNews: !stopped.isEmpty)
        }
        // A simulation's image has a tab of its own, and an agent's step there can be of the document's pattern.
        if window !== self { showWindow?() }
        bringInFront(item, model: model, step: outcome.name)
        guard !stopped.isEmpty else { return }
        undoneItem = item.id
        report(event: stopped.joined(separator: " "), in: nil)
    }

    /// What the step ended, a sentence each, in one line: a second one would take the first off the infobar.
    private static func stoppedLines(_ item: OpenItem, model: OpenItem.StepModel) -> [String] {
        let name = fileName(of: item)
        return switch model {
        case .diffraction: item.diffraction.stoppedByUndo.map { DiffractionEventLine.line($0, fileName: name) }
        case .fft: item.fft.stoppedByUndo.map { line($0, fileName: name) }
        case .particles, .holder, .precipitate, .powder, .columns, .specimen, .lens, .cbed, .stem: []
        }
    }

    /// The window whose Edit > Undo runs now. A Simulation document's images have tabs of their own, and each tab has its own undo.
    private var steppingWindow: AppState {
        let windows = [self] + (windows?.onScreen.filter { $0 !== self } ?? [])
        return windows.first { $0.undoManager?.isUndoing == true || $0.undoManager?.isRedoing == true } ?? self
    }

    /// The step of the simulation whose inspector shows what a step of Edit > Undo changed; nil for a room of its own.
    static func simulationStep(of model: OpenItem.StepModel, step: UndoName) -> SimulationStep? {
        switch model {
        case .specimen: step == .useDynamicalIntensities || step == .useKinematicIntensities ? .diffraction : .crystal
        case .lens: .hrtem
        case .cbed: .cbed
        case .stem: .stem
        case .particles, .columns, .fft, .diffraction, .holder, .precipitate, .powder: nil
        }
    }

    /// Shows the picture and the inspector of `step` of `simulation`, in the tab that has them. Once that tab was closed there is nothing to
    /// see, so the status line says what was undone; with `isNews` it does in any case.
    private func show(_ step: SimulationStep, of simulation: OpenItem, saying sentence: String, isNews: Bool) {
        // The document has the CBED rows as well: it stays in front when it is, and shows them once the pattern was closed.
        let picture = step == .cbed && openItems.selected?.id == simulation.id ? nil : pairedItem(at: step.url(of: simulation.url))
        guard let held = picture ?? (step == .cbed ? pairedItem(at: simulation.url) : nil) else { return report(event: sentence, in: nil) }
        if held.state !== self { held.state.showWindow?() }
        held.state.enter(step, item: held.item)
        guard isNews else { return }
        held.state.undoneItem = held.item.id
        held.state.report(event: sentence, in: nil)
    }

    private func bringInFront(_ item: OpenItem, model: OpenItem.StepModel, step: UndoName) {
        openItems.select(item.id)
        switch model {
        case .particles: return selectImagingStep(.particles)
        case .columns: return selectImagingStep(.columns)
        case .fft: return selectWorkspace(.fft)
        case .diffraction, .holder, .precipitate, .powder, .specimen, .lens, .cbed, .stem: selectWorkspace(.diffraction)
        }
        let kind = DiffractionSections.kind(of: item.url), sections = Self.sections(of: model, step: step)
        // The part shown keeps its place where it has the section, or where the step shows on the pattern.
        guard !sections.isEmpty, sections.isDisjoint(with: DiffractionPart.sections(diffractionPart, kind: kind)),
              let part = DiffractionPart.allCases.first(where: {
                  !sections.isDisjoint(with: DiffractionPart.sections($0, kind: kind)) && diffractionPartUnavailableReason($0) == nil
              }) else { return }
        selectDiffractionPart(part)
    }

    static func line(_ run: FFTAnalysis.StoppedRun, fileName: String) -> String {
        let name = switch run { case .filter: "Filter"; case .strain: "Map Strain" }
        return "\(name) on \(fileName) stopped: an undo or redo changed what it works from."
    }

    /// A line of the Diffraction room under `item`'s file name.
    func report(_ event: DiffractionEvent, on item: OpenItem) {
        report(event: DiffractionEventLine.line(event, fileName: Self.fileName(of: item)), in: nil)
    }

    private static func fileName(of item: OpenItem) -> String { item.session.image?.fileName ?? item.url.lastPathComponent }

    /// The Diffraction room's sections that show what a step changed; none for one that shows on the pattern in every part (marks, the centre, the simulated spots).
    static func sections(of model: OpenItem.StepModel, step: UndoName) -> Set<DiffractionSections.Section> {
        switch model {
        case .particles, .fft, .columns, .specimen, .lens, .cbed, .stem: []
        case .holder: [.holder]
        case .precipitate: [.precipitate]
        case .powder: [.powder]
        case .diffraction:
            switch step {
            case .changeStandard, .changeStandardRing, .clearCalibration, .changeDeltaQ, .changeCamera, .changePixelPitch: [.calibration]
            // A measured pattern's voltage is under Calibration, a Simulation document's under Microscope.
            case .changeVoltage: [.calibration, .microscope]
            case .changeCameraLength: [.microscope]
            case .showPhase, .hidePhase, .updatePhase, .changeQMax, .changeTolerance: [.phases]
            case .index, .changeFitScale: [.index]
            case .changeDoubleDiffraction, .changeExcitationError: [.simulation]
            default: []
            }
        }
    }
}
