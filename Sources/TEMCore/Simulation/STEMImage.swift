//
//  STEMImage.swift
//  Role: a Simulation document's STEM image (#913, plan row MA10): SimulatoKit's probe (abTEM's `Probe(semiangle_cutoff=…,
//        defocus=…, Cs=…)`) scanned over one projected unit of the specimen through the slab, with abTEM's `FlexibleAnnularDetector`
//        (the scattered intensity in 1 mrad rings at every position), so BF, ABF, ADF and HAADF are bands summed after the run
//        (`ScanMeasurement.integrateRadial`), not four runs. The scan is the kit's `STEMRun`, which pauses between two rounds of
//        positions: the image fills about once a second, coarse first (`CoarseFirstScan`). Stop keeps the positions
//        done and, unless the round under way takes too long (`STEMModel.stop`), the potential for Continue. Every number is the kit's.
//
//        The box: the slab built at least 20 Å across (the design's default for a probe, so it does not overlap its own copies); the
//        scan covers one orthogonal unit at its origin, and the image is that unit tiled to the field of view. The sampling is the
//        design's rule with the collection angle as the largest angle (the smaller of 0.05 Å and λ / 3β). Frozen phonons are the
//        document's (`HRTEMThermal`): each configuration displaces the whole slab with the generator seeded by its index, so a
//        stopped and continued run equals an uninterrupted one.
//
//        The frame: the image's rows run along the box's x (lab x), its columns along y, as the HRTEM image and the patterns.
//

import Foundation
import ImagoCore
import SimulatoCore
import SimulatoDetector
import SimulatoMultislice
import SimulatoProbe
import Synchronization
import TEMBase

/// An annular band of the detector, mrad.
package nonisolated struct STEMBand: Sendable, Equatable, Hashable, Codable {
    package var inner: Double
    package var outer: Double
    package init(inner: Double, outer: Double) { self.inner = inner; self.outer = outer }
}

/// The design's detector presets (Paul, 23 Nov): BF, ABF and ADF relative to the probe's semiangle α, HAADF fixed.
package nonisolated enum STEMDetector: String, CaseIterable, Sendable, Equatable {
    case bf, abf, adf, haadf

    package var title: String {
        switch self {
        case .bf: "BF"
        case .abf: "ABF"
        case .adf: "ADF"
        case .haadf: "HAADF"
        }
    }

    /// BF 0 to α/2, ABF α/2 to α, ADF 1.5α to 3α, HAADF 60 to 200 mrad (at α = 20: 0 to 10, 10 to 20, 30 to 60, 60 to 200).
    package func band(semiangleMrad a: Double) -> STEMBand {
        switch self {
        case .bf: STEMBand(inner: 0, outer: a / 2)
        case .abf: STEMBand(inner: a / 2, outer: a)
        case .adf: STEMBand(inner: 1.5 * a, outer: 3 * a)
        case .haadf: STEMBand(inner: 60, outer: 200)
        }
    }

    /// The preset whose band, snapped to the rings, is `band`'s at `semiangleMrad`; nil for a custom band.
    package static func matching(_ band: STEMBand, semiangleMrad: Double) -> STEMDetector? {
        let snapped = band.snapped()
        return allCases.first { $0.band(semiangleMrad: semiangleMrad).snapped() == snapped }
    }
}

/// What a STEM run is asked for. The defaults are the design's.
package nonisolated struct STEMSettings: Sendable, Equatable, Hashable, Codable {
    /// The probe's convergence semiangle, mrad (the Uncorrected preset's 10; Cs Corrected 20).
    package var semiangleMrad = 10.0
    /// The probe's defocus, nm, abTEM's sign; nil is Scherzer defocus for the optics' Cs.
    package var defocusNM: Double?
    /// The scan step, Å; nil is Nyquist for the probe, λ / 4α (abTEM's `nyquist_sampling`: 0.63 Å at 10 mrad, 200 kV).
    package var scanStepAngstrom: Double?
    /// The largest angle collected, mrad: the detector's outer edge, which sets the sampling.
    package var collectMrad = 200.0

    package init() {}

    package static let semiangleRangeMrad = 1.0 ... 60.0
    package static let scanStepRangeAngstrom = 0.05 ... 2.0
    package static let collectRangeMrad = 20.0 ... 400.0
    /// The detector's ring width, mrad: every band is summed from rings this wide.
    package static let ringMrad = 1.0
}

