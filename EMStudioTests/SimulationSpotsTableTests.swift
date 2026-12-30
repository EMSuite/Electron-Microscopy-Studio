//
//  SimulationSpotsTableTests.swift
//  A Simulation document's Microscope section and Spots table (#907): the camera length sets R in mm, R = λ L |g|, in the table and
//  its CSV at once, and a measured pattern's Index rows carry R px times the camera's pixel pitch. Au (2 0 0) down [0 0 1] on a new
//  simulation is |g| = 2 / 4.0782 Å⁻¹ (39.2330 px at 0.0125 Å⁻¹/px); at 200 kV (λ 0.0250793 Å) and the default 500 mm it is 6.149 mm
//  out, 12.30 mm at 1 000 mm. Red before: a simulation had no Spots table, no camera length and no R in mm.
//

import XCTest
import DiffractoCore
import DiffractoGeometry
import TEMBase
import TEMCore
import TEMImages
import TEMSession
@testable import EMStudio

nonisolated final class SimulationSpotsTableTests: XCTestCase {

    /// Mutation: L in m or µm, λ at another voltage, q from another scale, the camera length not read at once, double diffraction
    /// listed, the rows not strongest first, a nonsense camera length kept.
    @MainActor func testTheSimulatedSpotsCarryRInMillimetresFromTheCameraLength() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.newSimulation()?.value
        let item = try XCTUnwrap(state.openItems.selected)
        let image = try XCTUnwrap(item.session.image)
        let analysis = item.diffraction
        analysis.bind(image)
        analysis.simulation.doubleDiffraction = true
        XCTAssertEqual(analysis.cameraLengthMM, 500)

        let rows = analysis.simulatedSpotRows(image: image)
        XCTAssertFalse(rows.isEmpty)
        XCTAssertEqual(rows.map(\.number), Array(1...rows.count))
        guard case .success(let spots) = try XCTUnwrap(analysis.simulatedSpots(image: image)) else { return XCTFail("no spots") }
        XCTAssertEqual(rows.count, spots.filter { !$0.isDoubleDiffraction }.count, "double diffraction's spots have no intensity: not listed")
        let intensities = rows.compactMap { row in spots.first { $0.hkl == row.hkl }?.intensity }
        XCTAssertTrue(zip(intensities, intensities.dropFirst()).allSatisfy { $0 >= $1 }, "strongest first")

        let lambda = RingCalibration.wavelengthAngstroms(volts: 200_000)
        XCTAssertEqual(lambda, 0.0250793, accuracy: 1e-6)
        let g200 = 2 / 4.0782
        let row = try XCTUnwrap(rows.first { $0.hkl == MillerIndex(2, 0, 0) })
        XCTAssertEqual(row.radiusPx, g200 / 0.0125, accuracy: 1e-9)
        XCTAssertEqual(row.q, g200, accuracy: 1e-9)
        XCTAssertEqual(row.d, 4.0782 / 2, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(row.radiusMM), lambda * 500 * g200, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(row.radiusMM), 6.149, accuracy: 0.001)
        XCTAssertNil(row.dExpected, "a simulated spot is its own reflection")
        XCTAssertEqual(row.phase, analysis.crystal.name)

        XCTAssertTrue(analysis.setCameraLength(mm: 1_000))
        let moved = try XCTUnwrap(analysis.simulatedSpotRows(image: image).first { $0.hkl == MillerIndex(2, 0, 0) })
        XCTAssertEqual(try XCTUnwrap(moved.radiusMM), lambda * 1_000 * g200, accuracy: 1e-9)
        XCTAssertEqual(moved.id, row.id, "the same reflection keeps its row")
        for bad in [0, -5, .nan, .infinity, 1e9] as [Double] {
            XCTAssertFalse(analysis.setCameraLength(mm: bad), "\(bad) mm")
        }
        XCTAssertFalse(analysis.setCameraLength(mm: nil))
        XCTAssertEqual(analysis.cameraLengthMM, 1_000)

        // The CSV: the settings line, the table's columns, R in mm in its column.
        let csv = analysis.simulatedSpotsExportText(image: image).split(separator: "\n").map(String.init)
        XCTAssertEqual(csv[0], "# \(AppName.writer) diffraction spots")
        XCTAssertTrue(csv[2].hasPrefix("# simulation: \(analysis.crystal.name) [0 0 1], turn 0°, 200 kV, L 1000 mm"), csv[2])
        XCTAssertEqual(csv[3], PatternIndexing.csvColumns)
        XCTAssertEqual(csv.count, 4 + rows.count)
        let line = try XCTUnwrap(csv.first { $0.hasPrefix("\(moved.number),2 0 0,") }).split(separator: ",", omittingEmptySubsequences: false)
        XCTAssertEqual(try XCTUnwrap(Double(line[3])), lambda * 1_000 * g200, accuracy: 1e-7)

        // Turned by hand it is on no typed axis. Mutation: the tilted spots under "[0 0 1], turn 0°".
        analysis.turnByHand(to: ZoneAxisOverlay.tilted(try XCTUnwrap(analysis.drawnOrientation), drag: SIMD2(40, 0)))
        let turned = analysis.simulatedSpotsExportText(image: image).split(separator: "\n").map(String.init)
        XCTAssertTrue(turned[2].contains("2.0° from") && turned[2].contains("set by hand"), turned[2])
        XCTAssertFalse(turned[2].contains("turn 0°"), turned[2])
    }

    /// A dynamical pattern's file lists the beams the table lists, with their intensities. Mutation: the kinematic spots in their place.
    @MainActor func testTheCSVOfADynamicalPatternHasItsBeams() async throws {
        let item = try await Self.simulation()
        await item.multislice.updateExitWaves(crystal: item.diffraction.simulatedPhase, zoneAxis: item.diffraction.simulation.zoneAxis)
        let image = try XCTUnwrap(item.session.image)
        item.diffraction.bind(image)
        let beams = try XCTUnwrap(item.dynamicalBeams), rows = item.simulatedSpotRows(image: image)
        let csv = item.diffraction.simulatedSpotsExportText(image: image, dynamical: beams).split(separator: "\n").map(String.init)
        XCTAssertTrue(csv[2].contains("Dynamical"), csv[2])
        XCTAssertEqual(csv[3], PatternIndexing.csvColumns + ",dynamical_percent")
        XCTAssertEqual(csv.count, 4 + rows.count)
        let first = try XCTUnwrap(rows.first), written = try XCTUnwrap(csv[4].split(separator: ",").last.flatMap { Double($0) })
        XCTAssertEqual(written, try XCTUnwrap(first.dynamicalPercent), accuracy: 1e-6)
    }

    @MainActor private static func simulation() async throws -> OpenItem {
        let items = OpenItems(frameReader: ImageFileReading.readFrame(_:_:), reader: ImageFileReading.read(_:)), url = DemoDocuments.simulationURL(1)
        _ = items.open(urls: [url])
        await items.settled()
        let item = try XCTUnwrap(items.items.first)
        item.diffraction.setCrystal(.phase(PhaseCrystal(id: "mp-149", name: "Si", structure: CrystalPresets.silicon)))
        item.diffraction.setZoneAxis(SIMD3(1, 1, 0))
        item.diffraction.simulation.isShown = true
        item.lens.setVoltage(kV: 200)
        item.multislice.setThickness(nm: 2)
        item.multislice.setDynamical(true)
        return item
    }

    /// The table writes R in mm to three decimals, a dash without it, and VoiceOver hears the unit (a measured pattern's rows read R px
    /// times the pixel pitch: `DiffractionIndexTests.testTheSpotsTableListsIndexsSpotsAndItsCSVHasItsColumns`). Mutation: the column's words lost, mm to
    /// two decimals.
    func testTheRInMillimetresColumn() throws {
        let row = PatternIndexing.SpotRow(id: UUID(), number: 1, hkl: MillerIndex(1, 1, 1), radiusPx: 120, radiusMM: 1.8, q: 0.5, d: 2,
                                          dExpected: nil, deltaPercent: nil, phase: "Au")
        XCTAssertEqual(DiffractionSpotFormat.cell(.radiusMM, row, locale: Locale(identifier: "en_US")), "1.800")
        XCTAssertEqual(DiffractionSpotFormat.cell(.radiusMM, row, locale: Locale(identifier: "de_DE")), "1,800")
        let none = PatternIndexing.SpotRow(id: UUID(), number: 2, hkl: nil, radiusPx: 80, q: 0.8, d: 1.25, dExpected: nil,
                                           deltaPercent: nil, phase: "")
        XCTAssertEqual(DiffractionSpotFormat.cell(.radiusMM, none), UnitDisplay.noValue)
        XCTAssertEqual(DiffractionSpotFormat.Column.radiusMM.spoken, "radius, millimetres")
        XCTAssertEqual(DiffractionSpotFormat.Column.radiusMM.title, "R (mm)")
    }
}
