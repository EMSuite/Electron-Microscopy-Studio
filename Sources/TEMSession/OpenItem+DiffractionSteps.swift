//
//  OpenItem+DiffractionSteps.swift
//  Role: one place to hear of every step of Edit > Undo in an item's Diffraction room (#1408), whichever of its models made it.
//

import ShellUndo

extension OpenItem {
    /// The models of the Diffraction room that have steps of their own.
    package enum DiffractionModel { case analysis, holder, precipitate, powder }

    /// Tells `body` of each step undone or redone in any of them.
    func tellDiffractionSteps(_ body: @escaping (OpenItem, DiffractionModel, UndoOutcome) -> Void) {
        diffraction.steps.onOutcome = { [weak self] _, outcome in if let self { body(self, .analysis, outcome) } }
        diffractionHolder.steps.onOutcome = { [weak self] _, outcome in if let self { body(self, .holder, outcome) } }
        diffractionVariants.steps.onOutcome = { [weak self] _, outcome in if let self { body(self, .precipitate, outcome) } }
        diffractionPowder.steps.onOutcome = { [weak self] _, outcome in if let self { body(self, .powder, outcome) } }
    }

    /// The item closes while its window stays: something may still hold its models, and Edit > Undo must not offer their steps, nor one of an
    /// answer still on its way.
    func forgetDiffractionSteps() {
        diffraction.stop()
        diffraction.steps.forget()
        diffractionHolder.steps.forget()
        diffractionVariants.steps.forget()
        diffractionPowder.steps.forget()
    }
}