extension STEMBand {
    /// The band on the rings' edges (the nearest whole ring, `STEMSettings.ringMrad`), at least one ring wide: the band the kit
    /// sums, which every field, plot and method line states (ABF at 1 mrad, 0.5 to 1, is 1 to 2).
    package nonisolated func snapped() -> STEMBand {
        let ring = STEMSettings.ringMrad
        let i = (inner / ring).rounded() * ring
        return STEMBand(inner: i, outer: max((outer / ring).rounded() * ring, i + ring))
    }
}

/// A STEM run in progress or done: the kit's resumable scan, with what the image needs to be drawn from it at any time.
package nonisolated struct STEMScan: Sendable {
    /// The kit's run; `run.measurements()` is the mean over the configurations finished at every position.
    package var run: STEMRun
    /// The detector's rings, as the kit lays them on the grid.
    package let rings: SegmentedDetector
    /// The scan's grid, and the order its positions are computed in.
    package let scan: CoarseFirstScan
    /// The scan step along lab x and y, Å, and the unit it covers.
    package let step: SIMD2<Double>
    package let unit: SIMD2<Double>
    package let settings: STEMSettings
    package let defocusNM: Double
    package let volts: Double
    package let csMM: Double
    /// "Si [1 1 0]".
    package let specimen: String
    package let thicknessNM: Double
    package let thermal: HRTEMThermal?
    package let onMetal: Bool

    /// Positions finished in every configuration so far, and the configurations finished.
    package var completedConfigurations: Int { run.completedConfigurations }
    /// Positions finished in the configuration under way.
    package var completedPositions: Int { run.completedPositions }
    /// The positions of the scan.
    package var positionCount: Int { run.positionCount }
    /// Positions finished in the configuration under way, and every position once the run is complete: the kit's own count starts
    /// again at 0 when a configuration ends, the last one included, so a finished run would read 0 (#1005).
    package var positionsDone: Int { run.isComplete ? run.positionCount : run.completedPositions }
    /// No position has any configuration yet.
    package var isEmpty: Bool { run.completedConfigurations == 0 && run.completedPositions == 0 }
    package var isComplete: Bool { run.isComplete }
    /// How many positions have a value of their own, counted in the order of `scan`: every one once a configuration is finished. The
    /// others read 0 in `unitImage` and their nearest neighbour's value in `image`.
    package var drawnPositions: Int { run.completedConfigurations > 0 ? run.positionCount : run.completedPositions }
    /// The memory one round of positions may hold on the GPU (`STEMImage.batchBytes`).
    // periphery:ignore - read by the tests: the kit's own choice would make Stop wait for seconds
    package var gpuRoundBytes: Int { run.options.metalBatchBytes }
    /// How far the run has come: "40 of 63 positions", "2 of 10 configurations, 40 of 63 positions".
    package var extentLine: String {
        let total = run.configurationCount
        let positions = "\(positionsDone) of \(UnitDisplay.count(positionCount, "position", "positions"))"
        guard total > 1 else { return positions }
        let configurations = "\(completedConfigurations) of \(UnitDisplay.count(total, "configuration", "configurations"))"
        return completedPositions == 0 ? configurations : "\(configurations), \(positions)"
    }

    /// Frees the potential a stopped run keeps so that Continue goes on at once; Continue then builds it again.
    package mutating func releasePreparation() { run.releasePreparation() }

    /// The intensity in each ring, the mean over the positions with at least one configuration: the radial plot under the image.
    /// Angles are the rings' centres, mrad.
    package func radialProfile() -> (angles: [Double], intensities: [Double]) {
        guard let m = run.measurements().first else { return ([], []) }
        let bins = rings.radialBins
        let width = (rings.outer - rings.inner) / Double(bins)
        let positions = m.values.count / max(bins, 1)
        let filled = min(drawnPositions, positions)
        var sum = [Double](repeating: 0, count: bins)
        for p in 0 ..< filled { for b in 0 ..< bins { sum[b] += m.values[p * bins + b] } }
        let n = Double(max(filled, 1))
        return ((0 ..< bins).map { rings.inner + (Double($0) + 0.5) * width }, sum.map { $0 / n })
    }

    /// The image of `band` over the scan (one unit), each position the sum of the rings inside the band; positions not yet
    /// reached are 0. Throws the kit's refusal of a band beyond the rings.
    package func unitImage(band: STEMBand) throws -> RealField {
        guard let m = run.measurements().first else { throw SimulatoError.invalidScan("no detector") }
        let band = band.snapped()
        let summed = try m.integrateRadial(inner: band.inner, outer: band.outer, detector: rings)
        guard let computed = summed.image(samplingX: step.x, samplingY: step.y) else { throw SimulatoError.invalidScan("not a grid scan") }
        return try RealField(nx: computed.nx, ny: computed.ny, values: scan.onGrid(computed.values), samplingX: step.x, samplingY: step.y)
    }

    /// The least and the most of the beam that `band` collects at any position, as parts of 1; nil while a position has no value of its own,
    /// and for a band beyond the rings.
    package func beamShare(band: STEMBand) -> ClosedRange<Double>? {
        guard drawnPositions == positionCount, let values = try? unitImage(band: band).values, let low = values.min(), let high = values.max() else { return nil }
        return low ... high
    }

    /// The image of `band` tiled to `fieldOfViewNM`, as an image of the app: rows down lab x, calibrated in nm, the method line in
    /// its notes. A position not yet reached takes the value of the nearest one computed, never a blend, so the whole image is there in
    /// blocks early in the run and sharpens; one with none near is NaN, which the canvas masks. The first passes are coarser than the
    /// probe needs, so equal columns are sampled at different places and read differently; the notes say so until the last lands.
    package func image(band: STEMBand, fieldOfViewNM: Double, name: String) throws -> CalibratedImage {
        var unitField = try unitImage(band: band)
        var notes = ["simulated image, no measured data", methodLine(band: band)]
        if drawnPositions < positionCount {
            unitField = try RealField(nx: unitField.nx, ny: unitField.ny, values: scan.filled(unitField.values, drawn: drawnPositions),
                                      samplingX: step.x, samplingY: step.y)
            notes.append("\(STEMImage.unfinished) \(extentLine). The others show the value of the nearest one, so "
                + "equal atom columns can still differ in brightness.")
        } else if !isComplete, completedPositions > 0 {
            // Inside a later configuration: every position has a value, some from one configuration more.
            notes.append("\(extentLine): those \(completedPositions) are the mean of one configuration more than the others.")
        }
        let field = try unitField.tiled(repetitionsX: HRTEMImage.tiles(unit.x, fieldOfViewNM), repetitionsY: HRTEMImage.tiles(unit.y, fieldOfViewNM))
        let x = AxisCalibration(scale: field.samplingY / 10, unit: "nm")
        let y = AxisCalibration(scale: field.samplingX / 10, unit: "nm")
        return CalibratedImage(width: field.ny, height: field.nx, pixels: field.values.map { Float($0) }, x: x, y: y, fileName: name,
                               source: name, voltage: volts, notes: notes)
    }

    /// "Not quantitative: high-angle contrast needs thermal vibrations." for a band beyond the probe's angle on the static lattice.
    package func notQuantitative(band: STEMBand) -> String? {
        thermal == nil && band.snapped().inner >= settings.semiangleMrad ? STEMImage.notQuantitative : nil
    }

    /// "STEM · Si [1 1 0] · 200 kV · 10 mrad · defocus 61.33 nm · Cs 1 mm · HAADF 60 to 200 mrad · 10 nm · scan step 0.627 Å ·
    /// Lobato, infinite projection, 1 Å slices · frozen phonons, 10 configurations, σ Si 0.1 Å · Metal (float32)", the design's line. A file quotes it, so
    /// its numbers have a point; a view passes the reader's locale.
    package func methodLine(band: STEMBand, locale: Locale = UnitDisplay.point) -> String {
        func n(_ v: Double, _ digits: Int = 3) -> String { UnitDisplay.number(v, digits: digits, locale: locale) }
        let band = band.snapped()
        let name = STEMDetector.matching(band, semiangleMrad: settings.semiangleMrad)?.title ?? "Band"
        let lattice: String
        if let thermal {
            let done = run.completedConfigurations
            let count = done == thermal.configurations ? "\(done) configurations" : "\(done) of \(thermal.configurations) configurations"
            lattice = "frozen phonons, \(count), σ \(thermal.sigmaText(locale: locale))"
        } else {
            lattice = "static lattice"
        }
        return ["STEM", specimen, "\(n(volts / 1000, 4)) kV", "\(n(settings.semiangleMrad)) mrad", "defocus \(n(defocusNM, 4)) nm",
                "Cs \(n(csMM, 4)) mm", "\(name) \(n(band.inner)) to \(n(band.outer)) mrad", "\(n(thicknessNM)) nm",
                "scan step \(n(max(step.x, step.y))) Å", "\(HRTEMImage.potentialName), \(n(SimulationSpecimen.sliceThickness)) Å slices",
                lattice, onMetal ? "Metal (float32)" : "exact (float64)"]
            .joined(separator: " · ")
    }
}

