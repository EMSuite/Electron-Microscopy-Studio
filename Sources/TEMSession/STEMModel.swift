//
//  STEMModel.swift
//  Role: a Simulation document's STEM image (#913, plan row MA10): the STEM settings, the detector band (a preset or custom, moved
//        after the run with no new run), and the run: prepared from the document's specimen (at least 20 Å across), optics' Cs and
//        thermal vibrations, advanced off the main actor a slice at a time so the image fills as it is computed, holding this Mac's
//        one simulation (`SimulationGate`) while it goes. Stop keeps every finished configuration and position, and the potential
//        in memory until another simulation needs the room or a setting changes; Continue goes on with the same run at once. The
//        numbers are `STEMImage`'s.
//

import Foundation
import Observation
import ShellUndo
import TEMCore

@Observable
package final class STEMModel {
    package private(set) var settings = STEMSettings()
    /// The detector preset shown; nil with a custom band.
    package private(set) var detector: STEMDetector? = .haadf
    /// The band typed for Custom, mrad.
    package private(set) var customBand = STEMBand(inner: 60, outer: 200)
    /// The run so far (done, stopped or going); nil before the first run or after a setting that needs a new one.
    package private(set) var scan: STEMScan?
    package private(set) var isRunning = false
    /// The fraction of the whole run done, while one goes and the kit reports one.
    package private(set) var progress: Double?
    /// Why the last run gave no image, in the kit's or the plan's words.
    package private(set) var failure: String?
    /// The run that `failure` is of; nil when there was none, or another document's run was in the way.
    package private(set) var failedKey: RunKey?
    /// A new run is being prepared, so `scan` is still the one before.
    package private(set) var isPreparing = false
    @ObservationIgnored private var scanKey: RunKey?
    @ObservationIgnored private var running: (number: Int, task: Task<Void, Never>, stop: STEMImage.StopRequest)?
    @ObservationIgnored private var runNumber = 0
    /// Counts the runs shown, and the one whose image was drawn last: a band that gives no image leaves the last one only while it is of the
    /// same run.
    @ObservationIgnored private var scanNumber = 0
    @ObservationIgnored private var drawnScanNumber = 0
    package var isDrawn: Bool { drawnScanNumber == scanNumber }
    package func markDrawn() { drawnScanNumber = scanNumber }
    /// The run a newer one replaced, without its potential: of the settings before.
    @ObservationIgnored private var kept: (key: RunKey, scan: STEMScan)?
    /// The steps of Edit > Undo (`SimulationSteps.swift`).
    @ObservationIgnored package private(set) lazy var steps = UndoRecorder<STEMModel, PartsChange<Setup>>(self, read: {
        Setup(settings: $0.settings, detector: Setup.Detector(preset: $0.detector, customBand: $0.customBand))
    }, write: { model, setup, _ in
        if model.settings != setup.settings { model.failure = nil }
        model.settings = setup.settings
        model.detector = setup.detector.preset
        model.customBand = setup.detector.customBand
    })
    /// A stopped run holds its potential for Continue.
    @ObservationIgnored package private(set) var keepsPotential = false
    /// Tests only: runs before each slice, and what it throws is the slice's error.
    @ObservationIgnored package var beforeSlice: (() throws -> Void)?

    /// What a run is of: the specimen, the optics' Cs and voltage, the vibrations and the settings. Another key needs a new run.
    package nonisolated struct RunKey: Equatable, Sendable {
        /// The specimen: `SimulationModel.runIdentity`, the phase's or the atom model's with its beam axis (#953).
        // periphery:ignore - read by the synthesized == (and hash)
        let source: String
        // periphery:ignore - read by the synthesized == (and hash)
        let zoneAxis: SIMD3<Int>
        // periphery:ignore - read by the synthesized == (and hash)
        let thicknessNM: Double
        // periphery:ignore - read by the synthesized == (and hash)
        let maximumStrain: Double
        package let volts: Double
        // periphery:ignore - read by the synthesized == (and hash)
        let csMM: Double
        // periphery:ignore - read by the synthesized == (and hash)
        let thermal: HRTEMThermal?
        // periphery:ignore - read by the synthesized == (and hash)
        let settings: STEMSettings
    }

    /// How long Stop waits for the round of positions under way.
    @ObservationIgnored package var stopGrace: Duration

    package init(stopGrace: Duration = .seconds(2)) { self.stopGrace = stopGrace }

    /// The band summed for the image, on the rings' edges: the preset's at the run's semiangle (the settings' before a run), or the
    /// custom one.
    package var band: STEMBand {
        detector?.band(semiangleMrad: scan?.settings.semiangleMrad ?? settings.semiangleMrad).snapped() ?? customBand
    }

    /// The largest angle the band can reach: the run's collection angle, or the settings' before a run.
    package var collectedMrad: Double { scan?.settings.collectMrad ?? settings.collectMrad }

    /// Why the band gives no image: it runs past the angles collected (a preset after Collect to was lowered). Nil when it fits.
    package var bandRefusal: String? { refusal(of: band, collected: collectedMrad) }

    /// The same for a new run of the settings now, whatever run is held: its preset's band and its angles are the settings'.
    package var nextBandRefusal: String? {
        refusal(of: detector?.band(semiangleMrad: settings.semiangleMrad).snapped() ?? customBand, collected: settings.collectMrad)
    }

    private func refusal(of band: STEMBand, collected: Double) -> String? {
        guard band.outer > collected else { return nil }
        func n(_ v: Double) -> String { UnitDisplay.number(v, digits: 3) }
        return "\(detector?.title ?? "The band") runs to \(n(band.outer)) mrad, past the \(n(collected)) mrad collected: choose a band "
            + "inside it, or raise Collect to and simulate again."
    }

    /// Edits the settings; kept only when every value is in its range. Returns whether it was kept. A run of other settings stays
    /// until a new one replaces it.
    @discardableResult
    package func changeSettings(_ edit: (inout STEMSettings) -> Void) -> Bool {
        var new = settings
        edit(&new)
        let valid = STEMSettings.semiangleRangeMrad.contains(new.semiangleMrad)
            && (new.defocusNM.map(\.isFinite) ?? true)
            && (new.scanStepAngstrom.map { STEMSettings.scanStepRangeAngstrom.contains($0) } ?? true)
            && STEMSettings.collectRangeMrad.contains(new.collectMrad)
        guard valid else { return false }
        // The collection angle is whole rings, so every band edge is a ring edge.
        new.collectMrad = (new.collectMrad / STEMSettings.ringMrad).rounded() * STEMSettings.ringMrad
        if new != settings { failure = nil }
        settings = new
        return true
    }

    /// A preset band, or Custom (nil) with the band shown. A preset that runs past the angles collected (by the run, and by the
    /// settings) is not kept. Returns whether it was kept.
    @discardableResult
    package func setDetector(_ preset: STEMDetector?) -> Bool {
        if let preset {
            guard fits(preset) else { return false }
        } else {
            customBand = band
        }
        detector = preset
        return true
    }

    /// Whether `preset`'s band fits inside the angles collected by the run held and by `settings` (the settings now by default).
    package func fits(_ preset: STEMDetector, settings: STEMSettings? = nil) -> Bool {
        let settings = settings ?? self.settings
        let outer = preset.band(semiangleMrad: scan?.settings.semiangleMrad ?? settings.semiangleMrad).snapped().outer
        return outer <= min(scan?.settings.collectMrad ?? settings.collectMrad, settings.collectMrad)
    }

    /// A band typed or dragged, snapped to the rings: Custom, kept when it is inside the collected angles with its inner edge
    /// below its outer one.
    @discardableResult
    package func setBand(_ typed: STEMBand) -> Bool {
        guard typed.inner.isFinite, typed.outer.isFinite, typed.outer > typed.inner else { return false }
        let band = typed.snapped()
        guard band.inner >= 0, band.outer > band.inner, band.outer <= settings.collectMrad else { return false }
        customBand = band
        detector = STEMDetector.matching(band, semiangleMrad: scan?.settings.semiangleMrad ?? settings.semiangleMrad)
        return true
    }

    /// Why Simulate cannot run now: another document's simulation holds this Mac.
    package var blocker: String? {
        guard let owner = SimulationGate.shared.owner, owner != ObjectIdentifier(self) else { return nil }
        return SimulationGate.busySentence
    }

    /// Whether the run held is of `key` (Simulate continues it rather than starting again).
    package func holds(_ key: RunKey) -> Bool { scan != nil && scanKey == key }

    /// The key of a run for this specimen (`SimulationModel.runIdentity`), optics and vibrations with the settings now.
    package func key(source: String, zoneAxis: SIMD3<Int>, thicknessNM: Double, maximumStrain: Double, volts: Double,
                     csMM: Double, thermal: HRTEMThermal?) -> RunKey {
        RunKey(source: source, zoneAxis: zoneAxis, thicknessNM: thicknessNM, maximumStrain: maximumStrain, volts: volts,
               csMM: csMM, thermal: thermal, settings: settings)
    }

    /// Simulate (and Continue): prepares a run of `key` with `prepare` unless the one held is of it, then advances it off the main
    /// actor a slice at a time until it is complete, calling `landed` after each slice so the image fills. Returns when the run
    /// ends (done, stopped or failed); nothing while another document's run holds this Mac. `isWanted` says whether the document still
    /// asks for `key`: a stopped run keeps its potential while it does (`watchKept`).
    package func simulate(_ key: RunKey, slice: Duration = .seconds(1), isWanted: @escaping @MainActor () -> Bool,
                          prepare: @escaping @Sendable () throws -> STEMScan, landed: @escaping () -> Void = {}) async {
        guard !isRunning else { return }
        if takeKept(key) {
            landed()
            if scan?.isComplete == true { return }
        }
        guard SimulationGate.shared.acquire(ObjectIdentifier(self)) else {
            failure = SimulationGate.busySentence
            failedKey = nil
            return
        }
        runNumber += 1
        let number = runNumber
        isRunning = true
        progress = nil
        failure = nil
        failedKey = nil
        let held = holds(key) ? scan : nil
        isPreparing = held == nil
        // The potential of another run would lie beside the new one's.
        if held == nil { releasePreparation() }
        let stop = STEMImage.StopRequest()
        let report: @Sendable (Double?) -> Void = { [weak self] fraction in
            guard let fraction else { return }
            Task { @MainActor in if self?.running?.number == number { self?.progress = fraction } }
        }
        let task = Task { [weak self] in
            do {
                var current: STEMScan
                if let held { current = held } else {
                    current = try await offMainActor { Result { try prepare() } }.get()
                    guard let self, self.running?.number == number else { return }
                    self.keepScan()
                    self.scan = current
                    self.scanKey = key
                    self.scanNumber += 1
                    self.isPreparing = false
                    landed()
                }
                while !current.isComplete, !stop.isRequested, !Task.isCancelled {
                    try self?.beforeSlice?()
                    current = try await STEMImage.advance(current, slice: slice, stop: stop, progress: report)
                    guard let self, self.running?.number == number else { return }
                    self.scan = current
                    landed()
                }
                self?.end(number, failure: nil)
            } catch {
                // After Stop the round under way is given up anyway: iPadOS refuses the GPU to an app that went out of sight meanwhile. An
                // error that stays comes back with Continue.
                self?.end(number, failure: stop.isRequested ? nil : ErrorDetail.text(error), of: key)
                self?.releasePreparation()
            }
        }
        running = (number, task, stop)
        await task.value
        watchKept(of: number, isWanted)
    }

    private func keepScan() {
        guard var scan, let scanKey, !scan.isEmpty else { return }
        scan.releasePreparation()
        kept = (scanKey, scan)
    }

    /// Whether `takeKept` can do anything: a run is kept, or a failure may be of other settings.
    package var hasKept: Bool { kept != nil || failure != nil }

    /// Shows the run kept when it is of `key`; the one shown is kept in its place. Returns whether it did. Nothing while a run goes: it lands
    /// first. A failure of other settings goes.
    @discardableResult
    package func takeKept(_ key: RunKey) -> Bool {
        if let failedKey, failedKey != key { failure = nil }
        guard let run = kept, run.key == key, scanKey != key, !isRunning else { return false }
        kept = nil
        keepScan()
        keepsPotential = false
        scan = run.scan
        scanKey = run.key
        scanNumber += 1
        failure = nil
        return true
    }

    /// Frees the potential the stopped run `number` keeps once `isWanted` turns false: whatever setting changed, in whichever room, the
    /// run can no longer be continued. Its image stays. Ends with the next run, and once nothing is kept.
    private func watchKept(of number: Int, _ isWanted: @escaping @MainActor () -> Bool) {
        guard running == nil, runNumber == number, keepsPotential else { return }
        let wanted = withObservationTracking(isWanted) { [weak self] in
            // Called before the change is made: read it after.
            Task { @MainActor in self?.watchKept(of: number, isWanted) }
        }
        if !wanted { releasePreparation() }
    }

    /// Stop: the run going ends after its current round of positions, and Continue goes on from there at once. A round that takes
    /// longer than `stopGrace` (a thick specimen on a large grid, or a potential still being built) is dropped, so Stop never hangs:
    /// what was finished before it stays, and Continue builds the potential again.
    package func stop() {
        guard let running else { return }
        running.stop.request()
        Task { [stopGrace] in
            try? await Task.sleep(for: stopGrace)
            running.task.cancel()
        }
    }

    /// Frees the potential a stopped run keeps (up to some GB for a thick specimen). The image and every finished position stay, and
    /// Continue builds it again. Called when another simulation starts or a setting changes; a memory warning may call it too.
    package func releasePreparation() {
        scan?.releasePreparation()
        keepsPotential = false
    }

    /// The document closes: the run ends now and this Mac's one simulation is free at once (the task's own end would never run
    /// once the model is gone).
    package func close() {
        running?.task.cancel()
        running = nil
        isRunning = false
        isPreparing = false
        progress = nil
        kept = nil
        releasePreparation()
        SimulationGate.shared.release(ObjectIdentifier(self))
    }

    private func end(_ number: Int, failure: String?, of key: RunKey? = nil) {
        guard running?.number == number else { return }
        running = nil
        isRunning = false
        isPreparing = false
        progress = nil
        self.failure = failure
        failedKey = failure == nil ? nil : key
        // Only a run paused after a round has a potential to go on with; a finished, failed or cancelled one keeps nothing.
        if failure == nil, !Task.isCancelled, let scan, !scan.isComplete, !scan.isEmpty { keepsPotential = true } else { releasePreparation() }
        SimulationGate.shared.release(ObjectIdentifier(self)) { [weak self] in self?.releasePreparation() }
    }

    /// The image of the band now, or nil before a run; the kit's refusal of the band as the failure.
    package func image(fieldOfViewNM: Double, name: String) -> Result<CalibratedImage, any Error>? {
        guard let scan, !scan.isEmpty, bandRefusal == nil else { return nil }
        return Result { try scan.image(band: band, fieldOfViewNM: fieldOfViewNM, name: name) }
    }
}
