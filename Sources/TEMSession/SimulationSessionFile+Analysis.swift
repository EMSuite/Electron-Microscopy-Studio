//
//  SimulationSessionFile+Analysis.swift
//  Role: a Simulation document's Diffraction owner to and from its session file (#908, `SimulationSessionFile`): what ⌘S takes from
//        `DiffractionAnalysis`, and how a reopened file sets it again through the owner's own setters, in the order the room's controls
//        would (the phase first, since a new crystal drops a hand-set orientation; the orientation last).
//

import Foundation
import DiffractoCore
import TEMCore

extension SimulationSessionFile {
    /// The session of a Simulation document now: its Diffraction owner's (`init(analysis:)`) and, since schema 2 (#1233), its
    /// specimen and its HRTEM, CBED and STEM settings.
    @MainActor package init(item: OpenItem) {
        let model = item.multislice, cbed = item.cbed, stem = item.stem
        self = SimulationSessionFile(analysis: item.diffraction).withModels(Models(
            thicknessNM: model.thicknessNM, isDynamical: model.isDynamical, optics: model.optics, defocusNM: model.defocusNM,
            thermal: model.thermal, marksColumns: model.marksColumns, isConvergent: cbed.isConvergent, cbed: cbed.settings,
            stem: stem.settings, stemDetector: stem.detector, stemBand: stem.customBand))
    }

    /// Sets `item` to this session: the Diffraction owner first (`apply(to:)`), then the models through their own setters, which
    /// keep only values in their ranges (one out of range leaves that model's default). A schema 1 file sets the owner alone.
    @MainActor package func apply(toDocument item: OpenItem) {
        apply(to: item.diffraction)
        guard let models else { return item.forgetSimulationSteps() }
        let model = item.multislice
        model.setThickness(nm: models.thicknessNM)
        model.changeOptics { $0 = models.optics }
        if let defocus = models.defocusNM { model.setDefocus(nm: defocus) } else { model.useScherzerDefocus() }
        model.setThermal(models.thermal)
        model.setMarksColumns(models.marksColumns)
        model.setDynamical(models.isDynamical)
        item.cbed.changeSettings { $0 = models.cbed }
        item.cbed.setConvergent(models.isConvergent)
        item.stem.changeSettings { $0 = models.stem }
        if let preset = models.stemDetector.flatMap(STEMDetector.init(rawValue:)) {
            item.stem.setDetector(preset)
        } else {
            item.stem.setBand(models.stemBand)
        }
        item.forgetSimulationSteps()
    }

    /// The session of a Simulation document's owner now: its shown library phase as the frozen copy (none while it uses a
    /// calibration standard or a loose CIF), and its settings.
    @MainActor package init(analysis: DiffractionAnalysis) {
        var phase: SavedPhase?
        if case .phase(let p) = analysis.crystal {
            phase = SavedPhase(id: p.id, name: p.name, structure: CrystalStructure.Snapshot(p.structure))
        }
        let settings = analysis.simulation
        self.init(phase: phase, beamKV: analysis.typedBeamKV, cameraLengthMM: analysis.cameraLengthMM, kMax: analysis.kMax,
                  zoneAxis: settings.zoneAxis, turnDegrees: settings.inPlaneDegrees,
                  orientation: analysis.isTurnedByHand ? settings.indexed : nil, showsLabels: settings.showsLabels,
                  labelMode: settings.labelMode,
                  doubleDiffraction: settings.doubleDiffraction, excitationError: settings.excitationError)
    }

    /// Sets `analysis` to this session. The owner is bound to its canvas first (`DiffractionAnalysis.bind`), so the view's bind does
    /// not set k_max again.
    @MainActor package func apply(to analysis: DiffractionAnalysis) {
        if let phase {
            analysis.setCrystal(.phase(PhaseCrystal(id: phase.id, name: phase.name, structure: phase.structure.structure())))
        }
        analysis.typedBeamKV = beamKV
        analysis.setCameraLength(mm: cameraLengthMM)
        analysis.setKMax(kMax)
        analysis.setExcitationError(excitationError)
        analysis.simulation.labelMode = hklLabelMode
        analysis.simulation.doubleDiffraction = doubleDiffraction
        analysis.setZoneAxis(zoneAxisVector)
        analysis.setTurn(degrees: turnDegrees)
        if let orientation { analysis.turnByHand(to: orientation) }
    }
}
