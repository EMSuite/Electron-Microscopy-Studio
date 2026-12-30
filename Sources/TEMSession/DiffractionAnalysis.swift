//
//  DiffractionAnalysis.swift
//  Role: the Diffraction room's owner for one open file (design section 2): the centre, the calibration, the crystal, the rings and the
//        spots the user measured, and the readout the room and its exports show. It holds no pixels of the image (the room hands the
//        image to each action), so it stays while the item is cold.
//
//  Nothing here makes a number: `TEMCore/Diffraction` is DiffractoKit's ring fit, calibration, scale and indexing; this owner decides WHEN
//  to ask. A ring fit runs in a detached task, newest wins (a generation counter): its answer is dropped when a newer request was made
//  or the file's centre changed meanwhile. A ring or spot is indexed again at every read of `readout`, so a new crystal, tolerance or
//  scale re-indexes everything without a refit.
//

import Foundation
import Observation
import ImagoCore
import DiffractoCore
import DiffractoScattering
import DiffractoGeometry
import DiffractoOrientation
import ShellUndo
import TEMCore

/// A phase of the person's library (#779), as the room uses it: its id, its name and its structure, with the structure's
/// fingerprint (an edited lattice is another fingerprint). The library itself is EMSuiteUI's; the room needs only these.
package nonisolated struct PhaseCrystal: Sendable, Equatable {
    package let id: String
    package let name: String
    package let structure: CrystalStructure
    package let fingerprint: String

    package init(id: String, name: String, structure: CrystalStructure) {
        self.id = id
        self.name = name
        self.structure = structure
        self.fingerprint = CrystalStructure.Snapshot(structure).fingerprint
    }
}

/// The crystal indexing is done against: a standard of the room, one opened from a CIF, or a phase of the library.
package nonisolated enum DiffractionCrystal: Sendable, Equatable {
    case preset(StandardCrystal)
    case cif(LoadedCrystal)
    case phase(PhaseCrystal)

    package var name: String {
        switch self {
        case .preset(let s): s.name
        case .cif(let c): c.displayName
        case .phase(let p): p.name
        }
    }
    package var structure: CrystalStructure {
        switch self {
        case .preset(let s): s.structure
        case .cif(let c): c.structure
        case .phase(let p): p.structure
        }
    }
    package var sha256: String? {
        if case .cif(let c) = self { return c.sha256 }
        return nil
    }
    /// The library phase's id, when the crystal is one.
    package var phaseID: String? {
        if case .phase(let p) = self { return p.id }
        return nil
    }
    /// The lattice in one line, as the kit holds it: "a 4.0782 Å" for a cubic cell, all six otherwise (#780: every result and
    /// export names the lattice it used). `ascii` writes "A" and "deg", as the CSV headers do.
    /// `locale`: the point (the default) for the exports, the door and the `ascii` file text; the reader's for the Phases list, where
    /// a decimal comma parts the lengths and the angles by semicolons, so "a 3,1355; b 3,1355" never reads as four numbers (#1039).
    package static func latticeText(_ cell: UnitCell, ascii: Bool = false, locale: Locale = UnitDisplay.point) -> String {
        let angstrom = ascii ? "A" : "Å", degree = ascii ? " deg" : "°"
        let mark = ascii ? UnitDisplay.point : locale
        func f(_ x: Double) -> String { UnitDisplay.fixed(x, places: 4, locale: mark) }
        func g(_ x: Double) -> String { UnitDisplay.fixed(x, places: 2, locale: mark) + degree }
        let cubic = abs(cell.a - cell.b) < 1e-6 && abs(cell.b - cell.c) < 1e-6
            && [cell.alphaDeg, cell.betaDeg, cell.gammaDeg].allSatisfy { abs($0 - 90) < 1e-6 }
        if cubic { return "a \(f(cell.a)) \(angstrom)" }
        let comma = mark.decimalSeparator == ","
        let item = comma ? "; " : ", ", group = comma ? " · " : "; "
        return "a \(f(cell.a))\(item)b \(f(cell.b))\(item)c \(f(cell.c)) \(angstrom)\(group)"
            + [cell.alphaDeg, cell.betaDeg, cell.gammaDeg].map(g).joined(separator: item)
    }

    /// The lattice this crystal computes with.
    package var lattice: String { Self.latticeText(structure.cell) }

    /// Where a library phase came from, for the exports: "phase mp-81, fingerprint …"; nil for a standard or a loose CIF.
    package var phaseText: String? {
        if case .phase(let p) = self { return "phase \(p.id), fingerprint \(p.fingerprint)" }
        return nil
    }

    /// What tells two crystals of the same name apart for the simulator's cache: the CIF's hash or the phase's fingerprint.
    package var identity: String {
        switch self {
        case .preset(let s): "preset|\(s.name)"
        case .cif(let c): "cif|\(c.sha256)"
        case .phase(let p): "phase|\(p.id)|\(p.fingerprint)"
        }
    }
}

/// A result of the room that the Output pane records (#1113), as the EBSD rooms record each run: a calibration on a standard's ring,
/// or Index's answer. The app writes the line (`DiffractionEventLine`).
package nonisolated enum DiffractionEvent: Sendable, Equatable {
    /// Calibrate on Ring set the scale: the standard and its family, the fitted ring's radius (px), Δq (Å⁻¹/px), and Δq_fit / Δq_file − 1
    /// in percent when the file has a reciprocal axis.
    case calibrated(standard: String, family: String, radius: Double, deltaQ: Double, versusFilePercent: Double?)
    /// Calibrate on Ring set no scale, in words.
    case calibrationRefused(String)
    /// Index answered (any verdict), with how many solutions the pattern cannot tell apart.
    case indexed(PatternIndexing.Outcome, solutions: Int)
    /// An undo or a redo changed what a running Index or ring fit works from, so it was stopped.
    case indexStopped, ringFitStopped
}

