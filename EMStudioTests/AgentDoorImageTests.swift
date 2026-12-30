//
//  AgentDoorImageTests.swift
//  The agent door's Image room tools (#558), through a real door over MCP on the demo lattice (Help > Open Demo Data: 512 × 512 at
//  0.0123 nm/px with five planted discs) and the generated SEM image: get_image_room reads the room, set_marks measures as a drag does,
//  get_profile gives Export Profile…'s text, set_particles finds the five discs, set_image_room sets the tool and refuses a frame on
//  a single image.
//

import Foundation
import ImagoCore
import ShellAgentDoor
import ShellLayout
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class AgentDoorImageTests: XCTestCase {
    @MainActor private var door: AgentDoor!
    @MainActor private var defaultsSuite = ""
    private let session = URLSession(configuration: .ephemeral)
    @MainActor private var keep: [AppState] = []

    @MainActor override func setUp() async throws {
        defaultsSuite = "agent-door-image-tests-\(UUID().uuidString)"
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

    /// A window with `demo` open in the Image room, its picture drawn (the canvas holds the raw range the Level slider spans).
    @MainActor private func imageWindow(_ demo: DemoDocument = .lattice) async throws -> AppState {
        let state = AppState(launch: LaunchOptions(arguments: []))
        keep.append(state)
        door.enroll(state) { [weak state] in state.map { MacTEMAgentDoor.summary(of: $0) } ?? [:] }
        await state.openDemo(demo)?.value
        try await waitUntil("the demo image to open", seconds: 60) {
            state.openItems.selected?.session.image != nil && state.openItems.selected?.presentation.canvas != nil
        }
        XCTAssertEqual(state.navigation.workspaceArea, .image)
        return state
    }

    /// Set Scale through the door (#1317): a line of 100 px known to span 50 µm gives 0.5 µm/px through the call Apply makes; the room
    /// then reads Set by hand, a mark reads in µm and an export's source carries the sentence; use_file_calibration takes it back.
    /// Mutation: the door setting the axes around `OpenItem.setScale` (no record, marks not restated) - red.
    @MainActor func testSetScaleAndBackToTheFilesCalibration() async throws {
        let state = try await imageWindow()
        let item = try XCTUnwrap(state.openItems.selected)
        _ = try await call("set_marks", ["add": "distance", "points": "100 100 200 100"])
        let half = try await call("set_image_room", ["scale_pixels": 100, "scale_length": 50])
        XCTAssertTrue(half.refused, "the three go together")
        XCTAssertNil(item.session.handScale)

        let set = try await call("set_image_room", ["scale_pixels": 100, "scale_length": 50, "scale_unit": "µm"])
        XCTAssertFalse(set.refused, set.text)
        let room = try json(set.text)
        XCTAssertEqual(room["calibration_source"] as? String, "Set by hand")
        let hand = try XCTUnwrap(room["hand_scale"] as? [String: Any])
        XCTAssertEqual(hand["per_pixel"] as? Double ?? 0, 0.5, accuracy: 1e-12)
        XCTAssertEqual(hand["sentence"] as? String, "Pixel size set by hand from a line of 100 px = 50 µm")
        let value = try XCTUnwrap((room["marks"] as? [[String: Any]])?.first?["value"] as? String)
        XCTAssertTrue(value.contains("µm"), value)
        XCTAssertEqual(item.session.image?.x?.unit, "µm")
        XCTAssertEqual(item.summary?.x?.unit, "µm", "the header line follows")
        XCTAssertEqual(item.measurements.handScale?.unit, "µm")
        XCTAssertTrue(item.session.image?.notes.contains("Pixel size set by hand from a line of 100 px = 50 µm") == true,
                      "an export's source carries the image's notes")
        XCTAssertEqual(item.session.fileX?.unit, "nm", "the Info panel keeps what the file said")
        XCTAssertTrue(state.activityLog.messages.contains { $0.hasSuffix("Scale set by hand: 0.5 µm/px") }
                      || state.statusText.hasSuffix("0.5 µm/px") || state.statusText.hasSuffix("0,5 µm/px"),
                      "the status line names the scale (#1322): \(state.statusText)")

        let back = try json(try await call("set_image_room", ["use_file_calibration": true]).text)
        XCTAssertEqual(back["calibration_source"] as? String, "The file")
        XCTAssertTrue(back["hand_scale"] is NSNull)
        XCTAssertEqual(item.session.image?.x?.unit, "nm")
        XCTAssertNil(item.measurements.handScale)
    }

    /// A Velox file of several detectors (#1202): get_image_room names its images and what was not read, set_image_room image shows
    /// one, with its frames, and an unknown name is refused with the names there are.
    /// Mutation: image not selecting the item, or frame moving the image shown before - red.
    @MainActor func testTheImagesOfAVeloxFile() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        keep.append(state)
        door.enroll(state) { [weak state] in state.map { MacTEMAgentDoor.summary(of: $0) } ?? [:] }
        let file = try XCTUnwrap(Bundle(for: AgentDoorImageTests.self).url(forResource: "velox-detectors", withExtension: "emd"))
        await state.open(urls: [file])?.value
        let room = try json(try await call("get_image_room").text)
        let images = try XCTUnwrap(room["images"] as? [[String: Any]])
        XCTAssertEqual(images.compactMap { $0["name"] as? String }, ["HAADF", "DF4", "BF", "DF4 2", "iDPC"])
        XCTAssertEqual(images.compactMap { $0["shown"] as? Bool }, [true, false, false, false, false])
        XCTAssertTrue((room["images_not_read"] as? String)?.contains("DPC (stored as complex numbers") == true, "\(room)")

        let unknown = try await call("set_image_room", ["image": "DF9"])
        XCTAssertTrue(unknown.refused && unknown.text.contains("HAADF, DF4, BF, DF4 2, iDPC"), unknown.text)
        let set = try await call("set_image_room", ["image": "DF4", "frame": 2])
        XCTAssertFalse(set.refused, set.text)
        let item = try XCTUnwrap(state.openItems.selected)
        XCTAssertEqual(item.part?.name, "DF4")
        XCTAssertEqual(item.requestedFrame, 1)
        try await waitUntil("frame 2 to land") { item.frame == 1 }
    }

    /// Mutation: set_marks going around ImageMeasurements.add, numbering the marks off by one, or taking a wrong number of points;
    /// get_profile not giving ProfileCSV's text; width not reaching the profile - red.
    @MainActor func testMarksAndTheProfile() async throws {
        let state = try await imageWindow()
        let item = try XCTUnwrap(state.openItems.selected)
        let room = try json(try await call("get_image_room").text)
        XCTAssertEqual(room["width"] as? Int, 512)
        XCTAssertEqual((room["marks"] as? [Any])?.count, 0)
        XCTAssertTrue(room["stack"] is NSNull, "the lattice is one image")

        let added = try await call("set_marks", ["add": "distance", "points": "100 100 200 100"])
        XCTAssertFalse(added.refused, added.text)
        XCTAssertEqual(item.measurements.marks.count, 1)
        let mark = try XCTUnwrap((try json(added.text)["marks"] as? [[String: Any]])?.first)
        XCTAssertEqual(mark["number"] as? Int, 1)
        XCTAssertEqual(mark["selected"] as? Bool, true, "a new mark is selected, as after a drag")
        let value = try XCTUnwrap(mark["value"] as? String)
        XCTAssertTrue(value.contains("nm") && value.hasSuffix("100 px"), value)
        XCTAssertTrue(state.activityLog.messages.contains { $0.hasSuffix("An agent used Image marks (add distance; points 100 100 200 100).") },
                      "\(state.activityLog.messages)")

        let short = try await call("set_marks", ["add": "angle", "points": "1 1 2 2"])
        XCTAssertTrue(short.refused, "an angle takes three points")
        XCTAssertEqual(item.measurements.marks.count, 1)

        let profile = try await call("set_marks", ["add": "profile", "points": "50 256 450 256", "width": 3])
        XCTAssertFalse(profile.refused, profile.text)
        XCTAssertEqual(item.measurements.marks.last?.kind, .profile)
        XCTAssertEqual(item.measurements.marks.last?.width, 3)
        let csv = try json(try await call("get_profile", ["mark": 2]).text)
        XCTAssertEqual(csv["mark"] as? Int, 2)
        XCTAssertGreaterThan(csv["samples"] as? Int ?? 0, 0)
        XCTAssertTrue((csv["csv"] as? String)?.contains("line profile") == true)
        let notProfile = try await call("get_profile", ["mark": 1])
        XCTAssertTrue(notProfile.refused, "mark 1 is a distance")

        let width = try await call("set_marks", ["select": 1, "width": 5])
        XCTAssertTrue(width.refused, "a distance has no width")
        let gone = try await call("set_marks", ["remove": "1"])
        XCTAssertFalse(gone.refused, gone.text)
        XCTAssertEqual(item.measurements.marks.map(\.kind), [.profile])
        let missing = try await call("set_marks", ["remove": "4"])
        XCTAssertTrue(missing.refused)
    }

    /// What an agent removes, Edit > Undo brings back, as after the room's own Remove All (#1268). Red before: the door passed no
    /// undo manager, so the marks a person placed by hand were gone for good.
    @MainActor func testUndoRestoresTheMarksAnAgentRemoved() async throws {
        let state = try await imageWindow()
        let undo = UndoManager()
        state.undoManager = undo
        let item = try XCTUnwrap(state.openItems.selected)
        for points in ["100 100 200 100", "100 150 200 150"] {
            let added = try await call("set_marks", ["add": "distance", "points": points])
            XCTAssertFalse(added.refused, added.text)
        }
        let before = item.measurements.marks.map(\.id)
        let gone = try await call("set_marks", ["remove": "all"])
        XCTAssertFalse(gone.refused, gone.text)
        XCTAssertTrue(item.measurements.marks.isEmpty)
        XCTAssertTrue(undo.canUndo, "the removal registered an undo")
        undo.undo()
        XCTAssertEqual(item.measurements.marks.map(\.id), before)
    }

    /// Mutation: set_particles' threshold not mapped onto the Level slider's fraction, show not pressing Show Objects, or the
    /// counts not the report's; a threshold taken under Otsu - red.
    @MainActor func testParticlesFindTheFivePlantedDiscs() async throws {
        let state = try await imageWindow()
        let item = try XCTUnwrap(state.openItems.selected)
        let range = try XCTUnwrap(item.presentation.canvas?.rawRange)
        let otsu = try await call("set_particles", ["method": "otsu", "threshold": 2500])
        XCTAssertTrue(otsu.refused, "Otsu chooses the level")
        XCTAssertEqual(item.particles.settings.method, .automatic, "a refused call changes nothing")
        let level = try await call("set_particles", ["method": "automatic", "threshold": 2500])
        XCTAssertTrue(level.refused, "the automatic outlines take no level")

        let shown = try await call("set_particles", ["polarity": "bright", "threshold": 2500, "show": true])
        XCTAssertFalse(shown.refused, shown.text)
        XCTAssertEqual(item.particles.settings.method, .manual, "a level alone asks for the manual method")
        XCTAssertEqual(item.particles.settings.thresholdFraction,
                       (2500 - Double(range.lowerBound)) / Double(range.upperBound - range.lowerBound), accuracy: 1e-9)
        await item.particles.settled()
        try await waitUntil("Show Objects to land", seconds: 60) { item.particles.report != nil && !item.particles.isComputing }
        let room = try json(try await call("get_image_room").text)
        let result = try XCTUnwrap((room["particles"] as? [String: Any])?["result"] as? [String: Any])
        XCTAssertEqual(result["counted"] as? Int, 5, "the five planted discs")
        XCTAssertEqual(result["current"] as? Bool, true)

        let table = try json(try await call("get_particles", ["sort": "area"]).text)
        let objects = try XCTUnwrap(table["objects"] as? [[String: Any]])
        XCTAssertEqual(objects.count, 5)
        XCTAssertGreaterThan(objects.first?["area"] as? Double ?? 0, objects.last?["area"] as? Double ?? 0, "largest first")
        let csv = try json(try await call("get_particles", ["csv": true]).text)
        XCTAssertEqual(csv["csv"] as? String, ParticleFormat.csv(try XCTUnwrap(item.particles.report),
                                                                 scale: ParticleCompute.scale(of: try XCTUnwrap(item.session.image)),
                                                                 fileName: try XCTUnwrap(item.session.image).fileName))

        let region = try await call("set_particles", ["region": "0 0 300 300"])
        XCTAssertFalse(region.refused, region.text)
        XCTAssertEqual(item.particles.settings.region?.width, 300)
        XCTAssertFalse(item.particles.isCurrent, "a new region makes the objects stale")
        let whole = try await call("set_particles", ["whole_image": true])
        XCTAssertFalse(whole.refused, whole.text)
        XCTAssertNil(item.particles.settings.region)
        let unknown = try await call("set_particles", ["select": 99])
        XCTAssertTrue(unknown.refused)
    }

    /// The settings of one call are one step of Edit > Undo, and Show Objects in it is none. Red before: no undo.
    @MainActor func testOneCallOfSetParticlesIsOneStep() async throws {
        let state = try await imageWindow()
        let item = try XCTUnwrap(state.openItems.selected), undo = UndoManager()
        undo.groupsByEvent = false
        state.undoManager = undo
        undo.beginUndoGrouping()
        let changed = try await call("set_particles", ["polarity": "dark", "minimum_area": 9, "region": "0 0 300 300", "show": true])
        undo.endUndoGrouping()
        XCTAssertFalse(changed.refused, changed.text)
        await item.particles.settled()
        XCTAssertEqual(undo.undoActionName, "Change Particle Settings")
        undo.undo()
        XCTAssertEqual(item.particles.settings, ParticleSettings())
        XCTAssertFalse(undo.canUndo)
    }

    /// `select` names an object of the last table read, so a call that changes the settings or makes a new table is refused with it, whole.
    /// Red under: the number put on the objects that the call's settings brought back.
    @MainActor func testANumberIsNotPutOnOtherObjects() async throws {
        let state = try await imageWindow()
        let item = try XCTUnwrap(state.openItems.selected)
        for polarity in ["dark", "bright"] {
            _ = try await call("set_particles", ["polarity": polarity, "show": true])
            await item.particles.settled()
        }
        let number = Int(try XCTUnwrap(item.particles.report?.objects.first).id)
        let mixed = try await call("set_particles", ["polarity": "dark", "select": number])
        XCTAssertTrue(mixed.refused, mixed.text)
        XCTAssertEqual(item.particles.settings.polarity, .bright, "a refused call changes nothing")
        _ = try await call("set_particles", ["minimum_area": 5])
        let stale = try await call("set_particles", ["show": true, "select": number])
        XCTAssertTrue(stale.refused, stale.text)
        _ = try await call("set_particles", ["show": true])
        await item.particles.settled()
        _ = try await call("set_particles", ["select": number])
        XCTAssertEqual(item.particles.selectedLabel, Int32(number))
    }

    /// Mutation: set_image_room not reaching the window's tool, or moving a frame on a single image - red.
    @MainActor func testToolAndFrames() async throws {
        let state = try await imageWindow()
        let tool = try await call("set_image_room", ["tool": "profile"])
        XCTAssertFalse(tool.refused, tool.text)
        XCTAssertTrue(state.imageRoomTools.tool == .profile)
        let frame = try await call("set_image_room", ["frame": 2])
        XCTAssertTrue(frame.refused, "the lattice is not a stack")
    }

    /// The Display section's Contrast through the door: the lattice opens on Auto, full_range shows every value the file holds, auto goes
    /// back, and a window set by hand is named as such. Mutation: the tool leaving the window alone - red.
    @MainActor func testTheContrast() async throws {
        let state = try await imageWindow()
        let item = try XCTUnwrap(state.openItems.selected)
        let range = try XCTUnwrap(item.presentation.canvas?.rawRange)
        func contrast(_ answer: (refused: Bool, text: String, image: Bool)) throws -> [String: Any] {
            XCTAssertFalse(answer.refused, answer.text)
            return try XCTUnwrap(try json(answer.text)["contrast"] as? [String: Any])
        }
        let opened = try contrast(try await call("get_image_room"))
        XCTAssertEqual(opened["mode"] as? String, "auto")

        let whole = try contrast(try await call("set_image_room", ["contrast": "full_range"]))
        XCTAssertEqual(whole["mode"] as? String, "full_range")
        XCTAssertEqual(try XCTUnwrap(whole["low"] as? Double), Double(range.lowerBound), accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(whole["high"] as? Double), Double(range.upperBound), accuracy: 1e-6)
        XCTAssertEqual(item.presentation.contrast, .fullRange)

        item.presentation.windowLow = (range.lowerBound + range.upperBound) / 2
        let byHand = try contrast(try await call("get_image_room"))
        XCTAssertEqual(byHand["mode"] as? String, "by_hand")
        let back = try contrast(try await call("set_image_room", ["contrast": "auto"]))
        XCTAssertEqual(back["mode"] as? String, "auto")
        XCTAssertEqual(back["low"] as? Double, opened["low"] as? Double)
    }

    /// Same contrast for every frame through the door, beside the Contrast: false lets go of a held window alone, so the full range asked
    /// for in the same call, or before the hold, stays; true holds the window the Contrast just set. Mutation: false as Auto - red.
    @MainActor func testLettingGoOfTheHeldContrastKeepsTheFullRange() async throws {
        let url = try folderOfThisTest().appendingPathComponent("stack.tif")
        try ImageStackTests.writeStack(frames: 3, width: 64, height: 48, to: url)
        let state = try await imageWindow()
        await state.open(urls: [url])?.value
        try await waitUntil("the stack to open", seconds: 30) { state.openItems.selected?.stack != nil }
        let shown = try XCTUnwrap(state.openItems.selected).presentation
        func set(_ arguments: [String: Any]) async throws {
            let answer = try await call("set_image_room", arguments)
            XCTAssertFalse(answer.refused, answer.text)
        }
        try await set(["contrast": "full_range", "hold_contrast": false])
        XCTAssertEqual(shown.contrast, .fullRange)
        try await set(["hold_contrast": true])
        XCTAssertEqual(shown.contrast, .own)
        try await set(["hold_contrast": false])
        XCTAssertEqual(shown.contrast, .fullRange, "back to what was asked for before the hold")
        try await set(["contrast": "auto", "hold_contrast": true])
        XCTAssertEqual(shown.contrast, .own, "the hold comes after the contrast")
        try await set(["hold_contrast": false])
        XCTAssertEqual(shown.contrast, .automatic)
    }

    /// The databar and the particles' three choices through the door (#1315): the rows found from the pixels, the switch, and a count
    /// that names what was left out. Mutation: applyParticles leaving out a setting or the databar's rows - red.
    @MainActor func testTheDatabarAndTheParticlesChoices() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("door-databar-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("discs.tif")
        try DatabarPicture.tiff(DatabarPicture.pixels()).write(to: url)
        let state = try await imageWindow()
        await state.open(urls: [url])?.value
        try await waitUntil("the picture to open", seconds: 60) {
            state.openItems.selected?.url.lastPathComponent == "discs.tif" && state.openItems.selected?.session.image != nil
        }
        let item = try XCTUnwrap(state.openItems.selected)
        let room = try await call("get_image_room")
        let databar = try XCTUnwrap(try json(room.text)["databar"] as? [String: Any])
        XCTAssertEqual(databar["rows"] as? Int, 30)
        XCTAssertEqual(databar["found_from"] as? String, "pixels")
        XCTAssertEqual(databar["left_out"] as? Bool, true)

        for (split, counted) in [(true, DatabarPicture.discs.count), (false, DatabarPicture.connectedObjects)] {
            let shown = try await call("set_particles", ["polarity": "bright", "method": "manual", "split_touching": split, "centre_distance": 8,
                                                              "leave_out_edge": true, "show": true])
            XCTAssertFalse(shown.refused, shown.text)
            await item.particles.settled()
            let counts = try await call("get_image_room")
            let particles = try XCTUnwrap(try json(counts.text)["particles"] as? [String: Any])
            XCTAssertEqual(particles["split_touching"] as? Bool, split)
            XCTAssertEqual(particles["centre_distance"] as? Int, 8)
            XCTAssertEqual(particles["split_at"] as? String, "centres", "a centre distance alone asks for the split by centres")
            XCTAssertEqual(particles["leave_out_edge"] as? Bool, true)
            let result = try XCTUnwrap(particles["result"] as? [String: Any])
            XCTAssertEqual(result["counted"] as? Int, counted)
            XCTAssertEqual(result["databar_rows"] as? Int, 30)
            XCTAssertEqual(result["databar_line"] as? String, "Databar left out (30 px)")
        }

        let kept = try await call("set_image_room", ["databar": false])
        XCTAssertFalse(kept.refused, kept.text)
        try await waitUntil("the whole picture") { !item.isChangingDatabar }
        XCTAssertEqual(item.session.image?.height, 190)
        XCTAssertEqual(item.databarRowsLeftOut, 0)
    }

    /// A series is summed and an image edited through the door (#1382), by the calls the room's controls make; one image is no series.
    /// Mutation: set_series summing around `alignAndSum`; a frame left out not said; edit_image changing the file's own image.
    @MainActor func testASeriesIsSummedAndAnImageEdited() async throws {
        let state = try await imageWindow()
        let none = try await call("get_series")
        XCTAssertTrue(none.refused && none.text.contains("not a series"), none.text)
        let missing = try await call("edit_image", ["edit": "crop", "x": 1])
        XCTAssertTrue(missing.refused && missing.text.contains("width"), missing.text)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("door-series-\(UUID().uuidString).tif")
        defer { try? FileManager.default.removeItem(at: url) }
        try DemoDocuments.writeStackTIFF(to: url, frames: 4, width: ImageSeriesRoomTests.width, height: ImageSeriesRoomTests.height,
                                         pixel: ImageSeriesRoomTests.pixel)
        await state.open(urls: [url])?.value
        let item = try XCTUnwrap(state.openItems.selected)
        XCTAssertNotNil(item.series)
        let wrong = try await call("set_series", ["leave_out": "5"])
        XCTAssertTrue(wrong.refused && wrong.text.contains("1 to 4"), wrong.text)
        let run = try await call("set_series", ["leave_out": "2", "value": "mean", "run": true])
        XCTAssertFalse(run.refused, run.text)
        try await waitUntil("the sum to open", seconds: 60) { state.openItems.selected?.made?.kind == .sum }
        let made = try json(try await call("get_series").text)
        XCTAssertEqual(made["is_the_sum"] as? Bool, true)
        XCTAssertEqual(made["left_out"] as? [Int], [2])
        let sum = try XCTUnwrap(made["sum"] as? [String: Any])
        XCTAssertTrue((sum["line"] as? String)?.hasPrefix("Mean of 3 of 4 frames") == true, "\(sum)")
        XCTAssertEqual((sum["warnings"] as? [String])?.first, "Frame 2 is left out.")
        XCTAssertEqual((made["frames"] as? [[String: Any]])?.map { $0["in_the_sum"] as? Bool }, [true, false, true, true])

        let edit = try await call("edit_image", ["edit": "turn_right"])
        XCTAssertFalse(edit.refused, edit.text)
        try await waitUntil("the turn") { state.imageRoomTools.editsRunning == 0 && state.openItems.selected?.made?.edits.canUndo == true }
        let room = try json(try await call("get_image_room").text)
        XCTAssertEqual((room["made"] as? [String: Any])?["edits"] as? [String], ["Turned 90° right"])
        XCTAssertEqual(room["editing"] as? Bool, false)
    }

    /// Mutation: get_image_room leaving out an SEM file's rows or its databar - red.
    @MainActor func testTheSEMRows() async throws {
        _ = try await imageWindow(.semImage)
        let room = try json(try await call("get_image_room").text)
        let rows = try XCTUnwrap((room["sem"] as? [String: Any])?["rows"] as? [[String: Any]])
        XCTAssertFalse(rows.isEmpty)
        XCTAssertEqual((room["sem"] as? [String: Any])?["databar_rows"] as? Int, DemoDocuments.semDatabarRows)
    }
}
