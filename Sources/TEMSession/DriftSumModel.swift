//
//  DriftSumModel.swift
//  Role: one series' drift-corrected sum as a screen drives it, on the Mac and the iPad: the settings, Align and Sum (off the main actor, a
//        frame at a time, with its progress), Stop, the frames left out, and what came of it. A change of how frames are added, a frame left out
//        included, adds them again without measuring; a change of how the drift is measured needs both. The last sum stays until a new
//        one is there, and `isCurrent` says whether it is of the settings shown. The numbers are `DriftSum`'s.
//

import Foundation
import Observation
import TEMCore

@Observable
package final class DriftSumModel {
    package enum Stage: Equatable { case measuring, summing }

    package let series: FrameSeries
    package private(set) var measureSettings = DriftSum.MeasureSettings()
    package private(set) var sumSettings = DriftSum.SumSettings()
    package private(set) var measurement: DriftSum.Measurement?
    package private(set) var result: DriftSum.Result?
    /// What runs now; nil when nothing does.
    package private(set) var stage: Stage?
    /// The fraction of `stage` done.
    package private(set) var progress = 0.0
    /// The drift is measured a second time, without the frames that matched nothing.
    package private(set) var isMeasuringAgain = false
    /// Why the last run gave no sum, in words; nil after one that did or was stopped.
    package private(set) var failure: String?
    @ObservationIgnored private var running: (number: Int, task: Task<Void, Never>)?
    @ObservationIgnored private var runNumber = 0

    package init(series: FrameSeries) { self.series = series }

    package var isRunning: Bool { stage != nil }
    /// Whether the sum held is of the settings shown and of the drift measured last.
    package var isCurrent: Bool {
        guard let result, let measurement else { return false }
        return result.settings == sumSettings && measurement.settings == measureSettings && result.measurement == measurement
    }
    package var doubted: [DriftSum.Frame] { measurement?.doubted ?? [] }

    // MARK: - Settings

    /// Edits how the drift is measured. Returns whether it was kept: a smoothing out of its range is not.
    @discardableResult
    package func changeMeasure(_ edit: (inout DriftSum.MeasureSettings) -> Void) -> Bool {
        var new = measureSettings
        edit(&new)
        guard (0...DriftSum.largestSmoothing).contains(new.smoothing) else { return false }
        measureSettings = new
        return true
    }

    /// Edits how the frames are added. Returns whether it was kept: at least two frames stay in.
    @discardableResult
    package func changeSum(_ edit: (inout DriftSum.SumSettings) -> Void) -> Bool {
        var new = sumSettings
        edit(&new)
        guard new.leftOut.allSatisfy({ (0..<series.count).contains($0) }), series.count - new.leftOut.count >= 2 else { return false }
        sumSettings = new
        return true
    }

    /// Leaves frame `index` (from 0) out of the sum, or takes it back in.
    @discardableResult
    package func setLeftOut(_ index: Int, _ out: Bool) -> Bool {
        changeSum { if out { $0.leftOut.insert(index) } else { $0.leftOut.remove(index) } }
    }

    /// Leaves every doubted frame out as well.
    @discardableResult
    package func leaveOutDoubted() -> Bool { changeSum { $0.leftOut.formUnion(doubted.map(\.index)) } }

    /// Whether these frames may be left out too: two have to stay.
    package func canLeaveOut(_ frames: some Sequence<Int>) -> Bool { series.count - sumSettings.leftOut.union(frames).count >= 2 }

    // MARK: - Running

    /// Measures the drift, unless it is measured with these settings, and adds the frames. Returns when the run ends; nothing while one goes.
    package func run() async {
        guard !isRunning else { return }
        runNumber += 1
        let number = runNumber, series = series, measureSettings = measureSettings, sumSettings = sumSettings
        let held = measurement?.settings == measureSettings ? measurement : nil
        failure = nil
        begin(held == nil ? .measuring : .summing)
        let report: @Sendable (Stage, Double) -> Void = { [weak self] stage, fraction in
            Task { @MainActor in
                guard let self, self.running?.number == number, self.stage == stage else { return }
                // The one time the fraction goes back from its end is the second measurement.
                if stage == .measuring, !self.isMeasuringAgain, self.progress >= 1, fraction < 1 { (self.isMeasuringAgain, self.progress) = (true, 0) }
                self.progress = max(self.progress, fraction)
            }
        }
        let task = Task { [weak self] in
            do {
                let measured: DriftSum.Measurement
                if let held { measured = held } else {
                    measured = try await offMainActor {
                        Swift.Result { try DriftSum.measure(series, settings: measureSettings) { report(.measuring, $0) } }
                    }.get()
                    guard let self, self.running?.number == number else { return }
                    self.measurement = measured
                    self.begin(.summing)
                }
                let sum = try await offMainActor {
                    Swift.Result { try DriftSum.sum(series, measured, settings: sumSettings) { report(.summing, $0) } }
                }.get()
                guard let self, self.running?.number == number else { return }
                self.result = sum
                self.end(number, failure: nil)
            } catch is CancellationError {
                self?.end(number, failure: nil)
            } catch {
                self?.end(number, failure: ErrorDetail.text(error))
            }
        }
        running = (number, task)
        await task.value
    }

    /// Stop: the run ends after the frame it is reading. A finished measurement stays, so the next run only adds.
    package func stop() { running?.task.cancel() }

    /// The document closes: nothing of the run lands any more.
    package func close() {
        running?.task.cancel()
        running = nil
        stage = nil
    }

    private func begin(_ stage: Stage) {
        self.stage = stage
        progress = 0
        isMeasuringAgain = false
    }

    private func end(_ number: Int, failure: String?) {
        guard running?.number == number else { return }
        running = nil
        stage = nil
        self.failure = failure
    }
}
