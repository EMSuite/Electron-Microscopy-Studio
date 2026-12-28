//
//  ResultHeaderTests.swift
//  The words of a finished step's line (#1348): the numbers the step was run for, what they cover, and every warning on screen.
//  Red before: "The composition is computed and follows every change.", "Every stage is current." and a "1 note" behind a click.
//

import DiffractoOrientation
import Foundation
import ShellLayout
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class ResultHeaderTests: XCTestCase {
    private static let en = Locale(identifier: "en_US")

    /// The largest first, one decimal, an element without an at% left out. Mutation: the file's order; a missing at% as 0.
    func testACompositionInOneLine() {
        XCTAssertEqual(ResultHeader.composition([("O", 21.74), ("Al", 48.06), ("Cu", 30.2), ("C", nil)], locale: Self.en), "Al 48.1 · Cu 30.2 · O 21.7 at%")
        XCTAssertEqual(ResultHeader.composition([("A", 40), ("B", 30), ("C", 15), ("D", 10), ("E", 3), ("F", 2)], locale: Self.en),
                       "A 40.0 · B 30.0 · C 15.0 · D 10.0 at% and 2 more")
        XCTAssertNil(ResultHeader.composition([("Al", nil)], locale: Self.en))
        XCTAssertNil(ResultHeader.composition([], locale: Self.en))
    }

    /// Two edges of an element are one element, and an edge the fit only models or did not see is none.
    func testAnEELSElementIsNamedOnce() {
        func row(_ title: String, _ at: Double?, fitOnly: Bool = false, notDetected: Bool = false) -> EELSEdgeRow {
            EELSEdgeRow(id: title, title: title, onsetEV: 100, intensity: 1000, arealDensityPerNM2: nil, atomicPercent: at, weightPercent: nil,
                        exponent: nil, unavailable: nil, intensityStd: 1, atomicUnavailable: nil, exponentAtBound: false, fitOnly: fitOnly,
                        notDetected: notDetected)
        }
        let elements = ResultHeader.elements([row("Ti L3", 40), row("Ti K", 40), row("O K", 60), row("C K", nil, fitOnly: true), row("N K", 0, notDetected: true)])
        XCTAssertEqual(elements.map(\.element), ["Ti", "O"])
        XCTAssertEqual(ResultHeader.composition(elements, locale: Self.en), "O 60.0 · Ti 40.0 at%")
    }

    /// Why there is no at% comes first, then the fit's own warnings; a caveat only beside an at%.
    func testTheEDSWarningsAreAllThere() {
        XCTAssertEqual(ResultHeader.eds(refusal: "one element", caveat: "assumes", warnings: ["w"]), ["at% not computed: one element", "w"])
        XCTAssertEqual(ResultHeader.eds(refusal: nil, caveat: "assumes the listed elements only", warnings: ["w"]), ["at%: assumes the listed elements only", "w"])
        XCTAssertEqual(ResultHeader.eds(refusal: nil, caveat: nil, warnings: []), [])
        XCTAssertEqual(ResultHeader.sentence("at% not computed: one element"), "at% not computed: one element")
        XCTAssertEqual(ResultHeader.sentence("the spots are off"), "The spots are off")
    }

    /// The count with the sizes; without a size the count alone, the reason below. Mutation: "0 counted" with nothing said.
    func testParticlesSayTheirSizes() {
        var summary = ParticleSummary()
        summary.total = 15; summary.edge = 15
        let nm = ParticleScale(perPixel: 0.5, unit: "nm")
        XCTAssertEqual(ResultHeader.particles(summary, scale: nm, locale: Self.en), "0 counted")
        summary.edge = 0; summary.counted = 15
        summary.medianLengthPx = 20; summary.meanLengthPx = 24; summary.meanWidthPx = 10
        XCTAssertEqual(ResultHeader.particles(summary, scale: nm, locale: Self.en),
                       "15 counted · " + ParticleFormat.sizes(summary, scale: nm, locale: Self.en))
        XCTAssertTrue(ResultHeader.particles(summary, scale: nm, locale: Self.en).contains("mean length"))
        XCTAssertNil(ParticleFormat.uncalibratedNote(nm))
        XCTAssertNotNil(ParticleFormat.uncalibratedNote(ParticleScale(perPixel: 1, unit: "px")))
    }

    /// Phases as shares of the indexed points, never of the whole scan; one phase needs none.
    func testPhaseSharesInPercent() {
        let ferrite = CrystalPhase(name: "Ferrite", spaceGroup: 229, pointGroup: "m-3m", lattice: [2.87, 2.87, 2.87, 90, 90, 90])
        let austenite = CrystalPhase(name: "Austenite", spaceGroup: 225, pointGroup: "m-3m", lattice: [3.6, 3.6, 3.6, 90, 90, 90])
        let phases = [(id: 0, phase: austenite), (id: 1, phase: ferrite)]
        XCTAssertEqual(ResultHeader.shares(phases, counts: [0: 25, 1: 75, PhaseList.notIndexedID: 100], locale: Self.en), ["Ferrite 75.0 %", "Austenite 25.0 %"])
        XCTAssertEqual(ResultHeader.shares(phases, counts: [1: 75], locale: Self.en), [])
    }

    /// A pattern that was left out is said, and nothing when none was.
    func testLeftOutPatternsAreSaid() {
        XCTAssertEqual(ResultHeader.leftOut([]), [])
        XCTAssertEqual(ResultHeader.leftOut([EBSDPosition(row: 3, column: 7)]), ["1 pattern not usable (row 3, column 7)"])
    }

    /// The line drawn: the warnings are text, not hover help, and a region's numbers can be switched. Mutation: `.help(warning)`.
    func testTheWarningsAreDrawnInWords() throws {
        let line = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("EMStudio/UI/NextStepLine.swift"), encoding: .utf8)
        XCTAssertTrue(line.contains("Text(ResultHeader.sentence(warning))"))
        XCTAssertFalse(line.contains(".help("))
        XCTAssertTrue(line.contains("appState.selectNextStepSubject(choice.id)"))
    }

    /// A room without regions has nothing to switch.
    @MainActor func testNoRegionsNoSwitch() {
        let state = AppState(launch: LaunchOptions(arguments: []))
        for room in [WorkspaceArea.edx, .eels, .maps] {
            state.navigation.workspaceArea = room
            XCTAssertEqual(state.nextStepSubjects, [])
        }
    }
}
