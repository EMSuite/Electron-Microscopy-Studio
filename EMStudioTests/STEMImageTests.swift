//
//  STEMImageTests.swift
//  A Simulation document's STEM image (#913, plan row MA10): the scan step at Nyquist, the detector presets, one small run on the CPU
//  float64 path whose bands are sums of the kit's rings (abTEM's FlexibleAnnularDetector and integrate_radial), a run advanced in
//  slices equal to one run uninterrupted (Stop and Continue), and the model's band edits. The kit is pinned to abTEM 1.0.10
//  (SimulatoKit's STEM and flexible annular pins); this file pins the app's use of it. Red before: there was no STEM image.
//
//  At 200 kV λ = 0.025079 Å, so Nyquist for a 10 mrad probe is λ / 4α = 0.627 Å, the design's 0.63.
//

import XCTest
import DiffractoCore
import ImagoCore
import Observation
import SimulatoCore
import SimulatoProbe
import Synchronization
import TEMCore
import TEMSession

nonisolated final class STEMImageTests: XCTestCase {

    func testTheScanStepIsNyquistForTheProbe() throws {
        XCTAssertEqual(try STEMImage.nyquistStep(semiangleMrad: 10, volts: 200_000), 0.025079 / 0.04, accuracy: 1e-5)
    }

    /// The design's presets at α = 20 mrad (Paul, 23 Nov): BF 0 to 10, ABF 10 to 20, ADF 30 to 60, HAADF 60 to 200; BF, ABF and ADF
    /// follow the probe. Mutation: ADF fixed; HAADF relative.
    func testThePresetsAreTheDesigns() {
        XCTAssertEqual(STEMDetector.bf.band(semiangleMrad: 20), STEMBand(inner: 0, outer: 10))
        XCTAssertEqual(STEMDetector.abf.band(semiangleMrad: 20), STEMBand(inner: 10, outer: 20))
        XCTAssertEqual(STEMDetector.adf.band(semiangleMrad: 20), STEMBand(inner: 30, outer: 60))
        XCTAssertEqual(STEMDetector.haadf.band(semiangleMrad: 20), STEMBand(inner: 60, outer: 200))
        XCTAssertEqual(STEMDetector.adf.band(semiangleMrad: 10), STEMBand(inner: 15, outer: 30))
        XCTAssertEqual(STEMDetector.haadf.band(semiangleMrad: 10), STEMBand(inner: 60, outer: 200))
        XCTAssertEqual(STEMDetector.matching(STEMBand(inner: 30, outer: 60), semiangleMrad: 20), .adf)
        XCTAssertNil(STEMDetector.matching(STEMBand(inner: 31, outer: 60), semiangleMrad: 20))
    }

    /// The scan's two steps agree, so the image drawn one pixel per position is not stretched (#1232): SrTiO3 [1 1 0] (3.905 by
    /// 5.523 Å) at the Nyquist step of a 10 mrad probe at 200 kV took 7 × 9 positions, 9 % apart; GaN [1 1 -2 0] (5.186 by 5.524 Å)
    /// 6 %; Si [1 1 0] 2 %. Each count is at least ⌈extent / step⌉, and a square unit keeps abTEM's counts. Mutation: each axis on
    /// its own (9 %), a step coarser than asked for, more positions than the square pair of fewest.
    func testTheScansStepsAgreeWithinHalfAPercent() throws {
        let step = try STEMImage.nyquistStep(semiangleMrad: 10, volts: 200_000)
        for extent in [SIMD2(3.905, 3.905 * 2.0.squareRoot()), SIMD2(5.186, 5.524), SIMD2(5.4309, 5.4309 * 2.0.squareRoot())] {
            let (nx, ny) = STEMImage.squareScan(extent: extent, step: step)
            let x = extent.x / Double(nx), y = extent.y / Double(ny)
            XCTAssertLessThanOrEqual(abs(x - y) / max(x, y), HRTEMImage.squarePixelTolerance, "\(extent): \(nx) × \(ny)")
            XCTAssertLessThanOrEqual(x, step)
            XCTAssertLessThanOrEqual(y, step)
            XCTAssertLessThanOrEqual(nx, 2 * Int((extent.x / step).rounded(.up)), "no finer than it has to be")
        }
        let square = STEMImage.squareScan(extent: SIMD2(5.4309, 5.4309), step: step)
        XCTAssertEqual(square.nx, Int((5.4309 / step).rounded(.up)))
        XCTAssertEqual(square.ny, square.nx)

        let built = try SimulationSpecimen.build(CrystalPresets.silicon, zoneAxis: SIMD3(1, 1, 0), thicknessNM: 2,
                                                 lateralSize: HRTEMThermal.lateralSize).get()
        let scan = try STEMImage.scan(built, settings: STEMSettings(), volts: 200_000)
        let x = built.box.x / Double(scan.nx), y = built.box.y / Double(scan.ny)
        XCTAssertLessThanOrEqual(abs(x - y) / max(x, y), HRTEMImage.squarePixelTolerance)
    }

    /// Half the app's box each way: a quarter of the pixels to transform. These tests ask how a run stops, goes on and is read, not how
    /// exact it is, and the app's 20 Å made this class a fifth of the whole suite's time.
    private static let smallBox = SIMD2(10.0, 10.0)

    /// A small static run: Si [1 1 0], 1 nm, 10 Å across, a 20 mrad probe, 1 Å steps, rings to 100 mrad.
    private static func smallScan() throws -> STEMScan {
        let built = try SimulationSpecimen.build(CrystalPresets.silicon, zoneAxis: SIMD3(1, 1, 0), thicknessNM: 1, lateralSize: smallBox).get()
        var settings = STEMSettings()
        settings.semiangleMrad = 20
        settings.scanStepAngstrom = 1
        settings.collectMrad = 100
        settings.defocusNM = 0
        return try STEMImage.prepare(built, settings: settings, csMM: 0, volts: 200_000, thermal: nil, specimen: "Si [1 1 0]",
                                     reference: true)
    }

    /// The small run from start to end without a stop, computed once for the tests that compare with it.
    private static let uninterrupted = Task { try await STEMImage.advance(try smallScan(), slice: .seconds(600)) }

    /// On the GPU a round of positions is short work, so that Stop and the first picture come soon: at the default settings and 10 nm it is a
    /// small part of the scan, at 50 nm at most two positions, and the run and its plan both use it. Red before: the kit's 512 MB, all 49
    /// positions of Au [0 0 1] at once, 71 of 204 for Si [1 1 0]. Mutation: the run made without the options; the slices left out.
    func testARoundOnTheGPUIsAShortPartOfTheScan() throws {
        let gold = try XCTUnwrap(StandardCrystals.named("Au")).structure
        let cases = [(gold, SIMD3(0, 0, 1)), (CrystalPresets.aluminum, SIMD3(0, 0, 1)), (CrystalPresets.silicon, SIMD3(0, 0, 1)),
                     (CrystalPresets.silicon, SIMD3(1, 1, 0))]
        for (crystal, axis) in cases {
            for thickness in [10.0, 50] {
                let built = try SimulationSpecimen.build(crystal, zoneAxis: axis, thicknessNM: thickness, lateralSize: HRTEMThermal.lateralSize).get()
                let (nx, ny) = try STEMImage.grid(built, settings: STEMSettings(), volts: 200_000)
                let slices = built.slab.sliceThicknesses.count, positions = try STEMImage.scan(built, settings: STEMSettings(), volts: 200_000).positions.count
                let round = STEMImage.batchBytes(nx: nx, ny: ny, slices: slices, configurations: 1) / (nx * ny * 24)
                XCTAssertGreaterThanOrEqual(round, 1)
                XCTAssertLessThanOrEqual(round * nx * ny * slices, 250_000_000, "\(axis), \(thickness) nm")
                XCTAssertLessThanOrEqual(round * 4, positions, "\(axis), \(thickness) nm: \(round) of \(positions)")
                if thickness == 50 { XCTAssertLessThanOrEqual(round, 2) }
                let phonons = STEMImage.batchBytes(nx: nx, ny: ny, slices: slices, configurations: 10) / (nx * ny * 24)
                XCTAssertEqual(phonons, max(8, round), "no slice repeats: enough positions share making it")
            }
        }
        XCTAssertEqual(STEMImage.batchBytes(nx: 4096, ny: 4096, slices: 1000, configurations: 1), 4096 * 4096 * 24, "never less than one position")
        XCTAssertEqual(STEMImage.batchBytes(nx: 64, ny: 64, slices: 1, configurations: 1), 512 << 20, "never more than the kit's")
        let built = try SimulationSpecimen.build(CrystalPresets.silicon, zoneAxis: SIMD3(1, 1, 0), thicknessNM: 10, lateralSize: HRTEMThermal.lateralSize).get()
        let (nx, ny) = try STEMImage.grid(built, settings: STEMSettings(), volts: 200_000)
        let run = try STEMImage.prepare(built, settings: STEMSettings(), csMM: 1, volts: 200_000, thermal: nil, specimen: "Si [1 1 0]")
        XCTAssertEqual(run.gpuRoundBytes, STEMImage.batchBytes(nx: nx, ny: ny, slices: built.slab.sliceThicknesses.count, configurations: 1))
    }

    /// What `STEMImage.roundWork` and `phononRound` are set from, printed on a Mac with MACTEM_BENCHMARKS=1 (`TEST_RUNNER_MACTEM_BENCHMARKS=1`):
    /// the first round with its potential, the rounds after it, which Stop waits for, and one configuration, with the app's rounds and the
    /// kit's 512 MB, on the static lattice and with frozen phonons.
    func testTheTimeOfARound() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MACTEM_BENCHMARKS"] == "1", "a measurement, run by hand")
        let clock = ContinuousClock()
        for thickness in [10.0, 50] {
            for thermal in [nil, HRTEMThermal(sigmas: [14: 0.1], configurations: 2)] {
                for roundBytes in [nil, 512 << 20] {
                    let built = try SimulationSpecimen.build(CrystalPresets.silicon, zoneAxis: SIMD3(1, 1, 0), thicknessNM: thickness,
                                                             lateralSize: HRTEMThermal.lateralSize).get()
                    var scan = try STEMImage.prepare(built, settings: STEMSettings(), csMM: 1, volts: 200_000, thermal: thermal, specimen: "Si [1 1 0]",
                                                     roundBytes: roundBytes)
                    var rounds: [Double] = []
                    while scan.completedConfigurations == 0 {
                        let before = clock.now
                        scan = try await STEMImage.advance(scan, slice: .zero)
                        rounds.append((clock.now - before) / .seconds(1))
                    }
                    let rest = rounds.dropFirst().sorted(), sum = rounds.reduce(0, +)
                    print("STEM timing, Si [1 1 0], \(thickness) nm, \(thermal == nil ? "static" : "phonons"), \(roundBytes == nil ? "app" : "kit") rounds, "
                        + "Metal \(scan.onMetal): \(scan.positionCount) positions in \(rounds.count) rounds, first \(rounds[0]) s, then median "
                        + "\(rest.isEmpty ? 0 : rest[rest.count / 2]) s, longest \(rest.last ?? 0) s, one configuration \(sum) s")
                }
            }
        }
    }

    /// Advances `scan` in slices of `slice` until it is complete.
    private func finish(_ scan: STEMScan, slice: Duration) async throws -> STEMScan {
        var current = scan
        while !current.isComplete { current = try await STEMImage.advance(current, slice: slice) }
        return current
    }

    /// A setting a document can change in any room.
    @Observable @MainActor final class Asked {
        var thicknessNM = 2.0
    }

    /// Whether `model`'s stopped run has to build its potential again to go on. Takes what it kept.
    @MainActor private func buildsAgain(_ model: STEMModel) async throws -> Bool {
        let preparations = Preparations()
        _ = try await STEMImage.advance(try XCTUnwrap(model.scan), slice: .zero) { preparations.note($0) }
        return preparations.value > 0
    }

    /// `model` with a run stopped after its first round, kept while `isWanted`.
    @MainActor private func runAndStop(_ model: STEMModel, isWanted: @escaping @MainActor () -> Bool = { true }, onStop: () -> Void = {}) async throws {
        let key = model.key(source: "Si", zoneAxis: SIMD3(1, 1, 0), thicknessNM: 2, maximumStrain: 0.001, volts: 200_000, csMM: 0, thermal: nil)
        let fresh = try Self.smallScan()
        await withoutActuallyEscaping(onStop) { onStop in
            await model.simulate(key, slice: .zero, isWanted: isWanted, prepare: { fresh }) {
                guard model.scan?.isEmpty == false else { return }
                onStop()
                model.stop()
            }
        }
        XCTAssertEqual(model.scan?.isComplete, false, "setup: stopped on the way")
    }

    /// A stopped run keeps its potential while the document asks for that run, and lets it go at the first change, wherever the setting
    /// is, or when the change came during the run. Red before: only the STEM section's own settings freed it, and only after the stop.
    /// Mutation: `isWanted` not asked at the end; not observed after it.
    @MainActor func testAStoppedRunIsKeptWhileItIsWanted() async throws {
        let kept = STEMModel()
        try await runAndStop(kept)
        let again = try await buildsAgain(kept)
        XCTAssertFalse(again, "Continue goes on at once")

        let asked = Asked(), changed = STEMModel()
        try await runAndStop(changed, isWanted: { asked.thicknessNM == 2 })
        asked.thicknessNM = 3
        await Task.yield()
        try await Task.sleep(for: .milliseconds(50))
        let afterChange = try await buildsAgain(changed)
        XCTAssertTrue(afterChange, "a setting changed after the stop")

        let early = Asked(), during = STEMModel()
        try await runAndStop(during, isWanted: { early.thicknessNM == 2 }, onStop: { early.thicknessNM = 3 })
        let afterRun = try await buildsAgain(during)
        XCTAssertTrue(afterRun, "a setting changed during the run")
    }

    /// Once the potential is gone nothing asks after the run any more: neither after a change freed it nor after the document closed.
    /// Mutation: `watchKept` going on without `keepsPotential`; `close` leaving it set.
    @MainActor func testNothingIsWatchedOnceThePotentialIsGone() async throws {
        for closes in [false, true] {
            let asked = Asked(), model = STEMModel()
            var questions = 0
            try await runAndStop(model, isWanted: {
                questions += 1
                return asked.thicknessNM == 2
            })
            XCTAssertTrue(model.keepsPotential, "setup: kept")
            if closes { model.close() } else { asked.thicknessNM = 3 }
            try await Task.sleep(for: .milliseconds(50))
            XCTAssertFalse(model.keepsPotential)
            let before = questions
            for thickness in [4.0, 5, 6] {
                asked.thicknessNM = thickness
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertEqual(questions, before, closes ? "after closing" : "after the change")
        }
    }

    /// A run of other settings frees the stopped run's potential before it builds its own, and a run that failed keeps none. Mutation:
    /// freed only when the new run ends; kept after a failure.
    @MainActor func testAnotherRunOfTheDocumentFreesTheOldPotentialFirst() async throws {
        struct NoSpecimen: Error {}
        let model = STEMModel()
        try await runAndStop(model)
        XCTAssertTrue(model.keepsPotential, "setup: kept")
        let other = model.key(source: "Si", zoneAxis: SIMD3(1, 1, 0), thicknessNM: 3, maximumStrain: 0.001, volts: 200_000, csMM: 0, thermal: nil)
        let next = Task.immediate { await model.simulate(other, isWanted: { true }, prepare: { throw NoSpecimen() }) }
        XCTAssertTrue(model.isRunning)
        XCTAssertFalse(model.keepsPotential, "gone before the new one is built")
        await next.value
        XCTAssertFalse(model.keepsPotential)
        let again = try await buildsAgain(model)
        XCTAssertTrue(again)
    }

    /// Frozen phonons stopped inside a later configuration: every position has a value, and the notes say that some are the mean of one
    /// configuration more, until the configuration ends. Red before: nothing said so. Mutation: the note inside the first configuration or
    /// after the last.
    func testAConfigurationUnderWayIsSaid() async throws {
        let built = try SimulationSpecimen.build(CrystalPresets.silicon, zoneAxis: SIMD3(1, 1, 0), thicknessNM: 1,
                                                 lateralSize: Self.smallBox).get()
        var settings = STEMSettings()
        settings.semiangleMrad = 20
        settings.scanStepAngstrom = 1
        settings.collectMrad = 60
        let thermal = HRTEMThermal(sigmas: [14: 0.1], configurations: 2)
        var scan = try STEMImage.prepare(built, settings: settings, csMM: 0, volts: 200_000, thermal: thermal, specimen: "Si [1 1 0]", reference: true)
        let band = STEMBand(inner: 0, outer: 60)
        var said: [Int: String] = [:]
        while !scan.isComplete {
            scan = try await STEMImage.advance(scan, slice: .zero)
            let image = try scan.image(band: band, fieldOfViewNM: 2, name: "STEM of Simulation 1")
            let notes = image.notes.filter { $0.contains("one configuration more") }
            guard scan.completedConfigurations == 1, scan.completedPositions > 0 else {
                XCTAssertTrue(notes.isEmpty, "\(notes)")
                continue
            }
            XCTAssertFalse(STEMImage.isUnfinished(image), "every position has a value")
            said[scan.completedPositions] = notes.first
        }
        XCTAssertFalse(said.isEmpty, "setup: handed back inside configuration 2")
        for (done, note) in said {
            XCTAssertEqual(note, "1 of 2 configurations, \(done) of \(scan.positionCount) positions: those \(done) are the mean of one "
                + "configuration more than the others.")
        }
    }

    /// Another document's run, a live image's and closing free it. Mutation: `updateExitWaves` without `freeKept`; `end` handing the gate nothing to free; `close`
    /// freeing nothing.
    @MainActor func testAStoppedRunMakesRoom() async throws {
        struct NoSpecimen: Error {}
        let first = STEMModel(), second = STEMModel()
        try await runAndStop(first)
        let other = second.key(source: "Au", zoneAxis: SIMD3(0, 0, 1), thicknessNM: 2, maximumStrain: 0.001, volts: 200_000, csMM: 0, thermal: nil)
        await second.simulate(other, isWanted: { true }, prepare: { throw NoSpecimen() })
        let afterAnother = try await buildsAgain(first)
        XCTAssertTrue(afterAnother, "another document simulated")

        let live = STEMModel()
        try await runAndStop(live)
        let hrtem = SimulationModel(), si = DiffractionCrystal.preset(try XCTUnwrap(StandardCrystals.named("Si")))
        hrtem.setThickness(nm: 1)
        await hrtem.updateExitWaves(crystal: si, zoneAxis: SIMD3(1, 1, 0))
        XCTAssertNotNil(hrtem.exitWaves, "setup: the live image ran")
        let afterLive = try await buildsAgain(live)
        XCTAssertTrue(afterLive, "the live image needed the room")

        let closed = STEMModel()
        try await runAndStop(closed)
        closed.close()
        let afterClose = try await buildsAgain(closed)
        XCTAssertTrue(afterClose, "the document closed")
    }

    /// Stop never waits for a round longer than its grace: the round is dropped and the run ends. Mutation: no cancel after the grace (the
    /// round is finished and drawn).
    @MainActor func testStopDropsARoundLongerThanItsGrace() async throws {
        let model = STEMModel(stopGrace: .zero)
        let key = model.key(source: "Si", zoneAxis: SIMD3(1, 1, 0), thicknessNM: 2, maximumStrain: 0.001, volts: 200_000, csMM: 0, thermal: nil)
        let fresh = try Self.smallScan()
        await model.simulate(key, slice: .zero, isWanted: { true }, prepare: { fresh }, landed: {
            // Runs once the first round is under way: the model waits for it from here.
            Task { @MainActor in model.stop() }
        })
        XCTAssertFalse(model.isRunning)
        XCTAssertNil(model.failure, "a stop is no failure")
        XCTAssertEqual(model.scan?.drawnPositions, 0, "the round under way is dropped")
    }

    /// Counts how often a run builds its potential: the kit reports no fraction while it does.
    private final class Preparations: Sendable {
        private let count = Mutex(0)
        var value: Int { count.withLock { $0 } }
        func note(_ fraction: Double?) { if fraction == nil { count.withLock { $0 += 1 } } }
    }

    /// Stop and Continue go on with what is in memory: a run handed back after every round of positions builds its potential once,
    /// and again only after `releasePreparation`. The shortest slice finishes a round, so a run always comes forward. Red before: a
    /// slice ended in a cancel, which threw the potential away, so each slice built it again. Mutation: `advance` ending in a cancel;
    /// `releasePreparation` freeing nothing.
    func testAStoppedRunKeepsItsPotential() async throws {
        let preparations = Preparations()
        var scan = try Self.smallScan()
        var rounds = 0
        while !scan.isComplete {
            let before = scan.drawnPositions
            scan = try await STEMImage.advance(scan, slice: .zero) { preparations.note($0) }
            XCTAssertGreaterThan(scan.drawnPositions, before, "every slice finishes a round")
            rounds += 1
        }
        XCTAssertGreaterThan(rounds, 1, "setup: the run was handed back on its way")
        XCTAssertEqual(preparations.value, 1, "one potential for \(rounds) slices")

        let again = Preparations()
        var freed = try await STEMImage.advance(try Self.smallScan(), slice: .zero) { again.note($0) }
        freed.releasePreparation()
        freed = try await STEMImage.advance(freed, slice: .zero) { again.note($0) }
        XCTAssertEqual(again.value, 2, "a freed potential is built again")
    }

    /// A stopped run's image holds the finished image's own values at the positions computed and the nearest of them elsewhere, in every
    /// tile, and says how far it came. Red before: the positions not reached read 0, as dark as a vacuum. Mutation: the values left in the
    /// order computed; a position not reached left at 0; the note kept on a complete image.
    func testAStoppedImageShowsTheNearestValuesAndSaysSo() async throws {
        let scan = try await STEMImage.advance(try Self.smallScan(), slice: .zero)
        let drawn = scan.drawnPositions, count = scan.positionCount, band = STEMBand(inner: 0, outer: 100)
        XCTAssertGreaterThan(drawn, 0)
        XCTAssertLessThan(drawn, count)
        let unit = try scan.unitImage(band: band)
        XCTAssertEqual(unit.values.count, count)
        let whole = try await finish(scan, slice: .seconds(600))
        let end = try whole.unitImage(band: band)
        let computed = Set(scan.scan.order.prefix(drawn))
        for index in 0 ..< count {
            XCTAssertEqual(unit.values[index], computed.contains(index) ? end.values[index] : 0, "position \(index) is its own already")
        }
        let image = try scan.image(band: band, fieldOfViewNM: 2, name: "STEM of Simulation 1")
        let shown = scan.scan.filled(unit.values, drawn: drawn).map { Float($0) }
        for row in 0 ..< image.height {
            for column in 0 ..< image.width {
                let pixel = image.pixels[row * image.width + column], expected = shown[(row % unit.nx) * unit.ny + column % unit.ny]
                XCTAssertTrue(pixel == expected || (pixel.isNaN && expected.isNaN), "row \(row), column \(column)")
            }
        }
        XCTAssertEqual(scan.extentLine, "\(drawn) of \(count) positions")
        XCTAssertTrue(image.notes.contains("Not finished: \(drawn) of \(count) positions. The others show the value of the nearest one, so "
                + "equal atom columns can still differ in brightness."), "\(image.notes)")
        XCTAssertTrue(STEMImage.isUnfinished(image))
        XCTAssertFalse(STEMImage.isUnfinished(try whole.image(band: band, fieldOfViewNM: 2, name: "STEM of Simulation 1")))
    }

    /// The order of a scan: every position once, every fourth in both directions first, then every second; after the first pass the whole
    /// unit has a value, each position the nearest computed one's across the unit's edges too, and before it only what is near. Mutation:
    /// row by row; the search not repeating at the edges; a value found far away.
    func testAScanFillsCoarseFirst() throws {
        let grid = try GridScan(start: .zero, end: SIMD2(9, 7), nx: 9, ny: 7)
        let scan = CoarseFirstScan(grid)
        XCTAssertEqual(scan.order.sorted(), Array(0 ..< 63))
        XCTAssertEqual(Array(scan.order.prefix(6)), [0, 4, 28, 32, 56, 60], "rows 0, 4, 8 and columns 0, 4")
        XCTAssertEqual(scan.order[6], 2, "then every second")
        XCTAssertEqual(scan.order.prefix(20).filter { ($0 / 7) % 2 == 0 && ($0 % 7) % 2 == 0 }.count, 20)
        XCTAssertEqual(scan.positions, scan.order.map { grid.positions[$0] })
        XCTAssertEqual(scan.shape, [9, 7])
        XCTAssertEqual(scan.onGrid(scan.order.map(Double.init)), (0 ..< 63).map(Double.init))

        let values = (0 ..< 63).map(Double.init)
        let coarse = scan.filled(values, drawn: 6)
        XCTAssertFalse(coarse.contains(where: \.isNaN))
        XCTAssertEqual(coarse[1 * 7 + 1], 0, "row 1, column 1 is nearest to row 0, column 0")
        XCTAssertEqual(coarse[3 * 7 + 3], 32, "row 3, column 3 to row 4, column 4")
        XCTAssertEqual(coarse[0 * 7 + 6], 0, "column 6 to column 0 of the next unit")
        XCTAssertEqual(Set(coarse), [0, 4, 28, 32, 56, 60], "values of the scan, none blended")
        let one = scan.filled(values, drawn: 1)
        XCTAssertEqual(one[0], 0)
        XCTAssertTrue(one[4 * 7 + 4].isNaN, "nothing computed near it yet")
        XCTAssertEqual(scan.filled(values, drawn: 63), values)
    }

    /// Stop ends a run after its round of positions, not at the end of its slice. Mutation: the request not asked (the run completes).
    func testStopEndsTheRunAfterItsRound() async throws {
        let stop = STEMImage.StopRequest()
        stop.request()
        let scan = try await STEMImage.advance(try Self.smallScan(), slice: .seconds(600), stop: stop)
        XCTAssertFalse(scan.isComplete)
        XCTAssertGreaterThan(scan.drawnPositions, 0, "the round under way is kept")
    }

    /// The model's Stop and Continue: the image fills slice by slice, Stop leaves the run held and the Mac free, and Continue ends at
    /// the image of a run that was never stopped. Mutation: Stop dropping the scan; Continue preparing a new one.
    @MainActor func testStopAndContinueInTheModel() async throws {
        let whole = try await Self.uninterrupted.value
        let model = STEMModel()
        let key = model.key(source: "Si", zoneAxis: SIMD3(1, 1, 0), thicknessNM: 2, maximumStrain: 0.001, volts: 200_000, csMM: 0, thermal: nil)
        let fresh = try Self.smallScan()
        var drawn: [Int] = []
        await model.simulate(key, slice: .zero, isWanted: { true }, prepare: { fresh }) {
            drawn.append(model.scan?.drawnPositions ?? 0)
            if drawn.count == 2 { model.stop() }
        }
        XCTAssertFalse(model.isRunning)
        XCTAssertNil(model.failure)
        XCTAssertNil(SimulationGate.shared.owner, "the Mac is free")
        XCTAssertTrue(model.holds(key))
        XCTAssertEqual(drawn.count, 2, "nothing lands after Stop")
        XCTAssertEqual(drawn, drawn.sorted(), "the image fills")
        XCTAssertGreaterThan(drawn[1], 0)
        XCTAssertEqual(model.scan?.isComplete, false)
        struct PreparedTwice: Error {}
        await model.simulate(key, slice: .zero, isWanted: { true }, prepare: { throw PreparedTwice() })
        XCTAssertNil(model.failure, "Continue goes on with the run held")
        let scan = try XCTUnwrap(model.scan)
        XCTAssertTrue(scan.isComplete)
        XCTAssertEqual(scan.drawnPositions, scan.positionCount)
        let band = STEMBand(inner: 0, outer: 100)
        XCTAssertEqual(try scan.unitImage(band: band).values, try whole.unitImage(band: band).values)
    }

    /// What a stopped run keeps in memory goes when another document's simulation starts, and stays for its own Continue. Mutation:
    /// freed at every start; never freed.
    @MainActor func testTheGateFreesWhatAnotherOwnerKept() {
        let gate = SimulationGate.shared, a = STEMModel(), b = STEMModel()
        var freed = 0
        XCTAssertTrue(gate.acquire(ObjectIdentifier(a)))
        gate.release(ObjectIdentifier(a)) { freed += 1 }
        XCTAssertTrue(gate.acquire(ObjectIdentifier(a)), "Continue")
        XCTAssertEqual(freed, 0)
        gate.release(ObjectIdentifier(a)) { freed += 1 }
        XCTAssertTrue(gate.acquire(ObjectIdentifier(b)))
        XCTAssertEqual(freed, 1)
        gate.release(ObjectIdentifier(b))
        XCTAssertTrue(gate.acquire(ObjectIdentifier(a)))
        XCTAssertEqual(freed, 1, "freed once")
        gate.release(ObjectIdentifier(a))
    }

    /// The band stated is the band summed: edges snap to whole rings (BF at 15 mrad is 0 to 7.5, summed 0 to 8), and a preset still
    /// names a snapped band. Mutation: the fields keeping 7.5 while the kit truncates to 7.
    @MainActor func testTheBandSnapsToTheRings() {
        XCTAssertEqual(STEMBand(inner: 0, outer: 7.5).snapped(), STEMBand(inner: 0, outer: 8))
        XCTAssertEqual(STEMBand(inner: 22.4, outer: 45).snapped(), STEMBand(inner: 22, outer: 45))
        XCTAssertEqual(STEMDetector.abf.band(semiangleMrad: 1).snapped(), STEMBand(inner: 1, outer: 2), "never an empty band")
        XCTAssertEqual(STEMDetector.matching(STEMBand(inner: 0, outer: 8), semiangleMrad: 15), .bf)
        let model = STEMModel()
        XCTAssertTrue(model.changeSettings { $0.semiangleMrad = 15 })
        model.setDetector(.bf)
        XCTAssertEqual(model.band, STEMBand(inner: 0, outer: 8))
        XCTAssertTrue(model.setBand(STEMBand(inner: 10.4, outer: 20.6)))
        XCTAssertEqual(model.band, STEMBand(inner: 10, outer: 21))
        XCTAssertTrue(model.changeSettings { $0.collectMrad = 150.5 })
        XCTAssertEqual(model.settings.collectMrad, 151, "Collect to is whole rings")
    }

    /// A preset past the angles collected is not kept, and one left past them after Collect to is lowered says why. Mutation: the
    /// HAADF band kept with 100 mrad collected, giving no image and no sentence.
    @MainActor func testABandPastTheCollectedAnglesSaysWhy() {
        let model = STEMModel()
        XCTAssertNil(model.bandRefusal)
        XCTAssertTrue(model.changeSettings { $0.collectMrad = 100 })
        XCTAssertEqual(model.bandRefusal, "HAADF runs to 200 mrad, past the 100 mrad collected: choose a band inside it, or raise Collect to and simulate again.")
        XCTAssertTrue(model.setDetector(.adf))
        XCTAssertNil(model.bandRefusal)
        XCTAssertFalse(model.setDetector(.haadf), "HAADF does not fit 100 mrad")
        XCTAssertEqual(model.detector, .adf)
    }

    /// The probe wraps when its cone through the specimen and its own width pass the box: at 10 mrad and 200 kV, 100 nm spreads
    /// past a 20 Å box and 2 nm does not. Mutation: no check (the probe wraps with no word).
    func testAProbeThatWrapsIsNamed() throws {
        let sentence = try XCTUnwrap(STEMImage.wrapSentence(thicknessNM: 100, boxAngstrom: 20, semiangleMrad: 10, volts: 200_000))
        XCTAssertTrue(sentence.contains("Å through 100 nm, past the 20 Å box: it wraps onto its own copies"), sentence)
        XCTAssertNil(STEMImage.wrapSentence(thicknessNM: 2, boxAngstrom: 20, semiangleMrad: 10, volts: 200_000))
    }

    /// The bands are sums of the rings: BF and the rest add up to the whole collected range at every position; the bright field
    /// carries more per ring than the dark field; the unit image is the scan's shape; the HAADF band on the static lattice carries
    /// the chip, BF does not; the method line names every setting. Mutation: a band summed over the wrong rings; the image
    /// transposed (row = lab y); the chip on every band.
    func testTheBandsAreSumsOfTheKitsRings() async throws {
        let scan = try await Self.uninterrupted.value
        XCTAssertTrue(scan.isComplete)
        let bf = try scan.unitImage(band: STEMBand(inner: 0, outer: 20))
        let rest = try scan.unitImage(band: STEMBand(inner: 20, outer: 100))
        let all = try scan.unitImage(band: STEMBand(inner: 0, outer: 100))
        // The scan's own shape: the positions whose two steps agree (#1232), each count at least ⌈extent / step⌉.
        let positions = STEMImage.squareScan(extent: SIMD2(scan.unit.x, scan.unit.y), step: 1)
        XCTAssertEqual(bf.nx, positions.nx, "rows run along lab x")
        XCTAssertEqual(bf.ny, positions.ny)
        XCTAssertGreaterThanOrEqual(bf.nx, Int((scan.unit.x / 1).rounded(.up)))
        XCTAssertGreaterThanOrEqual(bf.ny, Int((scan.unit.y / 1).rounded(.up)))
        for i in all.values.indices { XCTAssertEqual(bf.values[i] + rest.values[i], all.values[i], accuracy: 1e-12) }
        let profile = scan.radialProfile()
        XCTAssertEqual(profile.angles.count, 100)
        XCTAssertGreaterThan(profile.intensities[5], 10 * profile.intensities[80], "the bright field disc outshines 80 mrad")
        XCTAssertEqual(scan.notQuantitative(band: STEMDetector.haadf.band(semiangleMrad: 20)), STEMImage.notQuantitative)
        XCTAssertNil(scan.notQuantitative(band: STEMDetector.bf.band(semiangleMrad: 20)))
        let image = try scan.image(band: STEMBand(inner: 0, outer: 20), fieldOfViewNM: 2, name: "STEM of Simulation 1")
        XCTAssertGreaterThanOrEqual(Double(image.height) * (image.y?.scale ?? 0), 2 - 1e-9)
        XCTAssertTrue(scan.methodLine(band: STEMBand(inner: 0, outer: 10)).hasPrefix("STEM · Si [1 1 0] · 200 kV · 20 mrad · defocus 0 nm · Cs 0 mm · BF 0 to 10 mrad"),
                      scan.methodLine(band: STEMBand(inner: 0, outer: 10)))
        XCTAssertTrue(scan.methodLine(band: STEMBand(inner: 0, outer: 10)).hasSuffix("static lattice · exact (float64)"))
        // Every number of the line follows the locale asked for (#1286).
        XCTAssertNil(scan.methodLine(band: STEMBand(inner: 0, outer: 10)).range(of: #"\d,\d"#, options: .regularExpression))
        let german = scan.methodLine(band: STEMBand(inner: 0, outer: 10), locale: Locale(identifier: "de_DE"))
        XCTAssertNil(german.range(of: #"\d\.\d"#, options: .regularExpression), german)
        XCTAssertNotNil(german.range(of: #"\d,\d"#, options: .regularExpression), german)
    }

    /// A run advanced in short slices (Stop, then Continue, many times) equals the run uninterrupted. Mutation: a slice restarting
    /// its configuration; finished positions dropped at a stop.
    func testARunInSlicesEqualsOneUninterrupted() async throws {
        let whole = try await Self.uninterrupted.value
        let sliced = try await finish(try Self.smallScan(), slice: .milliseconds(20))
        let a = try whole.unitImage(band: STEMBand(inner: 0, outer: 100)), b = try sliced.unitImage(band: STEMBand(inner: 0, outer: 100))
        XCTAssertEqual(a.values, b.values)
    }

    /// The kit's count of positions in the configuration under way starts again at 0 when a configuration ends, the last included:
    /// a finished run, however it was stopped and continued, reports every position done, not 0 (#1005). Mutation: `positionsDone`
    /// back to the kit's count - red.
    func testAFinishedRunReportsEveryPositionDone() async throws {
        let fresh = try Self.smallScan()
        XCTAssertEqual(fresh.positionsDone, 0)
        let count = fresh.positionCount
        XCTAssertGreaterThan(count, 1)
        let sliced = try await finish(fresh, slice: .milliseconds(20))
        XCTAssertTrue(sliced.isComplete)
        XCTAssertEqual(sliced.completedPositions, 0, "the kit's own count restarts when the last configuration ends")
        XCTAssertEqual(sliced.positionsDone, count)
    }

    /// The model keeps only valid settings and bands; Custom keeps the band shown; a preset band follows the semiangle. Mutation: a
    /// band past the collection angle kept; Custom resetting the band.
    @MainActor func testTheModelKeepsValidSettingsAndBands() {
        let model = STEMModel()
        XCTAssertEqual(model.detector, .haadf)
        XCTAssertFalse(model.changeSettings { $0.semiangleMrad = 0 })
        XCTAssertFalse(model.changeSettings { $0.collectMrad = 1000 })
        XCTAssertTrue(model.changeSettings { $0.semiangleMrad = 20 })
        model.setDetector(.adf)
        XCTAssertEqual(model.band, STEMBand(inner: 30, outer: 60))
        model.setDetector(nil)
        XCTAssertEqual(model.band, STEMBand(inner: 30, outer: 60), "Custom starts from the band shown")
        XCTAssertFalse(model.setBand(STEMBand(inner: 50, outer: 300)), "past the 200 mrad collected")
        XCTAssertFalse(model.setBand(STEMBand(inner: 50, outer: 40)))
        XCTAssertTrue(model.setBand(STEMBand(inner: 10, outer: 20)))
        XCTAssertEqual(model.detector, .abf, "a band equal to a preset names it")
        XCTAssertNil(model.scan)
    }
}
