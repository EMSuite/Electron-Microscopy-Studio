//
//  STEMDocument.swift
//  Role: the STEM image of a Simulation document, for both apps: the run its settings ask for (or why there is none), Simulate and Continue,
//        the picture to show for it, and what the iPad's bottom line says about it. The document's three owners do the work (`STEMModel`
//        the run, `SimulationModel` the specimen, `DiffractionAnalysis` the phase and the beam energy); no view and no window here.
//

import Foundation
import ImagoCore
import TEMBase
import TEMCore

/// Why a STEM run cannot start, in the room's words.
package nonisolated struct STEMRefusal: Error, Equatable, Sendable {
    package let sentence: String
    package init(sentence: String) { self.sentence = sentence }
}

package struct STEMDocument {
    package let analysis: DiffractionAnalysis
    package let multislice: SimulationModel
    package let stem: STEMModel

    package init(analysis: DiffractionAnalysis, multislice: SimulationModel, stem: STEMModel) {
        self.analysis = analysis
        self.multislice = multislice
        self.stem = stem
    }

    package typealias Run = (key: STEMModel.RunKey, built: SimulationSpecimen.Built, specimen: String)

    /// The run's key for the document's specimen (the atom model when one is open, else the phase), optics and vibrations now, with
    /// the specimen built at least 20 Å across; or why there is none.
    package func run() -> Result<Run, STEMRefusal> {
        let crystal = analysis.simulatedPhase
        guard let source = multislice.runIdentity(crystal: crystal) else { return .failure(STEMRefusal(sentence: "Add a phase to simulate.")) }
        guard let kV = analysis.typedBeamKV else { return .failure(STEMRefusal(sentence: "Type the beam energy to simulate.")) }
        let zoneAxis = analysis.simulation.zoneAxis
        switch multislice.thermalSpecimen(crystal: crystal, zoneAxis: zoneAxis) {
        case .failure(let refusal): return .failure(STEMRefusal(sentence: refusal.sentence))
        case .success(let built):
            let key = stem.key(source: source, zoneAxis: multislice.sourceZoneAxis(zoneAxis), thicknessNM: multislice.thicknessNM,
                               maximumStrain: multislice.maximumStrain(crystal: crystal, zoneAxis: zoneAxis), volts: kV * 1000,
                               csMM: multislice.optics.csMM, thermal: multislice.thermal)
            return .success((key, built, multislice.sourceName(crystal: crystal, zoneAxis: zoneAxis) ?? source))
        }
    }

    /// Why the probe wraps onto its own copies in the box (`STEMImage.wrapSentence`), for the run of the settings now.
    package func wrapSentence() -> String? {
        guard case .success(let run) = run() else { return nil }
        let box = run.built.slabBox
        return STEMImage.wrapSentence(thicknessNM: box.z / 10, boxAngstrom: min(box.x, box.y),
                                      semiangleMrad: stem.settings.semiangleMrad, volts: run.key.volts)
    }

    /// Simulate and Continue: the run of the specimen, optics and vibrations now, `landed` after each slice (`slice` long, or one round of
    /// positions). Returns when the run ends.
    package func simulate(slice: Duration = .seconds(1), landed: @escaping () -> Void) async {
        guard case .success(let run) = run() else { return }
        let settings = stem.settings, built = run.built, specimen = run.specimen
        let csMM = multislice.optics.csMM, thermal = multislice.thermal, volts = run.key.volts
        // The watch on a stopped run lies with the owners it reads: it must not keep them.
        await stem.simulate(run.key, slice: slice, isWanted: { [weak analysis, weak multislice, weak stem] in
            guard let analysis, let multislice, let stem else { return false }
            guard case .success(let now) = STEMDocument(analysis: analysis, multislice: multislice, stem: stem).run() else { return false }
            return now.key == run.key
        }, prepare: {
            try STEMImage.prepare(built, settings: settings, csMM: csMM, volts: volts, thermal: thermal, specimen: specimen)
        }, landed: landed)
        // Settings undone while it ran have the run before; this one waits for a redo.
        takeKept()
        landed()
    }

    /// The run the settings now have from before, in place of the one shown (`STEMModel.takeKept`).
    package func takeKept() {
        if case .success(let run) = run() { stem.takeKept(run.key) }
    }

    /// The picture to show under `name`: the run's image for its band at the HRTEM field of view, or the placeholder while a new run has no
    /// position yet, and while the band gives no image (`STEMModel.bandRefusal`) of a run just shown again by an undo: another run's image
    /// never stands for this one. Nil when the picture shown stays: no run, or a band that gives none of the run on screen. The picture
    /// returned counts as shown.
    package func picture(name: String) -> CalibratedImage? {
        let picture: CalibratedImage
        if stem.scan?.isEmpty == true {
            picture = DemoDocuments.stemPlaceholder(name: name, computing: stem.isRunning)
        } else if case .success(let drawn)? = stem.image(fieldOfViewNM: multislice.optics.fieldOfViewNM, name: name) {
            picture = drawn
        } else if let refusal = stem.bandRefusal, !stem.isDrawn {
            picture = DemoDocuments.stemPlaceholder(name: name, computing: false, note: refusal)
        } else {
            return nil
        }
        stem.markDrawn()
        return picture
    }
}

