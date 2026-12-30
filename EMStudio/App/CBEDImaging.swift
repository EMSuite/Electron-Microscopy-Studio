//
//  CBEDImaging.swift
//  Role: a Simulation document's CBED pattern in the Diffraction room (#912, plan row MA9). The pattern is an item of its own,
//        "CBED of Simulation 1" (`DemoDocuments.cbedURL`), as the HRTEM image is (SimulationImaging.swift): the room's tools (Spot,
//        Ring, Index, Export) and its kinematic overlay work on the discs as on a measured pattern. The document's `CBEDModel` holds
//        the stored patterns; every move of the thickness replaces the item's pixels (`OpenItems.showComputed`). The item takes the
//        document's phase, zone axis and beam energy, and the overlay's turn is the slab's, so the hkl labels sit on the discs.
//        A tilt drawn by hand on the document (the Tilt tool, the door's tilt_down and tilt_across) is the run's beam tilt (#1013,
//        `CBEDTilt`), and the pattern's overlay is drawn at that tilt, so the disc its Laue circle excites is the bright one.
//        Nothing here makes a number.
//

import DiffractoCore
import FormatoCore
import Foundation
import ImagoCore
import TEMCore
import TEMSession

extension AppState {
    /// The Simulation document a CBED item belongs to, while it is open in any window.
    func simulationDocument(ofCBED item: OpenItem) -> OpenItem? {
        guard DemoDocuments.isCBED(item.url) else { return nil }
        return pairedItem(at: DemoDocuments.simulationURL(ofCBED: item.url))?.item
    }

    /// Show CBED Pattern: opens (or brings forward) the pattern of `simulation`, here or in a tab of its own, which then runs its verb
    /// (`simulateCBED`, the pattern's toolbar Simulate, #1047): its pixels land when the patterns are computed, and the run's progress
    /// and Stop are that window's toolbar's. Nothing runs while the verb is refused; the pattern's toolbar says why. Returns the task
    /// that ends when both are done.
    @discardableResult
    func showCBEDPattern(of simulation: OpenItem) -> Task<Void, Never>? {
        let url = DemoDocuments.cbedURL(of: simulation.url)
        let opening: Task<Void, Never>?
        if let held = pairedItem(at: url) {
            held.state.openItems.select(held.item.id)
            held.state.selectWorkspace(.diffraction)
            held.state.showWindow?()
            opening = nil
        } else {
            opening = open(urls: [url])
        }
        return Task {
            await opening?.value
            await simulateCBED(of: simulation)
        }
    }

    /// The CBED pattern's Simulate (#1047: its toolbar verb, ⌘R, Show CBED Pattern and the door's run_cbed): computes the patterns
    /// for `simulation`'s settings now unless the verb is refused (`cbedVerbRefusal`). Returns when the run ends.
    func simulateCBED(of simulation: OpenItem) async {
        guard cbedVerbRefusal(of: simulation) == nil else { return }
        await computeCBEDPattern(of: simulation)
    }

    /// Why the CBED pattern's Simulate cannot run for `simulation`: a Parallel beam (the pattern is the Convergent beam's), else
    /// `cbedBlocker`.
    func cbedVerbRefusal(of simulation: OpenItem) -> String? {
        guard simulation.cbed.isConvergent else { return SimulateVerb.cbedParallelSentence }
        return cbedBlocker(of: simulation)
    }

    /// The Simulation document whose thickness Use in Simulation sets for a measurement on `item`: `item` itself, or the document
    /// its CBED pattern belongs to; nil for a measured file.
    func thicknessSimulation(of item: OpenItem) -> OpenItem? {
        DemoDocuments.isSimulation(item.url) ? item : simulationDocument(ofCBED: item)
    }

    /// Why Use in Simulation does nothing for a measurement on `item`: its Simulation document simulates an atom model, whose
    /// thickness is the model's own slab (#953). The section and the door read this one.
    func useInSimulationRefusal(of item: OpenItem) -> String? {
        thicknessSimulation(of: item)?.multislice.atomModel != nil ? SimulationModel.modelThicknessSentence : nil
    }

    /// A CBED run of `simulation` as its settings stand: the key, the specimen with its name, and the zone's shortest reflection the
    /// edge must hold (none for an atom model); or why there is none, in the order a person fixes them: no phase or model, a refused
    /// specimen, no beam energy, no semiangle, a hand tilt past the small-angle range. The key carries the hand tilt (`cbedTilt`).
    /// The section, Show CBED Pattern and the door read this one.
    func cbedRun(of simulation: OpenItem) -> Result<CBEDRunInputs, CBEDRefusal> { simulation.cbedDocument.run() }

    /// The beam tilt the next run of `simulation` takes, mrad, while its specimen builds (`cbedTilt(of:built:)`); nil without one.
    func cbedTilt(of simulation: OpenItem) -> SIMD2<Double>? { simulation.cbedDocument.tilt }

