//
//  AgentDoorEELSTests.swift
//  The agent door's EELS room tools (#558), through a real door over MCP on the generated demo spectrum image opened as Help > Open Demo
//  Data opens it (a 16 × 16 low loss, no core loss): get_eels reads the room, set_eels, set_eels_edges and set_eels_region go through the
//  session calls the controls make and leave "An agent" Output lines, run_room presses Run, get_eels_spectrum and get_eels_maps give
//  the spectrum and the maps.
//

import Foundation
import ShellAgentDoor
import ShellEDXModel
import ShellLayout
import SpectroEELS
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class AgentDoorEELSTests: XCTestCase {
    @MainActor private var door: AgentDoor!
    @MainActor private var defaultsSuite = ""
    private let session = URLSession(configuration: .ephemeral)
    @MainActor private var keep: [AppState] = []

    @MainActor override func setUp() async throws {
        defaultsSuite = "agent-door-eels-tests-\(UUID().uuidString)"
        door = AgentDoor(appName: "macEM", appVersion: "test", preferredPort: 0, defaults: try XCTUnwrap(UserDefaults(suiteName: defaultsSuite)))
        door.register(MacTEMAgentDoor.allTools)
        door.runsAllowed = true
        door.setEnabled(true)
        try await waitUntil("the door to open", seconds: 5) { self.isListening }
    }

    @MainActor override func tearDown() async throws {
        door?.setEnabled(false)
        door = nil
        keep = []
        UserDefaults().removePersistentDomain(forName: defaultsSuite)
    }

    @MainActor private var isListening: Bool {
        if case .listening = door.status { return true }
        return false
    }

    @MainActor private func call(_ name: String, _ arguments: [String: Any] = [:]) async throws -> (refused: Bool, text: String, image: Bool) {
        guard case .listening(let port) = door.status else { throw XCTSkip("door not open") }
        var request = URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/mcp")))
        request.httpMethod = "POST"
        request.setValue("Bearer \(door.token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": name, "arguments": arguments],
        ])
        let (data, _) = try await session.data(for: request)
        let answer = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let result = try XCTUnwrap(answer["result"] as? [String: Any], String(decoding: data, as: UTF8.self))
        let content = (result["content"] as? [[String: Any]])?.first
        return (result["isError"] as? Bool ?? false, (content?["text"] as? String) ?? "", content?["type"] as? String == "image")
    }

    @MainActor private func json(_ text: String) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], text)
    }

    /// A window with the demo spectrum image open in the EELS room, its first pass ended.
    @MainActor private func eelsWindow() async throws -> AppState {
        let state = AppState(launch: LaunchOptions(arguments: []))
        keep.append(state)
        door.enroll(state) { [weak state] in state.map { MacTEMAgentDoor.summary(of: $0) } ?? [:] }
        await state.openDemo(.eels)?.value
        await state.eels.settled()
        try await waitUntil("the demo spectrum image to open", seconds: 60) { state.eels.hasImage && !state.eels.isBusy }
        XCTAssertEqual(state.navigation.workspaceArea, .eels)
        return state
    }

    /// Mutation: get_eels reading the spectra wrong, set_eels not reaching the mean free path, run_room not pressing Run, or the spectrum
    /// and the maps not given - red.
    @MainActor func testGetEELSRunAndTheMaps() async throws {
        let state = try await eelsWindow()
        let room = try json(try await call("get_eels").text)
        XCTAssertEqual(room["low_loss"] as? Bool, true)
        XCTAssertEqual(room["core_loss"] as? Bool, true, "the demo holds a core loss beside its low loss (#1088)")
        XCTAssertEqual((room["map_size"] as? [String: Any])?["width"] as? Int, state.eels.source?.image.nx)
        // The spectrum image's own scan pixel, as Info shows it (suite#198: the walk read the survey image's instead).
        let pixel = room["scan_pixel"] as? [String: Any]
        XCTAssertEqual(pixel?["per_pixel"] as? Double, state.eels.source?.scanPixelSize)
        XCTAssertEqual(pixel?["unit"] as? String, state.eels.source?.scanPixelUnit)
        XCTAssertNotNil(room["processing"] as? [String: Any])

        let mfp = try await call("set_eels", ["mfp": "given", "lambda_nm": 100])
        XCTAssertFalse(mfp.refused, mfp.text)
        XCTAssertEqual(state.eels.meanFreePath, .given(nanometres: 100))
        XCTAssertTrue(state.activityLog.messages.contains { $0.hasSuffix("An agent used EELS room settings (lambda_nm 100; mfp given).") },
                      "\(state.activityLog.messages)")

        // The estimate asks for the sample's density instead of taking one of its own (#1467).
        let estimate = try await call("set_eels", ["mfp": "estimate", "beam_energy": 200, "mfp_convergence": 0, "mfp_collection": 10])
        XCTAssertFalse(estimate.refused, estimate.text)
        let asked = try await call("get_eels")
        let processing = try XCTUnwrap(json(asked.text)["processing"] as? [String: Any])
        XCTAssertEqual(state.eels.meanFreePath, .iakoubovskii(density: nil))
        XCTAssertEqual((processing["mean_free_path"] as? [String: Any])?["needs"] as? String, "λ and t in nm need the density of your sample.")
        let typed = try await call("set_eels", ["mfp": "given", "lambda_nm": 100])
        XCTAssertFalse(typed.refused, typed.text)

        let ran = try await call("run_room")
        XCTAssertFalse(ran.refused, ran.text)
        XCTAssertEqual(try json(ran.text)["started"] as? String, "Run")
        await state.eels.settled()
        // The demo's own map is already on screen (stale once λ changed), so Run has landed only when the map is current again: a
        // wait on the map alone can return before Run's pass starts.
        try await waitUntil("Run to land", seconds: 120) {
            !state.eels.isBusy && state.eels.map != nil && MacTEMAgentDoor.stateWord(state.eels.thicknessState) == "current"
        }
        XCTAssertEqual(MacTEMAgentDoor.stateWord(state.eels.thicknessState), "current")

        let maps = try await call("get_eels_maps")
        XCTAssertTrue(maps.image, maps.text)
        let spectrum = try json(try await call("get_eels_spectrum").text)
        XCTAssertEqual(spectrum["spectrum_csv"] as? String, state.eels.spectrumCSV, "the export's own text")
    }

    /// Mutation: set_eels taking a backward signal range, maps the file cannot make, or iterations without Richardson-Lucy; set_eels_edges
    /// picking an edge the file has no core loss for - red; the Richardson-Lucy pick reaching the session - green.
    @MainActor func testSettingsAndTheirRefusals() async throws {
        let state = try await eelsWindow()
        let backward = try await call("set_eels", ["align_from": 5, "align_to": -5])
        XCTAssertTrue(backward.refused)
        let atomic = try await call("set_eels", ["maps": "atomicPercent"])
        XCTAssertTrue(atomic.refused, "no fit, no at% maps")
        XCTAssertNotEqual(state.eelsRoom.maps, .atomicPercent)
        let lone = try await call("set_eels", ["iterations": 20])
        XCTAssertTrue(lone.refused, "iterations are Richardson-Lucy's")

        let rl = try await call("set_eels", ["deconvolution": "richardsonLucy", "iterations": 20])
        XCTAssertFalse(rl.refused, rl.text)
        XCTAssertEqual(state.eels.deconvolutionChoice, .richardsonLucy(iterations: 20))

        // The demo's core loss runs 200 to 899 eV (#1088): Au has no edge there, so it is refused by name and nothing is picked.
        let edge = try await call("set_eels_edges", ["add": "Au"])
        XCTAssertTrue(edge.refused, "no Au edge in the demo's window")
        XCTAssertTrue(edge.text.contains("Au: "), edge.text)
        XCTAssertTrue(state.eels.pickedEdges.isEmpty)
    }

    /// A file of two core losses: an agent reads that there is no low loss and why Convolve is off, and Align is refused with the reason. Red before
    /// #1450: low_loss true, no reason and Align started.
    @MainActor func testAFileWithoutALowLossSaysSoToAnAgent() async throws {
        let state = try await eelsWindow()
        let core = try EELSControlsTests.core()
        let first = try LowLossSpectrumImage(nx: core.nx, ny: core.ny, channels: core.channels, storedCounts: core.storedCounts,
                                             energyOffsetEV: core.energyOffsetEV + 700, energyScaleEV: core.energyScaleEV)
        await state.eels.bind(LoadedEELS(fileName: "two-core-losses.dm4", image: first, beamEnergyKeV: 200, convergenceMrad: 0, collectionMrad: 10,
                                         origin: "planted, first", coreLoss: core, coreLossOrigin: "planted, second")).value
        await state.eels.settled()
        let room = try json(try await call("get_eels").text)
        XCTAssertEqual(room["low_loss"] as? Bool, false)
        XCTAssertEqual((room["fitting"] as? [String: Any])?["convolve_blocker"] as? String, "No low loss in this file: Convolve is off.")
        let align = try await call("set_eels", ["align": true])
        XCTAssertTrue(align.refused, align.text)
        XCTAssertFalse(state.eels.isBusy, "Align did not start")
    }

    /// Mutation: set_eels_region going around drawRegion, selectPin or removePin, or taking a backward rectangle - red.
    @MainActor func testRegions() async throws {
        let state = try await eelsWindow()
        let before = state.eels.pins.count
        let drawn = try await call("set_eels_region", ["region": "rectangle", "x0": 1, "y0": 1, "x1": 5, "y1": 4])
        XCTAssertFalse(drawn.refused, drawn.text)
        XCTAssertEqual(state.eels.pins.count, before + 1)
        let pin = try XCTUnwrap(state.eels.selectedPin)
        XCTAssertTrue(state.activityLog.messages.contains { $0.contains("  An agent used EELS region (region rectangle;") })

        let whole = try await call("set_eels_region", ["region": "whole"])
        XCTAssertFalse(whole.refused, whole.text)
        XCTAssertNil(state.eels.selectedPinID)
        let picked = try await call("set_eels_region", ["region": "pin", "pin": pin.name])
        XCTAssertFalse(picked.refused, picked.text)
        XCTAssertEqual(state.eels.selectedPinID, pin.id)
        let backward = try await call("set_eels_region", ["region": "ellipse", "x0": 5, "y0": 1, "x1": 2, "y1": 4])
        XCTAssertTrue(backward.refused)
        let removed = try await call("set_eels_region", ["region": "remove", "pin": pin.name])
        XCTAssertFalse(removed.refused, removed.text)
        XCTAssertFalse(state.eels.pins.contains { $0.id == pin.id })
        let gone = try await call("set_eels_region", ["region": "pin", "pin": pin.name])
        XCTAssertTrue(gone.refused)
    }
}