// MARK: - What the bottom line says

/// One sentence about the STEM image, and the one button beside it.
package nonisolated struct STEMReport: Equatable, Sendable {
    package enum Status: Equatable, Sendable {
        /// Nothing measured yet, or a picture that is not finished.
        case empty
        case working(Double?)
        case result
        /// A result with a doubt, which the words name.
        case check
    }

    package enum Verb: String, Equatable, Sendable {
        case compute = "Compute Image", stop = "Stop", resume = "Continue"
    }

    package var status: Status
    package var title: String
    package var detail: String?
    package var verb: Verb?
    /// Why the button cannot be pressed now.
    package var verbRefusal: String?

    package init(status: Status, title: String, detail: String? = nil, verb: Verb? = nil, verbRefusal: String? = nil) {
        self.status = status
        self.title = title
        self.detail = detail
        self.verb = verb
        self.verbRefusal = verbRefusal
    }

    package static let noRing = "No image for this ring"
    package static let ringNeedsNewRun = "The image was computed for smaller angles. The settings now reach the ring: compute a new one."
    package static let coarseBrightness = "Brightness is not final: equal columns can still look different."
    package static let moreVibrations = "Every column is there. Each further vibration makes the brightness more exact."
    package static let otherSettings = "The settings changed since this image was computed."
}

extension STEMDocument {
    /// The detector's name, or its angles for a band of the person's own: "HAADF", "50 to 120 mrad".
    package var detectorName: String { stem.detector?.title ?? bandText }

    /// "60 to 200 mrad".
    package var bandText: String {
        let band = stem.band
        return "\(UnitDisplay.number(band.inner, digits: 3)) to \(UnitDisplay.number(band.outer, digits: 3)) mrad"
    }

    /// The words on the picture: what it shows, and that it is not finished as long as it is not.
    package var plate: String {
        guard let scan = stem.scan, !scan.isEmpty else { return "No image yet" }
        // Then `picture` gives none, and what was there stays: another ring's, or the empty one a run begins with.
        guard stem.bandRefusal == nil else { return STEMReport.noRing }
        let name = "\(detectorName), \(UnitDisplay.number(scan.thicknessNM, digits: 3)) nm"
        return scan.isComplete ? name : name + ", not finished"
    }

