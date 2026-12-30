//
//  PadSimulationPage+HRTEM.swift
//  Role: a simulation's HRTEM image on iPad: the image of a lattice at rest follows every setting, that of vibrating atoms has its run. The
//        waves and the image are the shared document's.
//

import CoreGraphics
import DiffractoCore
import FormatoCore
import Foundation
import ImagoCore
import ShellUndo
import TEMCore
import TEMImages
import TEMSession

extension OpenedImage {
    /// A picture the app computed, with its display and thumbnail.
    nonisolated init(computed image: CalibratedImage, url: URL) {
        let canvas = ImageFileReading.canvas(for: image)
        self.init(image: image, canvas: canvas, metadata: AcquisitionMetadata(), url: url,
                  thumbnail: canvas.thumbnail(maxSide: Thumbnail.defaultMaxSide), bookmark: nil)
    }
}

extension PadSimulationPage {
    /// What the waves are computed for, and whether a step on screen needs them.
    struct WavesKey: Equatable {
        let isWanted: Bool
        let run: DynamicalRunKey
        let wakes: Int
    }

    var wavesKey: WavesKey {
        WavesKey(isWanted: crystal != nil && (step == .hrtem || step == .diffraction && item.multislice.isDynamical), run: item.dynamicalRunKey, wakes: wakes)
    }

    /// The waves of the settings now: computed for a lattice at rest, for a vibrating one those of its last run.
    func updateWaves() async {
        guard wavesKey.isWanted else { return }
        item.multislice.adoptVoltage(kV: item.diffraction.typedBeamKV)
        await item.multislice.updateExitWaves(crystal: crystal, zoneAxis: item.diffraction.simulation.zoneAxis)
        refreshHRTEM()
    }

    func computeVibrations() {
        let multislice = item.multislice, analysis = item.diffraction
        guard !multislice.isSimulating else { return }
        multislice.adoptVoltage(kV: analysis.typedBeamKV)
        Task { [weak self] in
            await multislice.simulate(crystal: analysis.simulatedPhase, zoneAxis: analysis.simulation.zoneAxis,
                                      current: { (analysis.simulatedPhase, analysis.simulation.zoneAxis) }) {
                self?.refreshHRTEM()
                self?.room?.keepAwake()
            }
            self?.refreshHRTEM()
            self?.room?.keepAwake()
        }
    }

    /// The image of the stored waves at the defocus and thickness now. Made off the main actor; quick changes end in the last one.
    func refreshHRTEM() {
        let url = hrtemPicture.url
        item.multislice.render(name: name + " HRTEM", prepare: { OpenedImage(computed: $0, url: url) }, deliver: { [weak self] opened in
            guard let self else { return }
            room?.items.showComputed(hrtemPicture, opened)
        })
    }

    var hasHRTEM: Bool { item.multislice.exitWaves != nil }

    /// A setting of the lens, whose image follows.
    func setOptics(_ name: UndoName, _ edit: (inout HRTEMOptics) -> Void) {
        setLens(name) { $0.model.changeOptics(edit) }
        refreshHRTEM()
    }

    static let defocusRange = -100.0...200.0

    func setDefocus(_ nm: Double) {
        setLens(.changeDefocus) { $0.model.setDefocus(nm: nm) }
        refreshHRTEM()
    }

    func useScherzerDefocus() {
        setLens(.useScherzerDefocus) { $0.model.useScherzerDefocus() }
        refreshHRTEM()
    }

    /// One position of the slider: those that follow each other are one step.
    func slideDefocus(to nm: Double) {
        goOn()
        item.lens.steps.nudge(.changeDefocus, in: undoManager) { $0.model.setDefocus(nm: nm) }
        refreshHRTEM()
    }

    /// One position of a finger that focuses: up is more underfocus, half a nanometre for each point.
    func focus(from start: Double, by way: CGSize) {
        let range = min(start, Self.defocusRange.lowerBound)...max(start, Self.defocusRange.upperBound)
        let nm = ((start - way.height / 2) * 2).rounded() / 2
        goOn()
        item.lens.steps.drag(.changeDefocus, in: undoManager) { $0.model.setDefocus(nm: min(max(nm, range.lowerBound), range.upperBound)) }
        refreshHRTEM()
    }

    func endFocus(isTakenBack: Bool) {
        if isTakenBack { item.lens.steps.cancelDrag() } else { item.lens.steps.endDrag() }
        refreshHRTEM()
    }

    /// Goes through the waves stored at whole periods; the dynamical spots are of the same thickness.
    func showWaves(at index: Int) {
        item.multislice.setThicknessIndex(index)
        refreshHRTEM()
    }

    /// Takes a strain the crystal needs for a box that repeats.
    func accept(strain: Double) {
        guard let crystal else { return }
        setSpecimen(.buildWithStrain) { $0.acceptStrain(strain, crystal: crystal, zoneAxis: item.diffraction.simulation.zoneAxis) }
    }
}
