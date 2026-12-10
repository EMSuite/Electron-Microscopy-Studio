//
//  DiffractionWordsAndExportsTests.swift
//  The Diffraction room reads one word per thing and writes every file from its Export section (#922, control placement §4): the
//  readout and spots, the tilt list, the powder CSV and XY and the figure are plain buttons in width sets in the last section, with no
//  "Export" in their titles; the Holder and Powder sections hold none; "In-plane rotation" and "q max" replace "Turn" and "k_max".
//  Red before: the tilt list sat in Holder, the powder files in Powder, Readout and Spots on two rows titled "Export …", no Figure…
//  in the section, and the rows read "Turn" and "k_max".
//

import XCTest
@testable import EMStudio

nonisolated final class DiffractionWordsAndExportsTests: XCTestCase {

    private func ui(_ name: String) throws -> String { try FFTRoomWiringTests.squeezedUI(name) }

    /// Every file the room writes is in the toolbar's Export and the File menu (#1330): the five tables by `RoomTextExport`, the
    /// figure by Export Figure…; the inspector has no Export section.
    func testTheMenuListsEveryExport() throws {
        let titles = RoomTextExport.listed(in: .diffraction).map(\.title)
        XCTAssertEqual(titles.count, 5)
        XCTAssertEqual(Set(titles).count, 5, "five different titles: \(titles)")
        let menu = try FFTRoomWiringTests.squeezedApp("ExportCommands.swift")
        XCTAssertTrue(menu.contains("ForEach(RoomTextExport.listed(in: appState.navigation.workspaceArea))"))
        XCTAssertTrue(menu.contains("RoomTextExports.run(kind, appState: appState)"))
        XCTAssertTrue(menu.contains(".disabled(blocker != nil)"), "an export that cannot run is dimmed, with its reason under the title")
        let inspector = try ui("DiffractionRoomInspector.swift")
        XCTAssertFalse(inspector.contains("ExportSection") || inspector.contains("InspectorSection(\"Export\""), "no Export section")
    }

    /// The job sections hold settings only: no file is written from Holder or Powder.
    func testTheHolderAndPowderSectionsWriteNoFile() throws {
        for name in ["DiffractionHolderSection.swift", "DiffractionPowderSection.swift"] {
            let source = try ui(name)
            XCTAssertFalse(source.contains("Button(\"Export"), "\(name): its export moved to the Export section")
            XCTAssertFalse(source.contains(".fileExporter("), "\(name): no save panel of its own")
        }
    }

    /// One word per thing: the rotation about the beam and the reflection list's reach say what the rest of the room says.
    func testTheRowsSayInPlaneRotationAndQMax() throws {
        let source = try ui("DiffractionRoomInspector.swift")
        XCTAssertTrue(source.contains("InspectorRow(\"In-plane rotation\") { OptionalNumericField(title: \"In-plane rotation\","))
        XCTAssertTrue(source.contains("InspectorRow(\"q max\") { OptionalNumericField(title: \"q max\","))
        XCTAssertFalse(source.contains("InspectorRow(\"Turn\")") || source.contains("InspectorRow(\"k_max\")"))
        XCTAssertTrue(try ui("DiffractionPowderSection.swift").contains("InspectorRow(\"q max\")"), "Powder says q max too")
        XCTAssertTrue(try ui("DiffractionHolderSection.swift").contains("Button(\"Clear\")"), "the Calibration section's word")
        XCTAssertTrue(try ui("DiffractionFindPhasesSheet.swift").contains("Button(\"Use Phase\")"))
    }
}
