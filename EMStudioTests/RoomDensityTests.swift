//
//  RoomDensityTests.swift
//  Every room's inspector draws with EMSuiteUI's roomy rows (#1318, #1345, UI/WorkspaceInspector.swift `RoomDensity`) but the two
//  spectroscopy rooms', which stay regular until they are laid out for them. Red before: no room set a density, so every inspector drew
//  22 pt rows; then the EBSD rooms had plain rows beside the cards of the others.
//

import ShellInspector
import XCTest
@testable import EMStudio

nonisolated final class RoomDensityTests: XCTestCase {
    private static let regular: [WorkspaceArea] = [.edx, .eels]

    func testTheRoomyRoomsAndTheirRowsOfAtLeast44Points() {
        for area in WorkspaceArea.allCases where !Self.regular.contains(area) {
            XCTAssertEqual(RoomDensity.of(area), .roomy, "\(area)")
            XCTAssertEqual(RoomDensity.of(area).minRowHeight, 44)
        }
    }

    func testTheSpectroscopyRoomsStayRegularForNow() {
        for area in Self.regular { XCTAssertEqual(RoomDensity.of(area), .regular, "\(area)") }
    }

    /// The EBSD rooms' rows are the shared ones, which take the density by themselves; the one of the app's own, a phase to index against,
    /// takes its height and control size from it.
    func testAPhasesRowTakesTheDensity() throws {
        let inspector = try FFTRoomWiringTests.squeezedUI("IndexingRoomInspector.swift")
        let row = try XCTUnwrap(inspector.components(separatedBy: "private struct IndexingPhaseRow: View {").last?.components(separatedBy: "// MARK: - Method").first)
        XCTAssertTrue(row.contains(".controlSize(density.controlSize) .frame(minHeight: density.minRowHeight)"))
    }
}
