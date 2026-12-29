//
//  MapsRoomFrameTests.swift
//  The Maps room sits on the frame (#1089, #1095): its centre is the shell's `WorkspaceCentre`, the Map and Detail panels each a
//  `CentrePanel`, or for a wide map the shared split with the Detail in a band below; the map is fitted to its panel and nothing is
//  placed over it but what is the map's; the Grains table and the picked
//  grain's slip planes are tabs of the shell's bottom area beside Output (#1112: one at a time at full width), each selected by the
//  window on its own once, as the Diffraction tables are (#1094). Red before: a `PaneSplit` of the room's own with the results pane, the picked point's inset and the colour key
//  over the map, the slip planes as lines of text under the Grains table, no Maps tab in the bottom area, no `MapsRoomLayout.mapBox`.
//

import CoreGraphics
import DiffractoOrientation
import Foundation
import ShellLayout
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class MapsRoomFrameTests: XCTestCase {
    private func ui(_ name: String) throws -> String { try FFTRoomWiringTests.squeezedUI(name) }

    /// The source between `start` and `end`.
    private func slice(_ text: String, from start: String, to end: String) throws -> String {
        try XCTUnwrap(text.components(separatedBy: start).dropFirst().first?.components(separatedBy: end).first, start)
    }

    // MARK: The centre

    /// The centre is the frame's: the map's panel with the map picker in its controls, once, in both arrangements, each with a stored
    /// divider of its own; its keys and its zoom go with it. Mutation: the room's own split back, a zoom kept in the pane (a change of the
    /// arrangement would lose the place looked at).
    func testTheCentreIsTheFramesWithTwoPanels() throws {
        let room = try ui("MapsRoom.swift")
        XCTAssertTrue(room.contains("WorkspaceCentre(storageKey: MapsRoomLayout.centreKey, defaultFraction: MapsRoomLayout.defaultFraction, resizeLabel: \"Resize the map and the detail\", leadingName: \"Map\") { mapPanel(in: .beside) }"))
        XCTAssertTrue(room.contains("VerticalPaneSplit(storageKey: MapsRoomLayout.bandKey, defaultFraction: MapArrangement.mapShare, resizeLabel: \"Resize the map and the detail\", topName: \"Map\", minimumTop: MapArrangement.mapMinimum, minimumBottom: MapArrangement.bandMinimum) { mapPanel(in: .below) }"))
        XCTAssertEqual(room.components(separatedBy: "PaneSplit(").count - 1, 1, "no other split of the room's own")
        XCTAssertTrue(room.contains("CentrePanel(title: \"Map\") { MapPane(session: session, state: state, patterns: patterns, map: map, zoomModel: zoomModel, placedBox: $placedBox) } controls: { MapsMapControls(session: session, staleness: appState.mapsStaleness) } .modifier(MapsKeyedRoom(session: session, patterns: patterns, keyboard: $keyboard))"))
        XCTAssertTrue(room.contains("CentrePanel(title: \"Detail\") { MapsDetailPane("))
        let pane = try slice(room, from: "struct MapPane: View {", to: "private func content(in size: CGSize)")
        XCTAssertFalse(pane.contains(".frame(height: LayoutPolicy.paneHeaderHeight)"), "no header of the map's own: the panel's")
        XCTAssertFalse(pane.contains(".padding(8)"), "no inset of its own: the panel's")
    }

    /// Nothing is placed over the map but what is the map's: its pixels, the boundaries, outline and traces, the pick, the marker and
    /// the footer's scale bar and zoom. The picked point and the colour key are the Detail panel's. Mutation: an inset or the key back
    /// in the map's stack.
    func testNothingSitsOnTheMapButTheMap() throws {
        let room = try ui("MapsRoom.swift")
        let map = try slice(room, from: "private func content(in size: CGSize) -> some View {", to: "/// A click, a drag or the handle picks")
        for inset in ["MapsPointDetail(", "MapsPointInset(", "MapsColourKey(", "MapsKeyInset(", "MapsPointTab(", ".background(.regularMaterial", "maps.map.notIndexed"] {
            XCTAssertFalse(map.contains(inset), "\(inset) over the map")
        }
        XCTAssertTrue(map.contains("MapsAnalysisOverlay(session: session, geometry: geometry)"), "the boundaries and traces are the map's")
        XCTAssertTrue(map.contains("ScaleBar(unitsPerPoint:"), "the scale bar is the map's")
        XCTAssertTrue(map.contains("let box = MapsRoomLayout.mapBox(columns: shape.columns, rows: shape.rows, in: size)"), "the map is fitted")
        let detail = try slice(try ui("MapsRoomAnalysis.swift"), from: "struct MapsDetailPane: View {", to: "// MARK: - The tables in the bottom area")
        XCTAssertTrue(detail.contains("case .point: MapsPointTab(session: session, patterns: patterns, arrangement: arrangement)"), "the point and the key are Detail's")
        let key = try slice(room, from: "struct MapsColourKey: View {", to: "private var phaseLegend: some View {")
        XCTAssertTrue(key.contains("MapKeyRow.notIndexed(session.notIndexedCount).accessibilityIdentifier(\"maps.map.notIndexed\")"),
                      "the points not indexed stand with their colour in the key")
    }

    /// The value under the pointer stands once, in the status line, and is the map's spoken value. Red before: word for word in the map's
    /// header too. Only the workspace's status line and the panes' spoken values read what the EBSD rooms write there.
    func testTheValueUnderThePointerStandsOnce() throws {
        for file in ["MapsRoom.swift", "PatternsRoom.swift", "IndexingRoom.swift", "IndexingCompare.swift"] {
            let room = try ui(file)
            XCTAssertFalse(room.contains("} readout: {"), "\(file): a readout in a panel's header")
            XCTAssertFalse(room.contains("Text(verbatim: state.readout"), "\(file): the status line's words drawn in the room")
        }
        XCTAssertTrue(try ui("WorkspaceView.swift").contains("case .maps: appState.mapsRoom.readout ?? appState.patternsRoom.readout"))
        XCTAssertTrue(try ui("MapsRoom.swift").contains(".modifier(ReadoutAccessibilityValue(readout: { state.readout }, fallback: SEMMapPointer.spokenMap(rows: shape.rows, columns: shape.columns, at: session.pinned)))"))
    }

    // MARK: The fit

    /// The map is the largest box of its aspect in its panel: 117 × 100 in a tall panel fills the width, in a wide one the height; it
    /// never leaves the panel and keeps its aspect, and it grows with the panel. Mutation: a cap, an upscale past the panel, a swapped
    /// aspect.
    func testTheMapFillsItsPanel() {
        let tall = MapsRoomLayout.mapBox(columns: 117, rows: 100, in: CGSize(width: 600, height: 900))
        XCTAssertEqual(tall.width, 600, accuracy: 1e-9, "a tall panel: the width")
        XCTAssertEqual(tall.height, 600 * 100 / 117, accuracy: 1e-9)
        let wide = MapsRoomLayout.mapBox(columns: 117, rows: 100, in: CGSize(width: 1200, height: 500))
        XCTAssertEqual(wide.height, 500, accuracy: 1e-9, "a wide panel: the height")
        XCTAssertEqual(wide.width, 500 * 117.0 / 100, accuracy: 1e-9)
        let strip = MapsRoomLayout.mapBox(columns: 1000, rows: 100, in: CGSize(width: 400, height: 300))
        XCTAssertEqual(strip.width, 400, accuracy: 1e-9, "a wide map in a squarer panel: the width")
        XCTAssertEqual(strip.height, 40, accuracy: 1e-9)
        for panel in [CGSize(width: 600, height: 900), CGSize(width: 1200, height: 500), CGSize(width: 37, height: 2000), CGSize(width: 3000, height: 41)] {
            for (columns, rows) in [(117, 100), (1000, 100), (100, 1000), (1, 1)] {
                let box = MapsRoomLayout.mapBox(columns: columns, rows: rows, in: panel)
                XCTAssertLessThanOrEqual(box.width, panel.width + 1e-9, "\(columns) × \(rows) in \(panel)")
                XCTAssertLessThanOrEqual(box.height, panel.height + 1e-9, "\(columns) × \(rows) in \(panel)")
                XCTAssertTrue(abs(box.width - panel.width) < 1e-9 || abs(box.height - panel.height) < 1e-9, "one side fills the panel")
                XCTAssertEqual(box.width / box.height, CGFloat(columns) / CGFloat(rows), accuracy: 1e-9, "the aspect is kept")
            }
        }
        let bigger = MapsRoomLayout.mapBox(columns: 117, rows: 100, in: CGSize(width: 1200, height: 1800))
        XCTAssertEqual(bigger.width, 2 * tall.width, accuracy: 1e-9, "it grows with the window: no size of its own")
        XCTAssertEqual(MapsRoomLayout.mapBox(columns: 117, rows: 100, in: .zero), .zero)
    }

    // MARK: The tables

    /// Grains and Slip are tabs of the bottom area while the room shows a map, and only then; Slip is a real, sortable table of the
    /// picked grain's planes with a one-line state for no grain. Mutation: the tabs dropped, the area back to panes side by side, or
    /// the planes back as text.
    func testTheTablesAreTabsOfTheBottomArea() throws {
        let workspace = try ui("WorkspaceView.swift")
        XCTAssertTrue(workspace.contains("+ imageTabs + diffractionTabs + mapsTabs + [ProcessTab.output { OutputPane(log: appState.activityLog) }]"))
        XCTAssertTrue(workspace.contains("guard appState.navigation.workspaceArea == .maps, appState.maps.document != nil else { return [] } return MapsTable.allCases"))
        XCTAssertTrue(workspace.contains("ProcessTab(id: table.paneID, title: table.title, systemImage: table.systemImage) { MapsTablePane(table: table) }"))
        XCTAssertTrue(workspace.contains("processAreaStyle: .tabs,"), "one tab at a time at full width, one toggle for the area")
        XCTAssertFalse(workspace.contains("keepAPaneShown"), "nothing puts Output back: a stale selection shows as Output (`shownTab`)")
        let analysis = try ui("MapsRoomAnalysis.swift")
        XCTAssertTrue(analysis.contains("case .grains: MapsGrainsTable(session: appState.maps) case .slip: MapsSlipTable(session: appState.maps)"))
        let slip = try slice(analysis, from: "struct MapsSlipTable: View {", to: "extension GrainRow {")
        XCTAssertTrue(slip.contains("Table(rows, sortOrder: $sortOrder) {"), "a table, sortable")
        for column in ["TableColumn(\"Plane\", value: \\.id)", "TableColumn(\"Schmid Factor\", value: \\.schmid)",
                       "TableColumn(SEMColumnSpeech.header(\"Trace (°)\"), value: \\.traceOrder)", "TableColumn(\"Colour\", value: \\.colourWord)",
                       "TableColumn(SEMColumnSpeech.header(\"Inclined (°)\"), value: \\.inclinationDegrees)"] {
            XCTAssertTrue(slip.contains(column), column)
        }
        XCTAssertTrue(slip.contains(".accessibilityIdentifier(\"maps.slip.empty\")"))
        XCTAssertFalse(try ui("MapsRoom.swift").contains("MapsGrainsTable("), "no table in the centre")
        XCTAssertFalse(analysis.contains("case .grains: MapsGrainsTable(session: session)"), "no Grains tab in the Detail panel")
    }

    /// The one line in place of the Slip table says what is missing, in order.
    @MainActor func testTheSlipTableSaysWhyItIsEmpty() {
        XCTAssertEqual(MapsSlipTable.emptyLine(segmented: false, picked: false), "Segment the map, then pick a grain for its slip systems.")
        XCTAssertEqual(MapsSlipTable.emptyLine(segmented: true, picked: false), "Pick a grain on the map or in the Grains table for its slip systems.")
        XCTAssertTrue(MapsSlipTable.emptyLine(segmented: true, picked: true).contains("inspector's Slip section"))
    }

    /// A trace parallel to the map sorts after every angle and reads as `traceText` says it. Mutation: NaN in the sort.
    func testAPlaneWithNoTraceSortsLast() {
        let none = MapsSlipRow(id: 0, plane: "(111)", colour: "blue", schmid: 0.4, traceDegrees: .nan, inclinationDegrees: 0)
        let some = MapsSlipRow(id: 1, plane: "(110)", colour: "m", schmid: 0.3, traceDegrees: 132, inclinationDegrees: 61)
        XCTAssertEqual(none.traceOrder, .infinity)
        XCTAssertEqual(some.traceOrder, 132)
        XCTAssertEqual(none.traceText(), "no trace")
        XCTAssertEqual(some.traceText(locale: Locale(identifier: "en_US")), "132")
        XCTAssertEqual(some.colourWord, "magenta")
        XCTAssertEqual([none, some].sorted(using: KeyPathComparator(\MapsSlipRow.traceOrder)).map(\.id), [1, 0])
    }

    /// Each table has a tab of its own, never Output's or a Diffraction table's, with a name for the area's header and a symbol.
    @MainActor func testEachTableHasItsOwnPane() {
        let ids = MapsTable.allCases.map(\.paneID)
        XCTAssertEqual(ids.map(\.rawValue), ["maps.table.grains", "maps.table.slip"])
        XCTAssertFalse(ids.contains(.output))
        XCTAssertTrue(Set(ids).isDisjoint(with: DiffractionTable.allCases.map(\.paneID)))
        XCTAssertEqual(MapsTable.allCases.map(\.title), ["Grains", "Slip"])
        XCTAssertTrue(MapsTable.allCases.allSatisfy { !$0.systemImage.isEmpty })
    }

    /// The window selects Grains once Segment has grains, Slip once a picked grain has planes, nothing before. Mutation: Grains before
    /// Segment, or Slip without a grain.
    func testWhatTheWindowOffers() throws {
        XCTAssertEqual(MapsTable.opening(hasGrains: false, hasSlip: false), [])
        XCTAssertEqual(MapsTable.opening(hasGrains: false, hasSlip: true), [])
        XCTAssertEqual(MapsTable.opening(hasGrains: true, hasSlip: false), [.grains])
        XCTAssertEqual(MapsTable.opening(hasGrains: true, hasSlip: true), [.grains, .slip])
        let room = try ui("MapsRoom.swift")
        XCTAssertTrue(room.contains(".onChange(of: MapsTable.opening(hasGrains: session.analysis != nil, hasSlip: session.selectedSlip != nil), initial: true) { _, tables in for table in tables { state.offer(table, in: appState.navigation.panels) } }"))
        XCTAssertTrue(room.contains(".modifier(MapsOffersTables(session: session, state: state))"))
    }

    /// A fresh window (the area shut) selects Grains and marks the area's toggle; once the person picks Output, or shuts the area, a
    /// second offer leaves their choice. Slip is selected once too. Mutation: `offer` selecting a table every time, never, or opening a
    /// shut area (#1397).
    @MainActor func testATableIsSelectedOnceAndThePersonsChoiceWins() {
        let state = MapsRoomState()
        let panels = PanelNavigation()
        XCTAssertFalse(panels.showProcessArea, "a fresh window's area is shut")
        state.offer(nil, in: panels)
        XCTAssertFalse(panels.showProcessArea, "no table, nothing shown")
        XCTAssertEqual(panels.selectedProcessPane, .output)

        state.offer(.grains, in: panels)
        XCTAssertEqual(panels.selectedProcessPane, MapsTable.grains.paneID, "Segment found grains: the Grains tab is in front")
        XCTAssertFalse(panels.showProcessArea, "a shut area stays shut")
        XCTAssertEqual(panels.waitingProcessPane, MapsTable.grains.paneID, "and its toggle says that something waits")

        panels.selectProcessPane(.output)
        state.offer(.grains, in: panels)
        XCTAssertEqual(panels.selectedProcessPane, .output, "the person chose Output: a second offer leaves it")

        panels.showProcessArea = false
        state.offer(.slip, in: panels)
        XCTAssertEqual(panels.selectedProcessPane, MapsTable.slip.paneID, "a grain picked: Slip is selected once")
        panels.showProcessArea = true
        XCTAssertEqual(panels.selectedProcessPane, MapsTable.slip.paneID, "the area the person opens shows it")
        panels.showProcessArea = false
        state.offer(.slip, in: panels)
        XCTAssertFalse(panels.showProcessArea, "the area the person shut stays shut")
        XCTAssertEqual(state.offeredTables, [.grains, .slip])
    }

    /// When the room or its map goes, a Maps table left selected shows as Output (the shell's `ProcessAreaLayout.shownTab`), so
    /// nothing of the app's puts Output back. Mutation: the area drawing a tab it does not hold.
    @MainActor func testASelectionLeftWhenTheMapGoesShowsOutput() {
        XCTAssertEqual(ProcessAreaLayout.shownTab(selected: MapsTable.slip.paneID, in: [.output]), .output)
        XCTAssertEqual(ProcessAreaLayout.shownTab(selected: MapsTable.slip.paneID, in: [ProcessPaneID.output] + MapsTable.allCases.map(\.paneID)),
                       MapsTable.slip.paneID)
    }

    /// A change of the arrangement rebuilds the map's panel: the room holds the keyboard's state above it and gives the new panel the
    /// keyboard when the old one had it (the arrows go on), and the map keeps the place looked at. Red before: both went with the panel.
    func testAChangeOfTheArrangementKeepsTheKeyboardAndThePlace() throws {
        let room = try ui("MapsRoom.swift")
        XCTAssertTrue(room.contains("@FocusState private var keyboard: SEMRoomFocus.Target?"))
        XCTAssertTrue(room.contains(".onChange(of: keyboard) { _, now in keys.focusChanged(isRoom: now == .room, in: arrangement) }"))
        XCTAssertTrue(room.contains("if keys.panelAppeared(in: arrangement) { Task { keyboard = .room } }"), "nobody else loses it")
        XCTAssertTrue(room.contains(".modifier(SEMRoomFocus(held: keyboard))"))
        XCTAssertTrue(room.contains(".onChange(of: box, initial: true) { keepPlace(box) }"))
    }

    /// The swatch beside the picked point's phase: the point's own colour on an IPF map, the phase's on the phase map, none on a map of
    /// grains or of a quantity. Red before: the IPF-Z colour on every map, beside the phase's name.
    func testTheSwatchIsTheMapsColour() throws {
        let nickel = CrystalPhase(name: "ni", spaceGroup: 225, lattice: [3.52, 3.52, 3.52, 90, 90, 90], color: "tab:red")
        let blue = SIMD3<Double>(0, 0, 1)
        let ipf = try XCTUnwrap(MapsRoomFormat.pointSwatch(.ipf(.x), orientation: blue, phase: nickel))
        XCTAssertEqual(ipf.colour, blue)
        XCTAssertEqual(ipf.help, "The point's colour in the IPF-X key")
        XCTAssertEqual(try XCTUnwrap(MapsRoomFormat.pointSwatch(.phase, orientation: blue, phase: nickel)).colour, nickel.drawnRGB)
        for layer in [OrientationMapLayer.derived(.grains), .derived(.kam)] {
            XCTAssertNil(MapsRoomFormat.pointSwatch(layer, orientation: blue, phase: nickel))
        }
    }
}
