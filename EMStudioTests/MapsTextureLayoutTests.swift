//
//  MapsTextureLayoutTests.swift
//  The Maps room's results fit their pane (#1060, seen on the Ni demo at 1280 × 800 on 25 Nov 2026): the pole figures and the ODF
//  sections take the pane's size with their aspect kept and the caption wraps under them, and the tab row is the tabs alone, so it
//  keeps its width whichever tab is chosen. Red before: the figures were a fixed 150 pt (the ODF 240 pt) in a horizontal scroller that
//  the strip cut at a third of their height, the caption a 150 pt column at the right cut mid-word, and choosing Histogram put a
//  "Histogram of" pop-up in the tab row. In the band under a wide map (2026-12-28) the figures have a low, wide pane: their words go
//  beside them. Red before: one column of four 64 pt figures with the band's right side empty.
//

import CoreGraphics
import XCTest
@testable import EMStudio

nonisolated final class MapsTextureLayoutTests: XCTestCase {
    /// The trailing pane at the opening window size: 1280 pt less the sidebar (220) and the inspector (310), halved, by 800 pt less the
    /// toolbar (52) and the tab row (34).
    private let openingPane = CGSize(width: (1280 - 220 - 310) / 2, height: 800 - 52 - 34)
    /// Three pole figures and the IPF-Z density, square; a cubic phase's three ODF sections, four times wider than tall.
    private let poles = (count: 4, aspect: CGFloat(1))
    private let odf = (count: 3, aspect: CGFloat(0.25))

    @discardableResult private func assertFits(_ figures: (count: Int, aspect: CGFloat), picksPhase: Bool = false, in pane: CGSize,
                                               file: StaticString = #filePath, line: UInt = #line) -> MapsTextureLayout.Arrangement {
        let arrangement = MapsTextureLayout.arrangement(count: figures.count, aspect: figures.aspect, picksPhase: picksPhase, in: pane)
        let content = MapsTextureLayout.contentSize(count: figures.count, aspect: figures.aspect, picksPhase: picksPhase, arrangement: arrangement)
        XCTAssertLessThanOrEqual(content.width, pane.width + 0.001, "\(arrangement) fits across", file: file, line: line)
        XCTAssertLessThanOrEqual(content.height, pane.height + 0.001, "\(arrangement) fits down", file: file, line: line)
        return arrangement
    }

    /// At the opening size every figure and the caption fit the pane, each figure at least as wide as the fixed size it had.
    func testTheFiguresFitThePaneAtTheOpeningSize() {
        let p = assertFits(poles, in: openingPane)
        XCTAssertGreaterThanOrEqual(p.side, 150, "a pole figure no smaller than before")
        XCTAssertEqual(p.columns, 2, "two by two in the tall pane")
        let o = assertFits(odf, in: openingPane)
        XCTAssertGreaterThanOrEqual(o.side, 240, "an ODF section no narrower than before")
        XCTAssertEqual(o.columns, 1, "one section a row")
        XCTAssertEqual([p.words, o.words], [.under, .under], "a high pane keeps the words under its figures")
        XCTAssertGreaterThanOrEqual(assertFits(poles, picksPhase: true, in: openingPane).side, 150, "with the line that picks the phase")
    }

    /// The band under the demo's map (117 × 100 points, two phases) at 1280 × 800: 192 pt less its padding and its tabs, 710 pt wide.
    /// Four pole figures stand in one row at 120 pt or more and the ODF's sections at 190 pt, with one phase or several (64 pt before). Mutation: the words only under the figures.
    func testTheBandShowsItsFiguresInOneRow() {
        let band = CGSize(width: 710, height: 146)
        for picksPhase in [false, true] {
            let p = assertFits(poles, picksPhase: picksPhase, in: band)
            XCTAssertEqual([p.columns, p.words == .beside ? 1 : 0], [4, 1])
            XCTAssertGreaterThanOrEqual(p.side, 120, "a pole figure is read")
            let o = assertFits(odf, picksPhase: picksPhase, in: band)
            XCTAssertEqual(o.words, .beside)
            XCTAssertGreaterThanOrEqual(o.side, 190, "an ODF section")
            // A band dragged higher or a wider window only makes them larger.
            XCTAssertGreaterThan(assertFits(poles, picksPhase: picksPhase, in: CGSize(width: 1000, height: 220)).side, p.side)
        }
    }

    /// A pane too narrow for the figures at the size that is read: as many as its width holds, over its whole width, and it scrolls.
    /// Mutation: one column with the right side empty.
    func testAPaneTooSmallUsesItsWidth() {
        for (width, columns) in [(CGFloat(400), 4), (300, 3), (200, 2)] {
            let small = MapsTextureLayout.arrangement(count: poles.count, aspect: poles.aspect, picksPhase: true, in: CGSize(width: width, height: 100))
            XCTAssertEqual(small.columns, columns, "\(width)")
            XCTAssertGreaterThanOrEqual(small.side, MapsTextureLayout.minimumSide)
            let content = MapsTextureLayout.contentSize(count: poles.count, aspect: poles.aspect, picksPhase: true, arrangement: small)
            XCTAssertLessThanOrEqual(content.width, width)
            XCTAssertGreaterThan(content.width, width - MapsTextureLayout.minimumSide - 2 * MapsTextureLayout.spacing, "the width is used")
        }
    }

    /// A short pane (the old strip's height) or a wide one still fits everything, the words beside the figures where that makes them larger
    /// (92 pt for a pole figure against 77 with the words under four in a row); a pane too small for a figure to be read scrolls.
    func testTheFiguresFollowThePaneShape() {
        let shortPane = CGSize(width: 375, height: 260)
        let short = assertFits(poles, in: shortPane)
        XCTAssertEqual(short.columns, 2)
        XCTAssertGreaterThan(short.side, 90)
        XCTAssertEqual(assertFits(odf, in: shortPane).columns, 1)
        let wide = assertFits(poles, in: CGSize(width: 1200, height: 400))
        XCTAssertEqual(wide.columns, 4)
        XCTAssertLessThanOrEqual(wide.side, MapsTextureLayout.maximumSide)
        let tiny = MapsTextureLayout.arrangement(count: poles.count, aspect: poles.aspect, in: CGSize(width: 120, height: 120))
        XCTAssertGreaterThanOrEqual(tiny.side, MapsTextureLayout.minimumSide)
        XCTAssertEqual(MapsTextureLayout.arrangement(count: 0, aspect: 1, in: openingPane).columns, 1)
    }

    /// The figures view sizes its cells from the layout, without a horizontal scroller or a fixed side, and the caption wraps.
    func testTheFiguresViewUsesTheLayout() throws {
        let analysis = try FFTRoomWiringTests.squeezedUI("MapsRoomAnalysis.swift")
        let figures = try XCTUnwrap(analysis.components(separatedBy: "struct MapsTextureFigures: View {").dropFirst().first?
            .components(separatedBy: "nonisolated enum MapsTextureLayout {").first)
        XCTAssertFalse(figures.contains("ScrollView(.horizontal)"))
        XCTAssertTrue(figures.contains("let arrangement = MapsTextureLayout.arrangement(count: figures.count, aspect: aspect, picksPhase: picksPhase, in: proxy.size)"))
        XCTAssertTrue(figures.contains("MapsTextureFigureCell(figure: figures[index], odf: odf, side: arrangement.side,"))
        XCTAssertTrue(figures.contains("Text(verbatim: MapsRoomFormat.textureCaption(texture, odf: odf)) .font(.caption).foregroundStyle(.secondary) .fixedSize(horizontal: false, vertical: true)"),
                      "the caption wraps")
        XCTAssertFalse(analysis.contains("LayoutPolicy.mapsTextureFigureSide"))
        XCTAssertFalse(analysis.contains("LayoutPolicy.mapsODFSectionWidth"))
    }

    /// The tab row is the tabs alone: nothing in it depends on the tab chosen, so its width is the same with and without Histogram; the
    /// histogram's kind and the texture's phase are on their tabs' own header lines.
    func testTheTabRowKeepsItsWidth() throws {
        let analysis = try FFTRoomWiringTests.squeezedUI("MapsRoomAnalysis.swift")
        // The Detail panel's tab row (#1095; the results pane's before).
        let pane = try XCTUnwrap(analysis.components(separatedBy: "struct MapsDetailPane: View {").dropFirst().first?
            .components(separatedBy: "struct MapsTexturePhasePicker: View {").first)
        let row = try XCTUnwrap(pane.components(separatedBy: "SegmentedControl(label: \"Detail\"").dropFirst().first?
            .components(separatedBy: ".fixedSize(horizontal: false, vertical: true)").first)
        XCTAssertTrue(row.contains("MapsDetailTab.allCases.map"))
        XCTAssertFalse(row.contains("Picker("), "no pop-up in the tab row")
        XCTAssertFalse(row.contains("MapsTexturePhasePicker("))
        XCTAssertFalse(row.contains("state.detailTab =="), "nothing in the row depends on the tab")
        let histogram = try XCTUnwrap(analysis.components(separatedBy: "struct MapsHistogramPane: View {").dropFirst().first)
        XCTAssertTrue(histogram.contains("Picker(\"Histogram of\", selection: $state.histogramKind)"))
        let figures = try XCTUnwrap(analysis.components(separatedBy: "struct MapsTextureFigures: View {").dropFirst().first)
        XCTAssertTrue(figures.contains("MapsTexturePhasePicker(session: session)"))
    }
}
