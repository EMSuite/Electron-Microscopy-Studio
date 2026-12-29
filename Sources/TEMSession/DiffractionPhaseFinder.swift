//
//  DiffractionPhaseFinder.swift
//  Role: Find Phases for one open pattern (plan row R13, #812): which candidate phases explain the room's measured rings (or, with
//        no ring but the calibrating one, its marked spots), ranked by the kit (`PhaseFinding.rank` over `PhaseFinder`), off the main actor.
//        Fit scale on lets each phase take the scale that suits it within Index's window (3 %); off holds the room's
//        calibration, which tells two phases with nearly equal lattices apart. It starts off where the pattern was calibrated on a
//        standard (`PhaseFinding.fitsScale`), until they choose. A newer run, Stop, or a changed pattern drops the
//        answer of the one in flight. Until My Phases (A2) lands, the candidates are the room's standards and the open crystals.
//

import Foundation
import Observation
import ImagoCore
import DiffractoCore
import DiffractoOrientation
import TEMCore

@Observable
package final class DiffractionPhaseFinder {
    /// Fit scale as the person or an agent set it for this pattern; nil while it follows where the scale comes from. It lasts while the
    /// file is open: like the ranking, it is not part of the saved work.
    package private(set) var chosenFitScale: Bool?
    /// The last ranking, nil before the first run.
    package private(set) var result: PhaseFindingResult?
    /// Why the last run gave no ranking, in the kit's words.
    package private(set) var refusal: String?
    package private(set) var isRunning = false

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    package init() {}

    /// Each phase takes its own scale (true), or the room's calibration holds.
    package func fitsScale(analysis: DiffractionAnalysis, image: CalibratedImage) -> Bool {
        chosenFitScale ?? PhaseFinding.fitsScale(analysis.calibration(for: image))
    }

    /// The Fit scale switch: the choice stays, whatever the pattern's scale is later. A ranking made the other way is no longer current.
    package func setFitScale(_ on: Bool) { chosenFitScale = on }

    /// What Find Phases reads: the measured rings' q, or with no ring measured the marked spots' (qx, qy) at the beam energy. The ring the
    /// scale is calibrated on tells nothing of the phase, for its q is the standard's by construction, and neither does a second fit of
    /// it (within 1 %, the kit's ring window): with no other ring, two marked spots or more are read instead, until the calibration is cleared. nil without a scale, or with nothing measured.
    package static func pattern(analysis: DiffractionAnalysis, image: CalibratedImage) -> PhaseFindingPattern? {
        let measured = analysis.readout(image: image).filter { $0.kind == .ring && $0.q != nil }, rings = measured.compactMap(\.q)
        let standard = analysis.ringCalibrationExists ? analysis.rings.first(where: \.isCalibrating)?.radius : nil
        let isOnlyTheStandards = measured.allSatisfy { row in
            guard let standard, let radius = row.radiusPx else { return false }
            return abs(radius - standard) <= 0.01 * standard
        }
        if let spots = spots(analysis: analysis, image: image), rings.isEmpty || (isOnlyTheStandards && spots.count > 1) { return spots }
        return rings.isEmpty ? nil : .rings(rings)
    }

    /// The marked spots' (qx, qy) at the beam energy; nil with none, or without a centre, a scale or a beam energy.
    private static func spots(analysis: DiffractionAnalysis, image: CalibratedImage) -> PhaseFindingPattern? {
        guard let centre = analysis.centre, let calibration = analysis.calibration(for: image), let volts = analysis.volts(for: image)
        else { return nil }
        let ellipse = analysis.calibratingEllipse
        let spots = analysis.spots.compactMap { s in
            s.row.flatMap { r in s.column.flatMap { c in PatternIndexing.q(row: r, column: c, centre: centre, calibration: calibration, ellipse: ellipse) } }
        }
        return spots.isEmpty ? nil : .spots(spots, volts: volts)
    }

    /// What the sheet and the door say of a ranking that no longer holds: the rings, the spots, their scale or the beam energy changed since, or Fit scale did. nil before a
    /// run and while the ranking is current.
    package func staleSentence(analysis: DiffractionAnalysis, image: CalibratedImage) -> String? {
        guard let result else { return nil }
        if result.pattern != Self.pattern(analysis: analysis, image: image) { return "The rings, the spots, their scale or the beam energy changed since this ranking: rank again." }
        return result.fitScale == fitsScale(analysis: analysis, image: image) ? nil : "Fit scale changed since this ranking: rank again."
    }

    /// The last ranking while it is of the room's pattern and Fit scale as they are now; nil before a run or once either changed.
    package func current(analysis: DiffractionAnalysis, image: CalibratedImage) -> PhaseFindingResult? {
        staleSentence(analysis: analysis, image: image) == nil ? result : nil
    }

    /// Why Find Phases cannot run now, in words; nil when it can.
    package static func blocker(analysis: DiffractionAnalysis, image: CalibratedImage) -> String? {
        if analysis.calibration(for: image) == nil { return "Find Phases needs a scale: calibrate on a standard's ring, or type Δq" }
        if pattern(analysis: analysis, image: image) == nil { return "Fit a ring or mark spots first" }
        return nil
    }

    /// Ranks `candidates` against the room's pattern; the answer lands in `result` or `refusal`.
    @discardableResult
    package func run(analysis: DiffractionAnalysis, image: CalibratedImage, candidates: [PhaseCandidate]) -> Task<Void, Never>? {
        guard let pattern = Self.pattern(analysis: analysis, image: image), !candidates.isEmpty else { return nil }
        task?.cancel()
        generation += 1
        let gen = generation, fit = fitsScale(analysis: analysis, image: image), deltaQ = analysis.calibration(for: image)?.deltaQ
        isRunning = true
        let task = Task.detached(priority: .userInitiated) { [weak self] in
            let outcome: Result<PhaseFindingResult, PhaseFinderError>
            do throws(PhaseFinderError) {
                outcome = .success(try PhaseFinding.rank(pattern, candidates: candidates, fitScale: fit, deltaQ: deltaQ))
            } catch {
                outcome = .failure(error)
            }
            if Task.isCancelled { return }
            await self?.land(outcome, generation: gen)
        }
        self.task = task
        return task
    }

    package func stop() {
        task?.cancel(); task = nil
        generation += 1
        isRunning = false
    }

    /// As the pattern opened: no run in flight, no ranking, and Fit scale follows the scale again.
    package func startOver() {
        stop()
        result = nil
        refusal = nil
        chosenFitScale = nil
    }

    private func land(_ outcome: Result<PhaseFindingResult, PhaseFinderError>, generation gen: Int) {
        guard gen == generation else { return }
        isRunning = false
        task = nil
        switch outcome {
        case .success(let ranked): result = ranked; refusal = nil
        case .failure(let error): result = nil; refusal = String(describing: error)
        }
    }
}
