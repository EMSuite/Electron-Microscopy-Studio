//
//  DiffractionPhaseFinderTests.swift
//  Find Phases for an open pattern (#812) on the planted Au pattern (`DemoDocuments.diffractionPattern`): with nothing measured
//  it says why it cannot run; with the {111} ring calibrated it reads the ring's q from the readout, and its ranking is the core's
//  (`PhaseFinding.rank`, whose gold-ring truth PhaseFindingTests pins) on the same rings and candidates, Fit scale on or off, and a ranking
//  stops being current once the ring it ranked is gone.
//  Fit scale follows where the scale comes from until the person chooses (#1406), and spots are read to half a pixel (#1446).
//  The candidates are the room's crystal first, then its standards, each once. Red before: the room had no Find Phases.
//

import XCTest
import DiffractoCore
import DiffractoOrientation
import DiffractoScattering
import TEMCore
import TEMSession
@testable import EMStudio

nonisolated final class DiffractionPhaseFinderTests: XCTestCase {

    @MainActor private func candidates() -> [PhaseCandidate] {
        StandardCrystals.all.map { PhaseCandidate(name: $0.name, structure: $0.structure, source: .myPhases) }
    }

    /// The demo file carries its own scale, so with nothing measured the finder asks for a ring or spots.
    @MainActor func testWithNothingMeasuredItSaysWhy() {
        let image = DemoDocuments.diffractionPattern()
        let analysis = DiffractionAnalysis()
        analysis.bind(image)
        XCTAssertNotNil(analysis.calibration(for: image), "the demo file states its scale")
        XCTAssertEqual(DiffractionPhaseFinder.blocker(analysis: analysis, image: image), "Fit a ring or mark spots first")
        XCTAssertNil(DiffractionPhaseFinder().run(analysis: analysis, image: image, candidates: candidates()))
    }

    @MainActor func testTheRankingIsTheCoresOnTheRoomsRings() async throws {
        let image = DemoDocuments.diffractionPattern()
        let analysis = DiffractionAnalysis()
        analysis.bind(image)
        let family = try XCTUnwrap(analysis.standardFamilies().first { $0.name == "{111}" })
        await analysis.fitRing(image: image, inner: 29, outer: 37, calibrateOn: family.family)?.value
        XCTAssertNil(DiffractionPhaseFinder.blocker(analysis: analysis, image: image))
        let pattern = try XCTUnwrap(DiffractionPhaseFinder.pattern(analysis: analysis, image: image))
        let q = try XCTUnwrap(analysis.readout(image: image).first?.q)
        XCTAssertEqual(pattern, .rings([q]))

        let finder = DiffractionPhaseFinder()
        for fit in [true, false] {
            finder.setFitScale(fit)
            await finder.run(analysis: analysis, image: image, candidates: candidates())?.value
            XCTAssertFalse(finder.isRunning)
            XCTAssertNil(finder.refusal)
            XCTAssertEqual(finder.result, try PhaseFinding.rank(pattern, candidates: candidates(), fitScale: fit))
        }
        XCTAssertEqual(finder.current(analysis: analysis, image: image), finder.result, "the ranking is of the pattern shown")
        analysis.removeAll()
        XCTAssertNil(finder.current(analysis: analysis, image: image), "the ring is gone: the ranking is not shown as current")
    }

    /// #1406: Fit scale starts on with the file's scale and off once the person sets one, by typing Δq or on a ring. What they choose
    /// stays, whatever the scale is later; Start Over follows the scale again. Mutation: a fixed default, or a choice lost - red.
    @MainActor func testFitScaleFollowsTheScaleUntilChosen() async throws {
        let image = DemoDocuments.diffractionPattern()
        let analysis = DiffractionAnalysis(), finder = DiffractionPhaseFinder()
        analysis.bind(image)
        XCTAssertTrue(finder.fitsScale(analysis: analysis, image: image), "the file's scale")
        let bare = CalibratedImage(width: 8, height: 8, pixels: [Float](repeating: 0, count: 64), x: nil, y: nil, fileName: "no axis", source: "test",
                                   voltage: 200_000)
        analysis.typedDeltaQ = 0.0125
        XCTAssertFalse(finder.fitsScale(analysis: analysis, image: bare), "Δq typed")
        analysis.typedDeltaQ = nil
        let family = try XCTUnwrap(analysis.standardFamilies().first { $0.name == "{111}" })
        await analysis.fitRing(image: image, inner: 29, outer: 37, calibrateOn: family.family)?.value
        XCTAssertFalse(finder.fitsScale(analysis: analysis, image: image), "calibrated on Au {111}")
        await finder.run(analysis: analysis, image: image, candidates: candidates())?.value
        XCTAssertEqual(finder.result?.fitScale, false, "Rank holds the calibration")

        finder.setFitScale(true)
        XCTAssertTrue(finder.fitsScale(analysis: analysis, image: image))
        await finder.run(analysis: analysis, image: image, candidates: candidates())?.value
        XCTAssertEqual(finder.result?.fitScale, true)
        analysis.clearCalibration()
        finder.setFitScale(false)
        XCTAssertFalse(finder.fitsScale(analysis: analysis, image: image), "the choice stays on the file's scale")
        finder.startOver()
        XCTAssertTrue(finder.fitsScale(analysis: analysis, image: image))
    }

    /// #1446: the nanowire demo as it lands (GaAs, the file's scale, 0.0283 Å⁻¹ per pixel), its spots marked by Index, the scale held:
    /// GaAs explains most of them and stands first, alone. Red before: "GaAs explains 0 of 69 spots" (37 with the kit of #1406 alone). Mutation: `run` not passing the
    /// pattern's Δq - red.
    @MainActor func testTheNanowireDemoIsItsOwnPhaseWithTheScaleHeld() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.openDemo(.spotPattern)?.value
        try await waitUntil("the spot pattern to open", seconds: 60) { state.openItems.selected?.session.image != nil }
        let item = try XCTUnwrap(state.openItems.selected), image = try XCTUnwrap(item.session.image)
        let analysis = item.diffraction, finder = item.diffractionPhases
        analysis.bind(image)
        await analysis.index(image: image)?.value
        XCTAssertGreaterThan(analysis.spots.count, 50)
        XCTAssertTrue(finder.fitsScale(analysis: analysis, image: image), "the scale is the file's")
        finder.setFitScale(false)
        let own = PhaseCandidate(name: "the wire", structure: analysis.crystal.structure, source: .myPhases)
        await finder.run(analysis: analysis, image: image, candidates: candidates() + [own])?.value
        let result = try XCTUnwrap(finder.result, finder.refusal ?? "no ranking"), first = result.rows[0]
        let rows = result.rows.map { result.sentence(for: $0) }.joined(separator: "\n")
        XCTAssertEqual(first.name, "the wire", rows)
        XCTAssertFalse(result.isTied(first), rows)
        XCTAssertGreaterThan(3 * first.explained, 2 * first.measured, rows)
    }

    @MainActor func testTheCellsSayWhatTheRowSays() throws {
        let q = Array(try CrystalPresets.gold.kinematicReflections(kMax: 1.2, retainingAll: false).families.map(\.family.g).prefix(6))
        let result = try PhaseFinding.rank(.rings(q), candidates: candidates(), fitScale: false)
        let au = try XCTUnwrap(result.rows.first { $0.name == "Au" })
        XCTAssertEqual(result.rows.first?.name, "Au", "the scale held: gold first")
        XCTAssertEqual(DiffractionPhaseText.explains(au), "\(au.explained) of 6")
        let foil = PhaseFindingRow(id: 0, name: "Si", formula: "Si", spaceGroup: "Fd-3m", source: .myPhases, explained: 30, doubleDiffraction: 10,
                                   measured: 40, strongMissing: nil, strongExpected: nil, misfitPercent: nil, rmsDistance: 0.004, scale: 1,
                                   zoneAxis: nil, tie: 0, refusal: nil)
        XCTAssertEqual(DiffractionPhaseText.explains(foil), "30 + 10 of 40")
        XCTAssertEqual(DiffractionPhaseText.scale(au, fitScale: false), "fixed")
        XCTAssertEqual(DiffractionPhaseText.misfit(au), Num.fixed(au.misfitPercent ?? .nan, 1) + " %")
    }
}
