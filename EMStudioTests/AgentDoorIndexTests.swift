//
//  AgentDoorIndexTests.swift
//  The agent door's Index tools (#791, plan row R8), through a real door over MCP on the demo Au pattern (Help > Open Demo Data:
//  512 × 512, centre (256, 256), {220} as six spots at R 55.48 px at 45° + k·60°, the file's axis written 1 % large): six spots
//  clicked through set_diffraction_marks, index_pattern presses Index and get_spot_table reads its answer (the six {220} of Au
//  [111], the zone axis only, as clicks carry no intensity), the Spots CSV is Export Spots CSV…'s, set_zone_axis and
//  simulate_pattern set the Index and Simulation sections through the room's intents, and get_diffraction_picture draws the
//  pattern. Red before: the door had none of these tools.
//

import Foundation
import ShellAgentDoor
import ShellLayout
import DiffractoCore
import FormatoCore
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class AgentDoorIndexTests: XCTestCase {
    @MainActor private var door: AgentDoor!
    @MainActor private var defaultsSuite = ""
    private let session = URLSession(configuration: .ephemeral)
    @MainActor private var keep: [AppState] = []

    @MainActor override func setUp() async throws {
        defaultsSuite = "agent-door-index-tests-\(UUID().uuidString)"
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

    /// get_diffraction_picture's PNG; nil when it refused.
    @MainActor private func picture() async throws -> Data? {
        guard case .listening(let port) = door.status else { throw XCTSkip("door not open") }
        var request = URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/mcp")))
        request.httpMethod = "POST"
        request.setValue("Bearer \(door.token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "get_diffraction_picture", "arguments": [String: Any]()],
        ])
        let (data, _) = try await session.data(for: request)
        let answer = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let result = try XCTUnwrap(answer["result"] as? [String: Any], String(decoding: data, as: UTF8.self))
        guard !(result["isError"] as? Bool ?? false), let content = (result["content"] as? [[String: Any]])?.first,
              content["type"] as? String == "image", let base64 = content["data"] as? String else { return nil }
        return Data(base64Encoded: base64)
    }

    @MainActor private func json(_ text: String) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], text)
    }

    /// A window with the demo Au pattern open, moved to the Diffraction room.
    @MainActor private func diffractionWindow() async throws -> (AppState, OpenItem) {
        let state = AppState(launch: LaunchOptions(arguments: []))
        keep.append(state)
        door.enroll(state) { [weak state] in state.map { MacTEMAgentDoor.summary(of: $0) } ?? [:] }
        await state.openDemo(.diffraction)?.value
        try await waitUntil("the demo pattern to open", seconds: 60) { state.openItems.selected?.session.image != nil }
        if state.navigation.workspaceArea != .diffraction {
            let outside = try await call("get_diffraction")
            XCTAssertTrue(outside.refused, "the window shows another room")
            let moved = try await call("select_room", ["room": "diffraction"])
            XCTAssertFalse(moved.refused, moved.text)
        }
        return (state, try XCTUnwrap(state.openItems.selected))
    }

    /// Mutation: index_pattern not pressing the room's Index, get_spot_table not reading `indexOutcome` and `indexSpotRows`, the
    /// CSV not Export Spots CSV…'s, or set_zone_axis and simulate_pattern not reaching the analysis' intents - red.
    @MainActor func testIndexSixClickedSpotsAndReadTheSpotTable() async throws {
        let (state, item) = try await diffractionWindow()
        let before = try json(try await call("get_spot_table").text)
        XCTAssertTrue(before["answer"] is NSNull, "no answer before Index")
        XCTAssertEqual((before["rows"] as? [Any])?.count, 0)

        for k in 0..<6 {
            let a = (45.0 + 60.0 * Double(k)) * .pi / 180
            let added = try await call("set_diffraction_marks", ["add_spot": "\(256 + 55.48 * sin(a) + 0.7) \(256 + 55.48 * cos(a) - 0.6)"])
            XCTAssertFalse(added.refused, added.text)
        }
        XCTAssertEqual(item.diffraction.spots.count, 6)

        let pressed = try await call("index_pattern")
        XCTAssertFalse(pressed.refused, pressed.text)
        XCTAssertTrue(state.activityLog.messages.contains { $0.hasSuffix("An agent used Index.") }, "\(state.activityLog.messages)")
        try await waitUntil("Index to land", seconds: 60) { !item.diffraction.isIndexing }
        let table = try json(try await call("get_spot_table").text)
        XCTAssertEqual(table["indexing"] as? Bool, false)
        let answer = try XCTUnwrap(table["answer"] as? [String: Any], "\(table)")
        XCTAssertEqual(answer["zone_axis_only"] as? Bool, true, "clicked spots carry no intensity")
        XCTAssertEqual(answer["line"] as? String, item.diffraction.indexLine)
        let solutions = try XCTUnwrap(answer["solutions"] as? [[String: Any]])
        let axis = try XCTUnwrap(solutions.first?["zone_axis"] as? [Int], "\(answer)")
        XCTAssertEqual(axis.map(abs).sorted(), [1, 1, 1], "six {220} at 60° are Au [111]")
        XCTAssertEqual(answer["explained"] as? Int, 6)
        for key in ["tilt_uncertain_degrees", "scale_hint", "centre_off_px", "stretch"] { XCTAssertTrue(answer[key] is NSNull, "\(key): nothing to check") }
        let rows = try XCTUnwrap(table["rows"] as? [[String: Any]])
        XCTAssertEqual(rows.map { $0["spot"] as? Int }, [1, 2, 3, 4, 5, 6])
        XCTAssertTrue(rows.allSatisfy { $0["laue_zone"] is NSNull }, "nobody works out the zone of a measured spot")
        for row in rows {
            let hkl = try XCTUnwrap(row["hkl"] as? [Int], "\(row)")
            XCTAssertEqual(hkl.map(abs).sorted(), [0, 2, 2], "\(row)")
            XCTAssertEqual(row["phase"] as? String, "Au")
        }
        let spots = try XCTUnwrap(table["spots"] as? [[String: Any]])
        XCTAssertTrue(spots.allSatisfy { $0["found"] as? Bool == false }, "the six are clicked")

        let image = try XCTUnwrap(item.session.image)
        let csv = try json(try await call("get_spot_table", ["csv": true]).text)["csv"] as? String
        XCTAssertEqual(csv, ExportSnapshot.diffractionSpotsCSV(item.diffraction, image: image, openItems: state.openItems))

        let typo = try await call("set_zone_axis", ["zone_axis": "1 a 0"])
        XCTAssertTrue(typo.refused, "not a zone axis")
        let typed = try await call("set_zone_axis", ["zone_axis": "[0 0 1]", "turn": 30])
        XCTAssertFalse(typed.refused, typed.text)
        XCTAssertEqual(item.diffraction.simulation.zoneAxis, SIMD3(0, 0, 1))
        XCTAssertEqual(item.diffraction.simulation.inPlaneDegrees, 30)
        XCTAssertNil(item.diffraction.simulation.indexed, "a typed zone axis takes the overlay off Index's orientation")

        let shown = try await call("simulate_pattern", ["overlay": true, "labels": false])
        XCTAssertFalse(shown.refused, shown.text)
        XCTAssertTrue(item.diffraction.simulation.isShown)
        XCTAssertFalse(item.diffraction.simulation.showsLabels)
        let simulation = try XCTUnwrap(try json(shown.text)["simulation"] as? [String: Any])
        XCTAssertFalse(try XCTUnwrap(simulation["spots"] as? [[String: Any]]).isEmpty, "\(simulation)")
        XCTAssertEqual(simulation["label_mode"] as? String, "off", "labels false is the pop-up's None (#1045)")

        // The hkl labels pop-up (#1045): the door reads and sets it; a word it does not know is refused.
        let all = try await call("simulate_pattern", ["label_mode": "all"])
        XCTAssertFalse(all.refused, all.text)
        XCTAssertEqual(item.diffraction.simulation.labelMode, .all)
        XCTAssertEqual(try XCTUnwrap(try json(all.text)["simulation"] as? [String: Any])["label_mode"] as? String, "all")
        let unknown = try await call("simulate_pattern", ["label_mode": "some"])
        XCTAssertTrue(unknown.refused)
        let off = try await call("simulate_pattern", ["labels": false])
        XCTAssertFalse(off.refused, off.text)
        let on = try await call("simulate_pattern", ["labels": true])
        XCTAssertFalse(on.refused, on.text)
        XCTAssertEqual(item.diffraction.simulation.labelMode, .strongest, "labels on from None is the default, Strongest")

        await item.diffractionView.show(image: image, generation: item.session.generation, analysis: item.diffraction)
        let picture = try await call("get_diffraction_picture")
        XCTAssertFalse(picture.refused, picture.text)
        XCTAssertTrue(picture.image)
    }

    /// Mutation: remove_spots not removing the spots first (Index would read the clicks again) - red.
    @MainActor func testIndexAfreshFindsTheSpots() async throws {
        let (_, item) = try await diffractionWindow()
        _ = try await call("set_diffraction_marks", ["add_spot": "\(256 + 55.48 * sin(Double.pi / 4)) \(256 + 55.48 * cos(Double.pi / 4))"])
        let pressed = try await call("index_pattern", ["remove_spots": true])
        XCTAssertFalse(pressed.refused, pressed.text)
        try await waitUntil("Index to land", seconds: 60) { !item.diffraction.isIndexing }
        XCTAssertGreaterThanOrEqual(item.diffraction.spots.count, 2)
        XCTAssertTrue(item.diffraction.spots.allSatisfy { $0.intensity != nil }, "Index found the spots afresh")
    }

    /// Fit scale, the solutions, the Tilt tool, Flip, double diffraction and the excitation error through the door (#787, #786): each
    /// reaches the analysis' own intent. Mutation: fit_scale not setting `fitScale`, tilt_down not tilting as the Tilt tool, flip not
    /// flipping, solution not `selectSolution`, or the Simulation section's two settings not reaching the analysis - red.
    @MainActor func testSolutionsTiltFlipAndTheSimulationSettings() async throws {
        let (_, item) = try await diffractionWindow()
        let analysis = item.diffraction
        let pressed = try await call("index_pattern", ["fit_scale": false])
        XCTAssertFalse(pressed.refused, pressed.text)
        XCTAssertFalse(analysis.fitScale)
        try await waitUntil("Index to land", seconds: 60) { !analysis.isIndexing }
        let table = try await call("get_spot_table")
        let answer = try XCTUnwrap(try json(table.text)["answer"] as? [String: Any])
        if analysis.indexOutcome?.orientation != nil {
            XCTAssertEqual(try XCTUnwrap(answer["scale"] as? Double), 1, accuracy: 1e-9, "Fit scale off holds the room's scale")
            XCTAssertEqual(answer["solution"] as? Int, 1)
        }

        let typed = try await call("set_zone_axis", ["zone_axis": "0 0 1", "tilt_down": 2])
        XCTAssertFalse(typed.refused, typed.text)
        XCTAssertTrue(analysis.isTurnedByHand)
        let simulation = try XCTUnwrap(try json(typed.text)["simulation"] as? [String: Any])
        XCTAssertEqual(simulation["place"] as? String, "Au · 2.0° from [001] · set by hand")
        let before = try XCTUnwrap(analysis.drawnOrientation)
        let flipped = try await call("set_zone_axis", ["flip": true])
        XCTAssertFalse(flipped.refused, flipped.text)
        XCTAssertEqual(analysis.drawnOrientation, before.rotatedInPlane(by: .pi))
        if !analysis.solutions.isEmpty {
            let first = try await call("set_zone_axis", ["solution": 1])
            XCTAssertFalse(first.refused, first.text)
            XCTAssertEqual(analysis.drawnOrientation, analysis.solutions.first?.orientation)
            XCTAssertFalse(analysis.isTurnedByHand)
        }
        let beyond = try await call("set_zone_axis", ["solution": 9])
        XCTAssertTrue(beyond.refused, "at most five solutions")

        let settings = try await call("simulate_pattern", ["overlay": true, "double_diffraction": true, "excitation_error": 0.01])
        XCTAssertFalse(settings.refused, settings.text)
        XCTAssertTrue(analysis.simulation.doubleDiffraction)
        XCTAssertEqual(analysis.simulation.excitationError, 0.01)
        let refused = try await call("simulate_pattern", ["excitation_error": 5])
        XCTAssertTrue(refused.refused, "outside 0.001 to 1")
        XCTAssertEqual(analysis.simulation.excitationError, 0.01)
    }

    /// One call of an agent, as one event of the app.
    @MainActor private func undoable(_ undo: UndoManager, _ name: String, _ arguments: [String: Any]) async throws {
        undo.beginUndoGrouping()
        let answer = try await call(name, arguments)
        undo.endUndoGrouping()
        XCTAssertFalse(answer.refused, answer.text)
    }

    /// Each call that turns the simulated spots is one step with the name of what it did (#1408).
    @MainActor func testEachTurnIsOneNamedUndo() async throws {
        let (state, item) = try await diffractionWindow()
        let analysis = item.diffraction, undo = UndoManager()
        undo.groupsByEvent = false
        state.undoManager = undo
        let calls: [(name: String, arguments: [String: Any])] = [
            ("Change Zone Axis", ["zone_axis": "0 1 1", "tilt_down": 2]), ("Change In-Plane Rotation", ["turn_by": 10]),
            ("Tilt Simulated Spots", ["tilt_across": 1]), ("Flip 180°", ["flip": true]),
        ]
        var drawn = [analysis.drawnOrientation]
        for (name, arguments) in calls {
            try await undoable(undo, "set_zone_axis", arguments)
            XCTAssertEqual(undo.undoActionName, name)
            drawn.append(analysis.drawnOrientation)
        }
        for index in calls.indices.reversed() {
            undo.undo()
            XCTAssertEqual(analysis.drawnOrientation, drawn[index], "undone: \(calls[index].name)")
        }
        XCTAssertFalse(undo.canUndo)
    }

    /// What one call sets is one step, also when it sets two things (#1408). Red before: each was a step of its own, one undo only while both
    /// were registered in one event.
    @MainActor func testACallThatSetsTwoThingsIsOneNamedUndo() async throws {
        let (state, item) = try await diffractionWindow()
        let analysis = item.diffraction, undo = UndoManager()
        undo.groupsByEvent = false
        state.undoManager = undo
        try await undoable(undo, "simulate_pattern", ["double_diffraction": true, "excitation_error": 0.01])
        XCTAssertEqual(undo.undoActionName, "Change Simulation")
        try await undoable(undo, "set_diffraction_marks", ["add_spot": "200 200"])
        XCTAssertEqual(undo.undoActionName, "Add Spot")
        let first = analysis.spots.map(\.id)
        try await undoable(undo, "set_diffraction_marks", ["add_spot": "300 300", "remove": "spot 1"])
        XCTAssertEqual(undo.undoActionName, "Change Rings and Spots")
        XCTAssertEqual(analysis.spots.count, 1)
        XCTAssertNotEqual(analysis.spots.map(\.id), first)

        undo.undo()
        XCTAssertEqual(analysis.spots.map(\.id), first)
        undo.undo()
        XCTAssertTrue(analysis.spots.isEmpty)
        undo.undo()
        XCTAssertFalse(analysis.simulation.doubleDiffraction)
        XCTAssertNotEqual(analysis.simulation.excitationError, 0.01)
        XCTAssertFalse(undo.canUndo)
    }

    /// #1003: the picture is the pattern shown now, with the room's display. A CBED item's pixels replaced at the same size (another
    /// stored thickness) and the Log switch each give another picture, with the room never drawn on screen. Red before: the door
    /// refused while the room had not drawn the pattern, and once it had, it drew that first canvas whatever pixels or Log followed.
    @MainActor func testThePictureFollowsNewPixelsOfTheSameSizeAndTheLogSwitch() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        keep.append(state)
        door.enroll(state) { [weak state] in state.map { MacTEMAgentDoor.summary(of: $0) } ?? [:] }
        let url = DemoDocuments.cbedURL(of: URL(fileURLWithPath: "/macTEM-demo/Simulation 1"))
        await state.open(urls: [url])?.value
        try await waitUntil("the CBED item to open", seconds: 30) { state.openItems.selected?.session.image != nil }
        let item = try XCTUnwrap(state.openItems.selected)
        XCTAssertTrue(DemoDocuments.isCBED(item.url))
        state.selectWorkspace(.diffraction)
        let placeholder = try XCTUnwrap(item.session.image)

        /// A disc of `radius` px at the centre over a faint floor: another thickness' pattern, the same size.
        func pattern(radius: Double) -> CalibratedImage {
            let w = placeholder.width, h = placeholder.height
            let pixels = (0 ..< w * h).map { i -> Float in
                let r = Double(i / w) - Double(h) / 2, c = Double(i % w) - Double(w) / 2
                return (r * r + c * c).squareRoot() <= radius ? 100 : 1
            }
            return CalibratedImage(width: w, height: h, pixels: pixels, x: placeholder.x, y: placeholder.y, fileName: placeholder.fileName,
                                   source: placeholder.source, voltage: placeholder.voltage)
        }
        func show(_ image: CalibratedImage) {
            state.openItems.showComputed(item, OpenedImage(image: image, canvas: AppState.canvas(for: image), metadata: AcquisitionMetadata(),
                                                           url: item.url, thumbnail: nil, bookmark: nil))
        }

        show(pattern(radius: 6))
        let thin = try await picture()
        XCTAssertNotNil(thin, "the door draws the pattern although the room never did")
        show(pattern(radius: 20))
        let thick = try await picture()
        XCTAssertNotNil(thick)
        XCTAssertNotEqual(thin, thick, "new pixels of the same size are another picture")
        XCTAssertTrue(item.diffractionView.showsCanvas(generation: item.session.generation))

        item.diffractionView.useLog.toggle()
        XCTAssertFalse(item.diffractionView.showsCanvas(generation: item.session.generation), "a Log switch needs another canvas")
        let linear = try await picture()
        XCTAssertNotNil(linear)
        XCTAssertNotEqual(linear, thick, "the Log switch is another picture")
        XCTAssertEqual(item.diffractionView.presentation.canvas, CanvasPixels.pattern(image: pattern(radius: 20), log: item.diffractionView.useLog))
    }

    /// #1149: a simulated pattern has nothing to calibrate, so neither the room's overlay nor the door's picture draws the Ring
    /// tool's annulus on a Simulation document or its CBED, HRTEM or STEM result; a measured pattern keeps it. Red before: the
    /// overlay drew it whenever there was a centre. Mutation: the rule asks only isSimulation (a CBED pattern keeps the annulus).
    @MainActor func testASimulatedPatternDrawsNoAnnulus() {
        XCTAssertFalse(DiffractionViewState.drawsAnnulus(url: DemoDocuments.simulationURL(1)))
        for name in ["CBED of Simulation 1", "HRTEM of Simulation 1", "STEM of Simulation 1"] {
            XCTAssertFalse(DiffractionViewState.drawsAnnulus(url: URL(fileURLWithPath: "/macTEM-demo/\(name)")), name)
        }
        XCTAssertTrue(DiffractionViewState.drawsAnnulus(url: DemoDocuments.patternURL))
        XCTAssertTrue(DiffractionViewState.drawsAnnulus(url: URL(fileURLWithPath: "/Users/someone/pattern.dm4")))
    }

    /// #1003: the fitted rings and the annulus are drawn as the room draws them, under the marked spots and over the simulated ones.
    func testThePictureDrawsTheAnnulusAndTheFittedRings() {
        let simulated = [ZoneAxisOverlay.Spot(hkl: MillerIndex(1, 1, 1), row: 3, column: 4, intensity: 1, relative: 1)]
        let ring = DiffractionPicture.Ring(points: [ImagePoint(x: 10, y: 0), ImagePoint(x: 0, y: 10), ImagePoint(x: -10, y: 0)],
                                           label: "d 2.355 Å · {111}")
        let marked = [MeasuredSpot(clickRow: 5, clickColumn: 6, row: 5.2, column: 6.1, radius: nil, refusal: nil)]
        let marks = DiffractionPicture.marks(annulus: DiffractionPicture.Annulus(centre: ImagePoint(x: 32, y: 30), inner: 28, outer: 40),
                                             rings: [ring], spots: marked, simulated: simulated, labelMode: .off)
        XCTAssertEqual(marks.map(\.kind), [.simulatedSpot, .annulus, .annulus, .ring, .foundSpot])
        XCTAssertEqual(marks[1].points.count, DiffractionPicture.annulusPoints)
        XCTAssertEqual(marks[1].points[0].x, 60, accuracy: 1e-12, "the inner edge 28 px right of the centre")
        XCTAssertEqual(marks[2].points[0].x, 72, accuracy: 1e-12, "the outer edge 40 px right of the centre")
        XCTAssertEqual(marks[3].points, ring.points)
        XCTAssertEqual(marks[3].label, "d 2.355 Å · {111}")
        // A spot Index left unexplained has the mark the room gives it.
        let unexplained = DiffractionPicture.marks(spots: marked, unexplained: Set(marked.map(\.id)), simulated: [], labelMode: .off)
        XCTAssertEqual(unexplained.map(\.kind), [.unexplainedSpot])
        XCTAssertEqual(unexplained.map(\.label), ["1"], "numbered as the Spots table numbers it")
    }

    /// In the picture the hkl keep clear of a ring's d and the found spots' numbers of the hkl, and none is cut by the edge. Red before: the
    /// numbers' plates covered the names; then the numbers came first and took the names' places, and one name was left.
    func testThePicturesNamesKeepClearOfTheNumbers() throws {
        var simulated: [ZoneAxisOverlay.Spot] = [], marked: [MeasuredSpot] = []
        for h in -4 ... 4 {
            for k in -4 ... 4 where (h, k) != (0, 0) {
                let strength = 1 / Double(h * h + k * k), row = 160 + 38 * Double(k), column = 160 + 38 * Double(h)
                simulated.append(ZoneAxisOverlay.Spot(hkl: MillerIndex(h, k, 0), row: row, column: column, intensity: strength, relative: strength))
                marked.append(MeasuredSpot(clickRow: row, clickColumn: column, row: row, column: column + 0.6, radius: nil, refusal: nil))
            }
        }
        let ring = DiffractionPicture.Ring(points: (0 ..< 90).map { i in
            let phi = Double(i) / 90 * 2 * .pi
            return ImagePoint(x: 160 + 60 * cos(phi), y: 160 + 60 * sin(phi))
        }, label: "d 2.355 Å · {111}")
        let marks = DiffractionPicture.marks(rings: [ring], spots: marked, simulated: simulated, labelMode: .all, centre: ImagePoint(x: 160, y: 160),
                                             size: (320, 320))
        func plates(_ isNamed: (ImageExport.MarkKind) -> Bool) -> [CGRect] {
            marks.filter { isNamed($0.kind) }.compactMap { ImageExport.labelPlate($0, width: 320, height: 320) }
        }
        let names = plates { $0 == .simulatedSpot }, others = plates { $0 != .simulatedSpot }
        XCTAssertGreaterThan(names.count, 50)
        XCTAssertEqual(others.count, marked.count + 1)
        for name in names {
            XCTAssertTrue(CGRect(x: 0, y: 0, width: 320, height: 320).contains(name), "\(name)")
            // The room's words are 11 points and the export's 10, each rounded up to whole pixels.
            for other in others { XCTAssertFalse(name.insetBy(dx: 1, dy: 1).intersects(other), "\(name) under \(other)") }
        }
    }

    func testThePictureDrawsTheSimulatedSpotsUnderTheMarkedOnes() throws {
        let simulated = (0..<70).map { (i: Int) -> ZoneAxisOverlay.Spot in
            let strength = Double(100 - i)
            return ZoneAxisOverlay.Spot(hkl: MillerIndex(i, 0, 0), row: Double(i), column: 10, intensity: strength, relative: strength / 100)
        }
        let marked = [MeasuredSpot(clickRow: 5, clickColumn: 6, row: 5.2, column: 6.1, radius: nil, refusal: nil),
                      MeasuredSpot(clickRow: 9, clickColumn: 9, row: nil, column: nil, radius: nil, refusal: "no signal near the click")]
        let marks = DiffractionPicture.marks(spots: marked, simulated: simulated, labelMode: .strongest)
        XCTAssertEqual(marks.count, 71, "70 simulated, the marked spot with a centre")
        XCTAssertEqual(marks.prefix(70).map(\.kind), Array(repeating: .simulatedSpot, count: 70))
        // The 70 spots sit one pixel apart down a column: the room's placement labels those whose boxes meet no other (#1053).
        let placed = HKLLabelPlacement.place(simulated, mode: .strongest, point: { SIMD2($0.column, $0.row) },
                                             radius: { _ in ImageExport.spotReach(.simulatedSpot) }, beam: nil,
                                             found: [.init(centre: SIMD2(6.1, 5.2), radius: ImageExport.spotReach(.foundSpot), isExplained: true)],
                                             picture: nil)
        XCTAssertEqual(Set(marks.prefix(70).filter { !$0.label.isEmpty }.map(\.label)), Set(placed.map(\.spot.label)), "the room's placement")
        XCTAssertLessThanOrEqual(placed.count, HKLLabelPlacement.strongestCap)
        // The label is drawn where the placement put it, not beside its own dot, where it could lie on the next (#1053).
        for label in placed {
            let mark = try XCTUnwrap(marks.first { $0.label == label.spot.label && $0.kind == .simulatedSpot })
            XCTAssertEqual(mark.labelCentre, ImagePoint(x: label.middle.x, y: label.middle.y))
        }
        XCTAssertTrue(marks.filter(\.label.isEmpty).allSatisfy { $0.labelCentre == nil })
        let all = DiffractionPicture.marks(spots: [], simulated: simulated, labelMode: .all)
        XCTAssertGreaterThanOrEqual(all.filter { !$0.label.isEmpty }.count, placed.count, "All labels at least as many as Strongest")
        XCTAssertEqual(marks.last?.kind, .foundSpot)
        XCTAssertEqual(marks.last?.label, "1")
        XCTAssertEqual(marks.last?.points, [ImagePoint(x: 6.1, y: 5.2)])
        XCTAssertTrue(DiffractionPicture.marks(spots: [], simulated: simulated, labelMode: .off).allSatisfy(\.label.isEmpty))
    }
}
