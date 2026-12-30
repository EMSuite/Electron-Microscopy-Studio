//
//  HRTEMDocument.swift
//  Role: what is said of a Simulation document's HRTEM image, in one sentence with its verb: the image of a lattice at rest is live, that of
//        vibrating atoms waits for its verb and can be stopped and continued.
//

import Foundation
import TEMBase
import TEMCore

package struct HRTEMDocument {
    package let analysis: DiffractionAnalysis
    package let multislice: SimulationModel

    package init(analysis: DiffractionAnalysis, multislice: SimulationModel) {
        self.analysis = analysis
        self.multislice = multislice
    }

    /// Whether the stored exit waves are of the settings now.
    package var isCurrent: Bool { multislice.exitWavesAreCurrent(crystal: analysis.simulatedPhase, zoneAxis: analysis.simulation.zoneAxis) }

    package var defocusText: String {
        "Defocus \(UnitDisplay.number(multislice.effectiveDefocusNM, digits: 4)) nm" + (multislice.defocusNM == nil ? " (Scherzer)" : "")
    }

    /// The words on the picture.
    package var plate: String {
        guard let waves = multislice.exitWaves, let index = multislice.shownThicknessIndex else { return "No image yet" }
        return "HRTEM, \(UnitDisplay.number(waves.thicknessNM(at: index), digits: 3)) nm"
    }

    package func report() -> STEMReport {
        let model = multislice, crystal = analysis.simulatedPhase, zoneAxis = analysis.simulation.zoneAxis
        if let progress = model.thermalProgress {
            let share = (Double(progress.configuration - 1) + (progress.fraction ?? 0)) / Double(max(progress.configurations, 1))
            return STEMReport(status: .working(min(max(share, 0), 1)), title: "Vibration \(progress.configuration) of \(progress.configurations)", verb: .stop)
        }
        if model.isComputing { return STEMReport(status: .working(nil), title: "Computing the image") }
        let verb: STEMReport.Verb? = model.thermal == nil || model.thermalRunIsComplete(crystal: crystal, zoneAxis: zoneAxis) ? nil
            : model.canContinue(crystal: crystal, zoneAxis: zoneAxis) ? .resume : .compute
        let blocker = verb == nil ? nil : model.simulateBlocker(crystal: crystal, zoneAxis: zoneAxis)
        if case .failure(let refusal) = model.specimen(crystal: crystal, zoneAxis: zoneAxis) {
            return STEMReport(status: .check, title: "No image", detail: refusal.sentence, verb: verb, verbRefusal: blocker)
        }
        if let failure = model.computeFailure ?? model.imageFailure {
            return STEMReport(status: .check, title: "No image", detail: failure, verb: verb, verbRefusal: blocker)
        }
        guard let waves = model.exitWaves, isCurrent else {
            guard let thermal = model.thermal else { return STEMReport(status: .working(nil), title: "Computing the image") }
            if model.exitWaves == nil {
                return STEMReport(status: .empty, title: blocker == nil ? "Set the lens, then compute" : "No image yet",
                                  detail: blocker ?? "\(UnitDisplay.count(thermal.configurations, "vibration", "vibrations")).", verb: verb, verbRefusal: blocker)
            }
            return STEMReport(status: .check, title: "Not of these settings", detail: [STEMReport.otherSettings, blocker].compactMap(\.self).joined(separator: " "),
                              verb: verb, verbRefusal: blocker)
        }
        guard let thermal = model.thermal else {
            return STEMReport(status: .result, title: defocusText, detail: "Positive is underfocus.")
        }
        let done = waves.configurations.count
        if verb != nil {
            return STEMReport(status: .empty, title: "Stopped at \(done) of \(UnitDisplay.count(thermal.configurations, "vibration", "vibrations"))",
                              detail: change, verb: verb, verbRefusal: blocker)
        }
        return STEMReport(status: .result, title: defocusText, detail: change ?? "Positive is underfocus.")
    }

    /// How much the last vibration still changed the image: whether more are needed.
    private var change: String? {
        multislice.convergence.map { "The last vibration changed the image by \(UnitDisplay.number($0.change * 100, digits: 2)) %." }
    }
}
