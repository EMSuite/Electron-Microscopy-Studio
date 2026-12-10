//
//  ExportSectionClosedTests.swift
//  Export lives in the toolbar only (#1330, the rules audit of 10 Dec 2026): no room's inspector has an Export section. The toolbar's
//  Export and the File menu draw one list (`RoomExportItems`), so a file a room writes is offered there.
//

import XCTest
@testable import EMStudio

nonisolated final class ExportSectionClosedTests: XCTestCase {

    private var uiFolder: URL {
        URL(fileURLWithPath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("EMStudio/UI")
    }

    /// No file of EMStudio/UI draws an Export section. Red under: a room's Export section back in its inspector.
    func testNoInspectorHasAnExportSection() throws {
        let files = try FileManager.default.contentsOfDirectory(at: uiFolder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 20, "the folder is found")
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            XCTAssertFalse(text.contains("InspectorSection(\"Export\""), file.lastPathComponent)
        }
    }

    /// The files that had a button in an inspector only are in the one list: the Image room's particles and the Diffraction room's
    /// five tables. Red under: a kind dropped from its room, or offered in another.
    func testTheTextExportsAreListedInTheirRooms() {
        XCTAssertEqual(RoomTextExport.listed(in: .image), [.particles])
        XCTAssertEqual(Set(RoomTextExport.listed(in: .diffraction)), [.readout, .spots, .tiltList, .powderCSV, .powderXY])
        XCTAssertTrue(RoomTextExport.listed(in: .results).isEmpty)
        XCTAssertTrue(RoomTextExport.listed(in: nil).isEmpty)
    }
}
