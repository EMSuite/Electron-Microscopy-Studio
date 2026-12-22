//
//  DiffractionWordsAndExportsTests.swift
//  The Diffraction room reads one word per thing (#922): "In-plane rotation" and "q max" replace "Turn" and "k_max", and its job
//  sections write no file; every file is in the room's export list (RoomExportListTests, #1349).
//

import XCTest

nonisolated final class DiffractionWordsAndExportsTests: XCTestCase {

    private func ui(_ name: String) throws -> String { try FFTRoomWiringTests.squeezedUI(name) }

    /// The job sections hold settings only: no file is written from Holder or Powder.
    func testTheHolderAndPowderSectionsWriteNoFile() throws {
        for name in ["DiffractionHolderSection.swift", "DiffractionPowderSection.swift"] {
            let source = try ui(name)
            XCTAssertFalse(source.contains("Button(\"Export"), "\(name): its export is in the list")
            XCTAssertFalse(source.contains(".fileExporter("), "\(name): no save panel of its own")
        }
    }

    /// One word per thing: the rotation about the beam and the reflection list's reach say what the rest of the room says.
    func testTheRowsSayInPlaneRotationAndQMax() throws {
        let source = try ui("DiffractionRoomInspector.swift")
        XCTAssertTrue(source.contains("InspectorRow(\"In-plane rotation\"") && source.contains("OptionalNumericField(title: \"In-plane rotation\","))
        XCTAssertTrue(source.contains("InspectorRow(\"q max\"") && source.contains("OptionalNumericField(title: \"q max\","))
        XCTAssertFalse(source.contains("InspectorRow(\"Turn\"") || source.contains("InspectorRow(\"k_max\""))
        XCTAssertTrue(try ui("DiffractionPowderSection.swift").contains("InspectorRow(\"q max\""), "Powder says q max too")
        XCTAssertTrue(try ui("DiffractionHolderSection.swift").contains("Button(\"Clear\")"), "the Calibration section's word")
        XCTAssertTrue(try ui("DiffractionFindPhasesSheet.swift").contains("Button(\"Use Phase\")"))
    }
}
