//
//  ImageRoomToolsTests.swift
//  The Image room's measuring tools (`ImageRoomTools.Tool`, #286): what each is called in the strip beside the picture and the
//  Image menu, the kind of mark it draws, its symbol, and its ⌃⌘ digit. The tools share the digits 1 to 4 with the rooms on
//  purpose (⌃⌘ against ⌘), so nothing here compares the two.
//

import SwiftUI
import ShellControls
import XCTest
import TEMSession
@testable import EMStudio

nonisolated final class ImageRoomToolsTests: XCTestCase {

    /// The tools in the picker's and the menu's order, by title. Red under: a renamed title, a tool added or dropped, a new order.
    @MainActor func testTheToolsArePanDistanceAngleAndProfileInThatOrder() {
        XCTAssertEqual(ImageRoomTools.Tool.allCases.map { $0.title }, ["Pan", "Distance", "Angle", "Profile"])
        XCTAssertEqual(ImageRoomTools.Tool.allCases.map { $0.id }, ["pan", "distance", "angle", "profile"])
        XCTAssertEqual(ImageRoomTools.Tool.allCases.map { $0.systemImage }, ["hand.raised", "ruler", "angle", "chart.xyaxis.line"])
    }

    /// The ⌃⌘ digits are 1 to 4 in the tools' order, one each. Red under: a changed digit, two tools on one digit.
    @MainActor func testTheShortcutDigitsAreOneToFourInOrderAndUnique() {
        let digits = ImageRoomTools.Tool.allCases.map { $0.shortcutDigit }
        XCTAssertEqual(digits, ["1", "2", "3", "4"])
        XCTAssertEqual(Set(digits).count, ImageRoomTools.Tool.allCases.count, "two tools share a digit")
        XCTAssertEqual(ImageRoomTools.Tool.pan.shortcutDigit, "1")
        XCTAssertEqual(ImageRoomTools.Tool.distance.shortcutDigit, "2")
        XCTAssertEqual(ImageRoomTools.Tool.angle.shortcutDigit, "3")
        XCTAssertEqual(ImageRoomTools.Tool.profile.shortcutDigit, "4")
    }

    /// The strip beside the picture (#1346): every tool with its word, its symbol, one line that says what to do, the Image menu's
    /// key, and an identifier of its own; all can be picked. Red under: a tool left out, a wrong key, a shared identifier.
    @MainActor func testTheStripShowsEveryToolWithItsWordAndItsInstruction() {
        let tools = ImageRoomTools.Tool.allCases.map { $0.pictureTool }
        XCTAssertEqual(tools.map { $0.id }, ImageRoomTools.Tool.allCases)
        XCTAssertEqual(tools.map { $0.title }, ["Pan", "Distance", "Angle", "Profile"])
        XCTAssertEqual(tools.map { $0.name }, ["Pan tool", "Distance tool", "Angle tool", "Profile tool"])
        XCTAssertEqual(tools.compactMap { $0.accessibilityIdentifier },
                       ["image.tool.pan", "image.tool.distance", "image.tool.angle", "image.tool.profile"])
        for (tool, picture) in zip(ImageRoomTools.Tool.allCases, tools) {
            XCTAssertEqual(picture.shortcut, KeyboardShortcut(KeyEquivalent(tool.shortcutDigit), modifiers: [.command, .control]))
            XCTAssertNil(picture.disabledReason)
            XCTAssertTrue(picture.instruction.hasSuffix(".") && !picture.instruction.contains("\n"), picture.instruction)
        }
    }

    /// Pan draws no mark; each other tool draws the mark of its own name, and every kind of mark has exactly one tool (the marks
    /// list finds a mark's symbol by its kind). Red under: a mark kind on Pan, two tools swapped, a kind without a tool.
    @MainActor func testOnlyPanDrawsNoMarkAndEachOtherToolDrawsItsOwnKind() {
        XCTAssertNil(ImageRoomTools.Tool.pan.markKind)
        XCTAssertEqual(ImageRoomTools.Tool.distance.markKind, .distance)
        XCTAssertEqual(ImageRoomTools.Tool.angle.markKind, .angle)
        XCTAssertEqual(ImageRoomTools.Tool.profile.markKind, .profile)
        for tool in ImageRoomTools.Tool.allCases {
            XCTAssertEqual(tool.markKind, ImageMark.Kind(rawValue: tool.rawValue), "\(tool.title) draws another tool's mark")
        }
        for kind in ImageMark.Kind.allCases {
            XCTAssertEqual(ImageRoomTools.Tool.allCases.filter { $0.markKind == kind }.count, 1, "\(kind.rawValue) has not one tool")
        }
    }

    /// A window starts on Pan with no cursor readout. Red under: another default tool.
    @MainActor func testAWindowStartsOnPan() {
        let tools = ImageRoomTools()
        XCTAssertEqual(tools.tool.id, "pan")
        XCTAssertNil(tools.readout)
    }
}
