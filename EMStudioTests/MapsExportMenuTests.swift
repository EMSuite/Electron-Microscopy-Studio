//
//  MapsExportMenuTests.swift
//  The Maps room's exports (#259): `ExportSnapshot.mapsAvailability` answers only in the Maps room with a map and enables each file by
//  its own fact, and an export writes through the room's own (`RoomExports.maps`). The list is RoomExportListTests'. Run on the
//  generated demo scan's own crystal map, which the Maps room shows beside the patterns.
//

import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class MapsExportMenuTests: XCTestCase {

    /// The items are listed only in the Maps room with a map, and each follows its own fact. Red under: the items listed in
    /// another room or with nothing open; an item enabled by another's fact.
    @MainActor func testTheRuleListsTheItemsOnlyInTheMapsRoomAndEnablesEachByItsOwnFact() {
        func rule(area: WorkspaceArea = .maps, map: Bool = true, picture: Bool = true, segmented: Bool = true,
                  texture: Bool = true) -> MapsExportAvailability? {
            ExportSnapshot.mapsAvailability(area: area, hasMap: map, hasPicture: picture, isSegmented: segmented, hasTexture: texture)
        }
        XCTAssertEqual(rule(), MapsExportAvailability(map: true, grains: true, texture: true))
        for area in WorkspaceArea.allCases where area != .maps {
            XCTAssertNil(rule(area: area), "\(area.title) lists no Maps export")
        }
        XCTAssertNil(rule(map: false), "the Maps room with nothing open lists none")
        XCTAssertEqual(rule(picture: false), MapsExportAvailability(map: false, grains: true, texture: true))
        XCTAssertEqual(rule(segmented: false), MapsExportAvailability(map: true, grains: false, texture: true))
        XCTAssertEqual(rule(texture: false), MapsExportAvailability(map: true, grains: true, texture: false))
    }

    /// Each file reads the flag of its inspector button: the grain table and the histogram both wait for Segment.
    /// Red under: a file on another's flag.
    func testEachFileReadsItsOwnFlag() {
        let map = MapsExportAvailability(map: true, grains: false, texture: false)
        XCTAssertEqual(MapsExportKind.allCases.filter { map.isEnabled($0) }, [.map, .mapPDF, .mapSVG])
        let grains = MapsExportAvailability(map: false, grains: true, texture: false)
        XCTAssertEqual(MapsExportKind.allCases.filter { grains.isEnabled($0) }, [.grains, .histogram])
        let texture = MapsExportAvailability(map: false, grains: false, texture: true)
        XCTAssertEqual(MapsExportKind.allCases.filter { texture.isEnabled($0) }, [.texture])
    }

    /// The window's rule and a menu export on the demo scan's map: nothing outside the Maps room; in it the map's file is on once
    /// its picture has landed and Export Map PNG… writes the room's figure into a journey's export folder; the grain files are off,
    /// and an export says why, until Segment has run. Red under: the rule reading another session's facts; the call not reaching
    /// the room's export.
    @MainActor func testTheWindowsRuleAndAMenuExportFollowTheMap() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MapsExportMenuTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let state = AppState(launch: LaunchOptions(arguments: ["--export-dir", folder.path]))
        state.navigation.workspaceArea = .maps
        XCTAssertNil(ExportSnapshot.mapsAvailability(of: state), "no map yet")
        await state.ebsd.bind(try DemoDocuments.ebsd()).value
        XCTAssertTrue(state.maps.hasMap, "the demo scan carries its own crystal map")
        try await waitUntil("the demo map's picture and colour keys", seconds: 20) { state.maps.raster != nil && !state.maps.keys.isEmpty }
        state.navigation.workspaceArea = .image
        XCTAssertNil(ExportSnapshot.mapsAvailability(of: state), "another room lists none")
        state.navigation.workspaceArea = .maps
        XCTAssertEqual(ExportSnapshot.mapsAvailability(of: state), MapsExportAvailability(map: true, grains: false, texture: false))

        await RoomExports.maps(.grains, appState: state).value
        XCTAssertEqual(state.statusText, "Nothing to export yet: segment the map first.")
        await RoomExports.maps(.map, appState: state).value
        XCTAssertEqual(state.statusText, "Exported Demo EBSD map IPF-Z.png")
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Demo EBSD map IPF-Z.png").path))

        await state.maps.segment().value
        XCTAssertEqual(ExportSnapshot.mapsAvailability(of: state)?.grains, state.maps.analysis != nil, "the grain files follow Segment")
    }
}
