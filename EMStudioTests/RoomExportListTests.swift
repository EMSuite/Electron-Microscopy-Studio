//
//  RoomExportListTests.swift
//  Everything a room exports is one list (#1349): the toolbar's Export button opens it, the File menu repeats it, and no inspector has an
//  Export section. Every file is listed at all times, named, under Figure, Table or Data, and one that is off says why. Red before: the
//  button wrote a "main" export it did not name, the File menu left out the particles, the Diffraction readout, spots, tilt list and
//  powder files and the EDS `.msa`, and seven inspectors listed their own.
//

import ShellAgentDoor
import ShellSpectroscopy
import XCTest
@testable import EMStudio

nonisolated final class RoomExportListTests: XCTestCase {
    private static var root: URL {
        URL(fileURLWithPath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func squeezed(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private func titles(_ area: WorkspaceArea, _ group: RoomExport.Group) -> [String] {
        RoomExport.listed(in: area).filter { $0.group == group }.map(\.title)
    }

    /// Mutation: a file left out of its room or put in another group.
    func testWhatEachRoomLists() {
        XCTAssertEqual(titles(.image, .figure), ["Export Figure…"])
        XCTAssertEqual(titles(.image, .table), ["Export Profile…", "Export Particles CSV…", "Export Atom Columns CSV…",
                                                "Export Column Distances CSV…", "Export Column Strain CSV…", "Export Drift CSV…", "Export Results…"])
        XCTAssertEqual(titles(.image, .data), ["Export TIFF…", "Export HyperSpy File…", "Export Methods Record…"])
        XCTAssertEqual(titles(.diffraction, .table), ["Export Readout CSV…", "Export Spots CSV…", "Export Tilt List CSV…", "Export Powder CSV…", "Export Results…"])
        XCTAssertEqual(titles(.diffraction, .data), ["Export Powder XY…", "Save Phase as CIF…", "Export HyperSpy File…", "Export Methods Record…"])
        XCTAssertEqual(titles(.fft, .figure) + titles(.fft, .table), ["Export Transform…", "Export Radial Profile…", "Export Spots…", "Export Results…"])
        XCTAssertEqual(titles(.edx, .figure), ["Export Maps…", "Export Maps PDF…", "Export Maps SVG…", "Export Spectrum PDF…", "Export Spectrum SVG…"])
        XCTAssertEqual(titles(.edx, .table), ["Export Results CSV…", "Export Spectrum CSV…", "Export Regions CSV…"])
        XCTAssertEqual(titles(.edx, .data), ["Export Spectrum MSA…", "Export Method JSON…", "Export Session Report…", "Export Methods Record…"])
        XCTAssertEqual(titles(.indexing, .data), ["Export EDAX ANG…", "Export Oxford CTF…", "Export Method JSON…", "Export Session Report…", "Export Methods Record…"])
        XCTAssertEqual(titles(.maps, .table), ["Export Grains CSV…", "Export Histogram CSV…"])
    }

    /// Mutation: a kind a room writes and does not list; a session report missing from a room that feeds it.
    func testEveryKindIsListedInItsRoomOnce() {
        for area in WorkspaceArea.allCases {
            let listed = RoomExport.listed(in: area, hasCoreLoss: true)
            XCTAssertEqual(Set(listed.map(\.id)).count, listed.count, "\(area.title): an id twice")
            XCTAssertEqual(Set(listed.map(\.title)).count, listed.count, "\(area.title): a name twice")
            XCTAssertEqual(listed.last, .methodsRecord, area.title)
            let feeds: Set<WorkspaceArea> = [.edx, .patterns, .indexing, .maps]
            XCTAssertEqual(listed.contains(.sessionReport), feeds.contains(area), area.title)
        }
        XCTAssertTrue(EELSExportKind.allCases.allSatisfy { RoomExport.listed(in: .eels).contains(.eels($0)) })
        XCTAssertTrue(PatternsExportKind.allCases.allSatisfy { RoomExport.listed(in: .patterns).contains(.patterns($0)) })
        XCTAssertTrue(IndexingExportKind.allCases.allSatisfy { RoomExport.listed(in: .indexing).contains(.indexing($0)) })
        XCTAssertTrue(MapsExportKind.allCases.allSatisfy { RoomExport.listed(in: .maps).contains(.maps($0)) })
        // The composition by class is 4DSTEM Studio's: this app has no phase pools.
        XCTAssertTrue(EDXExportKind.allCases.allSatisfy { $0 == .compositionByClass || RoomExport.listed(in: .edx).contains(.eds($0)) })
        XCTAssertFalse(RoomExport.listed(in: .eels).contains(.hyperSpyCoreLoss), "no core loss in the document, no file for it")
        XCTAssertTrue(RoomExport.listed(in: .eels, hasCoreLoss: true).contains(.hyperSpyCoreLoss))
    }

    /// Every file says how an agent gets it, by a tool the door has or a reason. Mutation: a tool the door does not register.
    @MainActor func testEveryFileHasAWayForAnAgent() {
        let names = Set(MacTEMAgentDoor.allTools.map(\.name))
        for export in WorkspaceArea.allCases.flatMap({ RoomExport.listed(in: $0, hasCoreLoss: true) }) {
            if case .tool(let name) = AgentDoorCoverage.reach(of: export) { XCTAssertTrue(names.contains(name), "\(export.id): \(name)") }
        }
    }

    /// Mutation: an item on in a room with no document; the button on in an empty window.
    @MainActor func testAnEmptyWindowSaysWhy() {
        let state = AppState(launch: LaunchOptions(arguments: []))
        XCTAssertEqual(ToolbarExport.blocker(state), ToolbarExport.nothingSentence)
        for area in WorkspaceArea.allCases {
            state.navigation.workspaceArea = area
            for entry in RoomExportList.entries(in: state) { XCTAssertNotNil(entry.blocker, "\(area.title): \(entry.id)") }
        }
    }

    @MainActor func testAnEDSFileSaysWhatItWaitsFor() {
        let bare = EDSExportAvailability(spectrum: true, maps: true, results: false, regions: false)
        XCTAssertNil(RoomExportList.edsBlocker(.spectrumMSA, bare, isFitting: false))
        XCTAssertEqual(RoomExportList.edsBlocker(.results, bare, isFitting: false), "Quantify first")
        XCTAssertEqual(RoomExportList.edsBlocker(.results, bare, isFitting: true), "Wait until the fit has finished")
        XCTAssertEqual(RoomExportList.edsBlocker(.pins, bare, isFitting: false), "Pin a region first")
        XCTAssertEqual(RoomExportList.edsBlocker(.mapsPNG, nil, isFitting: false), ToolbarExport.nothingSentence)
        XCTAssertEqual(RoomExportList.edsBlocker(.spectrumMSA, bare, isFitting: false, isBusy: true), "Wait until the room has finished")
        XCTAssertEqual(RoomExportList.edsBlocker(.pins, bare, isFitting: false, isBusy: true), "Pin a region first")
    }

    /// EMSuiteUI's EDS room as the app shows it: its files are in the one list, its region tools beside the maps.
    /// Mutation: either switch left at EMSuiteUI's default, so the inspector has a second Export section or keeps the tools.
    @MainActor func testTheEDSRoomLeavesItsExportsToTheList() {
        let state = AppState(launch: LaunchOptions(arguments: []))
        XCTAssertFalse(state.edxRoom.showsExportSection)
        XCTAssertTrue(state.edxRoom.toolsBesideMaps)
    }

    /// The Diffraction room's tables wait for their step and are written into a journey's export folder under the pattern's name.
    /// Mutation: the tilt list on without an orientation; a table written empty; the .xy named .csv.
    @MainActor func testTheDiffractionTablesFollowTheirStep() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("RoomExportListTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let state = AppState(launch: LaunchOptions(arguments: ["--export-dir", folder.path]))
        await state.openDemo(.diffraction)?.value
        state.navigation.workspaceArea = .diffraction
        XCTAssertEqual(RoomExportList.blocker(.readout, in: state), "Fit a ring or measure a spot first")
        XCTAssertEqual(RoomExportList.blocker(.spots, in: state), "Index the pattern first")
        XCTAssertEqual(RoomExportList.blocker(.tiltList, in: state), "Index the pattern first")
        XCTAssertNil(RoomExportList.blocker(.powderCSV, in: state))
        RoomExportList.run(.tiltList, appState: state)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "an item that is off writes nothing")
        RoomExportList.run(.powderCSV, appState: state)
        RoomExportList.run(.powderXY, appState: state)
        let written = try FileManager.default.contentsOfDirectory(atPath: folder.path).map { ($0 as NSString).pathExtension }.sorted()
        XCTAssertEqual(written, ["csv", "xy"])
        XCTAssertTrue(state.statusText.hasPrefix("Exported "), state.statusText)
    }

    /// One view in both places, and a click that names what it writes: the button opens the list. Mutation: a primary action back; a
    /// second list in the File menu.
    func testTheToolbarAndTheFileMenuDrawTheSameList() throws {
        let commands = try squeezed("EMStudio/App/ExportCommands.swift")
        XCTAssertTrue(commands.contains("RoomExportItems(appState: appState) }"))
        XCTAssertTrue(commands.contains("case .imageFigure, .diffractionFigure: self.keyboardShortcut(\"e\", modifiers: [.command, .shift])"))
        let view = try squeezed("EMStudio/UI/ContentView.swift")
        XCTAssertTrue(view.contains("RoomExportItems(appState: appState, showsReasons: true)"))
        XCTAssertTrue(view.contains(".accessibilityIdentifier(\"toolbar.export\")"))
        XCTAssertFalse(view.contains("primaryAction:"))
    }

    /// Mutation: an Export section back in an inspector.
    func testNoInspectorHasAnExportSection() throws {
        let folder = Self.root.appendingPathComponent("EMStudio/UI")
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            XCTAssertFalse(text.contains("InspectorSection(\"Export\""), file.lastPathComponent)
        }
    }
}
