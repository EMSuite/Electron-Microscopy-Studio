//
//  DiffractionPatternToolsTests.swift
//  The Diffraction room's strip of tools beside the pattern (#1346): which a pattern offers, their words, keys and identifiers, Tilt
//  saying what it waits for while nothing is drawn to tilt, and a tool the pattern does not offer giving way. Red before: the tools were a
//  segmented control at the bottom of the inspector, and a computed pattern kept the Ring in hand until that section was seen.
//

import Foundation
import ShellControls
import ShellSpectroscopy
import SwiftUI
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class DiffractionPatternToolsTests: XCTestCase {
    /// Red under: a tool left out, a key that moves when the Ring is not offered, a shared identifier, an instruction of two lines.
    @MainActor func testTheStripShowsThePatternsTools() {
        let measured = DiffractionPatternTools.tools(.measured, tilts: true)
        XCTAssertEqual(measured.map { $0.title }, ["Ring", "Spot", "Tilt"])
        XCTAssertEqual(measured.compactMap { $0.accessibilityIdentifier }, ["diffraction.tool.ring", "diffraction.tool.spot", "diffraction.tool.tilt"])
        let keys: [KeyEquivalent] = ["1", "2", "3"]
        XCTAssertEqual(measured.map { $0.shortcut }, keys.map { KeyboardShortcut($0, modifiers: [.command, .control]) })
        for tool in measured {
            XCTAssertTrue(tool.instruction.hasSuffix(".") && !tool.instruction.contains("\n"), tool.instruction)
            XCTAssertNil(tool.disabledReason, tool.title)
        }
        for kind in [DiffractionSections.Kind.simulation, .cbed] {
            let computed = DiffractionPatternTools.tools(kind, tilts: true)
            XCTAssertEqual(computed.map { $0.title }, ["Spot", "Tilt"], "\(kind): no ring to fit")
            XCTAssertEqual(computed.map { $0.shortcut }, measured.dropFirst().map { $0.shortcut }, "\(kind): each keeps its key")
        }
    }

    /// The EELS room's strip: the shared region tools in their order, each with the EDS room's key. Red under: a tool or a key swapped.
    @MainActor func testTheEELSMapsShowTheRegionTools() {
        let tools = RegionTool.allCases.map { $0.pictureTool(room: "eels") }
        XCTAssertEqual(tools.map { $0.title }, ["Select", "Rectangle", "Ellipse", "Polygon", "Line"])
        let keys: [KeyEquivalent] = ["0", "1", "2", "3", "4"]
        XCTAssertEqual(tools.map { $0.shortcut }, keys.map { KeyboardShortcut($0, modifiers: [.command, .control]) })
        XCTAssertEqual(Set(tools.compactMap { $0.accessibilityIdentifier }).count, tools.count)
    }

    /// Red under: Tilt dimmed, its reason on hover only; or in hand with nothing to tilt and no word about it.
    @MainActor func testTiltSaysWhatItWaitsForWhileNoSpotsAreDrawn() {
        let tools = DiffractionPatternTools.tools(.measured, tilts: false)
        XCTAssertEqual(tools.compactMap { $0.disabledReason }, [])
        XCTAssertEqual(tools.last?.instruction, DiffractionPatternTools.tiltNeedsSpots)
    }

    /// Red under: the Ring in hand on a computed pattern, whose drag then draws an annulus nothing fits; a tool on offer replaced.
    @MainActor func testAToolThePatternDoesNotOfferGivesWay() {
        let pattern = URL(fileURLWithPath: "/tmp/pattern.dm4")
        let view = DiffractionViewState()
        DiffractionPatternTools.settle(view, url: pattern)
        XCTAssertEqual(view.tool, .ring)
        DiffractionPatternTools.settle(view, url: DemoDocuments.simulationURL(1))
        XCTAssertEqual(view.tool, .spot)
        view.tool = .tilt
        DiffractionPatternTools.settle(view, url: pattern)
        XCTAssertEqual(view.tool, .tilt)
    }
}