    /// The zero-order zone's shortest reflection, 1/Å, that Fit Discs keeps apart (`DiffractionAnalysis.shortestZeroOrderG`); nil
    /// while an atom model is the source: it has no reflection list, so Fit Discs refuses and the semiangle is the typed one (#953).
    func cbedShortestG(of simulation: OpenItem) -> Double? { simulation.cbedDocument.shortestG }

    /// Why the CBED pattern's Simulate cannot run for `simulation`: `cbedRun`'s refusal, an edge that cuts the discs off, a run estimated
    /// past 15 min (`CBEDRun.Plan.longRunSentence`, #1078), another document's run. The section and the door read this one.
    func cbedBlocker(of simulation: OpenItem) -> String? { simulation.cbedDocument.blocker }

    /// The plan of a run of `simulation`'s CBED settings before it runs (the box the angular step needs); nil while there is no
    /// specimen or beam energy.
    func cbedPlan(of simulation: OpenItem) -> CBEDRun.Plan? { simulation.cbedDocument.plan }

    /// Runs the probe for `simulation`'s specimen (the atom model, else the phase down its axis) and settings at the document's beam
    /// energy, then draws the pattern into its item.
    func computeCBEDPattern(of simulation: OpenItem) async {
        // The pattern's Simulate is off and says why for each refusal (`cbedBlocker`).
        guard case .success = cbedRun(of: simulation) else { return }
        await simulation.cbedDocument.compute()
        // Settings undone while it ran have the patterns before; these wait for a redo.
        if !takeKeptCBED(of: simulation) { refreshCBEDPattern(of: simulation) }
    }

    /// The patterns the settings now have from before, in place of those shown (`CBEDModel.takeKept`).
    /// Returns whether there were any.
    @discardableResult
    func takeKeptCBED(of simulation: OpenItem) -> Bool {
        guard simulation.cbedDocument.takeKept() else { return false }
        refreshCBEDPattern(of: simulation)
        return true
    }

    /// After an Open's items have landed: a CBED item among them is selected in the Diffraction room with its document's phase,
    /// axis and beam and drawn from the stored patterns when they exist. Opening runs nothing (#1311): the toolbar's
    /// Simulate does. Nothing for an Open with no CBED item.
    @discardableResult
    func landCBED(_ made: [(id: OpenItem.ID, url: URL)]) -> Task<Void, Never>? {
        guard let made = made.first(where: { DemoDocuments.isCBED($0.url) }), let item = openItems.item(made.id) else { return nil }
        if openItems.selected?.id != item.id { openItems.select(item.id) }
        selectWorkspace(.diffraction)
        guard let simulation = simulationDocument(ofCBED: item) else { return nil }
        // Current patterns, and those of a run already going (Show CBED Pattern's), go through the verb: it computes nothing again.
        // Older ones are shown as they are.
        return Task {
            if cbedVerbRefusal(of: simulation) == nil, case .success(let run) = cbedRun(of: simulation),
               simulation.cbed.isComputing || simulation.cbed.isCurrent(run.key) {
                await simulateCBED(of: simulation)
            } else {
                refreshCBEDPattern(of: simulation)
            }
        }
    }

    /// Puts the shown stored pattern of `simulation` into its CBED item, in whichever window holds it, with the phase, zone axis, beam and
    /// slab's turn of its own run on the item's overlay, tilted by that run's tilt (`CBEDTilt.orientation`) so the overlay's excited spots
    /// are the run's. An atom model's pattern has no overlay: its spots and hkl labels would be the phase's
    /// (`SimulationModel.modelLabelsSentence`, #953). Another thickness of the same run (`thicknessOnly`) leaves the overlay as a person
    /// may have turned it. Nothing while either is missing or before the first run.
    func refreshCBEDPattern(of simulation: OpenItem, thicknessOnly: Bool = false) {
        let url = DemoDocuments.cbedURL(of: simulation.url)
        guard let held = pairedItem(at: url), let image = simulation.cbed.image(name: url.lastPathComponent) else { return }
        if !thicknessOnly, let origin = simulation.cbed.origin { CBEDDocument.draw(origin, on: held.item.diffraction) }
        let canvas = Self.canvas(for: image)
        held.state.openItems.showComputed(held.item, OpenedImage(image: image, canvas: canvas, metadata: AcquisitionMetadata(),
                                                                 url: held.item.url,
                                                                 thumbnail: canvas.thumbnail(maxSide: Thumbnail.defaultMaxSide),
                                                                 bookmark: nil))
        // The open's line was written for the placeholder (64 × 64 px): say the pattern's size and scale (#1005).
        held.state.restateOpenedLine(of: held.item, image: image)
    }
}
