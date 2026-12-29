//
//  STEMImaging.swift
//  Role: a Simulation document's STEM image in the Image room (#913, plan row MA10). The image is an item of its own, "STEM of
//        Simulation 1" (`DemoDocuments.stemURL`), as the HRTEM image is (SimulationImaging.swift), so the Image, FFT and Profile tools
//        work on it. The document's `STEMModel` holds the run; every slice that lands, and every move of the band, redraws the item's
//        pixels (`OpenItems.showComputed`). What the run is made of and the picture it gives are `STEMDocument`'s, shared with the iPad.
//

import FormatoCore
import Foundation
import ImagoCore
import TEMCore
import TEMSession

extension AppState {
    /// The Simulation document a STEM item belongs to, while it is open in any window.
    func simulationDocument(ofSTEM item: OpenItem) -> OpenItem? {
        guard DemoDocuments.isSTEM(item.url) else { return nil }
        return pairedItem(at: DemoDocuments.simulationURL(ofSTEM: item.url))?.item
    }

    /// The Simulation document whose STEM scan runs: the selected STEM image's (its document may sit in another window), else one of
    /// this window's. The Image room's busy line, its Stop and ⌘. read it (#1047).
    var scanningSTEMDocument: OpenItem? {
        if let item = openItems.selected, let document = simulationDocument(ofSTEM: item), document.stem.isRunning { return document }
        return openItems.items.first { $0.stem.isRunning }
    }

    /// Show STEM Image: opens (or brings forward) the image of `simulation` in the Image room, here or in a tab of its own, which then
    /// runs its verb (`simulateSTEM`, the image's toolbar Simulate, #1047), as Show HRTEM Image and Show CBED Pattern compute on Show:
    /// the image fills as positions land, the run's progress and Stop are that window's toolbar's, and the section's plan line states
    /// the run's size before it. Nothing runs while the verb is refused or already running (`stemVerbRefusal`); the image's toolbar says
    /// why, and its placeholder says "not computed yet: press Simulate" (#1022). An image opened by itself (a reopened tab) runs nothing.
    /// Returns the task that ends when both are done.
    @discardableResult
    func showSTEMImage(of simulation: OpenItem) -> Task<Void, Never>? {
        let url = DemoDocuments.stemURL(of: simulation.url)
        let opening: Task<Void, Never>?
        if let held = pairedItem(at: url) {
            held.state.openItems.select(held.item.id)
            held.state.selectWorkspace(.image)
            held.state.showWindow?()
            refreshSTEMImage(of: simulation)
            opening = nil
        } else {
            opening = open(urls: [url])
        }
        return Task {
            await opening?.value
            guard stemVerbRefusal(of: simulation) == nil else { return }
            await simulateSTEM(of: simulation)
        }
    }

    /// Why the STEM image's Simulate does not run for `simulation` now, as its toolbar verb is off (`RoomPrimaryAction`): the run's
    /// refusal (`stemRun`), another document's run (`STEMModel.blocker`), a run already going, or an image complete for these settings.
    func stemVerbRefusal(of simulation: OpenItem) -> String? {
        let model = simulation.stem
        if model.isRunning { return "The STEM run is going." }
        switch stemRun(of: simulation) {
        case .failure(let refusal): return refusal.sentence
        case .success(let run):
            if let blocker = model.blocker { return blocker }
            if model.holds(run.key), model.scan?.isComplete == true { return "The image is complete for these settings: change one to simulate again" }
            return nil
        }
    }

    /// Why the probe wraps onto its own copies in `simulation`'s box (`STEMDocument.wrapSentence`), for the run of the settings now.
    func stemWrapSentence(of simulation: OpenItem) -> String? { simulation.stemDocument.wrapSentence() }

    /// The run `simulation`'s settings ask for, or why there is none (`STEMDocument.run`).
    func stemRun(of simulation: OpenItem) -> Result<STEMDocument.Run, STEMRefusal> { simulation.stemDocument.run() }

    /// Simulate (and Continue) for `simulation`'s STEM image, the image's toolbar verb, ⌘R and the door's run_stem (#1047), the image redrawn
    /// as each slice lands. Returns when the run ends.
    func simulateSTEM(of simulation: OpenItem) async {
        await simulation.stemDocument.simulate { [weak self] in self?.refreshSTEMImage(of: simulation) }
    }

    /// The run the settings now have from before, in place of the one shown (`STEMModel.takeKept`).
    func takeKeptSTEM(of simulation: OpenItem) { simulation.stemDocument.takeKept() }

    /// After an Open's items have landed: a STEM image among them is selected in the Image room and drawn from its document's run
    /// when there is one.
    func landSTEM(_ made: [(id: OpenItem.ID, url: URL)]) {
        guard let made = made.first(where: { DemoDocuments.isSTEM($0.url) }), let item = openItems.item(made.id) else { return }
        if openItems.selected?.id != item.id { openItems.select(item.id) }
        selectWorkspace(.image)
        if let simulation = simulationDocument(ofSTEM: item) { refreshSTEMImage(of: simulation) }
    }

    /// Puts the image of `simulation`'s run, for its band at the HRTEM field of view, into its STEM item, in whichever window holds
    /// it: the placeholder while a new run has no position yet, so the last run's image never stands for this one ("computing" while
    /// the run goes, else "not computed yet", #1022), and while the band gives no image of a run just shown again. Nothing while the band
    /// gives none of the run on screen (the section says why: `STEMModel.bandRefusal`) or the item is closed.
    func refreshSTEMImage(of simulation: OpenItem) {
        let url = DemoDocuments.stemURL(of: simulation.url)
        guard let held = pairedItem(at: url) else { return }
        guard let image = simulation.stemDocument.picture(name: url.lastPathComponent) else { return }
        let canvas = Self.canvas(for: image)
        held.state.openItems.showComputed(held.item, OpenedImage(image: image, canvas: canvas, metadata: AcquisitionMetadata(), url: url,
                                                                 thumbnail: canvas.thumbnail(maxSide: Thumbnail.defaultMaxSide),
                                                                 bookmark: nil))
        // The open's line was written for the placeholder (64 × 64 px): say the image's size and scale (#1005).
        if !(simulation.stem.scan?.isEmpty ?? true) { held.state.restateOpenedLine(of: held.item, image: image) }
    }
}
