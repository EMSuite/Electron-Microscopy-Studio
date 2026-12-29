//
//  DiffractionPanesTests.swift
//  Charts, maps and result tables leave the inspector for panes of the room (#921, control placement §1): the pane beside the Diffraction
//  room's pattern shows the crystal, the zone-axis map or the powder pattern, by the part in front (#1044); the powder peaks are a
//  table under the pattern with ⌘C; the HRTEM transfer function is a strip under its image. The Holder, Powder and HRTEM sections hold
//  rows and buttons only. Red before: the map, the chart, the peak list and the transfer chart were drawn in their sections, and the
//  room had one pane beside the pattern, the crystal.
//

import XCTest
import DiffractoCore
import TEMCore
import TEMSession
@testable import EMStudio

nonisolated final class DiffractionPanesTests: XCTestCase {

    private func ui(_ name: String) throws -> String { try FFTRoomWiringTests.squeezedUI(name) }

    /// One pane beside the pattern, three views, by the part in front (#1044): the crystal in Index and Simulate, the zone-axis map in
    /// Tilt Plan, the powder pattern in Powder, none in Calibrate and Thickness; the peaks are Powder's table, a tab of the bottom area
    /// (#1094, #1112).
    @MainActor func testThePartPicksThePaneAndTheTable() {
        XCTAssertEqual(DiffractionPart.allCases.map(DiffractionPart.sidePane), [nil, .crystal, .crystal, .crystal, .zoneAxisMap, .powder, nil])
        XCTAssertEqual(DiffractionPart.tables(.powder), [.peaks])
        XCTAssertEqual(DiffractionPart.openingTable(.powder, hasMarks: false, hasSpots: false), .peaks)
        XCTAssertNil(DiffractionPart.openingTable(.powder, hasMarks: true, hasSpots: true, hasPhase: false), "no phase, no peaks, no dot (#1397)")
        XCTAssertEqual(DiffractionPart.tables(.tiltPlan), [])
        XCTAssertNil(DiffractionPart.openingTable(.tiltPlan, hasMarks: true, hasSpots: true))
        let view = DiffractionViewState()
        let analysis = DiffractionAnalysis()
        analysis.simulation.isShown = false
        XCTAssertEqual(DiffractionSidePaneView.shown(part: .tiltPlan, view: view, analysis: analysis), .zoneAxisMap,
                       "the map's pane needs no simulated spots")
        XCTAssertEqual(DiffractionSidePaneView.shown(part: .powder, view: view, analysis: analysis), .powder)
        XCTAssertNil(DiffractionSidePaneView.shown(part: .index, view: view, analysis: analysis), "the crystal waits for the spots")
        XCTAssertNil(DiffractionSidePaneView.shown(part: .calibrate, view: view, analysis: analysis))
        XCTAssertEqual(DiffractionViewState.SidePane.allCases.map(DiffractionPaneWords.title), ["Crystal", "Zone-axis Map", "Powder Pattern"])
        let room = try? ui("DiffractionRoom.swift")
        XCTAssertTrue(room?.contains("case .peaks: // The Powder part lists the powder pattern's peaks (#921), strongest first, with ⌘C. DiffractionPowderPeakTable(") == true)
    }

    /// The peaks copy as the other tables do: the titles, then a row a line, tab-separated, strongest first.
    @MainActor func testThePeaksCopyAsTheTableShowsThem() {
        let powder = DiffractionPowder()
        let al = StandardCrystals.all.first { $0.name == "Al" }!
        let table = powder.table(phases: powder.phases(crystal: .preset(al), others: []), volts: nil)
        let rows = DiffractionPowderPeakFormat.ordered(table)
        XCTAssertEqual(rows.first?.hkl, "111", "strongest first")
        let en = Locale(identifier: "en_US")
        let text = DiffractionPowderPeakFormat.copyText(Array(rows.prefix(1)), table: table, locale: en)
        XCTAssertEqual(text, "Phase\thkl\td (Å)\t2θ (°)\tI\tMarks\nAl\t111\t2.338\t38.51\t100\t◆ diagnostic")
        XCTAssertEqual(DiffractionPowderPeakFormat.copyText([], table: table), "", "nothing selected copies nothing")
    }

    /// The strongest sticks have their indices over them, each name free of the others and of a taller stick beside it, and none beyond the
    /// plot: centred, or moved to one side of its stick. Red under: names in the table's order; a name crossed by the stick next to it; the
    /// first of two equal sticks centred, which left the second without a name.
    func testAPowderSticksNameStandsFree() {
        /// How far each name's middle is from its stick; nil for a stick without one. "111" is 21.75 wide.
        func shifts(_ tops: [SIMD2<Double>], _ strength: [Double], width: Double = 200) -> [Double?] {
            let boxes = PowderNames.boxes(Array(repeating: "111", count: tops.count), over: tops, strength: strength, width: width)
            return zip(boxes, tops).map { box, top in box.map { ($0.low.x + $0.high.x) / 2 - top.x } }
        }
        // y down: the stick at 60 is the tallest. It would run through the name of the one 8 points beside it, so that name begins at its stick.
        XCTAssertEqual(shifts([SIMD2(68, 40), SIMD2(60, 20), SIMD2(140, 50)], [80, 100, 60]), [9.875, 0, 0])
        XCTAssertEqual(shifts([SIMD2(100, 80), SIMD2(108, 20)], [20, 100]), [-9.875, 0], "the tall one on the other side")
        XCTAssertEqual(shifts([SIMD2(100, 20), SIMD2(106, 20)], [100, 100]), [-9.875, 9.875], "two equal ones have a side each")
        XCTAssertEqual(shifts([SIMD2(92, 20), SIMD2(100, 80), SIMD2(108, 20)], [100, 20, 99]), [-9.875, nil, 9.875], "no room between two tall ones")
        XCTAssertEqual(shifts([SIMD2(60, 20), SIMD2(66, 24), SIMD2(72, 20)], [100, 80, 99]), [-9.875, nil, 9.875], "the stronger ones' names")
        XCTAssertEqual(shifts([SIMD2(3, 20), SIMD2(198, 20)], [100, 100]), [9.875, -9.875], "no name past the plot's edge")
        XCTAssertEqual(shifts([SIMD2(60, 20), SIMD2(140, 98)], [100, 1]), [0, nil], "a stick under 2 % is a dot at the foot")
        let box = PowderNames.boxes(["111"], over: [SIMD2(60, 20)], strength: [100], width: 200)[0]
        XCTAssertEqual(box?.high.y ?? 0, 20 - PowderNames.gap, accuracy: 1e-9)
    }

    /// Every chart has the shared look: axes, numbers and grid from `plotAxes`, none of its own, and its words for VoiceOver after them.
    /// Red under: a chart that sets a scale or an axis itself, as all seven did.
    func testEveryChartHasTheSharedLook() throws {
        let folder = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("EMStudio/UI")
        var charts = 0
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() where name.hasSuffix(".swift") {
            let text = try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
            let here = text.matches(of: /\bChart ?[({]/).count
            charts += here
            XCTAssertEqual(text.components(separatedBy: ".plotAxes(").count - 1, here, name)
            XCTAssertEqual(text.components(separatedBy: ".spokenChart(").count - 1, here, name)
            for own in [".chartXAxis", ".chartYAxis", ".chartXScale", ".chartYScale", ".chartLegend"] { XCTAssertFalse(text.contains(own), "\(name): \(own)") }
        }
        XCTAssertGreaterThanOrEqual(charts, 7)
    }

    /// The sections hold rows and buttons; the results are drawn in the panes. Identifiers kept for the door.
    func testTheSectionsHoldRowsAndThePanesTheResults() throws {
        let holder = try ui("DiffractionHolderSection.swift")
        XCTAssertFalse(holder.contains("DiffractionZoneAxisMap("), "the map is a pane")
        XCTAssertFalse(holder.contains("InspectorNote(plan."), "the calibration's and the tilt's sentences are the pane's words")
        let powder = try XCTUnwrap(try ui("DiffractionPowderSection.swift").components(separatedBy: "struct DiffractionPowderChart").first)
        XCTAssertFalse(powder.contains("DiffractionPowderChart(") || powder.contains("PeakList(") || powder.contains("table.headline("),
                       "the chart, the peaks and the headlines are the pane's and the table's")
        let pane = try ui("DiffractionSidePane.swift")
        for id in ["diffraction.sidePane", "diffraction.powder.pane", "diffraction.powder.peaks", "diffraction.holder.sentence"] {
            XCTAssertTrue(pane.contains(".accessibilityIdentifier(\"\(id)\")"), id)
        }
        XCTAssertTrue(pane.contains("DiffractionZoneAxisMap(plan: plan, selected:"), "the map, with its click, in the pane")
        XCTAssertTrue(pane.contains(".onCopyCommand(perform: selection.isEmpty ? nil :"), "⌘C copies the peaks")
        XCTAssertTrue(try ui("DiffractionZoneAxisMap.swift").contains(".accessibilityIdentifier(\"diffraction.holder.map\")"))
    }

    /// The HRTEM transfer function is a strip under its image, not an inspector section (#921, mockup 5).
    func testTheTransferFunctionIsAStripUnderTheImage() throws {
        let hrtem = try ui("SimulationHRTEMSection.swift")
        XCTAssertFalse(hrtem.contains("InspectorSection(\"Transfer Function\")") || hrtem.contains("SimulationTransfer"))
        XCTAssertTrue(try ui("ImagePane.swift").contains("HRTEMTransferStrip(item: item)"), "the strip is under the image")
        let strip = try ui("SimulationHRTEMOptics.swift")
        XCTAssertTrue(strip.contains("if DemoDocuments.isHRTEM(item.url), let simulation = appState.simulationDocument(ofHRTEM: item) {"))
        XCTAssertTrue(strip.contains(".accessibilityIdentifier(\"simulation.hrtem.transfer\")"), "the door's id kept")
    }
}
