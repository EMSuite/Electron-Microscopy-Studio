//
//  DiffractionMarksTests.swift
//  One mark per spot of a diffraction pattern: a ring where a spot was found, dashed and orange where Index did not explain it, a dot where
//  one is predicted, hidden behind the ring that already stands on it. Read as data from `DiffractionMarks` and `DiffractionViewState`.
//  Red before: a found spot was a red cross and a predicted one a cyan ring, so every explained spot wore two marks, on a viridis pattern
//  whose direct beam set the contrast, without a scale bar.
//

import DiffractoCore
import Foundation
import ShellControls
import ShellExport
import ShellMetal
import SwiftUI
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class DiffractionMarksTests: XCTestCase {
    private func spot(_ relative: Double, doubled: Bool = false) -> ZoneAxisOverlay.Spot {
        ZoneAxisOverlay.Spot(hkl: MillerIndex(1, 1, 1), row: 0, column: 0, intensity: relative, relative: relative, isDoubleDiffraction: doubled)
    }

    private func found(_ x: CGFloat, _ y: CGFloat = 0, unexplained: Bool = false) -> DiffractionMarks.Found {
        DiffractionMarks.Found(id: UUID(), point: CGPoint(x: x, y: y), isUnexplained: unexplained)
    }

    /// A found spot wears one mark, by what Index said of it; a click that found no spot wears none. Mutation: every spot the same mark, a
    /// refused click drawn, or the row taken for the column - red.
    func testAFoundSpotWearsOneMark() {
        let spots = [MeasuredSpot(clickRow: 5, clickColumn: 6, row: 5, column: 6, radius: nil, refusal: nil),
                     MeasuredSpot(clickRow: 7, clickColumn: 8, row: 7, column: 8, radius: nil, refusal: nil),
                     MeasuredSpot(clickRow: 9, clickColumn: 9, row: nil, column: nil, radius: nil, refusal: "no signal near the click")]
        let shown = DiffractionMarks.found(spots, unexplained: [spots[1].id]) { CGPoint(x: $0 * 10, y: $1 * 10) }
        XCTAssertEqual(shown.map(\.id), [spots[0].id, spots[1].id])
        XCTAssertEqual(shown.map(\.mark), [.found, .unexplained])
        XCTAssertEqual(shown.map(\.point), [CGPoint(x: 60, y: 50), CGPoint(x: 80, y: 70)], "the column across, the row down")
        XCTAssertNotEqual(SpotMark.found.dash, SpotMark.unexplained.dash, "told apart without colour")
    }

    /// A prediction's dot is left out where an explained spot's ring stands on it, and shown where the two are visibly apart or where the
    /// ring is of a spot Index did not explain. Mutation: always drawn, never drawn, or hidden behind an unexplained ring - red.
    func testADotHidesBehindTheRingThatExplainsIt() {
        let at = CGPoint(x: 100, y: 100)
        XCTAssertTrue(DiffractionMarks.showsDot(at: at, found: []))
        XCTAssertFalse(DiffractionMarks.showsDot(at: at, found: [found(300), found(101, 101)]), "1.4 points apart: the ring says both")
        XCTAssertTrue(DiffractionMarks.showsDot(at: at, found: [found(103, 100)]), "3 points apart: the difference is the thing to see")
        XCTAssertTrue(DiffractionMarks.showsDot(at: at, found: [found(101, 101, unexplained: true)]))
    }

    /// The dot carries the intensity the ring's size carried, by its square root; double diffraction's dot is hollow and of one size, a
    /// variant's diamond keeps its sizes. Mutation: one size for all, the intensity itself for its root, or a size past the strongest - red.
    func testTheDotsSizeIsTheIntensitys() {
        XCTAssertEqual(DiffractionMarks.dotRadius(relative: 0), 1.2, accuracy: 1e-12)
        XCTAssertEqual(DiffractionMarks.dotRadius(relative: 0.25), 2.3, accuracy: 1e-12)
        XCTAssertEqual(DiffractionMarks.dotRadius(relative: 1), 3.4, accuracy: 1e-12)
        XCTAssertEqual(DiffractionMarks.dotRadius(relative: 7), 3.4, accuracy: 1e-12, "held to the strongest")
        XCTAssertEqual(DiffractionMarks.radius(spot(0.25)), 2.3, accuracy: 1e-12)
        XCTAssertEqual(DiffractionMarks.radius(spot(0, doubled: true)), DiffractionMarks.hollowRadius)
        XCTAssertGreaterThan(DiffractionMarks.hollowRadius, DiffractionMarks.hollowWidth * 2, "its middle stays open")
        XCTAssertLessThan(DiffractionMarks.dotRadius(relative: 1), SpotMark.ringRadius / 2, "a dot never reads as a ring")
        XCTAssertEqual(DiffractionMarks.diamondRadius(relative: 0), 3)
        XCTAssertEqual(DiffractionMarks.diamondRadius(relative: 1), 9)
    }

    /// A label keeps off the found ring about its spot, else off the dot, each with its dark edge. Mutation: the dot's radius beside a
    /// ring - red.
    func testALabelClearsTheRingAboutItsSpot() {
        let at = CGPoint(x: 100, y: 100), strong = spot(1)
        XCTAssertEqual(DiffractionMarks.labelClearance(strong, at: at, found: []), 4.4, accuracy: 1e-12)
        XCTAssertEqual(DiffractionMarks.labelClearance(strong, at: at, found: [found(104, 100)]), 9.5, accuracy: 1e-12)
        XCTAssertEqual(DiffractionMarks.labelClearance(strong, at: at, found: [found(120, 100)]), 4.4, accuracy: 1e-12, "another spot's ring is not about it")
        let refused = DiffractionMarks.Found(id: UUID(), point: CGPoint(x: 104, y: 100), isUnexplained: true)
        XCTAssertEqual(DiffractionMarks.labelClearance(strong, at: at, found: [refused]), 4.4, accuracy: 1e-12, "the ring of a spot Index refused is not its own")
    }

    /// The selected row's mark is the heavier one, and Increase Contrast thickens both (#799).
    func testTheSelectedMarkIsHeavierInBothContrasts() {
        for increased in [false, true] {
            XCTAssertGreaterThan(DiffractionMarks.width(selected: true, increasedContrast: increased), DiffractionMarks.width(increasedContrast: increased))
        }
        XCTAssertGreaterThan(DiffractionMarks.width(increasedContrast: true), DiffractionMarks.width(increasedContrast: false))
    }

    /// The scale bar reads the pattern's own scale: 0.0125 Å⁻¹ a pixel, drawn 2.5 points wide, is 0.005 Å⁻¹ a point. None without a scale or
    /// before the pane has a size.
    func testTheScaleBarIsInTheRoomsReciprocalUnit() throws {
        XCTAssertEqual(try XCTUnwrap(DiffractionScaleBar.unitsPerPoint(deltaQ: 0.0125, pointsPerPixel: 2.5)), 0.005, accuracy: 1e-15)
        XCTAssertEqual(DiffractionScaleBar.unit, "Å⁻¹")
        XCTAssertNil(DiffractionScaleBar.unitsPerPoint(deltaQ: nil, pointsPerPixel: 2.5))
        XCTAssertNil(DiffractionScaleBar.unitsPerPoint(deltaQ: 0.0125, pointsPerPixel: 0))
        XCTAssertNil(DiffractionScaleBar.unitsPerPoint(deltaQ: 0, pointsPerPixel: 2.5))
        let room = try FFTRoomWiringTests.squeezedUI("DiffractionRoom.swift")
        XCTAssertTrue(room.contains("guard view.presentation.showsScaleBar, !SimulationEmptyState.isShown(for: item) else { return nil } return DiffractionScaleBar.unitsPerPoint("),
                      "the bar follows Show Scale Bar")
        XCTAssertTrue(room.contains("if let perPoint = barUnitsPerPoint(layout) { PaneFooter { ScaleBar(unitsPerPoint: perPoint"))
    }

    /// The figures' inks are the screen's: TEMCore draws without SwiftUI, so it repeats the numbers. Mutation: either set changed alone - red.
    func testTheFiguresInksAreTheScreens() {
        for (ink, mark) in [(ImageExport.spotInk, MarkInk.spot), (ImageExport.unexplainedInk, .unexplained)] {
            let shared = mark.color.resolve(in: EnvironmentValues())
            XCTAssertEqual(ink.red, Double(shared.red), accuracy: 1e-3)
            XCTAssertEqual(ink.green, Double(shared.green), accuracy: 1e-3)
            XCTAssertEqual(ink.blue, Double(shared.blue), accuracy: 1e-3)
        }
        XCTAssertEqual(FigureExport.dotSize(relative: 0.25), Double(DiffractionMarks.dotRadius(relative: 0.25)), accuracy: 1e-12)
    }

    /// A measured pattern opens in gray with its brightest 0.2 % white; a person's window and colour stay, and Reset Range returns to the
    /// automatic window. A computed pattern opens on its full range. Mutation: the full range by default, the default taking a person's
    /// window, the Log switch taking the full range back, or the automatic window on a computed pattern - red.
    @MainActor func testAPatternOpensOnTheAutomaticWindow() async throws {
        let image = DemoDocuments.diffractionPattern()
        let analysis = DiffractionAnalysis(), view = DiffractionViewState()
        await view.show(image: image, generation: 1, analysis: analysis)
        let canvas = try XCTUnwrap(view.presentation.canvas), raw = try XCTUnwrap(canvas.rawRange)
        let automatic = try XCTUnwrap(DisplayWindow.quantileWindow(of: canvas, DiffractionViewState.automaticWindow))
        XCTAssertEqual(view.presentation.colormap, .gray)
        XCTAssertEqual(view.presentation.windowLow, automatic.lowerBound)
        XCTAssertEqual(view.presentation.windowHigh, automatic.upperBound)
        XCTAssertLessThan(automatic.upperBound, raw.upperBound, "the direct beam does not set the scale")

        view.presentation.colormap = .viridis
        view.presentation.windowHigh = raw.upperBound
        await view.show(image: image, generation: 1, analysis: analysis)
        XCTAssertEqual(view.presentation.windowHigh, raw.upperBound, "the full range, set by hand, stays")
        XCTAssertEqual(view.presentation.colormap, .viridis)
        view.presentation.resetWindow()
        XCTAssertEqual(view.presentation.windowHigh, automatic.upperBound)

        // The Log switch draws other values: the full range asked for holds for them, a window set by hand does not.
        view.presentation.showFullRange()
        view.useLog.toggle()
        await view.show(image: image, generation: 1, analysis: analysis)
        XCTAssertEqual(view.presentation.contrast, .fullRange)
        XCTAssertEqual(view.presentation.displayFractions.high, 1)
        view.presentation.windowHigh = 1
        view.useLog.toggle()
        await view.show(image: image, generation: 1, analysis: analysis)
        XCTAssertEqual(view.presentation.contrast, .automatic)

        let computed = DiffractionViewState()
        computed.opensOnFullRange()
        await computed.show(image: image, generation: 1, analysis: analysis)
        XCTAssertEqual(computed.presentation.displayFractions.low, 0)
        XCTAssertEqual(computed.presentation.displayFractions.high, 1)
    }
}
