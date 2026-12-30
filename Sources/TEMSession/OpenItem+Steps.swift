//
//  OpenItem+Steps.swift
//  Role: one place to hear of every step of Edit > Undo in an item's rooms (#1408), whichever of its models made it.
//

import ShellUndo

extension OpenItem {
    /// The models of an item that have steps of their own: the Particles view's, the Atom Columns step's and the FFT room's one, the Diffraction
    /// room's four, and a Simulation document's four.
    package enum StepModel { case particles, columns, fft, diffraction, holder, precipitate, powder, specimen, lens, cbed, stem }

    /// Tells `body` of each step undone or redone in any of them.
    func tellSteps(_ body: @escaping (OpenItem, StepModel, UndoOutcome) -> Void) {
        particles.steps.onOutcome = { [weak self] _, outcome in if let self { body(self, .particles, outcome) } }
        fft.steps.onOutcome = { [weak self] _, outcome in if let self { body(self, .fft, outcome) } }
        diffraction.steps.onOutcome = { [weak self] _, outcome in if let self { body(self, .diffraction, outcome) } }
        diffractionHolder.steps.onOutcome = { [weak self] _, outcome in if let self { body(self, .holder, outcome) } }
        diffractionVariants.steps.onOutcome = { [weak self] _, outcome in if let self { body(self, .precipitate, outcome) } }
        diffractionPowder.steps.onOutcome = { [weak self] _, outcome in if let self { body(self, .powder, outcome) } }
        columns.undo.onOutcome = { [weak self] _, outcome in if let self { body(self, .columns, outcome) } }
        multislice.steps.onOutcome = { [weak self] _, outcome in if let self { body(self, .specimen, outcome) } }
        lens.steps.onOutcome = { [weak self] _, outcome in if let self { body(self, .lens, outcome) } }
        cbed.steps.onOutcome = { [weak self] _, outcome in if let self { body(self, .cbed, outcome) } }
        stem.steps.onOutcome = { [weak self] _, outcome in if let self { body(self, .stem, outcome) } }
    }

    /// The item closes while its window stays: something may still hold its models, and Edit > Undo must not offer their steps, nor one of an
    /// answer still on its way.
    func forgetSteps() {
        particles.steps.forget()
        fft.stopFinding()
        fft.steps.forget()
        diffraction.stop()
        diffraction.steps.forget()
        diffractionHolder.steps.forget()
        diffractionVariants.steps.forget()
        diffractionPowder.steps.forget()
        // A column still being added would register its step when it lands.
        columns.releasePixels()
        columns.undo.forget()
        forgetSimulationSteps()
    }

    func forgetSimulationSteps() {
        multislice.steps.forget()
        lens.steps.forget()
        cbed.steps.forget()
        stem.steps.forget()
    }
}
