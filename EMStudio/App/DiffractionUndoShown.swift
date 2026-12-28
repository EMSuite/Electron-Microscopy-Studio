//
//  DiffractionUndoShown.swift
//  Role: an undo is seen (#1408). A window has one Edit > Undo for all its files, so ⌘Z can reach a Diffraction step of a file, a room or a part
//        that is not on screen: the window goes there, as a text view scrolls to what an undo changed. A step that no longer fits changed
//        nothing, so the window stays and the status line says why.
//

import ShellUndo
import TEMSession

extension AppState {
    /// `OpenItems.onDiffractionStep`: a step of `item` was undone or redone in `model`.
    func showDiffractionStep(of item: OpenItem, in model: OpenItem.DiffractionModel, _ outcome: UndoOutcome) {
        guard outcome.ran else { return report(event: outcome.sentence + ".", in: nil) }
        openItems.select(item.id)
        selectWorkspace(.diffraction)
        guard let section = Self.section(of: model) else { return }
        let kind = DiffractionSections.kind(of: item.url)
        // The part shown keeps its place where it has the section.
        guard !DiffractionPart.sections(diffractionPart, kind: kind).contains(section),
              let part = DiffractionPart.allCases.first(where: {
                  DiffractionPart.sections($0, kind: kind).contains(section) && diffractionPartUnavailableReason($0) == nil
              }) else { return }
        selectDiffractionPart(part)
    }

    /// The section that shows a change of `model`; nil for the analysis, whose changes show on the pattern in every part.
    private static func section(of model: OpenItem.DiffractionModel) -> DiffractionSections.Section? {
        switch model {
        case .analysis: nil
        case .holder: .holder
        case .precipitate: .precipitate
        case .powder: .powder
        }
    }
}
