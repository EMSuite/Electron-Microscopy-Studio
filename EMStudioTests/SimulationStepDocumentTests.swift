//
//  SimulationStepDocumentTests.swift
//  What the HRTEM and CBED steps say and compute through the documents both apps share (`HRTEMDocument`, `CBEDDocument`), and where a crystal
//  turned by touch comes to rest (`ZoneAxisSettling`). Small runs; every number in the words is read from the run itself.
//

import XCTest
import DiffractoCore
import DiffractoGeometry
import simd
import TEMBase
import TEMCore
import TEMSession

nonisolated final class SimulationStepDocumentTests: XCTestCase {

    @MainActor private func analysis() -> DiffractionAnalysis {
        let analysis = DiffractionAnalysis()
        analysis.setCrystal(.phase(PhaseCrystal(id: "mp-149", name: "Si", structure: CrystalPresets.silicon)))
        analysis.setZoneAxis(SIMD3(1, 1, 0))
        analysis.typedBeamKV = 200
        return analysis
    }

    private func turned(_ start: CrystalOrientation, byDegrees angle: Double, about axis: SIMD3<Double>) throws -> CrystalOrientation {
        try CrystalOrientation(matrix: simd_double3x3(simd_quatd(angle: angle * .pi / 180, axis: simd_normalize(axis))) * start.matrix)
    }

    // MARK: Settling

    /// Mutation: the reach in radians; a crystal that jumps from far off; one that settles beside the axis or loses its turn in the plane.
    func testACrystalSettlesOnANearAxisAndOnlyThere() throws {
        let cell = CrystalPresets.silicon.cell
        let onAxis = try CrystalOrientation(zoneAxis: SIMD3(0, 1, 1), inPlaneAngle: 0.4, cell: cell)
        let sideways = onAxis.matrix.columns.0
        let near = ZoneAxisSettling.settled(try turned(onAxis, byDegrees: 2.9, about: sideways), cell: cell)
        XCTAssertEqual(simd_dot(near.beamDirection, onAxis.beamDirection), 1, accuracy: 1e-12)
        XCTAssertEqual(simd_dot(near.matrix.columns.0, onAxis.matrix.columns.0), 1, accuracy: 1e-9, "its turn in the plane stays")
        let far = try turned(onAxis, byDegrees: 3.1, about: sideways)
        XCTAssertEqual(ZoneAxisSettling.settled(far, cell: cell).matrix, far.matrix)
    }

    /// Mutation: an axis offered twice, or one that is none.
    func testEachCrystalSystemHasItsAxes() {
        let axes = ZoneAxisSettling.axes(for: CrystalPresets.silicon)
        XCTAssertEqual(axes.first, SIMD3(0, 0, 1))
        XCTAssertEqual(Set(axes).count, axes.count)
        XCTAssertFalse(axes.contains(.zero))
    }

    // MARK: HRTEM

    /// Mutation: a result said of waves of other settings; the vibrations' verb missing or left on a finished run.
    @MainActor func testTheHRTEMWordsFollowTheImage() async throws {
        let model = SimulationModel(), document = HRTEMDocument(analysis: analysis(), multislice: model)
        model.setThickness(nm: 1)
        XCTAssertEqual(document.plate, "No image yet")
        XCTAssertNil(document.report().verb, "a lattice at rest needs no button")
        await model.updateExitWaves(crystal: document.analysis.simulatedPhase, zoneAxis: document.analysis.simulation.zoneAxis)
        XCTAssertTrue(document.isCurrent)
        model.setDefocus(nm: 40)
        XCTAssertEqual(document.report(), STEMReport(status: .result, title: "Defocus 40 nm", detail: "Positive is underfocus."))
        model.useScherzerDefocus()
        XCTAssertTrue(document.report().title.hasSuffix("(Scherzer)"))

        model.setThermal(HRTEMThermal(sigmas: [14: 0.08], configurations: 2))
        XCTAssertFalse(document.isCurrent)
        XCTAssertEqual(document.report().status, .check)
        XCTAssertEqual(document.report().verb, .compute)
    }

    // MARK: CBED

    /// Mutation: the button on without a crystal; a pattern of another angle said to be current; the depth or the overlap left out.
    @MainActor func testTheCBEDWordsFollowTheRun() async throws {
        let empty = CBEDDocument(analysis: DiffractionAnalysis(), multislice: SimulationModel(), cbed: CBEDModel())
        XCTAssertEqual(empty.report().verbRefusal, "Add a phase to simulate.")

        let document = CBEDDocument(analysis: analysis(), multislice: SimulationModel(), cbed: CBEDModel())
        document.cbed.setConvergent(true)
        document.cbed.changeSettings {
            $0.largestThicknessNM = 2
            $0.angularStepMrad = 1
            $0.edgeMrad = 40
        }
        XCTAssertNil(document.blocker)
        XCTAssertEqual(document.report().verb, .compute)
        await document.compute()
        let pattern = try XCTUnwrap(document.cbed.pattern, document.cbed.failure ?? "no pattern")
        let index = try XCTUnwrap(document.cbed.shownIndex)
        XCTAssertEqual(document.plate, "CBED, \(UnitDisplay.number(pattern.thicknessesNM[index], digits: 3)) nm")
        XCTAssertNil(document.report().verb)
        XCTAssertEqual(document.report().title, document.plate)

        document.cbed.changeSettings { $0.semiangleMrad = 20 }
        XCTAssertNotNil(document.overlapSentence)
        XCTAssertEqual(document.report().status, .check)
        XCTAssertEqual(document.report().title, "Not of these settings")
        XCTAssertEqual(document.report().verb, .compute)
    }
}
