//
//  CBEDDocument.swift
//  Role: what a CBED run of a Simulation document is made of, and what is said of it. One source for the Mac's section, toolbar and agent door
//        and for the iPad's step: the run of the settings now or why there is none, its tilt and plan, and the pattern's overlay.
//

import DiffractoCore
import DiffractoGeometry
import Foundation
import TEMBase
import TEMCore

package struct CBEDRunInputs {
    package let key: CBEDModel.RunKey
    package let built: SimulationSpecimen.Built
    /// The name the pattern carries: the phase down its axis, or the model along its beam axis.
    package let specimen: String
    /// The zone's shortest reflection, 1/Å, the edge must hold; nil for an atom model.
    package let shortestG: Double?
}

package nonisolated struct CBEDRefusal: Error, Equatable, Sendable {
    package let sentence: String
}

package struct CBEDDocument {
    package let analysis: DiffractionAnalysis
    package let multislice: SimulationModel
    package let cbed: CBEDModel

    package init(analysis: DiffractionAnalysis, multislice: SimulationModel, cbed: CBEDModel) {
        self.analysis = analysis
        self.multislice = multislice
        self.cbed = cbed
    }

    /// A CBED run as the settings stand: the key, the specimen with its name, and the zone's shortest reflection the edge must hold (none for
    /// an atom model); or why there is none, in the order a person fixes them: no phase or model, a refused specimen, no beam energy, no
    /// semiangle, a hand tilt past the small-angle range. The key carries the hand tilt (`tilt`).
    package func run() -> Result<CBEDRunInputs, CBEDRefusal> {
        let crystal = analysis.simulatedPhase, zoneAxis = analysis.simulation.zoneAxis
        guard let source = multislice.runIdentity(crystal: crystal) else { return .failure(CBEDRefusal(sentence: "Add a phase to simulate.")) }
        let built: SimulationSpecimen.Built
        switch multislice.specimen(crystal: crystal, zoneAxis: zoneAxis) {
        case .failure(let refusal): return .failure(CBEDRefusal(sentence: refusal.sentence))
        case .success(let specimen): built = specimen
        }
        guard let volts = analysis.typedBeamKV.map({ $0 * 1000 }) else { return .failure(CBEDRefusal(sentence: "Type the beam energy to simulate.")) }
        let shortestG = shortestG
        guard let semiangle = cbed.semiangle(shortestG: shortestG, volts: volts) else {
            return .failure(CBEDRefusal(sentence: multislice.atomModel != nil ? SimulationModel.modelFitDiscsSentence
                                            : "Type the convergence semiangle: this zone has no reflection for Fit Discs."))
        }
        let tilt = tilt(built: built) ?? .zero
        if let sentence = CBEDTilt.refusal(tilt, zoneAxis: zoneAxis) { return .failure(CBEDRefusal(sentence: sentence)) }
        let key = cbed.key(source: source, zoneAxis: multislice.sourceZoneAxis(zoneAxis),
                           maximumStrain: multislice.maximumStrain(crystal: crystal, zoneAxis: zoneAxis), volts: volts,
                           semiangleMrad: semiangle, tiltMrad: tilt)
        return .success(CBEDRunInputs(key: key, built: built, specimen: multislice.sourceName(crystal: crystal, zoneAxis: zoneAxis) ?? source,
                                      shortestG: shortestG))
    }

    /// The beam tilt (x, y) along the slab's box, mrad, of the orientation drawn by hand (`CBEDTilt.tilt`): zero when it was not turned by
    /// hand (a typed zone axis, an Index solution); nil for an atom model (its beam axis is the model's) or a beam 90° or more off the zone.
    /// `built` is the specimen of the run.
    package func tilt(built: SimulationSpecimen.Built) -> SIMD2<Double>? {
        guard multislice.atomModel == nil else { return nil }
        guard analysis.isTurnedByHand else { return .zero }
        guard let drawn = analysis.drawnOrientation,
              let slab = try? CrystalOrientation(zoneAxis: analysis.simulation.zoneAxis, inPlaneAngle: built.inPlaneAngle,
                                                 cell: analysis.crystal.structure.cell)
        else { return nil }
        return CBEDTilt.tilt(of: drawn, slab: slab)
    }

    /// The beam tilt the next run takes, mrad, while its specimen builds; nil without one.
    package var tilt: SIMD2<Double>? {
        guard case .success(let built) = multislice.specimen(crystal: analysis.simulatedPhase, zoneAxis: analysis.simulation.zoneAxis) else { return nil }
        return tilt(built: built)
    }

    /// The zero-order zone's shortest reflection, 1/Å, that Fit Discs keeps apart (`DiffractionAnalysis.shortestZeroOrderG`); nil while an atom
    /// model is the source: it has no reflection list, so Fit Discs refuses and the semiangle is the typed one (#953).
    package var shortestG: Double? { multislice.atomModel == nil ? analysis.shortestZeroOrderG() : nil }

    /// Why a run cannot start: `run`'s refusal, an edge that cuts the discs off, a run estimated past 15 min (`CBEDRun.Plan.longRunSentence`,
    /// #1078), another document's run.
    package var blocker: String? {
        switch run() {
        case .failure(let refusal): return refusal.sentence
        case .success(let run):
            if let sentence = CBEDRun.edgeSentence(edgeMrad: cbed.settings.edgeMrad, semiangleMrad: run.key.semiangleMrad,
                                                   shortestG: run.shortestG, volts: run.key.volts) { return sentence }
            if let sentence = (try? CBEDRun.plan(run.built, settings: cbed.settings, volts: run.key.volts))?.longRunSentence { return sentence }
            return cbed.blocker
        }
    }

    /// The plan of a run of the settings before it runs (the box the angular step needs); nil while there is no specimen or beam energy.
    package var plan: CBEDRun.Plan? {
        guard let volts = analysis.typedBeamKV.map({ $0 * 1000 }),
              case .success(let built) = multislice.specimen(crystal: analysis.simulatedPhase, zoneAxis: analysis.simulation.zoneAxis)
        else { return nil }
        return try? CBEDRun.plan(built, settings: cbed.settings, volts: volts)
    }

    /// Why the discs of the settings now touch, in words; nil while they are apart.
    package var overlapSentence: String? {
        guard let volts = analysis.typedBeamKV.map({ $0 * 1000 }), let shortestG, let semiangle = cbed.semiangle(shortestG: shortestG, volts: volts),
              let separated = try? CBEDRun.separatedSemiangle(shortestG: shortestG, volts: volts) else { return nil }
        return CBEDRun.overlapSentence(semiangleMrad: semiangle, separatedMrad: separated)
    }

    /// Runs the probe for the specimen (the atom model, else the phase down its axis) and settings at the document's beam energy. Returns when
    /// the run ends.
    package func compute() async {
        guard case .success(let run) = run() else { return }
        let origin = CBEDModel.Origin(crystal: multislice.atomModel == nil ? analysis.crystal : nil,
                                      zoneAxis: analysis.simulation.zoneAxis, beamKV: analysis.typedBeamKV,
                                      inPlaneDegrees: run.built.inPlaneAngle * 180 / .pi, tiltMrad: run.key.tiltMrad)
        await cbed.update(run.key, built: run.built, specimen: run.specimen, shortestG: run.shortestG, origin: origin)
    }

    /// The patterns the settings now have from before, in place of those shown (`CBEDModel.takeKept`). Returns whether there were any.
    @discardableResult
    package func takeKept() -> Bool {
        guard cbed.hasKept, case .success(let run) = run() else { return false }
        return cbed.takeKept(run.key)
    }

    /// Puts the phase, zone axis, beam and slab's turn of a run on `target`, the overlay of the run's pattern, tilted by that run's tilt
    /// (`CBEDTilt.orientation`) so the overlay's excited spots are the run's. An atom model's pattern has no overlay: its spots and hkl labels
    /// would be the phase's (`SimulationModel.modelLabelsSentence`, #953).
    package static func draw(_ origin: CBEDModel.Origin, on target: DiffractionAnalysis) {
        target.typedBeamKV = origin.beamKV
        guard let crystal = origin.crystal else {
            target.simulation.isShown = false
            return
        }
        if target.crystal != crystal { target.setCrystal(crystal) }
        target.setZoneAxis(origin.zoneAxis)
        target.setTurn(degrees: origin.inPlaneDegrees)
        if origin.tiltMrad != .zero, let slab = target.drawnOrientation {
            target.turnByHand(to: CBEDTilt.orientation(slab: slab, tiltMrad: origin.tiltMrad))
        }
        target.simulation.isShown = true
    }
}

