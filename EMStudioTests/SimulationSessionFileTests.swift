//
//  SimulationSessionFileTests.swift
//  A Simulation document saves to and reopens from its session file (#908): the file holds the phase's frozen copy and the settings
//  (voltage, camera length, k_max, zone axis and turn or the orientation set by hand, the Simulation section's switches and excitation
//  error), and an Open of it makes a new Simulation document with the same pattern and spot list, whose ⌘S writes the same file. A
//  file from a newer build, or one that cannot be read, is refused by name and opens nothing. Red before: there was no session file
//  for a simulation, and an Open of one was refused as an unknown format.
//

import XCTest
import DiffractoCore
import Observation
import TEMCore
import TEMSession
@testable import EMStudio

nonisolated final class SimulationSessionFileTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("SimulationSessionFileTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A new simulation showing Au (the standard's structure as a library phase).
    @MainActor private func simulation(in state: AppState) async throws -> (OpenItem, CalibratedImage) {
        await state.newSimulation()?.value
        let item = try XCTUnwrap(state.openItems.selected)
        let image = try XCTUnwrap(item.session.image)
        let analysis = item.diffraction
        analysis.bind(image)
        analysis.setCrystal(.phase(PhaseCrystal(id: "test-au", name: "Au", structure: analysis.standard.structure)))
        return (item, image)
    }

    @MainActor private func reopened(_ url: URL, in state: AppState, besides item: OpenItem) async throws -> OpenItem {
        let before = Set(state.openItems.items.map(\.id))
        await state.open(urls: [url])?.value
        let new = state.openItems.items.filter { !before.contains($0.id) }
        XCTAssertEqual(new.count, 1, "one new document")
        let document = try XCTUnwrap(new.first)
        XCTAssertTrue(DemoDocuments.isSimulation(document.url))
        XCTAssertNotEqual(document.id, item.id)
        XCTAssertEqual(state.navigation.workspaceArea, .diffraction)
        return document
    }

    /// Mutation: a setting left out of the file or not applied (voltage, camera length, k_max, zone axis, turn, labels, double
    /// diffraction, excitation error), the phase not frozen, the reopened document not saving to its file.
    @MainActor func testASavedSimulationReopensWithTheSamePatternAndSpotList() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        let (item, image) = try await simulation(in: state)
        let analysis = item.diffraction
        analysis.typedBeamKV = 300
        XCTAssertTrue(analysis.setCameraLength(mm: 800))
        analysis.setKMax(2.5)
        XCTAssertTrue(analysis.setExcitationError(0.03))
        analysis.simulation.showsLabels = false
        analysis.simulation.doubleDiffraction = true
        analysis.setZoneAxis(SIMD3(1, 1, 0))
        analysis.setTurn(degrees: 15)
        let rows = item.simulatedSpotRows(image: image)
        XCTAssertFalse(rows.isEmpty)

        let url = folder.appendingPathComponent("Au 110.\(SimulationSessionFile.fileExtension)")
        let titled = expectation(description: "the title follows the save")
        withObservationTracking { _ = state.simulationTitle } onChange: { titled.fulfill() }
        try SimulationSessions.write(item, to: url)
        await fulfillment(of: [titled], timeout: 1)
        XCTAssertEqual(state.simulationTitle?.hasSuffix(", Au 110"), true, state.simulationTitle ?? "no title")
        XCTAssertEqual(SimulationSessions.file(of: item), url)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("\"kind\" : \"simulation\""), text)

        let document = try await reopened(url, in: state, besides: item)
        let again = document.diffraction
        XCTAssertEqual(again.crystal.phaseID, "test-au")
        XCTAssertEqual(again.crystal.name, "Au")
        XCTAssertEqual(again.crystal.structure.fingerprint, analysis.crystal.structure.fingerprint, "the frozen copy")
        XCTAssertEqual(again.typedBeamKV, 300)
        XCTAssertEqual(again.cameraLengthMM, 800)
        XCTAssertEqual(again.kMax, 2.5)
        XCTAssertEqual(again.simulation.excitationError, 0.03)
        XCTAssertFalse(again.simulation.showsLabels)
        XCTAssertTrue(again.simulation.doubleDiffraction)
        XCTAssertEqual(again.simulation.zoneAxis, SIMD3(1, 1, 0))
        XCTAssertEqual(again.simulation.inPlaneDegrees, 15)
        XCTAssertTrue(again.simulation.isShown)

        let reimage = try XCTUnwrap(document.session.image)
        let same = document.simulatedSpotRows(image: reimage)
        XCTAssertEqual(same.map(\.hkl), rows.map(\.hkl), "the same spot list")
        for (a, b) in zip(same, rows) {
            XCTAssertEqual(a.radiusPx, b.radiusPx, accuracy: 1e-9)
            XCTAssertEqual(try XCTUnwrap(a.radiusMM), try XCTUnwrap(b.radiusMM), accuracy: 1e-9)
        }
        XCTAssertEqual(SimulationSessions.file(of: document), url, "⌘S writes the file it came from")
        XCTAssertEqual(SimulationSessions.saveTitle(for: document), "Save Simulation", "no panel: no ellipsis")
    }

    /// #1233: the specimen and the HRTEM, CBED and STEM settings come back (schema 2), and a schema 1 file still opens, at the
    /// models' defaults. Red before: the reopened document was kinematic at 10 nm with the default optics and a Parallel beam.
    /// Mutation: a model's setting left out of the file or not applied; a file with models readable by a schema 1 reader.
    @MainActor func testTheSpecimenAndTheSimulationsSettingsComeBack() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        let (item, _) = try await simulation(in: state)
        item.multislice.setThickness(nm: 35)
        item.multislice.setDynamical(true)
        XCTAssertTrue(item.multislice.changeOptics { $0.csMM = 0.001; $0.focalSpreadNM = 3; $0.apertureMrad = 12 })
        item.multislice.setDefocus(nm: -8)
        XCTAssertTrue(item.multislice.setThermal(HRTEMThermal(sigmas: [79: 0.08], configurations: 40)))
        item.multislice.setMarksColumns(true)
        item.cbed.setConvergent(true)
        XCTAssertTrue(item.cbed.changeSettings { $0.semiangleMrad = 6.5; $0.largestThicknessNM = 120 })
        XCTAssertTrue(item.stem.changeSettings { $0.semiangleMrad = 20; $0.scanStepAngstrom = 0.3 })
        XCTAssertTrue(item.stem.setBand(STEMBand(inner: 70, outer: 150)))

        let url = folder.appendingPathComponent("Au models.\(SimulationSessionFile.fileExtension)")
        try SimulationSessions.write(item, to: url)
        let saved = try SimulationSessionFile.read(try Data(contentsOf: url), name: url.lastPathComponent)
        XCTAssertEqual(saved.schema, 2)
        XCTAssertEqual(saved.minReaderSchema, 2, "a schema 1 reader refuses it as newer, and does not open it at the defaults")
        XCTAssertNotNil(saved.models)

        let document = try await reopened(url, in: state, besides: item)
        XCTAssertEqual(document.multislice.thicknessNM, 35)
        XCTAssertTrue(document.multislice.isDynamical)
        XCTAssertEqual(document.multislice.optics, item.multislice.optics)
        XCTAssertEqual(document.multislice.defocusNM, -8)
        XCTAssertEqual(document.multislice.thermal, HRTEMThermal(sigmas: [79: 0.08], configurations: 40))
        XCTAssertTrue(document.multislice.marksColumns)
        XCTAssertTrue(document.cbed.isConvergent)
        XCTAssertEqual(document.cbed.settings, item.cbed.settings)
        XCTAssertEqual(document.stem.settings, item.stem.settings)
        XCTAssertNil(document.stem.detector, "the custom band")
        XCTAssertEqual(document.stem.band, STEMBand(inner: 70, outer: 150))

        // A schema 1 file: no models, a reader of schema 1 is enough, and it opens with the models at their defaults.
        let old = SimulationSessionFile(analysis: item.diffraction)
        XCTAssertNil(old.models)
        XCTAssertEqual(old.minReaderSchema, 1)
        let oldURL = folder.appendingPathComponent("Au old.\(SimulationSessionFile.fileExtension)")
        try old.encoded().write(to: oldURL)
        let plain = try await reopened(oldURL, in: state, besides: document)
        XCTAssertFalse(plain.multislice.isDynamical)
        XCTAssertEqual(plain.multislice.thicknessNM, SimulationSpecimen.defaultThicknessNM)
        XCTAssertFalse(plain.cbed.isConvergent)

        // A setting that is no number is refused by name.
        var broken = saved
        broken.models?.thicknessNM = -1
        XCTAssertThrowsError(try SimulationSessionFile.read(try broken.encoded(), name: "broken.emsim"))
    }

    /// Mutation: the orientation set by hand not saved, or the typed zone axis drawn in its place on reopening.
    @MainActor func testAnOrientationSetByHandComesBack() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        let (item, _) = try await simulation(in: state)
        XCTAssertTrue(item.diffraction.tilt(down: 2, across: 1))
        let drawn = try XCTUnwrap(item.diffraction.drawnOrientation)
        let url = folder.appendingPathComponent("tilted.emsim")
        try SimulationSessions.write(item, to: url)

        let document = try await reopened(url, in: state, besides: item)
        XCTAssertEqual(document.diffraction.drawnOrientation, drawn)
        XCTAssertTrue(document.diffraction.isTurnedByHand)
    }

    /// Mutation: a newer file read as this version's, a damaged one opened at defaults, the refusal not naming the file, a refused
    /// file leaving a document behind.
    @MainActor func testANewerOrUnreadableFileIsRefusedByName() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        let newer = folder.appendingPathComponent("from the future.emsim")
        try Data(#"{"kind": "simulation", "schema": 3, "minReaderSchema": 3}"#.utf8).write(to: newer)
        let damaged = folder.appendingPathComponent("damaged.emsim")
        try Data("not a simulation".utf8).write(to: damaged)

        XCTAssertThrowsError(try SimulationSessionFile.read(try Data(contentsOf: newer), name: "from the future.emsim")) { error in
            XCTAssertEqual(error as? SimulationSessionFile.Refusal, .newer(name: "from the future.emsim", reader: 3))
        }

        await state.open(urls: [newer])?.value
        let first = try XCTUnwrap(state.errorMessage)
        XCTAssertTrue(first.contains("from the future.emsim") && first.contains("newer version"), first)
        state.errorMessage = nil

        await state.open(urls: [damaged])?.value
        let second = try XCTUnwrap(state.errorMessage)
        XCTAssertTrue(second.contains("damaged.emsim") && second.contains("cannot be opened as a simulation"), second)
        XCTAssertTrue(state.openItems.items.isEmpty, "nothing opened")

        // A zone axis of zeros, or a camera length that is no number, is refused too.
        var file = SimulationSessionFile(phase: nil, beamKV: 200, cameraLengthMM: 500, kMax: 3, zoneAxis: SIMD3(0, 0, 0), turnDegrees: 0,
                                         orientation: nil, showsLabels: true, doubleDiffraction: false, excitationError: 0.02)
        XCTAssertThrowsError(try SimulationSessionFile.read(try file.encoded(), name: "zero.emsim"))
        file.zoneAxis = [0, 0, 1]
        file.cameraLengthMM = -1
        XCTAssertThrowsError(try SimulationSessionFile.read(try file.encoded(), name: "negative.emsim"))
        file.cameraLengthMM = 500
        XCTAssertEqual(try SimulationSessionFile.read(try file.encoded(), name: "fine.emsim"), file)
    }

    /// #1054: the hkl labels mode comes back as saved (All no longer reopens on Strongest), `showsLabels` still says whether any
    /// label is drawn for older readers, and a file from before the field reads as `showsLabels` says. Mutation: the mode not
    /// written, or an old file read as All - red.
    @MainActor func testTheHKLLabelModeComesBack() throws {
        for mode in HKLLabelMode.allCases {
            let file = SimulationSessionFile(phase: nil, beamKV: 200, cameraLengthMM: 500, kMax: 3, zoneAxis: SIMD3(0, 0, 1), turnDegrees: 0,
                                             orientation: nil, showsLabels: true, labelMode: mode, doubleDiffraction: false, excitationError: 0.02)
            let read = try SimulationSessionFile.read(try file.encoded(), name: "\(mode).emsim")
            XCTAssertEqual(read.hklLabelMode, mode)
            XCTAssertEqual(read.showsLabels, mode != .off, "older readers see whether labels are drawn")
            let analysis = DiffractionAnalysis()
            read.apply(to: analysis)
            XCTAssertEqual(analysis.simulation.labelMode, mode)
            XCTAssertEqual(SimulationSessionFile(analysis: analysis).labelMode, mode.rawValue)
        }
        for (shows, mode) in [(true, HKLLabelMode.strongest), (false, .off)] {
            let file = SimulationSessionFile(phase: nil, beamKV: 200, cameraLengthMM: 500, kMax: 3, zoneAxis: SIMD3(0, 0, 1), turnDegrees: 0,
                                             orientation: nil, showsLabels: shows, doubleDiffraction: false, excitationError: 0.02)
            var json = try XCTUnwrap(try JSONSerialization.jsonObject(with: try file.encoded()) as? [String: Any])
            json.removeValue(forKey: "labelMode")
            let old = try SimulationSessionFile.read(try JSONSerialization.data(withJSONObject: json), name: "old.emsim")
            XCTAssertNil(old.labelMode)
            XCTAssertEqual(old.hklLabelMode, mode)
        }
    }
}