@Observable
package final class DiffractionAnalysis {
    // The facts
    package private(set) var centre: DiffractionCentre?
    package private(set) var crystal: DiffractionCrystal = .preset(StandardCrystals.all[0])
    /// The crystal is the person's choice (a shown phase, a CIF, a standard picked as the specimen, a demo's crystal), not the
    /// calibration standard the room falls back to. Index and the simulated spots of a measured pattern wait for it (#1139): the
    /// standard calibrates, it never names an unknown pattern.
    package private(set) var isCrystalChosen = false
    /// This analysis is a Simulation document's (set once, when its item is made): its standard is no specimen (`awaitsPhase`).
    package var isSimulationDocument = false
    /// The standard a ring is calibrated on, and the index of its family in the list (the nearest few families).
    package private(set) var standard: StandardCrystal = StandardCrystals.all[0]
    package var familyIndex = 0
    package private(set) var kMax: Double = 3
    package var tolerancePercent: Double = 1
    package private(set) var ringCalibration: DiffractionCalibration?
    package private(set) var calibratedFamily: String?
    package var typedDeltaQ: Double?
    package var typedBeamKV: Double?
    package var pitchMM: Double?
    /// A Simulation document's camera length, mm (its Microscope section, #907): R in mm on the detector is λ L |g|.
    package private(set) var cameraLengthMM = DiffractionAnalysis.defaultCameraLengthMM
    package private(set) var rings: [MeasuredRing] = []
    package private(set) var spots: [MeasuredSpot] = []
    /// The ring or spot added last (a click, or a ring fit that landed): the room selects it. Selection itself is view state.
    package private(set) var lastAdded: UUID?
    package private(set) var isFitting = false
    /// Index is running (the toolbar's verb, #783).
    package private(set) var isIndexing = false
    /// Index's last answer for this pattern; nil before the first and after the crystal changed.
    package private(set) var indexOutcome: PatternIndexing.Outcome?
    package private(set) var failure: String?
    /// A CIF the kit refused, in its words.
    package private(set) var cifRefusal: String?
    /// Why the crystal has no list: a CIF refusal, else the kit's refusal to build the kinematic list at this k_max.
    package var crystalFailure: String? { cifRefusal ?? listResult().failure }
    /// The simulated spots of a typed zone axis over the pattern (#782): shown or not, the zone axis, its turn, the labels.
    package var simulation = ZoneAxisOverlay.Settings()
    /// Told of each calibration on a ring and each Index answer that lands (#1113); the app writes it as an Output line.
    @ObservationIgnored package var onEvent: (@MainActor (DiffractionEvent) -> Void)?
    /// What the last undo or redo stopped; the app says so.
    @ObservationIgnored package private(set) var stoppedByUndo: [DiffractionEvent] = []

    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var fitTask: Task<Void, Never>?
    /// The centre each ring was fitted about, by id: Calibrate on Ring takes a ring already fitted only about the centre now (#1114).
    @ObservationIgnored private var ringCentres: [UUID: DiffractionCentre] = [:]
    @ObservationIgnored private var indexTask: Task<Void, Never>?
    @ObservationIgnored private var indexGeneration = 0
    /// The scales Index ran under (a ring's calibration, the typed Δq; the file's axis does not change): its measured |q| over |g|
    /// holds only while they stay (`indexIsStale`).
    private var indexScaleKey: IndexScaleKey?
    /// The spots Index read, by id (`indexSpotsChanged`).
    private var indexedSpots: [UUID] = []
    /// The centre Index measured its spots about (`indexCentreMoved`).
    private var indexCentre: DiffractionCentre?
    /// Index fits the scale within ±3 % (#787); off, it holds the room's scale (|q| over |g| at 1). Read when Index runs.
    package var fitScale = true
    /// Which of Index's solutions the overlay draws (0 the best; `PatternIndexing.solutions`).
    package private(set) var solutionIndex = 0
    /// The overlay's orientation was dragged, turned or flipped by hand since Index or a typed zone axis set it: the header names its
    /// nearest zone axis (`orientationLine`).
    package private(set) var isTurnedByHand = false
    package nonisolated struct IndexScaleKey: Equatable {
        var ring: DiffractionCalibration?
        var typed: Double?
        /// The calibrating ring's ellipse: Index's q of a spot follows it (#1231).
        var ellipse: RingEllipse?
        // Written out: Periphery reads a synthesized == as never reading the fields.
        package static func == (a: IndexScaleKey, b: IndexScaleKey) -> Bool { a.ring == b.ring && a.typed == b.typed && a.ellipse == b.ellipse }
    }
    package nonisolated struct IndexSettings: Equatable {
        var fitScale: Bool
        var tolerancePercent: Double
    }
    private var scaleKey: IndexScaleKey { IndexScaleKey(ring: ringCalibration, typed: typedDeltaQ, ellipse: calibratingEllipse) }
    @ObservationIgnored private var listCache: (key: String, list: KinematicReflectionList?, failure: String?)?
    @ObservationIgnored private var familiesCache: [String: [(name: String, d: Double, family: ReflectionFamily)]] = [:]
    @ObservationIgnored private var readoutCache: (key: ReadoutKey, rows: [DiffractionReadoutRow])?
    @ObservationIgnored private var simulatorCache: (key: String, simulator: SpotPatternSimulator?, failure: String?)?
    @ObservationIgnored private var simulationCache: (key: SimulationKey, result: SimulatedSpots)?
    @ObservationIgnored private var addedCache: (key: String, spots: [PatternIndexing.AddedSpot])?
    /// The beam energy Index's answer was found at (V).
    private var indexVolts: Double?
    /// The settings Index's answer was found with (`indexSettingsChanged`).
    private var indexSettings: IndexSettings?
    @ObservationIgnored private var boundSize: (Int, Int)?
    /// The beam was looked for once on this pattern (`findCentreOnOpen`).
    @ObservationIgnored private var centreSearched = false
    /// The k_max the pattern opened with (`bind`): one still there is not the person's.
    private var openingKMax: Double?
    /// The work of an earlier opening on its way back (`restore(_:on:)`): `work` until it has landed.
    private var restoring: DiffractionSavedWork?
    @ObservationIgnored private var restoreTask: Task<Void, Never>?
    /// The newest search's number: an older one, for an image of another size, ends without a word.
    @ObservationIgnored private var centreSearch = 0
    @ObservationIgnored private var centreTask: Task<Void, Never>?
    /// The search is running: the centre is still the image's middle and may move.
    package private(set) var isFindingCentre = false

    /// The room's Edit > Undo (`DiffractionSetupChange`): every control changes the room through it.
    @ObservationIgnored package private(set) lazy var steps =
        UndoRecorder<DiffractionAnalysis, DiffractionSetupChange>(self, read: { $0.setup }, write: { analysis, setup, _ in analysis.take(setup) })
    /// The window's undo manager for the ring fit and the Index in flight, whose answers land later; nil for one nobody asked for (`restore`).
    @ObservationIgnored private weak var fitUndo: UndoManager?
    /// The ring fit in flight sets the scale from the standard's ring.
    @ObservationIgnored private var isCalibrating = false
    @ObservationIgnored private weak var indexUndo: UndoManager?

    package init() {}

    // MARK: Binding to the image

    /// Sets the starting centre and k_max from the image the first time it is seen (and again for a different size).
    package func bind(_ image: CalibratedImage) {
        guard boundSize?.0 != image.width || boundSize?.1 != image.height else { return }
        boundSize = (image.width, image.height)
        steps.forget()
        centre = .imageCentre(width: image.width, height: image.height)
        centreSearched = false
        centreSearch += 1
        centreTask?.cancel()
        isFindingCentre = false
        dropFitInFlight()
        let dq = fileDeltaQ(image) ?? 0.0125
        setKMax(min(4, max(0.5, (Double(min(image.width, image.height)) / 2 * dq * 10).rounded() / 10)))
        openingKMax = kMax
    }

    /// The image shows other places than before at what may be the same size (a sum or a copy that was turned): the centre and a search
    /// still running are of the picture before. Nothing before the first `bind`.
    package func pictureMoved(to image: CalibratedImage) {
        guard boundSize != nil else { return }
        boundSize = nil
        bind(image)
    }

    // MARK: The work kept with the file (#1378)

    /// What the person did here, nil when it is nothing: the pattern as it opens, whose centre and k_max the room sets itself. The work
    /// still being restored until it has landed.
    package var work: DiffractionSavedWork? {
        if let restoring { return restoring }
        guard !isSimulationDocument else { return nil }
        var work = DiffractionSavedWork()
        if isCrystalChosen { work.crystal = DiffractionSavedWork.Crystal(crystal) }
        work.standard = standard.name
        work.familyIndex = familyIndex
        if let openingKMax, kMax != openingKMax { work.kMax = kMax }
        work.tolerancePercent = tolerancePercent
        work.typedDeltaQ = typedDeltaQ
        work.typedBeamKV = typedBeamKV
        work.pitchMM = pitchMM
        work.rings = rings.map { ring in
            let calibration = ring.isCalibrating ? ringCalibration : nil
            var standard: String?
            if case .ringFit(let name, _) = calibration?.source { standard = name }
            return DiffractionSavedWork.Ring(inner: ring.innerRadius, outer: ring.outerRadius,
                                             centre: (ringCentres[ring.id] ?? centre).map(DiffractionSavedWork.Centre.init),
                                             standard: standard, family: calibration == nil ? nil : calibratedFamily)
        }
        work.spots = spots.map(DiffractionSavedWork.Spot.init)
        work.fitScale = fitScale
        // An answer to other spots, another scale or centre is not made again: Index waits, with what it would read in place.
        work.isIndexed = isIndexing || (indexOutcome != nil && !indexIsStale && !indexCentreMoved && !indexSpotsChanged)
        work.solution = solutionIndex
        work.simulation = DiffractionSavedWork.Simulation(simulation, isTurnedByHand: isTurnedByHand)
        if !work.isIndexed, work.simulation.followsIndex, simulation.indexed != nil { work.simulation.isShown = false }
        // The centre the room found itself is kept only with something measured about it: alone, a later version may find a better one.
        if let kept = centre.map(DiffractionSavedWork.Centre.init), !kept.isTheRoomsOwn || !rings.isEmpty || !spots.isEmpty || work.isIndexed {
            work.centre = kept
        }
        return work == DiffractionSavedWork() ? nil : work
    }

    /// Sets the pattern to the work of an earlier opening. The rings are fitted again in their annuli about the centres they were fitted
    /// about, and Index answers again from the spots it had: both take well under a second and give this version's numbers. The
    /// returned task ends when they have landed; anything the person changes meanwhile is replaced.
    @discardableResult
    package func restore(_ work: DiffractionSavedWork, on image: CalibratedImage) -> Task<Void, Never> {
        bind(image)
        if work.centre != nil { centreSearched = true }
        stop()
        restoring = work
        restoreTask?.cancel()
        let volts = image.voltage.flatMap { $0 > 0 ? $0 : nil } ?? work.typedBeamKV.flatMap { $0 > 0 ? $0 * 1000 : nil }
        let families = work.rings.map { ring in
            ring.standard.flatMap(StandardCrystals.named).flatMap { standard in standardFamilies(of: standard).first { $0.name == ring.family }?.family }
        }
        let task = Task { [weak self] in
            let fits: [(ring: MeasuredRing, calibration: DiffractionCalibration?)] = await offMainActor {
                guard !work.rings.isEmpty else { return [] }
                let pattern = DiffractionCompute.pattern(of: image)
                return zip(work.rings, families).map { Self.refitted($0, family: $1, pattern: pattern, volts: volts, pitch: work.pitchMM) }
            }
            guard let self, !Task.isCancelled else { return }
            set(work, fits: fits)
            if work.isIndexed { await index(image: image)?.value }
            guard !Task.isCancelled else { return }
            if work.isIndexed, solutions.indices.contains(work.solution), work.solution != solutionIndex { selectSolution(work.solution) }
            // The overlay as it was left: at Index's orientation, at one turned by hand, or at the zone axis typed since.
            if let orientation = work.simulation.orientation {
                turnByHand(to: orientation)
            } else if !work.simulation.followsIndex {
                setZoneAxis(work.simulation.axis)
                setTurn(degrees: work.simulation.turnDegrees)
            }
            simulation.isShown = work.simulation.isShown
            restoring = nil
        }
        restoreTask = task
        return task
    }

    /// The room as the pattern opened: nothing chosen, typed, fitted or found, and the beam looked for again.
    package func startOver(on image: CalibratedImage?) {
        restoreTask?.cancel(); restoreTask = nil
        restoring = nil
        stop()
        steps.forget()
        setStandard(StandardCrystals.all[0])
        clearCrystal()
        dropIndex()
        rings = []; ringCentres = [:]; ringCalibration = nil; calibratedFamily = nil
        spots = []; lastAdded = nil; failure = nil
        tolerancePercent = 1
        typedDeltaQ = nil; typedBeamKV = nil; pitchMM = nil
        fitScale = true
        simulation = ZoneAxisOverlay.Settings()
        boundSize = nil
        centre = nil
        if let image { bind(image); findCentreOnOpen(image) }
    }

    /// The Databar switch has changed the picture's height, by `rows` at its top: the centre, the rings and the spots stay on their pixels, and
    /// what was fitted stays as it was measured (a new fit could read the databar's rows). Without any of them the room starts anew on `image`.
    package func pictureChanged(to image: CalibratedImage, shiftedBy rows: Int) {
        guard boundSize != nil else { return }
        let rows = Double(rows)
        // Work still on its way back is about the picture before.
        if let restoring {
            restore(restoring.shifted(byRows: rows), on: image)
            return
        }
        let held = centre, isTheRoomsOwn = held.map { DiffractionSavedWork.Centre($0).isTheRoomsOwn } ?? true
        let chosenKMax = kMax == openingKMax ? nil : kMax, indexHolds = !indexIsStale
        bind(image)
        if let chosenKMax { setKMax(chosenKMax) }
        guard let held, !isTheRoomsOwn || !rings.isEmpty || !spots.isEmpty else { return }
        func moved(_ centre: DiffractionCentre) -> DiffractionCentre {
            DiffractionCentre(row: centre.row + rows, column: centre.column, source: centre.source)
        }
        centre = moved(held)
        centreSearched = true
        ringCentres = ringCentres.mapValues(moved)
        rings = rings.map { $0.shifted(byRows: rows) }
        spots = spots.map { $0.shifted(byRows: rows) }
        // Index's answer was measured about the same pixels: it holds as it did before.
        indexCentre = indexCentre.map(moved)
        if indexHolds, indexOutcome != nil { indexScaleKey = scaleKey }
    }

    /// Everything of `work` but Index's answer.
    private func set(_ work: DiffractionSavedWork, fits: [(ring: MeasuredRing, calibration: DiffractionCalibration?)]) {
        steps.forget()
        if let centre = work.centre?.centre { self.centre = centre }
        // The crystal first: a standard chosen as the specimen becomes the calibration's too, which may have been changed since.
        if let crystal = work.crystal?.crystal { setCrystal(crystal) } else { clearCrystal() }
        if let standard = StandardCrystals.named(work.standard) { setStandard(standard) }
        familyIndex = work.familyIndex
        if let kMax = work.kMax { setKMax(kMax) }
        setTolerance(percent: work.tolerancePercent)
        typedDeltaQ = work.typedDeltaQ
        typedBeamKV = work.typedBeamKV
        pitchMM = work.pitchMM
        fitScale = work.fitScale
        rings = fits.map(\.ring)
        ringCentres = [:]
        for (fit, saved) in zip(fits, work.rings) { ringCentres[fit.ring.id] = saved.centre?.centre }
        ringCalibration = fits.compactMap(\.calibration).first
        calibratedFamily = ringCalibration == nil ? nil : work.rings.compactMap(\.family).first
        spots = work.spots.map(\.spot)
        lastAdded = nil
        failure = nil
        setZoneAxis(work.simulation.axis)
        setTurn(degrees: work.simulation.turnDegrees)
        setExcitationError(work.simulation.excitationError)
        simulation.labelMode = HKLLabelMode(rawValue: work.simulation.labelMode) ?? .strongest
        simulation.doubleDiffraction = work.simulation.doubleDiffraction
    }

    /// A saved ring fitted again, with the scale it gives when it set one.
    private nonisolated static func refitted(_ saved: DiffractionSavedWork.Ring, family: ReflectionFamily?, pattern: DiffractoGeometry.DiffractionPattern,
                                             volts: Double?, pitch: Double?) -> (ring: MeasuredRing, calibration: DiffractionCalibration?) {
        guard let centre = saved.centre?.centre else {
            return (MeasuredRing(innerRadius: saved.inner, outerRadius: saved.outer, fit: nil, refusal: "no ring was fitted", isCalibrating: false), nil)
        }
        let result = DiffractionCompute.fitRing(pattern: pattern, centre: centre, inner: saved.inner, outer: saved.outer, isCancelled: { false })
        var refusal = result.refusal
        var scale: DiffractionCalibration?
        if let family, let standard = saved.standard, let fit = result.fit, refusal == nil {
            let answer = ringScale(of: fit, family: family, standard: standard, volts: volts, pitch: pitch)
            scale = answer.calibration
            refusal = answer.refusal
        }
        return (MeasuredRing(innerRadius: saved.inner, outerRadius: saved.outer, fit: result.fit, refusal: refusal, isCalibrating: scale != nil), scale)
    }

    package func fileDeltaQ(_ image: CalibratedImage) -> Double? { DiffractionCalibration.fileDeltaQ(image.x) }

    // MARK: Calibration

    /// The scale in use: a ring fit on a standard, else the file's reciprocal axis, else a typed Δq; nil with none.
    package func calibration(for image: CalibratedImage) -> DiffractionCalibration? {
        if let ringCalibration { return ringCalibration }
        if let dq = fileDeltaQ(image) { return DiffractionCalibration(source: .fileAxis, deltaQ: dq, ring: nil) }
        if let dq = typedDeltaQ, dq > 0 { return DiffractionCalibration(source: .typed, deltaQ: dq, ring: nil) }
        return nil
    }

    /// Δq_fit / Δq_file − 1 in percent, when both exist.
    package func fitVersusFilePercent(for image: CalibratedImage) -> Double? {
        guard let ring = ringCalibration, let file = fileDeltaQ(image) else { return nil }
        let v = RingScale.fitVersusFile(fitDeltaQ: ring.deltaQ, fileDeltaQ: file)
        return v.isFinite ? 100 * v : nil
    }

    /// The beam energy in volts: the file's, else the typed kV.
    package func volts(for image: CalibratedImage) -> Double? {
        if let v = image.voltage, v > 0 { return v }
        if let kv = typedBeamKV, kv > 0 { return kv * 1000 }
        return nil
    }

    package var ringCalibrationExists: Bool { ringCalibration != nil }

    package func clearCalibration() { ringCalibration = nil; calibratedFamily = nil }

    // MARK: Centre

    /// The pattern's first step, taken once when it opens (#1350): the centre moves from the image's middle to the beam the kit finds,
    /// and stays where the kit refuses (a beam stop). A centre typed or taken from a ring since, and work already done about the image's
    /// centre (a ring, a spot, a fit or Index running or answered), keep the centre they have.
    @discardableResult
    package func findCentreOnOpen(_ image: CalibratedImage) -> Task<Void, Never>? {
        guard !centreSearched, canTakeFoundCentre else { return nil }
        centreSearched = true
        isFindingCentre = true
        let start = centre, search = centreSearch
        let given = CubeHandoff(image)
        let task = Task { [weak self] in
            // The image's pixels are let go before the search itself, which reads its own small pattern (#1477).
            let found: DiffractionCentre? = await offMainActor {
                guard !Task.isCancelled, let beam = given.take().map({ DiffractionCompute.BeamSearch($0) }), !Task.isCancelled else { return nil }
                return beam.centre()
            }
            guard let self, !Task.isCancelled, search == centreSearch else { return }
            isFindingCentre = false
            guard let found, centre == start, canTakeFoundCentre else { return }
            centre = found
        }
        centreTask = task
        return task
    }

    private var canTakeFoundCentre: Bool {
        centre?.source == .fileCentre && !isFitting && !isIndexing && rings.isEmpty && spots.isEmpty && indexOutcome == nil
    }

    /// Back to the image's middle, from a centre found, typed or taken from a ring.
    package func useImageCentre() {
        guard let boundSize else { return }
        centre = .imageCentre(width: boundSize.0, height: boundSize.1)
        dropFitInFlight()
    }

    package func setCentre(row: Double, column: Double) {
        guard row.isFinite, column.isFinite else { return }
        centre = DiffractionCentre(row: row, column: column, source: .typed)
        dropFitInFlight()
    }

    /// Takes the fitted ring's centre as the pattern's (offered, never applied by itself).
    package func useCentre(ofRing id: UUID) {
        guard let fit = rings.first(where: { $0.id == id })?.fit?.fit else { return }
        centre = DiffractionCentre(row: fit.centerQX, column: fit.centerQY, source: .ring)
        dropFitInFlight()
    }

    /// A ring fit measures its radius about the centre it started with: once the centre moves its answer is about the wrong point, so
    /// it must not land and set the scale (macEM#610). The fit is cancelled and its generation retired.
    private func dropFitInFlight() {
        guard isFitting || isIndexing else { return }
        stop()
    }

    // MARK: Crystal

    /// The person's crystal: Index and the simulated spots use it.
    package func setCrystal(_ new: DiffractionCrystal) {
        if new != crystal || !isCrystalChosen { dropIndex() }
        crystal = new
        isCrystalChosen = true
        cifRefusal = nil
        if case .preset(let s) = new { standard = s }
    }

    /// No crystal chosen: the room falls back to its calibration standard, which only calibrates.
    package func clearCrystal() {
        if isCrystalChosen || crystal != .preset(standard) { dropIndex() }
        crystal = .preset(standard)
        isCrystalChosen = false
        cifRefusal = nil
    }

    /// The standard a ring is calibrated on. It replaces the crystal only while none is chosen (the fallback): a specimen the person
    /// chose, a preset too, stays with its Index result until they change it (#1229).
    package func setStandard(_ new: StandardCrystal) {
        standard = new
        familyIndex = 0
        if !isCrystalChosen, case .preset = crystal, crystal != .preset(new) { dropIndex(); crystal = .preset(new) }
    }

    /// Why Index and the simulated spots wait for a phase on a measured pattern; nil once the person chose the crystal. A Simulation
    /// document has its own empty state (`awaitsPhase`).
    package var phaseBlocker: String? {
        guard !isSimulationDocument, !isCrystalChosen else { return nil }
        return "Show the specimen's phase under Phases (Add Phase… opens a CIF or the Materials Project): the standard \(standard.name) only calibrates"
    }

    package func crystalRefused(_ words: String?) { cifRefusal = words }

    /// Another crystal: Index's answer and orientation were the old crystal's.
    private func dropIndex() {
        stopIndex()
        indexOutcome = nil
        simulation.indexed = nil
        simulation.scale = 1
        solutionIndex = 0
        isTurnedByHand = false
    }

    /// k_max in Å⁻¹, kept in the kit's range.
    package func setKMax(_ value: Double) {
        guard value.isFinite else { return }
        kMax = min(max(value, 0.2), 4)
    }

    package func setTolerance(percent: Double) {
        guard percent.isFinite else { return }
        tolerancePercent = max(percent, 0.01)
    }

    /// The kinematic list of the crystal at the current k_max and why there is none. Cached by crystal and k_max; it writes no observed state, so a
    /// view body may call it (the build runs on the first call after the crystal or k_max changed).
    private func listResult() -> (list: KinematicReflectionList?, failure: String?) {
        let key = "\(crystal.identity)|\(kMax)"
        if let listCache, listCache.key == key { return (listCache.list, listCache.failure) }
        let built: (list: KinematicReflectionList?, failure: String?)
        do { built = (try DiffractionCompute.list(of: crystal.structure, kMax: kMax), nil) }
        catch { built = (nil, error.localizedDescription) }
        listCache = (key, built.list, built.failure)
        return built
    }

    package func list() -> KinematicReflectionList? { listResult().list }

    /// The standard's first families (the ones a ring is picked from): name, d. Cached by standard and k_max.
    package func standardFamilies(of other: StandardCrystal? = nil) -> [(name: String, d: Double, family: ReflectionFamily)] {
        let standard = other ?? self.standard
        let reach = max(kMax, 2.5)
        let key = "\(standard.name)|\(reach)"
        if let hit = familiesCache[key] { return hit }
        guard let list = try? DiffractionCompute.list(of: standard.structure, kMax: reach) else { return [] }
        let families = list.families.prefix(6).map { (name: DiffractionCompute.familyName($0.family), d: $0.family.d, family: $0.family) }
        familiesCache[key] = families
        return families
    }

    // MARK: Rings

    /// Fits the ring in the annulus; with `calibrate`, also calibrates against that family of the standard. Newest wins. To calibrate,
    /// a ring already fitted in this very annulus about this centre is taken as it is (#1114): no second fit and no second row, and nil
    /// is returned, as nothing runs.
    @discardableResult
    package func fitRing(image: CalibratedImage, inner: Double, outer: Double, calibrateOn family: ReflectionFamily? = nil,
                         undoManager: UndoManager? = nil) -> Task<Void, Never>? {
        guard let centre, inner.isFinite, outer.isFinite, outer > inner, inner > 0 else { return nil }
        let volts = volts(for: image), pitch = pitchMM, fileQ = fileDeltaQ(image)
        let standardName = standard.name
        if let family, let fitted = fittedRing(inner: inner, outer: outer, centre: centre), let fit = fitted.fit {
            stopFit()
            failure = nil
            let answer = Self.ringScale(of: fit, family: family, standard: standardName, volts: volts, pitch: pitch)
            if let scale = answer.calibration {
                steps.perform(.calibrateOnRing, in: undoManager) { $0.take(scale, family: family, fromRing: fitted.id) }
            }
            if let refusal = answer.refusal { failure = refusal }
            onEvent?(calibrationEvent(standard: standardName, refusal: answer.refusal, fileDeltaQ: fileQ))
            return nil
        }
        generation += 1
        let gen = generation
        fitTask?.cancel()
        failure = nil
        isFitting = true
        isCalibrating = family != nil
        fitUndo = undoManager
        let task = Task.detached(priority: .userInitiated) { [weak self] in
            // A uint8 or uint16 image's Float32 copy is made here, off the main actor (#928).
            let pattern = DiffractionCompute.pattern(of: image)
            let result = DiffractionCompute.fitRing(pattern: pattern, centre: centre, inner: inner, outer: outer, isCancelled: { Task.isCancelled })
            if Task.isCancelled { return }
            await self?.landRing(result, inner: inner, outer: outer, centre: centre, family: family, standard: standardName, volts: volts,
                                 pitch: pitch, fileDeltaQ: fileQ, generation: gen)
        }
        fitTask = task
        return task
    }

    private func landRing(_ result: (fit: RingRadiusFit?, refusal: String?), inner: Double, outer: Double, centre: DiffractionCentre,
                          family: ReflectionFamily?, standard name: String, volts: Double?, pitch: Double?, fileDeltaQ: Double?,
                          generation gen: Int) {
        guard gen == generation else { return }
        isFitting = false
        var refusal = result.refusal
        var scale: DiffractionCalibration?
        if let family, let fit = result.fit, refusal == nil {
            let answer = Self.ringScale(of: fit, family: family, standard: name, volts: volts, pitch: pitch)
            scale = answer.calibration
            refusal = answer.refusal
        } else if family != nil, refusal == nil, result.fit == nil {
            refusal = "no ring was fitted"
        }
        let ring = MeasuredRing(innerRadius: inner, outerRadius: outer, fit: result.fit, refusal: refusal, isCalibrating: false)
        ringCentres[ring.id] = centre
        steps.perform(scale == nil ? .fitRing : .calibrateOnRing, in: fitUndo) { analysis in
            analysis.rings.append(ring)
            if let family, let scale { analysis.take(scale, family: family, fromRing: ring.id) }
        }
        lastAdded = ring.id
        if let refusal { failure = refusal }
        if family != nil { onEvent?(calibrationEvent(standard: name, refusal: refusal, fileDeltaQ: fileDeltaQ)) }
    }

    /// The ring fitted last in exactly this annulus about this centre, usable and refusing nothing (#1114); nil when there is none.
    private func fittedRing(inner: Double, outer: Double, centre: DiffractionCentre) -> MeasuredRing? {
        rings.last { ring in
            ring.innerRadius == inner && ring.outerRadius == outer && ring.refusal == nil && ring.fit?.isUsable == true
                && ringCentres[ring.id] == centre
        }
    }

    /// The scale a fitted ring gives against the spacing of `family` of the standard `name`, by the kit, or why it gives none.
    private nonisolated static func ringScale(of fit: RingRadiusFit, family: ReflectionFamily, standard name: String, volts: Double?,
                                              pitch: Double?) -> (calibration: DiffractionCalibration?, refusal: String?) {
        do {
            let calibrated = try DiffractionCompute.calibrate(fit, d: family.d, volts: volts, pitchMM: pitch)
            guard let ring = calibrated.calibration else {
                return (nil, calibrated.refusals.first?.reason ?? "the ring could not calibrate the scale")
            }
            return (DiffractionCalibration(source: .ringFit(standard: name, family: DiffractionCompute.familyName(family)), deltaQ: ring.deltaQ,
                                           ring: ring), nil)
        } catch {
            return (nil, error.localizedDescription)
        }
    }

    /// The scale a ring set: the room's calibration, and that ring alone marked as the one that set it.
    private func take(_ calibration: DiffractionCalibration, family: ReflectionFamily, fromRing id: UUID) {
        ringCalibration = calibration
        calibratedFamily = DiffractionCompute.familyName(family)
        for i in rings.indices { rings[i].isCalibrating = rings[i].id == id }
    }

    /// What a Calibrate on Ring that landed tells the Output pane (#1113): the scale it set, else why it set none.
    private func calibrationEvent(standard name: String, refusal: String?, fileDeltaQ: Double?) -> DiffractionEvent {
        guard refusal == nil, let calibration = ringCalibration, let ring = calibration.ring, let family = calibratedFamily else {
            return .calibrationRefused(refusal ?? "the ring could not calibrate the scale")
        }
        let versus = fileDeltaQ.map { 100 * RingScale.fitVersusFile(fitDeltaQ: calibration.deltaQ, fileDeltaQ: $0) }
        return .calibrated(standard: name, family: family, radius: ring.radius, deltaQ: calibration.deltaQ,
                           versusFilePercent: versus.flatMap { $0.isFinite ? $0 : nil })
    }

    /// Stop (⌘.): the ring fit and Index in flight.
    package func stop() {
        stopFit()
        stopIndex()
    }

    /// The file closed: the search for the beam and the return of saved work end at their next stage and land nowhere, so its pixels go with
    /// it (#1477). A ring fit and Index ended before (`OpenItem.forgetDiffractionSteps`).
    package func close() {
        restoreTask?.cancel()
        centreTask?.cancel()
        isFindingCentre = false
    }

    private func stopIndex() {
        indexTask?.cancel(); indexTask = nil
        indexGeneration += 1
        isIndexing = false
    }

    /// The ring fit in flight only (a removal or its undo: its ring would land on marks it was not asked for).
    private func stopFit() {
        fitTask?.cancel(); fitTask = nil
        generation += 1
        isFitting = false
    }

    // MARK: Index

    /// Why Index cannot run on this image now, in words; nil when it can.
    package func indexBlocker(image: CalibratedImage) -> String? {
        if centre == nil { return "Index needs the pattern's centre" }
        if calibration(for: image) == nil { return "Index needs a scale: calibrate on a standard's ring, or type Δq" }
        if volts(for: image) == nil { return "Index needs the beam energy: type it under Calibration" }
        if let why = phaseBlocker { return why }
        if let why = crystalFailure { return why }
        return nil
    }

    /// Index (#783), off the main actor: with no spot marked, the kit finds the spots and they become ordinary marks (#784), which
    /// the user can remove or add to before Index runs again; with spots marked, Index reads those. Found spots carry the kit's
    /// intensities and give the crystal's full orientation; a clicked spot among them gives the zone axis and the turn only
    /// (`PatternIndexing.index(marks:)`). The answer lands in `indexOutcome`, and a found orientation becomes the simulated spots'
    /// (`simulation.indexed`, drawn at its fitted scale). A newer Index, Stop, a centre move, or a scale or spot changed while it
    /// runs drops the answer of the one in flight. A centre nobody chose (the image's middle, the beam found on opening) with no ring
    /// fitted about it is refined on opposite spots found (#1377) where that explains more, and lands with the answer; a typed one or a ring's is never moved.
    @discardableResult
    package func index(image: CalibratedImage, undoManager: UndoManager? = nil) -> Task<Void, Never>? {
        guard indexBlocker(image: image) == nil, let centre, let calibration = calibration(for: image), let volts = volts(for: image)
        else { return nil }
        indexTask?.cancel()
        indexGeneration += 1
        let gen = indexGeneration
        isIndexing = true
        indexUndo = undoManager
        failure = nil
        let started = scaleKey, startedSpots = spots, with = IndexSettings(fitScale: fitScale, tolerancePercent: tolerancePercent)
        let marked = spots.compactMap { s in
            s.row.flatMap { r in s.column.map { c in PatternIndexing.Mark(id: s.id, row: r, column: c, intensity: s.intensity) } }
        }
        let structure = crystal.structure, phase = crystal.name
        let fit = fitScale
        let settings = PatternIndexing.solverSettings(fitScale: fit, tolerancePercent: tolerancePercent, deltaQ: calibration.deltaQ)
        let key = "\(crystal.identity)|\(volts)|tolerance \(settings.tolerance)|floor \(settings.floor)" + (fit ? "" : "|fixed scale")
        let shortest = list()?.families.first.map { 1 / $0.family.d } ?? 0.2
        let ellipse = calibratingEllipse
        let refines = (centre.source == .fileCentre || centre.source == .beam) && rings.isEmpty
        let task = Task.detached(priority: .userInitiated) { [weak self] in
            // Quality bar: Index answers for one 2048² pattern within 2 s on the reference Mac (#797, docs/performance.md).
            let interval = Signposts.begin("diffraction.index"); defer { Signposts.end(interval) }
            let outcome: PatternIndexing.Outcome
            var found: [PatternIndexing.Mark]?
            var ranAt = centre
            do {
                var marks = marked
                if marks.isEmpty {
                    // A uint8 or uint16 image's Float32 copy is made here, off the main actor (#928).
                    let pattern = DiffractionCompute.pattern(of: image)
                    let located = try PatternIndexing.findSpots(pattern: pattern, centre: centre, shortestG: shortest, calibration: calibration)
                    marks = located.map { PatternIndexing.Mark(id: UUID(), row: $0.row, column: $0.column, intensity: $0.intensity) }
                    found = marks
                }
                if Task.isCancelled { return }
                let indexer = try PatternIndexerCache.shared.indexer(key: key) {
                    try PatternOrientation(structure: structure, volts: volts, kMax: PatternIndexing.reach,
                                           solverSettings: settings)
                }
                if Task.isCancelled { return }
                if refines, found != nil {
                    (outcome, ranAt) = PatternIndexing.indexRefining(marks: marks, centre: centre, calibration: calibration, indexer: indexer,
                                                                     phase: phase, ellipse: ellipse)
                } else {
                    outcome = PatternIndexing.index(marks: marks, centre: centre, calibration: calibration, indexer: indexer, phase: phase,
                                                    ellipse: ellipse)
                }
            } catch {
                let words = String(describing: error)
                outcome = PatternIndexing.Outcome(phase: phase, verdict: .notFound(words), spots: [], explained: 0, indexed: 0,
                                                  orientation: nil, alternatives: [], zoneAxis: nil, zoneAxisAngle: nil, scale: nil,
                                                  misfitPercent: nil)
            }
            if Task.isCancelled { return }
            let landed = ranAt
            await self?.landIndex(outcome, found: found, generation: gen, scale: started, spots: startedSpots, volts: volts, settings: with, centre: landed)
        }
        indexTask = task
        return task
    }

    private func landIndex(_ outcome: PatternIndexing.Outcome, found: [PatternIndexing.Mark]?, generation gen: Int, scale started: IndexScaleKey,
                           spots startedSpots: [MeasuredSpot], volts: Double, settings: IndexSettings, centre ranAt: DiffractionCentre) {
        guard gen == indexGeneration else { return }
        isIndexing = false
        indexTask = nil
        // The scale or the spots changed while Index ran (a ring fit landed, Δq typed, a spot clicked or removed): its answer was
        // measured under the old ones.
        guard started == scaleKey, startedSpots == spots else { return }
        steps.perform(.index, in: indexUndo) { $0.takeIndex(outcome, found: found, scale: started, volts: volts, settings: settings, centre: ranAt) }
        onEvent?(.indexed(outcome, solutions: solutions.count))
    }

    /// Index's answer, with the spots it found and the centre it refined.
    private func takeIndex(_ outcome: PatternIndexing.Outcome, found: [PatternIndexing.Mark]?, scale started: IndexScaleKey, volts: Double,
                           settings: IndexSettings, centre ranAt: DiffractionCentre) {
        if let found {
            // The found spots become ordinary marks, each at the kit's centre, with its intensity.
            spots = found.map { MeasuredSpot(id: $0.id, clickRow: $0.row, clickColumn: $0.column, row: $0.row, column: $0.column, radius: nil,
                                             refusal: nil, intensity: $0.intensity) }
        }
        // Every way to move the centre stops Index, so the centre now is the one it started about: a refined one replaces it. Not under a
        // ring fitted, or being fitted, meanwhile: its radius is about the old centre, and the header says the answer's was another.
        if rings.isEmpty, !isFitting { centre = ranAt }
        indexOutcome = outcome
        indexVolts = volts
        indexSettings = settings
        indexScaleKey = started
        indexedSpots = spots.map(\.id)
        indexCentre = ranAt
        solutionIndex = 0
        guard let orientation = outcome.orientation else { return }
        isTurnedByHand = false
        simulation.indexed = orientation
        simulation.scale = outcome.scale ?? 1
        if let uvw = outcome.zoneAxis { simulation.zoneAxis = uvw }
        simulation.isShown = true
    }

    /// The scale changed since Index answered: its fitted |q| over |g|, its misfit and its verdict were measured under the old
    /// one. The overlay draws its orientation at |g| until Index runs again; the header says so.
    package var indexIsStale: Bool { indexOutcome != nil && indexScaleKey != scaleKey }

    /// Fit scale, the tolerance or the beam energy is another one than Index's answer was found with.
    package func indexSettingsChanged(image: CalibratedImage) -> Bool {
        indexOutcome != nil && (indexSettings != IndexSettings(fitScale: fitScale, tolerancePercent: tolerancePercent) || indexVolts != volts(for: image))
    }

    /// A spot was removed or added since Index answered (#784): its answer was the old spots'. The header says so; the overlay keeps
    /// the orientation until Index runs again.
    package var indexSpotsChanged: Bool { indexOutcome != nil && indexedSpots != spots.map(\.id) }

    /// The Spots table's rows (#785): Index's spots still marked, numbered as the readout numbers them, R in mm with the camera's
    /// pixel pitch; [] before an answer.
    package var indexSpotRows: [PatternIndexing.SpotRow] {
        guard let outcome = indexOutcome else { return [] }
        let numbers = Dictionary(uniqueKeysWithValues: spots.enumerated().map { ($1.id, $0 + 1) })
        return PatternIndexing.rows(outcome, numbers: numbers, added: addedSpots(outcome), cell: crystal.structure.cell,
                                    pitchMM: pitchMM)
    }

    /// The spots double diffraction adds at Index's best orientation, with Double diffraction on (#786): the Spots table names a
    /// spot Index left unexplained that sits on one. Kept while the crystal, the beam, σ and the orientation stay.
    private func addedSpots(_ outcome: PatternIndexing.Outcome) -> [PatternIndexing.AddedSpot] {
        guard simulation.doubleDiffraction, let orientation = outcome.orientation, let volts = indexVolts else { return [] }
        let key = "\(crystal.name)|\(crystal.sha256 ?? "")|\(volts)|\(simulation.excitationError)|\(orientation.orixQuaternion)"
        if let addedCache, addedCache.key == key { return addedCache.spots }
        let added = (try? PatternIndexing.addedSpots(structure: crystal.structure, orientation: orientation, volts: volts,
                                                     sigma: simulation.excitationError)) ?? []
        addedCache = (key, added)
        return added
    }

    /// The Spots CSV (#785): the table's columns, its rows by number, under the file and Index's line.
    package func spotsExportText(image: CalibratedImage) -> String {
        PatternIndexing.csv(rows: indexSpotRows, fileName: image.fileName, line: indexLine ?? "",
                            centre: indexOutcome == nil ? nil : indexCentre.map { (row: $0.row, column: $0.column) })
    }

    // MARK: A Simulation document (#907)

    /// The camera length a Simulation document starts at, mm: the middle of a TEM's selected-area range (about 100 to 2 000 mm).
    package static let defaultCameraLengthMM = 500.0
    /// The camera lengths the Microscope section takes, mm.
    package static let cameraLengthRangeMM = 1.0 ... 100_000.0

    /// Sets the camera length; a value that is not finite or outside `cameraLengthRangeMM` changes nothing. Returns whether it was kept.
    @discardableResult
    package func setCameraLength(mm: Double?) -> Bool {
        guard let mm, mm.isFinite, Self.cameraLengthRangeMM.contains(mm) else { return false }
        cameraLengthMM = mm
        return true
    }

    /// A Simulation document's Spots table (#907): the simulated spots drawn, strongest first, with R in mm at the camera length;
    /// [] while the spots are off or cannot be drawn. With `dynamical` (#1157) the rows are its beams, as the room draws them.
    package func simulatedSpotRows(image: CalibratedImage, dynamical: DynamicalBeams? = nil) -> [PatternIndexing.SpotRow] {
        guard case .success(let drawn) = simulatedSpots(image: image, dynamical: dynamical), let centre, let calibration = calibration(for: image),
              let volts = volts(for: image) else { return [] }
        return PatternIndexing.simulatedRows(drawn, centreRow: centre.row, centreColumn: centre.column, deltaQ: calibration.deltaQ,
                                             volts: volts, cameraLengthMM: cameraLengthMM, phase: crystal.name, cell: crystal.structure.cell)
    }

    /// A Simulation document's Spots CSV: the table's columns and rows under the file and the settings they were simulated at:
    /// turned by hand, how far off which axis; with `dynamical`, its beams with their intensities and how they were computed.
    package func simulatedSpotsExportText(image: CalibratedImage, dynamical: DynamicalBeams? = nil) -> String {
        // A file's numbers are written locale-free (`%g`), whatever the reader's decimal mark.
        func g(_ v: Double) -> String { String(format: "%.6g", v) }
        let kV = volts(for: image).map { "\(g($0 / 1000)) kV" } ?? "no beam energy"
        let typed = "\(crystal.name) \(ZoneAxisText.text(simulation.zoneAxis)), turn \(g(simulation.inPlaneDegrees))°"
        let near = isTurnedByHand ? drawnOrientation?.nearestZoneAxis(cell: crystal.structure.cell) : nil
        let place = near.map { PatternIndexing.place(phase: crystal.name, zoneAxis: $0.uvw, angle: $0.angle, locale: UnitDisplay.point) + " · set by hand" } ?? typed
        let line = "\(place), \(kV), L \(g(cameraLengthMM)) mm" + (dynamical.map { " · \($0.methodLine(locale: UnitDisplay.point))" } ?? "")
        let rows = simulatedSpotRows(image: image, dynamical: dynamical).map { $0.withDynamical(dynamical) }
        return PatternIndexing.csv(rows: rows, fileName: image.fileName, line: line, lineName: "simulation", isDynamical: dynamical != nil)
    }

    /// The centre moved since Index answered (#1205): each spot's q, d, hkl and misfit were measured about the old one. The header
    /// says so; the answer stays on screen until Index runs again, as after a scale change.
    package var indexCentreMoved: Bool {
        guard indexOutcome != nil, let ranAt = indexCentre, let centre else { return false }
        return ranAt.row != centre.row || ranAt.column != centre.column
    }

    /// The line for Index's answer, with what changed since: a scale (a ring calibrated, Δq typed), the centre or the spots. The CSV and the
    /// door read it with a decimal point (#1039).
    package var indexLine: String? { indexHeaderLine(locale: UnitDisplay.point) }

    /// `indexLine` with its numbers in `locale`; nil before Index answered.
    package func indexHeaderLine(locale: Locale) -> String? {
        guard let outcome = indexOutcome else { return nil }
        return PatternIndexing.header(outcome, locale: locale) + solutionText + indexChangedSince
    }

    /// Which solution is shown, " · solution 2 of 3"; empty for the only one.
    private var solutionText: String { solutions.count > 1 ? " · solution \(solutionIndex + 1) of \(solutions.count)" : "" }

    /// What changed since Index answered, each as " · … : Index again"; empty when its answer still fits the pattern.
    private var indexChangedSince: String {
        (indexIsStale ? " · the scale changed since: Index again" : "") + (indexCentreMoved ? " · the centre changed since: Index again" : "")
            + (indexSpotsChanged ? " · the spots changed since: Index again" : "")
    }

    /// The zone axis typed: the simulated spots are this zone axis's, no longer Index's orientation.
    package func setZoneAxis(_ uvw: SIMD3<Int>) {
        simulation.zoneAxis = uvw
        simulation.indexed = nil
        simulation.scale = 1
        isTurnedByHand = false
    }

    // MARK: Solutions, Flip and turning by hand (#787)

    /// Index's solutions the Index section steps through: the best, then those the pattern cannot tell from it (at most five).
    package var solutions: [CrystalOrientation] { indexOutcome.map(PatternIndexing.solutions) ?? [] }

    /// Draws Index's solution `index` (0 the best) at Index's fitted scale; out of range does nothing.
    package func selectSolution(_ index: Int) {
        let all = solutions
        guard all.indices.contains(index) else { return }
        solutionIndex = index
        isTurnedByHand = false
        simulation.indexed = all[index]
        simulation.scale = indexOutcome?.scale ?? 1
        if let near = all[index].nearestZoneAxis(cell: crystal.structure.cell) { simulation.zoneAxis = near.uvw }
        simulation.isShown = true
    }

    /// The Tilt tool's keyboard twin and the door's tilt (#787): the drawn orientation tilted as a drag of `down` degrees down the
    /// rows and `across` degrees along the columns would tilt it (`ZoneAxisOverlay.tilted`). False, changing nothing, with nothing drawn.
    @discardableResult
    package func tilt(down: Double, across: Double) -> Bool {
        guard let base = drawnOrientation else { return false }
        turnByHand(to: ZoneAxisOverlay.tilted(base, drag: SIMD2(down, across) / ZoneAxisOverlay.degreesPerPoint))
        return true
    }

    /// Index's orientation as the pattern shows it now (#1228): the solution stepped to, flipped or turned by hand, else Index's
    /// first. The tilt plan, the tilt-axis calibration and the variants read this one, so they follow the solution on screen. nil
    /// before Index found an orientation.
    package var indexedOrientation: CrystalOrientation? {
        guard let first = indexOutcome?.orientation else { return nil }
        return simulation.indexed ?? first
    }

    /// The orientation the overlay draws now: Index's (or a solution, or a hand-turned one), else the typed zone axis and turn.
    package var drawnOrientation: CrystalOrientation? { try? simulation.orientation(cell: crystal.structure.cell) }

    /// The overlay drawn at `orientation`, set by hand (a drag, ⌥ drag or Flip): the scale stays, the zone axis field shows the nearest.
    package func turnByHand(to orientation: CrystalOrientation) {
        simulation.indexed = orientation
        isTurnedByHand = true
        if let near = orientation.nearestZoneAxis(cell: crystal.structure.cell) { simulation.zoneAxis = near.uvw }
        simulation.isShown = true
    }

    /// Flip: the drawn orientation turned 180° about the beam (the pattern's two-fold look-alike a centrosymmetric pattern cannot tell).
    package func flip() {
        guard let o = drawnOrientation else { return }
        turnByHand(to: o.rotatedInPlane(by: .pi))
    }

    /// The header's line for the drawn orientation once it was turned by hand, or while no Index answer is shown: "Al · 2.1° from
    /// [001]", "Al [001]" within 0.5°; nil while the overlay is off, and in a Simulation document with no phase yet.
    package var orientationLine: String? { orientationHeaderLine(locale: UnitDisplay.point) }

    /// `orientationLine` with its angle in `locale`: the reader's in the header row, the point (the door's) by default (#1039).
    package func orientationHeaderLine(locale: Locale) -> String? {
        guard simulation.isShown, !awaitsPhase, phaseBlocker == nil, isTurnedByHand || indexOutcome == nil, let o = drawnOrientation,
              let near = o.nearestZoneAxis(cell: crystal.structure.cell) else { return nil }
        return PatternIndexing.place(phase: crystal.name, zoneAxis: near.uvw, angle: near.angle, locale: locale)
            + (isTurnedByHand ? " · set by hand" : "")
    }

    /// The turn typed (degrees): as `setZoneAxis`, the typed zone axis turned by it.
    package func setTurn(degrees: Double) {
        guard degrees.isFinite else { return }
        simulation.inPlaneDegrees = degrees.truncatingRemainder(dividingBy: 360)
        simulation.indexed = nil
        simulation.scale = 1
        isTurnedByHand = false
    }

    /// The excitation error typed (σ, Å⁻¹, #786): the simulated pattern keeps spots with |s| up to three times it. A value that is not a
    /// finite number in 0.001...1 is not taken (false), and the last one stays.
    @discardableResult
    package func setExcitationError(_ sigma: Double) -> Bool {
        guard sigma.isFinite, sigma >= 0.001, sigma <= 1 else { return false }
        simulation.excitationError = sigma
        return true
    }

    // MARK: Spots

    /// A click on the pattern: the centre is refined (the kit's `PatternSpot.refine`), and the spot is listed with its radius and indexing.
    package func addSpot(image: CalibratedImage, row: Double, column: Double) {
        let refined = DiffractionCompute.refineSpot(in: image, row: row, column: column)
        let spot: MeasuredSpot
        if let refined {
            spot = MeasuredSpot(clickRow: row, clickColumn: column, row: refined.row, column: refined.column, radius: nil, refusal: nil)
        } else {
            spot = MeasuredSpot(clickRow: row, clickColumn: column, row: nil, column: nil, radius: nil, refusal: "no signal near the click")
        }
        spots.append(spot)
        lastAdded = spot.id
    }

    package func remove(_ id: UUID) {
        rings.removeAll { $0.id == id }
        spots.removeAll { $0.id == id }
        if ringCalibration != nil, !rings.contains(where: \.isCalibrating) { clearCalibration() }
    }

    /// Every spot, the rings and their scale kept (#784): Index then finds the spots again, with the intensities a clicked spot lacks.
    package func removeSpots() {
        spots = []
        if let id = lastAdded, !rings.contains(where: { $0.id == id }) { lastAdded = nil }
    }

    package func removeAll() {
        stopFit()
        rings = []; spots = []; lastAdded = nil; clearCalibration(); failure = nil
    }

    // MARK: Undo

    /// Everything a person sets, marks or finds here, as one value: what Edit > Undo puts back (`DiffractionSetupChange`). How the pattern is
    /// looked at is not in it (the hkl labels, the selection, the zoom), nor what runs.
    package nonisolated struct Setup {
        /// The scale a ring set, and its family.
        package struct Scale: Equatable {
            var calibration: DiffractionCalibration?
            var family: String?
        }

        /// Index's answer with all it was measured from, so one brought back still says what changed since.
        package struct Answer: Equatable {
            var outcome: PatternIndexing.Outcome?
            var volts: Double?
            var settings: IndexSettings?
            var scale: IndexScaleKey?
            var spots: [UUID]
            var centre: DiffractionCentre?
            var solution: Int
        }

        /// The simulated spots: every setting but the labels and whether they are shown, which `overlay` holds at their defaults.
        package struct Overlay: Equatable {
            var settings: ZoneAxisOverlay.Settings
            var isTurnedByHand: Bool
        }

        package var centre: DiffractionCentre?
        package var crystal: DiffractionCrystal
        package var isCrystalChosen: Bool
        package var standard: StandardCrystal
        package var familyIndex: Int
        package var kMax: Double
        package var tolerancePercent: Double
        package var scale: Scale
        package var typedDeltaQ: Double?
        package var typedBeamKV: Double?
        package var pitchMM: Double?
        package var cameraLengthMM: Double
        package var rings: [MeasuredRing]
        package var spots: [MeasuredSpot]
        package var fitScale: Bool
        package var answer: Answer
        package var overlay: Overlay
        package var isOverlayShown: Bool
    }

    package var setup: Setup {
        var settings = simulation
        settings.isShown = false
        settings.labelMode = .strongest
        return Setup(centre: centre, crystal: crystal, isCrystalChosen: isCrystalChosen, standard: standard, familyIndex: familyIndex, kMax: kMax,
                     tolerancePercent: tolerancePercent, scale: Setup.Scale(calibration: ringCalibration, family: calibratedFamily),
                     typedDeltaQ: typedDeltaQ, typedBeamKV: typedBeamKV, pitchMM: pitchMM, cameraLengthMM: cameraLengthMM, rings: rings, spots: spots,
                     fitScale: fitScale,
                     answer: Setup.Answer(outcome: indexOutcome, volts: indexVolts, settings: indexSettings, scale: indexScaleKey, spots: indexedSpots, centre: indexCentre,
                                          solution: solutionIndex),
                     overlay: Setup.Overlay(settings: settings, isTurnedByHand: isTurnedByHand), isOverlayShown: simulation.isShown)
    }

    /// Puts `setup` back. A ring fit or an Index still running is stopped only where what it reads or writes changes: its answer would be
    /// about something else.
    private func take(_ setup: Setup) {
        let now = self.setup, wasFitting = isFitting, wasIndexing = isIndexing
        let isRescaled = setup.centre != now.centre || setup.scale != now.scale
        // Only a fit that calibrates reads the standard and what its scale is worked out with.
        let isAnotherStandard = setup.standard != now.standard || setup.familyIndex != now.familyIndex || setup.typedBeamKV != now.typedBeamKV
            || setup.pitchMM != now.pitchMM
        if isRescaled || setup.rings != now.rings || (isCalibrating && isAnotherStandard) { stopFit() }
        if isRescaled || setup.spots != now.spots || setup.crystal != now.crystal || setup.isCrystalChosen != now.isCrystalChosen
            || setup.typedDeltaQ != now.typedDeltaQ || setup.typedBeamKV != now.typedBeamKV || setup.answer != now.answer
            || setup.tolerancePercent != now.tolerancePercent || setup.fitScale != now.fitScale { stopIndex() }
        if setup.crystal != now.crystal { cifRefusal = nil }
        lastAdded = nil
        failure = nil

        centre = setup.centre
        crystal = setup.crystal
        isCrystalChosen = setup.isCrystalChosen
        standard = setup.standard
        familyIndex = setup.familyIndex
        kMax = setup.kMax
        tolerancePercent = setup.tolerancePercent
        ringCalibration = setup.scale.calibration
        calibratedFamily = setup.scale.family
        typedDeltaQ = setup.typedDeltaQ
        typedBeamKV = setup.typedBeamKV
        pitchMM = setup.pitchMM
        cameraLengthMM = setup.cameraLengthMM
        rings = setup.rings
        spots = setup.spots
        fitScale = setup.fitScale
        indexOutcome = setup.answer.outcome
        indexVolts = setup.answer.volts
        indexSettings = setup.answer.settings
        indexScaleKey = setup.answer.scale
        indexedSpots = setup.answer.spots
        indexCentre = setup.answer.centre
        solutionIndex = setup.answer.solution
        var settings = setup.overlay.settings
        settings.isShown = setup.isOverlayShown
        settings.labelMode = simulation.labelMode
        simulation = settings
        isTurnedByHand = setup.overlay.isTurnedByHand
        // Never without a word: the person waits for an answer that will not come.
        stoppedByUndo = (wasIndexing && !isIndexing ? [.indexStopped] : []) + (wasFitting && !isFitting ? [.ringFitStopped] : [])
    }

    // MARK: The simulated spots

    /// The overlay's spots, strongest first, or why there are none, in words.
    package typealias SimulatedSpots = Result<[ZoneAxisOverlay.Spot], SimulationAbsence>

    package nonisolated struct SimulationAbsence: Error, Equatable, Sendable {
        package let sentence: String
    }

    private struct SimulationKey: Equatable {
        var settings: ZoneAxisOverlay.Settings
        var crystal: DiffractionCrystal
        var centre: DiffractionCentre?
        var calibration: DiffractionCalibration?
        var volts: Double?
        var width: Int
        var height: Int
        var dynamical: DynamicalBeams?
        var ellipse: RingEllipse?

        // Written out: Periphery reads a synthesized == as never reading the fields.
        static func == (a: SimulationKey, b: SimulationKey) -> Bool {
            a.settings == b.settings && a.crystal == b.crystal && a.centre == b.centre && a.calibration == b.calibration
                && a.volts == b.volts && a.width == b.width && a.height == b.height && a.dynamical == b.dynamical
                && a.ellipse == b.ellipse
        }
    }

    /// The simulated spots of `simulation`'s zone axis on this image: DiffractoKit's `SpotPatternSimulator` of the crystal at the
    /// beam energy, placed by the scale and centre in use (`ZoneAxisOverlay`). Made again whenever anything it reads changed (the
    /// zone axis, the turn, the crystal, the centre, the scale, the beam), else the last answer; nil while the overlay is off. It
    /// writes no observed state, so a view body may call it. With `dynamical` (a Simulation document's Dynamical switch, #911) the
    /// spots are its beams at its thickness, placed the same way.
    package func simulatedSpots(image: CalibratedImage, dynamical: DynamicalBeams? = nil) -> SimulatedSpots? {
        guard simulation.isShown else { return nil }
        if let why = phaseBlocker { return .failure(SimulationAbsence(sentence: why)) }
        let calibration = calibration(for: image)
        let volts = volts(for: image)
        var settings = simulation
        if indexIsStale { settings.scale = 1 }
        let key = SimulationKey(settings: settings, crystal: crystal, centre: centre, calibration: calibration, volts: volts,
                                width: image.width, height: image.height, dynamical: dynamical, ellipse: calibratingEllipse)
        if let simulationCache, simulationCache.key == key { return simulationCache.result }
        // Quality bar: a crystal turn redraws 500 reflections and the crystal view within one frame (#797, docs/performance.md).
        let interval = Signposts.begin("diffraction.spots"); defer { Signposts.end(interval) }
        let result = makeSimulatedSpots(settings: settings, calibration: calibration, volts: volts, width: image.width, height: image.height,
                                        dynamical: dynamical)
        simulationCache = (key, result)
        return result
    }

    /// The rings of the higher-order Laue zones of the zone axis on this image, about the centre, with the beam along the axis exactly;
    /// empty without a phase, a centre, a scale or a beam energy, and on a tilted pattern, whose rings are not about its centre.
    package func laueZoneRings(image: CalibratedImage) -> [LaueZoneRing] {
        guard phaseBlocker == nil, !awaitsPhase, let centre, let calibration = calibration(for: image), calibration.deltaQ.isFinite,
              calibration.deltaQ > 0, let volts = volts(for: image), let drawn = drawnOrientation,
              ZoneAxisOverlay.isAlong(drawn, zoneAxis: simulation.zoneAxis, cell: crystal.structure.cell),
              let zones = LaueZones(crystal.structure, zoneAxis: simulation.zoneAxis) else { return [] }
        let reach = ZoneAxisOverlay.reach(width: image.width, height: image.height, centre: centre, deltaQ: calibration.deltaQ)
        return zones.rings(volts: volts, calibration: calibration, reach: reach)
    }

    private func makeSimulatedSpots(settings: ZoneAxisOverlay.Settings, calibration: DiffractionCalibration?, volts: Double?, width: Int,
                                    height: Int, dynamical: DynamicalBeams?) -> SimulatedSpots {
        guard let centre else { return .failure(SimulationAbsence(sentence: "No centre yet")) }
        guard let calibration, calibration.deltaQ.isFinite, calibration.deltaQ > 0 else {
            return .failure(SimulationAbsence(sentence: "Needs a scale: calibrate on a standard's ring, or type Δq"))
        }
        guard let volts else { return .failure(SimulationAbsence(sentence: "Needs the beam energy: type it under Calibration")) }
        // The simulator reaches the image's farthest corner, to at most the kit's k_max cap (`ReflectionList.maximumKMax`, 4 Å⁻¹,
        // d 0.25 Å: past it the kit refuses the whole list, so a wide pattern drew no spot at all), and is kept while the crystal and
        // the reach (to 0.1 Å⁻¹) stay.
        let reach = min(ReflectionList.maximumKMax, max(0.2, (ZoneAxisOverlay.reach(width: width, height: height, centre: centre, deltaQ: calibration.deltaQ) * 10).rounded(.up) / 10))
        let simulatorKey = "\(crystal.identity)|\(reach)"
        if simulatorCache?.key != simulatorKey {
            do { simulatorCache = (simulatorKey, try SpotPatternSimulator(structure: crystal.structure, kMax: reach), nil) }
            catch { simulatorCache = (simulatorKey, nil, error.localizedDescription) }
        }
        guard let simulator = simulatorCache?.simulator else {
            return .failure(SimulationAbsence(sentence: simulatorCache?.failure ?? "The crystal has no reflections"))
        }
        do {
            let spots = try ZoneAxisOverlay.spots(simulator: simulator, settings: settings, volts: volts, calibration: calibration,
                                                  centre: centre, width: width, height: height, dynamical: dynamical,
                                                  ellipse: calibratingEllipse)
            return spots.isEmpty ? .failure(SimulationAbsence(sentence: "No simulated spot lands on this pattern")) : .success(spots)
        } catch {
            return .failure(SimulationAbsence(sentence: String(describing: error)))
        }
    }

    // MARK: The readout

    /// Everything the rows are made from. The rows are made again only when one of these differs from the last time, so a render the results did
    /// not cause (a zoom, a hover, a selection) costs a comparison and no indexing.
    private struct ReadoutKey: Equatable {
        var centre: DiffractionCentre?
        var crystal: DiffractionCrystal
        var kMax: Double
        var tolerancePercent: Double
        var ringCalibration: DiffractionCalibration?
        var typedDeltaQ: Double?
        var typedBeamKV: Double?
        var pitchMM: Double?
        var rings: [MeasuredRing]
        var spots: [MeasuredSpot]
        var fileName: String
        var width: Int
        var height: Int
        var voltage: Double?
        var axis: AxisCalibration?
    }

    /// Every ring and spot as a row, indexed against the crystal now (the last answer again while nothing it depends on changed).
    package func readout(image: CalibratedImage) -> [DiffractionReadoutRow] {
        let key = ReadoutKey(centre: centre, crystal: crystal, kMax: kMax, tolerancePercent: tolerancePercent, ringCalibration: ringCalibration,
                             typedDeltaQ: typedDeltaQ, typedBeamKV: typedBeamKV, pitchMM: pitchMM, rings: rings, spots: spots,
                             fileName: image.fileName, width: image.width, height: image.height, voltage: image.voltage, axis: image.x)
        if let readoutCache, readoutCache.key == key { return readoutCache.rows }
        let rows = makeReadout(image: image)
        readoutCache = (key, rows)
        return rows
    }

    /// The readout as the pattern on screen and a figure label and tabulate it (Export Figure, Copy Figure, the door's picture and figure,
    /// #1148): with Index's answer, each spot takes Index's hkl, d and misfit (`DiffractionReadoutRow.takingIndex`); else the readout, with
    /// its families where they name this pattern (`familiesNameThePattern`).
    package func figureReadout(image: CalibratedImage) -> [DiffractionReadoutRow] {
        let rows = readout(image: image)
        if indexOutcome != nil { return DiffractionReadoutRow.takingIndex(rows, spots: indexSpotRows) }
        return familiesNameThePattern ? rows : rows.map(\.withoutFamily)
    }

    /// Whether the readout's families are names for this pattern: of the phase the person chose, or of the standard that a ring of this very
    /// pattern calibrates on. Without either the readout compares with the standard all the same, and beside a spot of gallium arsenide's
    /// 220 a figure said {200}, which is gold's (#1502).
    package var familiesNameThePattern: Bool { isCrystalChosen || ringCalibrationExists }

    /// The calibrating ring's ellipse: what the readout, Index, Find Phases and the simulated spots correct a spot's place by (#1231).
    package var calibratingEllipse: RingEllipse? { rings.first(where: \.isCalibrating)?.ellipse }

    private func makeReadout(image: CalibratedImage) -> [DiffractionReadoutRow] {
        let calibration = calibration(for: image)
        let list = list()
        let calibratingEllipse = calibratingEllipse
        var out: [DiffractionReadoutRow] = []
        func row(id: UUID, kind: DiffractionReadoutRow.Kind, number: Int, radius: Double?, calibrating: Bool, refusal: String?) -> DiffractionReadoutRow {
            guard let radius else {
                return DiffractionReadoutRow(id: id, kind: kind, number: number, radiusPx: nil, q: nil, d: nil, family: nil, dListed: nil,
                                             deltaPercent: nil, oddsText: nil, verdict: refusal ?? "no radius", validation: RingIndexing.validation)
            }
            guard let calibration else {
                return DiffractionReadoutRow(id: id, kind: kind, number: number, radiusPx: radius, q: nil, d: nil, family: nil, dListed: nil,
                                             deltaPercent: nil, oddsText: nil, verdict: "no scale yet: calibrate a ring or type Δq",
                                             validation: RingIndexing.validation)
            }
            let q = calibration.q(radius: radius)
            guard q.isFinite, q > 0 else {
                return DiffractionReadoutRow(id: id, kind: kind, number: number, radiusPx: radius, q: nil, d: nil, family: nil, dListed: nil,
                                             deltaPercent: nil, oddsText: nil, verdict: "radius outside the scale", validation: RingIndexing.validation)
            }
            guard let list else {
                return DiffractionReadoutRow(id: id, kind: kind, number: number, radiusPx: radius, q: q, d: 1 / q, family: nil, dListed: nil,
                                             deltaPercent: nil, oddsText: nil, verdict: crystalFailure ?? "no crystal list", validation: RingIndexing.validation)
            }
            let indexing = IndexingDisplay.index(q: q, tolerancePercent: tolerancePercent, in: list)
            return DiffractionReadoutRow(id: id, kind: kind, number: number, radiusPx: radius, q: q, d: 1 / q,
                                         family: indexing.family.map { DiffractionCompute.familyName($0) }, dListed: indexing.dListed,
                                         deltaPercent: indexing.deltaPercent, oddsText: indexing.assignment == nil ? nil : indexing.oddsText,
                                         verdict: indexing.verdict, validation: indexing.validation, isCalibrating: calibrating,
                                         listedIntensity: indexing.family.flatMap { Self.relativeIntensity(of: $0, in: list) },
                                         verdictDetail: indexing.refusalText)
        }
        for (i, ring) in rings.enumerated() {
            out.append(row(id: ring.id, kind: .ring, number: i + 1, radius: ring.radius, calibrating: ring.isCalibrating,
                           refusal: ring.refusal))
        }
        if let centre {
            for (i, spot) in spots.enumerated() {
                let radius = spot.row.flatMap { r in spot.column.map { c in DiffractionCompute.radius(row: r, column: c, centre: centre, ellipse: calibratingEllipse) } }
                out.append(row(id: spot.id, kind: .spot, number: i + 1, radius: radius, calibrating: false, refusal: spot.refusal))
            }
        }
        return out
    }

    /// A family's kinematic intensity of 100 for the list's strongest family; nil when the list does not hold it.
    package static func relativeIntensity(of family: ReflectionFamily, in list: KinematicReflectionList) -> Double? {
        guard let strongest = list.families.map(\.intensity).max(), strongest > 0,
              let listed = list.families.first(where: { $0.family == family }) else { return nil }
        return 100 * listed.intensity / strongest
    }

    // MARK: Export and Results

    package func exportHeader(image: CalibratedImage) -> DiffractionExportHeader {
        let calibration = calibration(for: image)
        let c = centre ?? .imageCentre(width: image.width, height: image.height)
        return DiffractionExportHeader(
            fileName: image.fileName, centreRow: c.row, centreColumn: c.column,
            centreSource: {
                switch c.source {
                case .fileCentre: "the image centre"
                case .typed: "typed"
                case .ring: "a fitted ring"
                case .beam: "the direct beam, found"
                case .spots: "opposite spots, refined by Index"
                }
            }(),
            calibration: calibration?.sourceText ?? "none", deltaQ: calibration?.deltaQ, wavelengthAngstroms: calibration?.ring?.wavelengthAngstroms,
            lengthPixels: calibration?.ring?.lengthPixels, lengthMM: calibration?.ring?.lengthMillimetres,
            fitVersusFilePercent: fitVersusFilePercent(for: image), crystal: crystal.name, crystalSHA256: crystal.sha256, kMax: kMax,
            tolerancePercent: tolerancePercent, crystalLattice: DiffractionCrystal.latticeText(crystal.structure.cell, ascii: true),
            crystalPhase: crystal.phaseText)
    }

    package func exportText(image: CalibratedImage) -> String {
        DiffractionExport.text(rows: readout(image: image), header: exportHeader(image: image))
    }

    /// The Results tray's rows: one calibration row when a standard fit set the scale, one row per ring and spot.
    package func resultRows(image: CalibratedImage) -> [ResultRow] {
        var out: [ResultRow] = []
        if let calibration = ringCalibration, case .ringFit(let standard, let family) = calibration.source, let ring = calibration.ring {
            out.append(.calibration(id: "calibration", label: "Calibration", standard: standard, family: family, d: ring.d, radius: ring.radius,
                                    deltaQ: ring.deltaQ, wavelength: ring.wavelengthAngstroms, lengthPixels: ring.lengthPixels,
                                    lengthMM: ring.lengthMillimetres, fitVersusFilePercent: fitVersusFilePercent(for: image)))
        }
        for r in readout(image: image) {
            let refusal = r.d == nil ? r.verdict : nil
            out.append(.ring(id: "diffraction:\(r.id.uuidString)", label: "\(r.kind == .ring ? "Ring" : "Spot") \(r.number)", radius: r.radiusPx, q: r.q,
                             d: r.d, family: r.family, dListed: r.dListed, deltaPercent: r.deltaPercent, odds: r.oddsText, verdict: r.verdictWords, refusal: refusal,
                             crystal: "\(crystal.name), \(crystal.lattice)"))
        }
        return out
    }
}
