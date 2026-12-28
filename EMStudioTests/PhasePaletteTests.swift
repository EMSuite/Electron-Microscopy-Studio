//
//  PhasePaletteTests.swift
//  Phases keep orix's colour names and are drawn in the palette both apps share (Okabe and Ito), which red-green colour-blind readers tell
//  apart. Red before: matplotlib's Tableau colours, whose red and green are nearly one colour to them.
//

import DiffractoOrientation
import TEMCore
import XCTest

nonisolated final class PhasePaletteTests: XCTestCase {
    /// The seven names orix hands out first each have their own colour of the palette. Mutation: one colour twice, a channel swapped.
    func testTheNamesAreDrawnInTheSharedPalette() throws {
        let want: [String: [Double]] = ["tab:blue": [0, 114, 178], "tab:orange": [230, 159, 0], "tab:green": [0, 158, 115], "tab:red": [213, 94, 0],
                                        "tab:purple": [204, 121, 167], "tab:brown": [240, 228, 66], "tab:pink": [86, 180, 233]]
        for (name, bytes) in want {
            let drawn = try XCTUnwrap(PhasePalette.drawn(name), name)
            XCTAssertEqual([drawn.x, drawn.y, drawn.z].map { ($0 * 255).rounded() }, bytes, name)
        }
        XCTAssertEqual(Set(PhaseList.tableau.prefix(7)), Set(want.keys), "the names a phase list hands out first")
    }

    /// The ninth and the tenth phase: Tableau's olive and cyan are nearly the palette's yellow and sky blue, so they are drawn dark, and in
    /// lightness each stands clear of every hue near its own. Mutation: one of the two left as Tableau has it.
    func testTheNinthAndTenthPhaseHaveColoursOfTheirOwn() throws {
        for (name, bytes) in ["tab:olive": [102, 17, 0], "tab:cyan": [51, 34, 136]] as [String: [Double]] {
            let drawn = try XCTUnwrap(PhasePalette.drawn(name), name)
            XCTAssertEqual([drawn.x, drawn.y, drawn.z].map { ($0 * 255).rounded() }, bytes, name)
        }
        let all = PhaseList.tableau.map { CrystalPhase(name: $0, lattice: [1, 1, 1, 90, 90, 90], color: $0).drawnRGB }
        XCTAssertEqual(Set(all).count, PhaseList.tableau.count, "ten phases, ten colours")
    }

    /// The names and the kit's colours are orix's, a parity fact; a name outside the palette is drawn as orix draws it, the points not
    /// indexed white, an unknown name black. Mutation: the stored name rewritten.
    func testTheStoredColourStaysOrixs() {
        let nickel = CrystalPhase(name: "ni", spaceGroup: 225, lattice: [3.52, 3.52, 3.52, 90, 90, 90], color: "tab:red")
        XCTAssertEqual(nickel.color, "tab:red")
        XCTAssertEqual(nickel.colorRGB, PhaseList.rgb["tab:red"])
        XCTAssertEqual(nickel.drawnRGB, PhasePalette.drawn("tab:red"))
        XCTAssertNil(PhasePalette.drawn("tab:gray"))
        XCTAssertEqual(CrystalPhase.notIndexed.drawnRGB, SIMD3(1, 1, 1))
        XCTAssertEqual(CrystalPhase(name: "x", lattice: [1, 1, 1, 90, 90, 90], color: "no such colour").drawnRGB, .zero)
    }

    /// The Indexing room draws a phase of a run in the same colour as the Maps room draws it from the map the run hands over.
    func testBothRoomsDrawAPhaseInOneColour() {
        for color in PhaseList.tableau {
            let phase = IndexingPhase(name: "ni", spaceGroup: 225, lattice: [3.52, 3.52, 3.52, 90, 90, 90], source: .preset, color: color)
            XCTAssertEqual(phase.colorRGB, phase.crystalPhase.drawnRGB, color)
        }
    }
}