    package func report() -> STEMReport {
        let run = run()
        let key: STEMModel.RunKey? = if case .success(let now) = run { now.key } else { nil }
        let isCurrent = key.map(stem.holds) ?? false
        if stem.isRunning { return running() }
        var refusal: String?
        if case .failure(let why) = run { refusal = why.sentence }
        refusal = refusal ?? stem.blocker
        // A new run would collect too little for the ring: said before it, not after it, and the image there stays.
        let isHeld = isCurrent && stem.scan?.isEmpty == false
        let ring = isHeld ? stem.bandRefusal : stem.nextBandRefusal
        if !isHeld { refusal = refusal ?? ring }
        // Of these settings only: with others the next run may well go through.
        if let failure = stem.failure, let key, stem.failedKey == key {
            // What the run had finished before the error stays, and it can go on from there.
            if isCurrent, let scan = stem.scan, !scan.isEmpty, !scan.isComplete {
                return STEMReport(status: .check, title: title(of: scan, stopped: true), detail: failure, verb: .resume, verbRefusal: refusal)
            }
            return STEMReport(status: .check, title: "No image", detail: failure, verb: .compute, verbRefusal: refusal)
        }
        guard let scan = stem.scan, !scan.isEmpty else {
            return STEMReport(status: .empty, title: refusal == nil ? "Set the ring, then compute" : "No image yet", detail: refusal ?? extent(of: run),
                              verb: .compute, verbRefusal: refusal)
        }
        let verb: STEMReport.Verb? = !isCurrent ? .compute : scan.isComplete ? nil : .resume
        if stem.bandRefusal != nil {
            return STEMReport(status: .check, title: STEMReport.noRing, detail: ring ?? STEMReport.ringNeedsNewRun, verb: verb, verbRefusal: refusal)
        }
        if !isCurrent {
            return STEMReport(status: .check, title: title(of: scan, stopped: true), detail: [STEMReport.otherSettings, refusal].compactMap(\.self).joined(separator: " "),
                              verb: verb, verbRefusal: refusal)
        }
        guard scan.isComplete else {
            return STEMReport(status: .empty, title: title(of: scan, stopped: true), detail: doubt(of: scan), verb: verb, verbRefusal: refusal)
        }
        let doubt = scan.notQuantitative(band: stem.band)
        return STEMReport(status: doubt == nil ? .result : .check, title: title(of: scan, stopped: false), detail: doubt ?? range(of: scan), verb: nil)
    }

    private func running() -> STEMReport {
        guard !stem.isPreparing, let scan = stem.scan, !scan.isEmpty else {
            return STEMReport(status: .working(nil), title: "Preparing the crystal", verb: .stop)
        }
        return STEMReport(status: .working(stem.progress), title: title(of: scan, stopped: false), detail: stem.bandRefusal ?? doubt(of: scan), verb: .stop)
    }

    /// "HAADF, 110 of 280 positions", "HAADF, 3 of 12 vibrations", "Stopped at 54 of 280 positions", and "HAADF, 60 to 200 mrad" once finished.
    private func title(of scan: STEMScan, stopped: Bool) -> String {
        if scan.isComplete { return stem.detector.map { "\($0.title), \(bandText)" } ?? bandText }
        let total = scan.thermal?.configurations ?? 1
        let extent = scan.completedConfigurations > 0
            ? "\(scan.completedConfigurations) of \(UnitDisplay.count(total, "vibration", "vibrations"))"
            : "\(scan.completedPositions) of \(UnitDisplay.count(scan.positionCount, "position", "positions"))"
        return stopped ? "Stopped at \(extent)" : "\(detectorName), \(extent)"
    }

    /// What must be known of a picture that is not finished.
    private func doubt(of scan: STEMScan) -> String? {
        guard !scan.isComplete else { return nil }
        return scan.completedConfigurations > 0 ? STEMReport.moreVibrations : STEMReport.coarseBrightness
    }

    /// "0.42 % to 3.42 % of the beam." from the darkest to the brightest position.
    private func range(of scan: STEMScan) -> String? {
        guard let share = scan.beamShare(band: stem.band) else { return nil }
        func percent(_ v: Double) -> String { "\(UnitDisplay.number(v * 100, digits: 3)) %" }
        return "\(percent(share.lowerBound)) to \(percent(share.upperBound)) of the beam."
    }

    /// "234 beam positions, 10 vibrations." before a run.
    private func extent(of run: Result<Run, STEMRefusal>) -> String? {
        guard case .success(let run) = run, let count = try? STEMImage.positionCount(run.built, settings: stem.settings, volts: run.key.volts) else { return nil }
        let positions = UnitDisplay.count(count, "beam position", "beam positions")
        guard let thermal = multislice.thermal else { return "\(positions), atoms at rest." }
        return "\(positions), \(UnitDisplay.count(thermal.configurations, "vibration", "vibrations"))."
    }
}