extension CBEDDocument {
    /// The words on the pattern: whose it is, and at which thickness.
    package var plate: String {
        guard let pattern = cbed.pattern, let index = cbed.shownIndex else { return "No pattern yet" }
        return "CBED, \(UnitDisplay.number(pattern.thicknessesNM[index], digits: 3)) nm"
    }

    package func report() -> STEMReport {
        let run = run()
        let key: CBEDModel.RunKey? = if case .success(let now) = run { now.key } else { nil }
        if cbed.isComputing { return STEMReport(status: .working(cbed.progress), title: "Computing the pattern", verb: .stop) }
        let refusal = blocker
        if let failure = cbed.failure { return STEMReport(status: .check, title: "No pattern", detail: failure, verb: .compute, verbRefusal: refusal) }
        guard cbed.pattern != nil else {
            return STEMReport(status: .empty, title: refusal == nil ? "Set the beam, then compute" : "No pattern yet", detail: refusal ?? overlapSentence,
                              verb: .compute, verbRefusal: refusal)
        }
        guard cbed.isCurrent(key) else {
            return STEMReport(status: .check, title: "Not of these settings",
                              detail: ["The settings changed since this pattern was computed.", refusal].compactMap(\.self).joined(separator: " "),
                              verb: .compute, verbRefusal: refusal)
        }
        let doubt = cbed.pattern?.depthChip ?? overlapSentence
        return STEMReport(status: doubt == nil ? .result : .check, title: plate, detail: doubt)
    }
}
