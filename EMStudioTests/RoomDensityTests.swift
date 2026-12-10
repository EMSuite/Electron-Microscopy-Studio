//
//  RoomDensityTests.swift
//  The Image room's inspector draws with EMSuiteUI's roomy rows (#1318, UI/WorkspaceInspector.swift `RoomDensity`); the other rooms stay
//  regular until each is laid out for them. Red before: no room set a density, so every inspector drew 22 pt rows.
//

import ShellInspector
import XCTest
@testable import EMStudio

nonisolated final class RoomDensityTests: XCTestCase {
    func testTheImageRoomIsRoomyAndRowsAreAtLeast44Points() {
        XCTAssertEqual(RoomDensity.of(.image), .roomy)
        XCTAssertEqual(RoomDensity.of(.image).minRowHeight, 44)
    }

    func testTheOtherRoomsStayRegularForNow() {
        for area in WorkspaceArea.allCases where area != .image {
            XCTAssertEqual(RoomDensity.of(area), .regular, "\(area)")
        }
    }
}