package nonisolated enum STEMImage {
    /// The design's chip.
    package static let notQuantitative = "Not quantitative: high-angle contrast needs thermal vibrations."

    /// How the note of an image starts that has positions without a value of their own.
    fileprivate static let unfinished = "Not finished:"

    /// Whether `image` is a STEM image with positions still to come: its blocks are the nearest values, not data to blend.
    package static func isUnfinished(_ image: CalibratedImage) -> Bool { image.notes.contains { $0.hasPrefix(unfinished) } }

    /// Asks a run going on another thread to stop at the end of its round of positions.
    package final class StopRequest: Sendable {
        private let requested = Atomic(false)
        package init() {}
        package var isRequested: Bool { requested.load(ordering: .relaxed) }
        package func request() { requested.store(true, ordering: .relaxed) }
    }

    /// Why the probe wraps onto its own copies in the box: its geometric cone through the specimen (2tα) plus its own width
    /// (1.22 λ / α) passes the box's shorter side. Nil when it fits.
    package static func wrapSentence(thicknessNM: Double, boxAngstrom: Double, semiangleMrad: Double, volts: Double) -> String? {
        guard let lambda = try? ElectronBeam(energy: volts).wavelength, semiangleMrad > 0 else { return nil }
        let alpha = semiangleMrad / 1000
        let spread = 2 * thicknessNM * 10 * alpha + 1.22 * lambda / alpha
        guard spread > boxAngstrom else { return nil }
        func n(_ v: Double) -> String { UnitDisplay.number(v, digits: 3) }
        return "The probe spreads to \(n(spread)) Å through \(n(thicknessNM)) nm, past the \(n(boxAngstrom)) Å box: it wraps onto its "
            + "own copies. Thin the specimen or lower the semiangle."
    }

    /// Nyquist sampling for a probe of `semiangleMrad`, Å: λ / 4α (abTEM's `Aperture.nyquist_sampling`).
    package static func nyquistStep(semiangleMrad: Double, volts: Double) throws -> Double {
        try ElectronBeam(energy: volts).wavelength / (4 * semiangleMrad / 1000)
    }

    /// The probe's defocus, nm: the one set, else Scherzer for `csMM` (abTEM's `scherzer_defocus`).
    package static func defocusNM(_ settings: STEMSettings, csMM: Double, volts: Double) throws -> Double {
        if let typed = settings.defocusNM { return typed }
        return try ContrastTransferFunction.scherzerDefocus(Cs: csMM * 1e7, energy: volts) / 10
    }

    /// The grid of a run of `built` (the slab at least 20 Å across): the sampling for the collection angle, lengths of 2, 3, 5.
    package static func grid(_ built: SimulationSpecimen.Built, settings: STEMSettings, volts: Double) throws -> (nx: Int, ny: Int) {
        let box = built.slabBox
        let sampling = try SimulationPlan.sampling(largestAngle: settings.collectMrad, energy: volts)
        return (SimulationPlan.fftFriendlyLength(atLeast: Int((box.x / sampling).rounded(.up))),
                SimulationPlan.fftFriendlyLength(atLeast: Int((box.y / sampling).rounded(.up))))
    }

    /// The scan over one orthogonal unit at the origin, at the step set or Nyquist's: the two counts are chosen together so the
    /// image's pixels are square (`squareScan`, #1232).
    package static func scan(_ built: SimulationSpecimen.Built, settings: STEMSettings, volts: Double) throws -> GridScan {
        let step = try settings.scanStepAngstrom ?? nyquistStep(semiangleMrad: settings.semiangleMrad, volts: volts)
        let extent = SIMD2(built.box.x, built.box.y)
        guard step.isFinite, step > 0, extent.x.isFinite, extent.y.isFinite, extent.x > 0, extent.y > 0 else {
            return try GridScan(start: .zero, end: extent, samplingX: step, samplingY: step)
        }
        let (nx, ny) = squareScan(extent: extent, step: step)
        return try GridScan(start: .zero, end: extent, nx: nx, ny: ny)
    }

    /// How many positions the scan of `built` has.
    package static func positionCount(_ built: SimulationSpecimen.Built, settings: STEMSettings, volts: Double) throws -> Int {
        let scan = try scan(built, settings: settings, volts: volts)
        return scan.nx * scan.ny
    }

    /// The size of the image `STEMScan.image` draws of a run of `built` at `fieldOfViewNM`, and Å for one pixel down and across.
    package static func fieldSize(_ built: SimulationSpecimen.Built, settings: STEMSettings, volts: Double, fieldOfViewNM: Double) throws
        -> (width: Int, height: Int, rowSampling: Double, columnSampling: Double) {
        let scan = try scan(built, settings: settings, volts: volts), unit = built.box
        return (width: scan.ny * HRTEMImage.tiles(unit.y, fieldOfViewNM), height: scan.nx * HRTEMImage.tiles(unit.x, fieldOfViewNM),
                rowSampling: unit.x / Double(scan.nx), columnSampling: unit.y / Double(scan.ny))
    }

    /// The positions of a scan of `extent` (Å) at `step` (Å) whose two steps agree (#1232). abTEM takes each axis on its own,
    /// ⌈extent / step⌉, which leaves the steps of a small unit apart (SrTiO3 [1 1 0]: 7 × 9 positions, 0.558 and 0.614 Å, 9 %), and the
    /// image is drawn one pixel per position. Each count is at least abTEM's (no step coarser than asked for), and the pair is the one
    /// of fewest positions whose steps agree within `HRTEMImage.squarePixelTolerance`; the search runs to twice the least count (at
    /// least 16 more), and with no such pair there, the pair whose steps are closest.
    package static func squareScan(extent: SIMD2<Double>, step: Double) -> (nx: Int, ny: Int) {
        let leastX = max(1, Int((extent.x / step).rounded(.up))), leastY = max(1, Int((extent.y / step).rounded(.up)))
        func mismatch(_ nx: Int, _ ny: Int) -> Double {
            let px = extent.x / Double(nx), py = extent.y / Double(ny)
            return abs(px - py) / max(px, py)
        }
        var square: (nx: Int, ny: Int, mismatch: Double)?
        var closest: (nx: Int, ny: Int, mismatch: Double) = (leastX, leastY, mismatch(leastX, leastY))
        for nx in leastX ... max(2 * leastX, leastX + 16) {
            let ideal = Double(nx) * extent.y / extent.x
            for ny in Set([Int(ideal.rounded(.down)), Int(ideal.rounded(.up))].map { max($0, leastY) }).sorted() {
                let m = mismatch(nx, ny)
                if m <= HRTEMImage.squarePixelTolerance,
                   square.map({ nx * ny < $0.nx * $0.ny || (nx * ny == $0.nx * $0.ny && m < $0.mismatch) }) ?? true {
                    square = (nx, ny, m)
                }
                if m < closest.mismatch { closest = (nx, ny, m) }
            }
        }
        return square.map { ($0.nx, $0.ny) } ?? (closest.nx, closest.ny)
    }

    /// The kit's plan of a run (grid, slices, positions, configurations, memory) against `limits`; throws `HRTEMImage.PlanRefusal`
    /// when it does not fit.
    package static func plan(_ built: SimulationSpecimen.Built, settings: STEMSettings, volts: Double, configurations: Int,
                             limits: SimulationLimits = .thisMac) throws -> SimulationPlan {
        let (nx, ny) = try grid(built, settings: settings, volts: volts)
        let box = built.slabBox
        let positions = try scan(built, settings: settings, volts: volts).positions.count
        let request = SimulationPlan.Request(extent: SIMD2(box.x, box.y), thickness: box.z, sliceThickness: SimulationSpecimen.sliceThickness,
                                             energy: volts, largestAngle: settings.collectMrad,
                                             sampling: min(box.x / Double(nx), box.y / Double(ny)),
                                             elements: Set(built.slab.structure.atoms.map(\.atomicNumber)).count, potential: .slices,
                                             illumination: .probes(positions: positions), configurations: configurations,
                                             batchBytes: batchBytes(nx: nx, ny: ny, slices: built.slab.sliceThicknesses.count, configurations: configurations))
        do { return try SimulationPlan(request, limits: limits) }
        catch let refusal as SimulationPlanError {
            switch refusal {
            case let .overBudget(required, budget, _), let .bufferTooLarge(required, budget, _):
                throw HRTEMImage.PlanRefusal.overBudget(requiredBytes: required, budgetBytes: budget)
            case .gridTooLarge: throw HRTEMImage.PlanRefusal.gridTooLarge(nx: nx, ny: ny)
            case .invalidRequest: throw refusal
            }
        }
    }

    /// The memory one round of positions may hold on the GPU, which sets how many go at once. The kit pauses between two rounds only, and
    /// its own 512 MB hold some 70 positions of a usual specimen: a third of a scan or all of it, for seconds. So a round here is about
    /// `roundWork`, and at least one position. With frozen phonons no slice repeats, so the kit makes each slice again in every round: at least
    /// `phononRound` positions share that, and Stop may drop a round of a thick specimen, one of many in a long run.
    package static func batchBytes(nx: Int, ny: Int, slices: Int, configurations: Int) -> Int {
        let wave = nx * ny * 24
        let positions = max(configurations > 1 ? phononRound : 1, roundWork / max(1, nx * ny * slices))
        return min(ExecutionOptions.standard.metalBatchBytes, positions * wave)
    }

    /// Grid points times slices times positions of one round on the GPU: 0.1 to 0.2 s on an M5 Pro (`testTheTimeOfARound`, silicon down
    /// [1 1 0]), where the kit's 512 MB take 2 s at 10 nm and 8 s at 50 nm; the whole image takes about as long either way.
    static let roundWork = 250_000_000
    /// The fewest positions of a round with frozen phonons: 1 s at 50 nm on that Mac, and as long in all as the kit's rounds. Fewer were not
    /// measured.
    static let phononRound = 8

    /// "Grid 480 × 480, 100 slices, 63 positions, 10 configurations, 1.2 GB." Throws `PlanRefusal` when the run does not fit.
    package static func planLine(_ built: SimulationSpecimen.Built, settings: STEMSettings, volts: Double, configurations: Int) throws -> String {
        let plan = try Self.plan(built, settings: settings, volts: volts, configurations: configurations)
        let positions = try Self.scan(built, settings: settings, volts: volts).positions.count
        return ["Grid \(plan.grid.nx) × \(plan.grid.ny)", UnitDisplay.count(plan.sliceCount, "slice", "slices"),
                UnitDisplay.count(positions, "position", "positions"), UnitDisplay.count(configurations, "configuration", "configurations"),
                "\(UnitDisplay.number(Double(plan.memory.total) / Double(1 << 30), digits: 3)) GB"].joined(separator: ", ") + "."
    }

    /// A run of `built` for `settings` with the document's optics' Cs and `thermal` (nil: the static lattice), not yet started:
    /// the probe, one potential per configuration (built when its configuration starts, on the GPU with Metal), the scan and the
    /// rings. `reference` keeps it on the CPU float64 path; `roundBytes` is another round than `batchBytes`, to compare the two. Throws `PlanRefusal` and the kit's refusals.
    package static func prepare(_ built: SimulationSpecimen.Built, settings: STEMSettings, csMM: Double, volts: Double,
                                thermal: HRTEMThermal?, specimen: String, reference: Bool = false,
                                limits: SimulationLimits = .thisMac, roundBytes: Int? = nil) throws -> STEMScan {
        let configurations = thermal?.configurations ?? 1
        _ = try plan(built, settings: settings, volts: volts, configurations: configurations, limits: limits)
        let (nx, ny) = try grid(built, settings: settings, volts: volts)
        let slab = built.slab
        let structures = try thermal.map { t in try (0 ..< t.configurations).map { try HRTEMImage.configuration(slab.structure, thermal: t, index: $0) } }
            ?? [slab.structure]
        let potentials = try structures.map { try Potential(structure: $0, nx: nx, ny: ny, sliceThicknesses: slab.sliceThicknesses) }
        let beam = try ElectronBeam(energy: volts)
        let defocus = try defocusNM(settings, csMM: csMM, volts: volts)
        var aberrations = Aberrations()
        aberrations.Cs = csMM * 1e7
        aberrations.defocus = defocus * 10
        let probe = try Probe(beam: beam, grid: potentials[0].grid, aperture: Aperture(semiangleCutoff: settings.semiangleMrad),
                              aberrations: aberrations)
        let detector = try FlexibleAnnularDetector(step: STEMSettings.ringMrad, inner: 0, outer: settings.collectMrad)
        let rings = try detector.segmented(for: probe.grid, beam: beam)
        let scan = try Self.scan(built, settings: settings, volts: volts)
        let onMetal = !reference && Multislice.metalIsAvailable
        let ordered = CoarseFirstScan(scan)
        let run = try STEMRun(probe: probe, potentials: potentials, scan: ordered, detectors: [rings], backend: onMetal ? .metal : .cpu,
                              options: ExecutionOptions(metalBatchBytes: roundBytes ?? batchBytes(nx: nx, ny: ny, slices: slab.sliceThicknesses.count,
                                                                                                  configurations: configurations)))
        let unit = SIMD2(built.box.x, built.box.y)
        return STEMScan(run: run, rings: rings, scan: ordered, step: SIMD2(unit.x / Double(scan.nx), unit.y / Double(scan.ny)), unit: unit,
                        settings: settings, defocusNM: defocus, volts: volts, csMM: csMM, specimen: specimen,
                        thicknessNM: built.slabBox.z / 10, thermal: thermal, onMetal: onMetal)
    }

    /// Runs `scan` off the calling actor for about `slice`, or until `stop` is requested, then hands it back paused: every finished
    /// position kept, and the potential of the configuration under way with it, so the next call goes on at once. At least one round
    /// of positions is finished, however long its potential takes to build. The caller draws the image and calls again until
    /// `isComplete`. A cancel of the calling task ends the run sooner: the round under way is dropped and the potential freed, the
    /// positions finished before stay, and the caller reads `Task.isCancelled`. Throws the kit's errors, never `CancellationError`.
    /// `progress` gets the fraction of the whole run done, when the kit reports one.
    package static func advance(_ scan: STEMScan, slice: Duration = .seconds(1), stop: StopRequest? = nil,
                                progress: (@Sendable (Double?) -> Void)? = nil) async throws -> STEMScan {
        let report: SimulationProgressHandler? = progress.map { handler -> SimulationProgressHandler in
            { (step: SimulationProgress) in handler(step.fraction) }
        }
        let worker = Task.detached { () -> (STEMScan, (any Error)?) in
            var running = scan
            let deadline = ContinuousClock.now + slice
            do {
                try running.run.advance(pausingWhen: { _ in stop?.isRequested == true || ContinuousClock.now >= deadline }, progress: report)
                return (running, nil)
            } catch { return (running, error) }
        }
        let (advanced, error) = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
        if let error, !(error is CancellationError) { throw error }
        return advanced
    }
}
