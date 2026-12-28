//
//  UndoShown.swift
//  Role: an undo is seen (#1408). A window has one Edit > Undo for all its files, so ⌘Z can reach a step of a file, a room or a part that is not
//        on screen: the window goes there, as a text view scrolls to what an undo changed. A step that no longer fits changed nothing, so the
//        window stays and the status line says why.
//

import ShellUndo
import TEMSession

extension AppState {
    /// `OpenItems.onStep`: a step of `item` was undone or redone in `model`.
    func showStep(of item: OpenItem, in model: OpenItem.StepModel, _ outcome: UndoOutcome) {
        guard outcome.ran else { return report(event: outcome.sentence + ".", in: nil) }
        guard openItems.item(item.id) != nil else { return }
        openItems.select(item.id)
        if model == .fft {
            selectWorkspace(.fft)
            // Said last, for another file in front clears the status line.
            for run in item.fft.stoppedRuns { report(event: Self.line(run, fileName: item.session.image?.fileName ?? item.url.lastPathComponent), in: nil) }
            return
        }
        selectWorkspace(.diffraction)
        let kind = DiffractionSections.kind(of: item.url), sections = Self.sections(of: model, step: outcome.name)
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

    /// The Diffraction room's sections that show what a step changed; none for one that shows on the pattern in every part (marks, the centre, the simulated spots).
    static func sections(of model: OpenItem.StepModel, step: UndoName) -> Set<DiffractionSections.Section> {
        switch model {
        case .fft: []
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
