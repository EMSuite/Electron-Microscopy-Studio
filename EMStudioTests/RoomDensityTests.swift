//
//  RoomDensityTests.swift
//  The Image, FFT and Diffraction rooms' inspectors draw with EMSuiteUI's roomy rows (#1318, #1345, UI/WorkspaceInspector.swift `RoomDensity`); the other rooms stay
//  regular until each is laid out for them. Red before: no room set a density, so every inspector drew 22 pt rows.
//

import ShellInspector
import XCTest
@testable import EMStudio

nonisolated final class RoomDensityTests: XCTestCase {
    func testTheRoomyRoomsAndTheirRowsOfAtLeast44Points() {
        for area in [WorkspaceArea.image, .fft, .diffraction] {
            XCTAssertEqual(RoomDensity.of(area), .roomy, "\(area)")
            XCTAssertEqual(RoomDensity.of(area).minRowHeight, 44)
        }
    }

    func testTheOtherRoomsStayRegularForNow() {
        for area in WorkspaceArea.allCases where ![.image, .fft, .diffraction].contains(area) {
            XCTAssertEqual(RoomDensity.of(area), .regular, "\(area)")
        }
    }
}
