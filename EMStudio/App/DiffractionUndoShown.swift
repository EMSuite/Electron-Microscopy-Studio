//
//  DiffractionUndoShown.swift
//  Role: an undo is seen (#1408). A window has one Edit > Undo for all its files, so ⌘Z can reach a Diffraction step of a file, a room or a part
//        that is not on screen: the window goes there, as a text view scrolls to what an undo changed. A step that no longer fits changed
//        nothing, so the window stays and the status line says why.
//

import Foundation
import ShellUndo
import TEMCore
import TEMSession

extension AppState {
    /// `OpenItems.onDiffractionStep`: a step of `item` was undone or redone in `model`.
    func showDiffractionStep(of item: OpenItem, in model: OpenItem.DiffractionModel, _ outcome: UndoOutcome) {
        guard outcome.ran else { return report(event: outcome.sentence + ".", in: nil) }
        guard openItems.item(item.id) != nil else { return }
        let wasInFront = openItems.selectedID == item.id
        bringInFront(item, model: model, step: outcome.name)
        guard model == .analysis, !item.diffraction.stoppedByUndo.isEmpty else { return }
        if !wasInFront { undoneItem = item.id }
        for stopped in item.diffraction.stoppedByUndo { report(stopped, on: item) }
    }

    private func bringInFront(_ item: OpenItem, model: OpenItem.DiffractionModel, step: UndoName) {
        openItems.select(item.id)
        selectWorkspace(.diffraction)
        let kind = DiffractionSections.kind(of: item.url), sections = Self.sections(of: model, step: step)
        // The part shown keeps its place where it has the section, or where the step shows on the pattern.
        guard !sections.isEmpty, sections.isDisjoint(with: DiffractionPart.sections(diffractionPart, kind: kind)),
              let part = DiffractionPart.allCases.first(where: {
                  !sections.isDisjoint(with: DiffractionPart.sections($0, kind: kind)) && diffractionPartUnavailableReason($0) == nil
              }) else { return }
        selectDiffractionPart(part)
    }

    /// A line of the Diffraction room under `item`'s file name.
    func report(_ event: DiffractionEvent, on item: OpenItem) {
        report(event: DiffractionEventLine.line(event, fileName: item.session.image?.fileName ?? item.url.lastPathComponent), in: nil)
    }

    /// The sections that show what a step changed; none for one that shows on the pattern in every part (marks, the centre, the simulated spots).
    static func sections(of model: OpenItem.DiffractionModel, step: UndoName) -> Set<DiffractionSections.Section> {
        switch model {
        case .holder: [.holder]
        case .precipitate: [.precipitate]
        case .powder: [.powder]
        case .analysis:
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
