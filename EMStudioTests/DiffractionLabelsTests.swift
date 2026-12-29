//
//  DiffractionLabelsTests.swift
//  An indexed pattern is readable (#1045): the hkl labels go only where they meet no other label and not the centre's mark,
//  Strongest up to 16 from the brightest down, All without the cap, None none; a found spot's d label only on the selected row and
//  under the pointer (rings keep theirs); one key naming the marks while the simulated spots are drawn. Read as data from
//  `HKLLabelPlacement`, `DiffractionMarkLabels` and `DiffractionLegend`. Red before: none of the three existed; the room labelled the
//  60 strongest simulated spots and every found spot, so after Index on silicon [110] 52 labels collided across the picture.
//

import DiffractoCore
import Foundation
import ShellControls
import TEMCore
import XCTest
@testable import EMStudio

nonisolated final class DiffractionLabelsTests: XCTestCase {
    // MARK: hkl placement

    /// A square lattice of `count` spots `spacing` points apart about a beam at the origin, strongest first (as the kit gives them).
    private func lattice(count: Int, spacing: Double) -> [ZoneAxisOverlay.Spot] {
        var spots: [ZoneAxisOverlay.Spot] = []
        var n = 1
        while spots.count < count {
            for h in -n ... n {
                for k in -n ... n where max(abs(h), abs(k)) == n && spots.count < count {
                    let relative = 1 - Double(spots.count) / Double(count + 1)
                    spots.append(ZoneAxisOverlay.Spot(hkl: MillerIndex(h, k, 0), row: Double(k) * spacing, column: Double(h) * spacing,
                                                      intensity: relative, relative: relative))
                }
            }
            n += 1
        }
        return spots
    }

    private func place(_ spots: [ZoneAxisOverlay.Spot], _ mode: HKLLabelMode) -> [HKLLabelPlacement.Placed] {
        HKLLabelPlacement.place(spots, mode: mode, point: { SIMD2($0.column, $0.row) },
                                radius: { Double(DiffractionMarks.radius($0)) }, beam: SIMD2(0, 0), picture: nil)
    }

    private func assertNoOverprint(_ placed: [HKLLabelPlacement.Placed], file: StaticString = #filePath, line: UInt = #line) {
        let beam = (low: SIMD2(-HKLLabelPlacement.beamMarkHalfSide, -HKLLabelPlacement.beamMarkHalfSide),
                    high: SIMD2(HKLLabelPlacement.beamMarkHalfSide, HKLLabelPlacement.beamMarkHalfSide))
        for (i, a) in placed.enumerated() {
            XCTAssertFalse(HKLLabelPlacement.meet((a.low, a.high), beam), "\(a.spot.label) covers the centre's mark", file: file, line: line)
            for b in placed[(i + 1)...] {
                XCTAssertFalse(HKLLabelPlacement.meet((a.low, a.high), (b.low, b.high)), "\(a.spot.label) meets \(b.spot.label)",
                               file: file, line: line)
            }
        }
    }

    /// Mutation: no collision test, the cap dropped, the strongest skipped, All capped - red.
    func testNoLabelMeetsAnotherOrTheBeamAndTheCapHolds() {
        for spacing in [14.0, 24.0, 50.0] {
            let spots = lattice(count: 52, spacing: spacing)
            let strongest = place(spots, .strongest), all = place(spots, .all)
            assertNoOverprint(strongest)
            assertNoOverprint(all)
            XCTAssertLessThanOrEqual(strongest.count, HKLLabelPlacement.strongestCap)
            // 14 points apart there is room for a name beside none but the rim's spots, and Strongest does not turn to those.
            XCTAssertEqual(strongest.first?.spot, spacing > 14 ? spots[0] : nil, "the strongest spot is labelled first (spacing \(spacing))")
            if spacing > 14 { XCTAssertEqual(all.first?.spot, spots[0]) }
            XCTAssertTrue(place(spots, .off).isEmpty)
        }
        // Room for every label: Strongest stops at its cap, All goes on.
        let sparse = lattice(count: 52, spacing: 50)
        XCTAssertEqual(place(sparse, .strongest).count, HKLLabelPlacement.strongestCap)
        XCTAssertGreaterThan(place(sparse, .all).count, place(sparse, .strongest).count)
    }

    /// No label crosses the ring of a found spot, though the ring stands off the predicted places (#1030's rule for the predicted spots'
    /// own marks). Here a found spot sits above each prediction, where the label's first place would be; the label goes to another.
    /// Mutation: `found` ignored by the placement - red.
    func testNoLabelCrossesAFoundRing() {
        let spots = lattice(count: 24, spacing: 60)
        let radius = Double(SpotMark.ringRadius + PictureLook.edge)
        let found = spots.map { HKLLabelPlacement.FoundRing(centre: SIMD2($0.column, $0.row - 14), radius: radius, isExplained: true) }
        let placed = HKLLabelPlacement.place(spots, mode: .all, point: { SIMD2($0.column, $0.row) },
                                             radius: { Double(DiffractionMarks.radius($0)) }, beam: SIMD2(0, 0), found: found, picture: nil)
        XCTAssertGreaterThan(placed.count, 12, "there is room on the other side")
        for label in placed.dropFirst() {
            for ring in found {
                let d = pointwiseMin(pointwiseMax(ring.centre, label.low), label.high) - ring.centre
                XCTAssertGreaterThanOrEqual((d * d).sum(), ring.radius * ring.radius, "\(label.spot.label) crosses a found ring")
            }
        }
    }

    /// A square net of ringed spots about the beam, weaker outwards, as after Index: at 30, 34 and 38 points between spots the 16 strongest
    /// are the ones named, and no label covers a ring or another label. Below that, nothing has room beside the strongest: no name stands on a
    /// neighbour's ring, a refused one's least of all, and no weak spot of the rim is named in its stead.
    /// Red before: at 34 points the ranks 1, 5, 6 and 45 to 61 were named, at 30 one of the 16 strongest; from 16 to 28 the strongest spot's
    /// name stood on the ring of the spot above it.
    func testTheStrongestOfADenseNetAreNamed() {
        func net(_ spacing: Double) -> [ZoneAxisOverlay.Spot] {
            var spots: [ZoneAxisOverlay.Spot] = []
            for h in -4 ... 4 {
                for k in -4 ... 4 where (h, k) != (0, 0) {
                    let g: Double = Double(h * h + k * k).squareRoot()
                    // No two of one ring are equal.
                    let tilt: Double = 1 + 0.01 * Double(h) + 0.003 * Double(k)
                    let strength: Double = exp(-g / 1.8) * tilt
                    spots.append(ZoneAxisOverlay.Spot(hkl: MillerIndex(h, k, 0), row: Double(k) * spacing, column: Double(h) * spacing,
                                                      intensity: strength, relative: strength))
                }
            }
            return spots.sorted { $0.intensity > $1.intensity }
        }
        let clearance = Double(SpotMark.ringRadius + PictureLook.edge)
        // Each spacing twice: every spot explained, and the one beside the strongest refused by Index.
        for (spacing, refuses) in stride(from: 14.0, through: 38, by: 2).flatMap({ [($0, false), ($0, true)] }) {
            let spots = net(spacing), refused = refuses ? spots.first { $0.row == spots[0].row && $0 != spots[0] } : nil
            // Each found spot a little beside its prediction, as measured ones are.
            let found = spots.map {
                HKLLabelPlacement.FoundRing(centre: SIMD2($0.column + 0.8, $0.row), radius: clearance, isExplained: $0 != refused)
            }
            for picture in [nil, SIMD2(9 * spacing, 9 * spacing)] {
                // In the picture the net's middle is the picture's: the strongest are as far from its edges as they can be.
                let shift = (picture ?? SIMD2(0, 0)) / 2
                let rings = found.map { HKLLabelPlacement.FoundRing(centre: $0.centre + shift, radius: $0.radius, isExplained: $0.isExplained) }
                // As the room: a name keeps off the ring that explains its spot, and off its dot in a refused one (`DiffractionMarks.labelClearance`).
                let placed = HKLLabelPlacement.place(spots, mode: .strongest, point: { SIMD2($0.column, $0.row) + shift },
                                                     radius: { $0 == refused ? 4.4 : clearance }, beam: shift, found: rings, picture: picture)
                let ranks = placed.compactMap { label in spots.firstIndex { $0 == label.spot } }
                XCTAssertLessThan(ranks.max() ?? 0, HKLLabelPlacement.strongestTried, "\(spacing) points: never the rim")
                XCTAssertFalse(placed.contains { $0.spot == refused }, "\(spacing) points: the refused spot has no name")
                for (i, label) in placed.enumerated() {
                    XCTAssertFalse(placed[(i + 1)...].contains { HKLLabelPlacement.meet((label.low, label.high), ($0.low, $0.high)) }, "\(spacing)")
                    for ring in rings {
                        let d = pointwiseMin(pointwiseMax(ring.centre, label.low), label.high) - ring.centre
                        XCTAssertGreaterThanOrEqual((d * d).sum(), ring.radius * ring.radius - 1e-9, "\(label.spot.label) crosses a ring at \(spacing)")
                    }
                }
                if spacing >= 30, refused == nil { XCTAssertEqual(ranks, Array(0 ..< HKLLabelPlacement.strongestCap), "\(spacing) points between spots") }
            }
        }
    }

    /// A label with room stands above its mark, centred on it; with another mark there, below. A spot in a found ring has it about the ring.
    /// Mutation: a corner first, or the place taken from the prediction while the ring stands beside it - red.
    func testALabelStandsAboveItsMark() throws {
        let one = ZoneAxisOverlay.Spot(hkl: MillerIndex(2, 0, 0), row: 100, column: 100, intensity: 1, relative: 1)
        let free = try XCTUnwrap(place([one], .strongest).first)
        XCTAssertEqual(free.middle.x, 100, accuracy: 1e-9)
        XCTAssertEqual(free.high.y, 100 - Double(DiffractionMarks.radius(one)) - HKLLabelPlacement.labelOffset, accuracy: 1e-9)

        let above = ZoneAxisOverlay.Spot(hkl: MillerIndex(4, 0, 0), row: 88, column: 100, intensity: 0.1, relative: 0.1)
        let below = try XCTUnwrap(place([one, above], .strongest).first)
        XCTAssertEqual(below.middle.x, 100, accuracy: 1e-9)
        XCTAssertGreaterThan(below.low.y, 100)

        let ring = HKLLabelPlacement.FoundRing(centre: SIMD2(103.0, 100), radius: 9.5, isExplained: true)
        let ringed = try XCTUnwrap(HKLLabelPlacement.place([one], mode: .strongest, point: { SIMD2($0.column, $0.row) }, radius: { _ in 9.5 }, beam: nil,
                                                           found: [ring], picture: nil).first)
        XCTAssertEqual(ringed.middle.x, 103, accuracy: 1e-9)
    }

    /// A found spot that Index refused carries no name: a prediction beside it is not its index, and the name over its ring would say so, the
    /// strongest one's too. Red before: the name stood centred over the refused spot.
    func testNoNameStandsOverASpotIndexRefused() {
        func spot(_ h: Int, column: Double, relative: Double) -> ZoneAxisOverlay.Spot {
            ZoneAxisOverlay.Spot(hkl: MillerIndex(h, 0, 0), row: 100, column: column, intensity: relative, relative: relative)
        }
        let explained = spot(2, column: 100, relative: 0.5), refused = spot(4, column: 200, relative: 1)
        func names(refusedIsExplained: Bool) -> [ZoneAxisOverlay.Spot] {
            HKLLabelPlacement.place([explained, refused], mode: .all, point: { SIMD2($0.column, $0.row) },
                                    radius: { Double(DiffractionMarks.radius($0)) }, beam: nil,
                                    found: [.init(centre: SIMD2(100, 100), radius: 9.5, isExplained: true),
                                            .init(centre: SIMD2(201, 100), radius: 9.5, isExplained: refusedIsExplained)], picture: nil).map(\.spot)
        }
        XCTAssertEqual(names(refusedIsExplained: false), [explained], "no name over the refused spot")
        XCTAssertEqual(names(refusedIsExplained: true), [refused, explained], "explained, it has one")
    }

    /// A split reflection: the spot Index explained keeps its name while one it refused (a twin's, a precipitate's) lies 3 to 9 points beside
    /// it, and the name stands on neither ring. Red before: any refused ring over the prediction took the name of the spot Index explained.
    func testASplitReflectionKeepsTheNameOfTheSpotIndexExplained() throws {
        let one = ZoneAxisOverlay.Spot(hkl: MillerIndex(2, 0, 0), row: 100, column: 100, intensity: 1, relative: 1)
        for beside in stride(from: 3.0, through: 9, by: 2) {
            let rings = [HKLLabelPlacement.FoundRing(centre: SIMD2(100.5, 100), radius: 9.5, isExplained: true),
                         HKLLabelPlacement.FoundRing(centre: SIMD2(100 + beside, 100), radius: 9.5, isExplained: false)]
            let label = try XCTUnwrap(HKLLabelPlacement.place([one], mode: .strongest, point: { SIMD2($0.column, $0.row) }, radius: { _ in 9.5 }, beam: nil,
                                                              found: rings, picture: nil).first, "\(beside) points beside it")
            for ring in rings { XCTAssertTrue(HKLLabelPlacement.clears((label.low, label.high), ring.centre, ring.radius), "\(beside) points") }
        }
    }

    /// Every label stands whole inside the picture, also those of the spots at its edges, and a spot outside it is not named: the names on a
    /// zoomed pattern are those of the spots in view. Red before: the name of a spot at the top edge was cut by it, and 16 brighter spots
    /// out of view left the ones in view without a name.
    func testEveryLabelStandsInsideThePicture() {
        let size = SIMD2(400.0, 300.0)
        func spot(_ i: Int, _ column: Double, _ row: Double, relative: Double) -> ZoneAxisOverlay.Spot {
            ZoneAxisOverlay.Spot(hkl: MillerIndex(i, 1, 0), row: row, column: column, intensity: relative, relative: relative)
        }
        let edges = [spot(1, 200, 4, relative: 0.9), spot(2, 3, 150, relative: 0.8), spot(3, 397, 150, relative: 0.7), spot(4, 200, 296, relative: 0.6),
                     spot(5, 2, 2, relative: 0.5), spot(6, 398, 298, relative: 0.4)]
        let outside = (0 ..< 30).map { spot(10 + $0, 500 + 40 * Double($0), 150, relative: 1) }
        let placed = HKLLabelPlacement.place(outside + edges, mode: .strongest, point: { SIMD2($0.column, $0.row) }, radius: { _ in 4 }, beam: nil,
                                             picture: size)
        XCTAssertEqual(Set(placed.map(\.spot.label)), Set(edges.map(\.label)))
        for label in placed {
            XCTAssertTrue(label.low.x >= 0 && label.low.y >= 0 && label.high.x <= size.x && label.high.y <= size.y, "\(label.spot.label) is cut")
        }
        // The strongest is named even in a picture with no room: its box is moved in, over its own mark. Not over the centre's, nor another's.
        func tight(beam: SIMD2<Double>? = nil, beside: [ZoneAxisOverlay.Spot] = []) -> [HKLLabelPlacement.Placed] {
            HKLLabelPlacement.place([edges[4]] + beside, mode: .strongest, point: { SIMD2($0.column, $0.row) }, radius: { _ in 4 }, beam: beam,
                                    picture: SIMD2(30, 16))
        }
        XCTAssertEqual(tight().first?.low, SIMD2(HKLLabelPlacement.edgeMargin, HKLLabelPlacement.edgeMargin))
        XCTAssertTrue(tight(beam: SIMD2(12, 8)).isEmpty)
        XCTAssertTrue(tight(beside: [spot(7, 14, 8, relative: 0.1)]).allSatisfy { $0.spot.label != edges[4].label })
    }

    /// The names keep off the annulus' line while they have another place; where they have none they still show, for the line stops at them.
    /// Red before: "224" and "004" were struck through by it.
    func testANameKeepsOffTheAnnulus() throws {
        let one = ZoneAxisOverlay.Spot(hkl: MillerIndex(2, 2, 4), row: 100, column: 200, intensity: 1, relative: 1)
        func name(_ circles: [HKLLabelPlacement.Circle]) throws -> HKLLabelPlacement.Placed {
            try XCTUnwrap(HKLLabelPlacement.place([one], mode: .strongest, point: { SIMD2($0.column, $0.row) }, radius: { _ in 4 }, beam: nil,
                                                  circles: circles, picture: nil).first)
        }
        let free = try name([])
        // A line through the first place, above the spot.
        let circle = HKLLabelPlacement.Circle(centre: SIMD2(200, 300), radius: 300 - free.middle.y)
        XCTAssertTrue(HKLLabelPlacement.crosses((free.low, free.high), circle))
        let moved = try name([circle])
        XCTAssertNotEqual(moved, free)
        XCTAssertFalse(HKLLabelPlacement.crosses((moved.low, moved.high), circle), "beside the line")
        // Lines everywhere: the name stands at its first place.
        let everywhere = (0 ..< 60).map { HKLLabelPlacement.Circle(centre: SIMD2(200, 300), radius: 140 + 2 * Double($0)) }
        XCTAssertEqual(try name(everywhere), free)
        // A circle around the box or far from it does not cross it.
        XCTAssertFalse(HKLLabelPlacement.crosses((free.low, free.high), .init(centre: free.middle, radius: 60)))
        XCTAssertFalse(HKLLabelPlacement.crosses((free.low, free.high), .init(centre: SIMD2(200, 300), radius: 50)))
    }

    /// The labels are placed from the brightest down whatever order the spots come in.
    func testTheBrightestComesFirst() {
        let spots = lattice(count: 20, spacing: 50)
        XCTAssertEqual(place(Array(spots.reversed()), .strongest).first?.spot, spots[0])
    }

    /// The session file and the door's `labels` read the pop-up: off is None; on keeps a mode chosen, from None it is Strongest.
    /// Mutation: showsLabels stored apart from the mode - red.
    func testTheOldSwitchReadsThePopUp() {
        var settings = ZoneAxisOverlay.Settings()
        XCTAssertEqual(settings.labelMode, .strongest, "the default")
        XCTAssertTrue(settings.showsLabels)
        settings.showsLabels = false
        XCTAssertEqual(settings.labelMode, .off)
        settings.showsLabels = true
        XCTAssertEqual(settings.labelMode, .strongest)
        settings.labelMode = .all
        settings.showsLabels = true
        XCTAssertEqual(settings.labelMode, .all)
        XCTAssertEqual(HKLLabelMode.allCases.map(\.title), ["Strongest", "All", "None"])
    }

    // MARK: Measured labels

    /// 52 found spots and one selected: one label; the spot under the pointer adds its own; rings keep theirs.
    /// Mutation: every spot labelled, the pointer ignored, a ring's label dropped - red.
    func testOnlyTheSelectedAndHoveredSpotCarryTheirD() {
        let spots = (0 ..< 52).map { i in (id: UUID(), point: SIMD2(Double(i % 8) * 40, Double(i / 8) * 40)) }
        let rings = [UUID(), UUID()]
        let selected = spots[17].id
        let one = DiffractionMarkLabels.labelled(rings: [], spots: spots, selection: selected, pointer: nil)
        XCTAssertEqual(one, [selected])
        XCTAssertTrue(DiffractionMarkLabels.labelled(rings: [], spots: spots, selection: nil, pointer: nil).isEmpty)

        let hovered = DiffractionMarkLabels.labelled(rings: [], spots: spots, selection: selected, pointer: spots[3].point + SIMD2(3, -2))
        XCTAssertEqual(hovered, [selected, spots[3].id])
        let away = DiffractionMarkLabels.labelled(rings: [], spots: spots, selection: selected, pointer: SIMD2(20, 20))
        XCTAssertEqual(away, [selected], "no spot within reach of the pointer")

        let withRings = DiffractionMarkLabels.labelled(rings: rings, spots: spots, selection: nil, pointer: nil)
        XCTAssertEqual(withRings, Set(rings))
    }

    // MARK: Legend

    /// The key names each mark that is drawn, and only those. Mutation: a key with the overlay off, no phase name, no "unexplained" entry
    /// after an Index that left a spot unexplained (#1063) - red.
    func testTheKeysEntries() {
        XCTAssertTrue(DiffractionLegend.entries(overlayShown: false, phase: "Si", hasFound: true, hasUnexplained: true).isEmpty,
                      "no key while no overlay is shown")

        let simulatedOnly = DiffractionLegend.entries(overlayShown: true, phase: "Si", hasFound: false, hasUnexplained: false)
        XCTAssertEqual(simulatedOnly.map(\.mark), [.predicted])
        XCTAssertEqual(simulatedOnly.map(\.text), ["Si"])

        let indexed = DiffractionLegend.entries(overlayShown: true, phase: "Si", hasFound: true, hasUnexplained: true)
        XCTAssertEqual(indexed.map(\.mark), [.found, .unexplained, .predicted],
                       "an unexplained spot has a mark of its own, the dashed ring, and the key names it")
        XCTAssertEqual(indexed.map(\.text), ["found", "unexplained", "Si"])
        XCTAssertEqual(DiffractionLegend.entries(overlayShown: true, phase: "Si", hasFound: true, hasUnexplained: false).map(\.mark),
                       [.found, .predicted], "no entry while every found spot is explained")

        // The hollow dots of double diffraction have an entry of their own while one is drawn.
        XCTAssertFalse(indexed.contains(where: \.isHollow))
        let added = DiffractionLegend.entries(overlayShown: true, phase: "Si", hasFound: true, hasUnexplained: false, hasDoubleDiffraction: true)
        XCTAssertEqual(added.map(\.text), ["found", "Si", "double diffraction"])
        XCTAssertEqual(added.map(\.isHollow), [false, false, true])
        XCTAssertEqual(DiffractionLegend.forms(added).map { $0.map(\.text) }, [["found", "Si", "double diffraction"], ["found", "Si", "double"], ["Si", "double"]])
        XCTAssertEqual(Set(added.map(\.spoken)).count, 3, "each entry can be told from the others")

        // A precipitate's variants have their diamond, also while the matrix's own spots are not drawn, and double diffraction a hollow one.
        let variants = DiffractionLegend.entries(overlayShown: true, phase: "Al", hasFound: true, hasUnexplained: true, hasDoubleDiffraction: true,
                                                 variants: (name: "Mg₅Si₆ (C2/m)", hasAdded: true))
        XCTAssertEqual(variants.map(\.mark), [.found, .unexplained, .predicted, .predicted, .secondPhase, .secondPhase])
        XCTAssertEqual(variants.map(\.isHollow), [false, false, false, true, false, true])
        XCTAssertEqual(variants.map(\.text), ["found", "unexplained", "Al", "double diffraction", "Mg₅Si₆ (C2/m)", "double diffraction"])
        XCTAssertEqual(DiffractionLegend.forms(variants)[1].map(\.text), ["found", "unexplained", "Al", "double", "precipitate", "double"])
        XCTAssertEqual(Set(variants.map(\.spoken)).count, 6)
        XCTAssertEqual(DiffractionLegend.entries(overlayShown: false, phase: "Al", hasFound: false, hasUnexplained: false,
                                                 variants: (name: "β″", hasAdded: false)).map(\.text), ["β″"])

        let words = DiffractionLegend.spoken(indexed)
        XCTAssertEqual(words.split(separator: "\n").count, 3, "one line an entry")
        XCTAssertTrue(words.contains("a found spot that Index did not explain") && words.contains("a spot predicted for Si"), words)

        // The unexplained marks are the found spots whose Index row has no hkl.
        let explained = UUID(), unexplained = UUID()
        func row(_ id: UUID, _ hkl: MillerIndex?) -> PatternIndexing.SpotRow {
            PatternIndexing.SpotRow(id: id, number: 1, hkl: hkl, radiusPx: 30, q: 0.3, d: 3.1, dExpected: nil, deltaPercent: nil, phase: "Si")
        }
        XCTAssertEqual(DiffractionLegend.unexplained(in: [row(explained, MillerIndex(1, 1, 1)), row(unexplained, nil)]), [unexplained])
    }

    /// In a narrow header the phase's name gives way to a shorter word, then "found" goes; every other mark is named in each form, never by
    /// half a word. Mutation: an entry cut, "unexplained" dropped, or an empty form - red.
    func testTheKeysShorterFormsNameTheMarks() {
        let long = DiffractionLegend.entries(overlayShown: true, phase: "gallium arsenide", hasFound: true, hasUnexplained: true)
        XCTAssertEqual(DiffractionLegend.forms(long).map { $0.map(\.text) },
                       [["found", "unexplained", "gallium arsenide"], ["found", "unexplained", "predicted"], ["unexplained", "predicted"]])
        XCTAssertTrue(DiffractionLegend.forms(long)[1][2].spoken.contains("gallium arsenide"), "the tooltip keeps the phase")
        let short = DiffractionLegend.entries(overlayShown: true, phase: "Si", hasFound: true, hasUnexplained: false)
        XCTAssertEqual(DiffractionLegend.forms(short).map { $0.map(\.text) }, [["found", "Si"], ["Si"]], "a short name is no longer than the word for it")
        let one = DiffractionLegend.entries(overlayShown: true, phase: "Si", hasFound: false, hasUnexplained: false)
        XCTAssertEqual(DiffractionLegend.forms(one).map { $0.map(\.text) }, [["Si"]])
    }

    // MARK: The numbers of the found spots (the agent's picture)

    /// On a net of found and indexed spots the names come first, above or below their rings, and every ring has its number beside it, on no
    /// word. Red before: the numbers came first, up and to the right of the rings, where they took every place a name has; of 80 names one
    /// was left.
    func testTheNumbersLeaveTheNamesTheirPlaces() {
        let nets: [(spacing: Double, edge: Double, mode: HKLLabelMode, least: Int)] = [(38, 8, .all, 65), (34, 60, .all, 80), (80, 20, .all, 80),
                                                                                       (30, 60, .strongest, 16)]
        for (spacing, edge, mode, least) in nets {
            let side = 8 * spacing + 2 * edge, middle = SIMD2(side / 2, side / 2), picture = SIMD2(side, side), spots = lattice(count: 80, spacing: spacing)
            func at(_ spot: ZoneAxisOverlay.Spot) -> SIMD2<Double> { SIMD2(spot.column, spot.row) + middle }
            let rings = spots.map { HKLLabelPlacement.FoundRing(centre: at($0) + SIMD2(0.6, 0), radius: 8.5, isExplained: true) }
            let names = HKLLabelPlacement.place(spots, mode: mode, point: at, radius: { _ in 3.5 }, beam: middle, found: rings, picture: picture)
            XCTAssertGreaterThanOrEqual(names.count, least, "\(spacing) points")
            let sizes = spots.indices.map { SIMD2(6.7 * Double("\($0 + 1)".count) + 2, 13) }
            let numbers = HKLLabelPlacement.placeNumbers(of: rings, sizes: sizes, dots: spots.map { (centre: at($0), radius: 3.5) },
                                                         taken: names.map { (low: $0.low, high: $0.high) }, picture: picture)
            XCTAssertEqual(numbers.count, 80)
            for (i, box) in numbers.enumerated() {
                XCTAssertTrue(HKLLabelPlacement.isInside(box, picture), "\(i + 1) at \(spacing) points")
                for name in names { XCTAssertFalse(HKLLabelPlacement.meet(box, (name.low, name.high)), "\(i + 1) on \(name.spot.label)") }
                for other in numbers[(i + 1)...] { XCTAssertFalse(HKLLabelPlacement.meet(box, other), "\(i + 1) at \(spacing) points") }
            }
            // From 34 points on a number lies on no ring either, but where the picture ends beside its own.
            guard edge > 10, spacing >= 34 else { continue }
            for (i, box) in numbers.enumerated() {
                for (k, ring) in rings.enumerated() { XCTAssertTrue(HKLLabelPlacement.clears(box, ring.centre, ring.radius), "\(i + 1) on ring \(k + 1)") }
            }
        }
    }

    /// A number stands right of its ring, left of it where the right is taken, and in a net without room on the edge of the next ring rather
    /// than on a word; each stays inside the picture. Mutation: no number where no place is free - red.
    func testEveryRingKeepsItsNumber() {
        let size = SIMD2(15.0, 12), picture = SIMD2(160.0, 160)
        func number(at centre: SIMD2<Double> = SIMD2(80, 80), taken: [HKLLabelPlacement.Box] = []) -> HKLLabelPlacement.Box {
            HKLLabelPlacement.placeNumbers(of: [.init(centre: centre, radius: 8.5, isExplained: false)], sizes: [size], taken: taken, picture: picture)[0]
        }
        XCTAssertEqual(number().low, SIMD2(89.5, 74), "right of the ring, at its height")
        XCTAssertEqual(number(taken: [(low: SIMD2(100, 70), high: SIMD2(140, 90))]).high, SIMD2(70.5, 86), "left of it where a word stands on the right")
        XCTAssertEqual(number(at: SIMD2(150, 80)).high, SIMD2(140.5, 86), "and at the picture's right edge")

        let spots = lattice(count: 48, spacing: 18)
        let rings = spots.map { HKLLabelPlacement.FoundRing(centre: SIMD2($0.column + 80, $0.row + 80), radius: 8.5, isExplained: true) }
        let numbers = HKLLabelPlacement.placeNumbers(of: rings, sizes: Array(repeating: size, count: 48), picture: picture)
        XCTAssertEqual(numbers.count, 48)
        for box in numbers { XCTAssertTrue(HKLLabelPlacement.isInside(box, picture)) }
    }

    // MARK: The header

    private static let tool = (name: "Ring tool", hint: "Drag from the inner to the outer edge of a ring.")

    private func plan(_ width: CGFloat, phase: String = "gallium arsenide", place: String? = nil, hasKey: Bool = true) -> DiffractionHeaderPlan {
        DiffractionHeaderPlan(width: width,
                              entries: DiffractionLegend.entries(overlayShown: hasKey, phase: phase, hasFound: true, hasUnexplained: true),
                              place: place, scale: "Δq 0,02833 Å⁻¹/px", tool: Self.tool)
    }

    /// The parts go in one order as the panel gets narrower: the hint, the tool's name, Δq, then the key's longer forms; the key is somewhere
    /// at every width. Red before: at 585 points the panel's name was cut to "F", the hint to "Drag…", and the key was gone.
    func testThePatternsHeaderKeepsTheKeyBeforeTheScaleAndTheTool() {
        let wide = plan(1100)
        XCTAssertEqual(wide.key.count, 3)
        XCTAssertTrue(wide.showsScale)
        XCTAssertEqual(wide.tool, .withHint)
        XCTAssertEqual(plan(.infinity), wide, "before the panel has a width")

        // From 560 points the key stands whole, for a phase with a long name too.
        for phase in ["Si", "gallium arsenide", "yttria-stabilised zirconia (cubic)"] {
            for width in stride(from: 560.0, through: 1100, by: 20) {
                XCTAssertEqual(plan(width, phase: phase).key.map(\.text), ["found", "unexplained", phase], "\(phase) at \(width)")
            }
        }
        XCTAssertTrue(plan(585).showsScale, "the width of the picture that showed the fault")

        var last = wide
        for width in stride(from: 1100.0, through: 160, by: -4) {
            let now = plan(width)
            XCTAssertNotEqual(now.key.isEmpty, now.keyOnPicture.isEmpty, "the key is in one place at \(width)")
            XCTAssertLessThanOrEqual(now.key.count, last.key.count)
            if now.tool != .hidden { XCTAssertTrue(now.showsScale, "the tool goes before Δq at \(width)") }
            // Beside the same key a narrower panel never shows more. A shorter key, or one on the picture, may leave room for Δq again.
            if now.key == last.key {
                if !last.showsScale { XCTAssertFalse(now.showsScale, "\(width)") }
                if last.tool == .hidden { XCTAssertEqual(now.tool, .hidden, "\(width)") }
                if last.tool == .nameOnly { XCTAssertNotEqual(now.tool, .withHint, "\(width)") }
            }
            last = now
        }
        XCTAssertEqual(last.keyOnPicture.map(\.text), ["found", "unexplained", "gallium arsenide"], "whole, on the picture")
        XCTAssertFalse(last.showsScale)
    }

    /// An orientation set by hand goes before Δq and after the key; without predicted spots there is no key, in the header or on the picture.
    func testTheHeadersOtherParts() {
        let place = "Al · 2.1° from [001] · set by hand"
        XCTAssertTrue(plan(900, place: place).showsPlace)
        for width in stride(from: 900.0, through: 160, by: -20) where plan(width, place: place).showsPlace {
            XCTAssertFalse(plan(width, place: place).key.isEmpty, "\(width)")
        }
        for width in stride(from: 900.0, through: 160, by: -20) where !plan(width, place: place).showsPlace {
            XCTAssertFalse(plan(width, place: place).showsScale, "Δq does not stand where the orientation should, at \(width)")
        }
        XCTAssertFalse(plan(900).showsPlace)
        let bare = plan(300, hasKey: false)
        XCTAssertTrue(bare.key.isEmpty && bare.keyOnPicture.isEmpty)
        XCTAssertTrue(bare.showsScale)
    }

    /// The names keep clear of the key's plate on the picture. Mutation: the plate not among the boxes that stand already - red.
    func testNoNameUnderTheKeyOnThePicture() {
        let entries = DiffractionLegend.entries(overlayShown: true, phase: "gallium arsenide", hasFound: true, hasUnexplained: true)
        let plate = DiffractionHeaderPlan.keyPlate(entries)
        XCTAssertEqual(plate.origin, CGPoint(x: DiffractionHeaderPlan.keyMargin, y: DiffractionHeaderPlan.keyMargin))
        XCTAssertGreaterThan(plate.width, 100)
        XCTAssertLessThan(plate.width, 200)
        let box: HKLLabelPlacement.Box = (low: SIMD2(plate.minX, plate.minY), high: SIMD2(plate.maxX, plate.maxY))
        let spots = lattice(count: 80, spacing: 30)
        let names = HKLLabelPlacement.place(spots, mode: .all, point: { SIMD2($0.column + 130, $0.row + 130) },
                                            radius: { Double(DiffractionMarks.radius($0)) }, beam: SIMD2(130, 130), taken: [box],
                                            picture: SIMD2(260, 260))
        XCTAssertGreaterThan(names.count, 20)
        for name in names { XCTAssertFalse(HKLLabelPlacement.meet((name.low, name.high), box), name.spot.label) }
    }

    /// The plates of the words that stand on the pattern wherever its spots lie: the scale bar bottom left, the zoom top right, a ring's d
    /// beside its first point, on its other side where the picture ends. Red before: names stood under the bar and under a ring's d.
    @MainActor func testTheWordsThatStandOnThePatternHavePlates() {
        let size = CGSize(width: 500, height: 400)
        let bar = PicturePlates.scaleBar(unitsPerPoint: 0.004, unit: DiffractionScaleBar.unit, in: size)
        // 0.2 Å⁻¹ are 50 points; "0.2 Å⁻¹" is wider.
        XCTAssertGreaterThanOrEqual(bar.width, 50 + 2 * PictureLook.horizontalPadding)
        XCTAssertLessThan(bar.width, 100)
        XCTAssertEqual(bar.minX, 8)
        XCTAssertEqual(bar.maxY, 392)
        XCTAssertTrue((30 ... 36).contains(bar.height), "\(bar.height)")
        XCTAssertTrue(PicturePlates.scaleBar(unitsPerPoint: 0, unit: "nm", in: size).isEmpty)
        // The zoom buttons, in the pane's corner: over a picture that fills the pane, over the edge of a narrower one, beside and under others.
        let corner = PictureControlMetrics.zoomCorner
        XCTAssertEqual(PicturePlates.zoomButtons(over: size, in: size),
                       CGRect(x: 500 - corner.width, y: 400 - corner.height, width: corner.width, height: corner.height))
        XCTAssertEqual(PicturePlates.zoomButtons(over: CGSize(width: 400, height: 400), in: size),
                       CGRect(x: 450 - corner.width, y: 400 - corner.height, width: corner.width - 50, height: corner.height))
        XCTAssertTrue(PicturePlates.zoomButtons(over: CGSize(width: 200, height: 400), in: size).isEmpty, "beside the picture")
        XCTAssertTrue(PicturePlates.zoomButtons(over: CGSize(width: 500, height: 300), in: size).isEmpty, "under it")
        let badge = PicturePlates.zoomBadge("×2.5", in: size)
        XCTAssertEqual(badge.maxX, 494)
        XCTAssertEqual(badge.minY, 6)

        let word = "d 2.355 Å · {111}"
        let right = DiffractionMarkLabels.plate(of: word, beside: CGPoint(x: 100, y: 200), offset: 6, within: 500)
        XCTAssertEqual(right.minX, 106)
        XCTAssertEqual(right.midY, 192)
        let left = DiffractionMarkLabels.plate(of: word, beside: CGPoint(x: 450, y: 200), offset: 6, within: 500)
        XCTAssertEqual(left.maxX, 444, accuracy: 1e-9)
        XCTAssertEqual(left.width, right.width, accuracy: 1e-9)
        XCTAssertTrue(DiffractionMarkLabels.plate(of: "", beside: .zero, offset: 6, within: 500).isEmpty, "a ring without a scale has no word")
    }

    // MARK: The room draws them

    /// The room's overlays read the policies, not the 60-strongest rule or every row's label. Mutation: `ZoneAxisOverlay.labelled`
    /// back in the room's overlay; a found spot labelled without `shown` - red.
    func testTheRoomDrawsThePolicies() throws {
        let root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
        let room = try String(contentsOf: root.appendingPathComponent("EMStudio/UI/DiffractionRoom.swift"), encoding: .utf8)
        XCTAssertTrue(room.contains("HKLLabelPlacement.place("))
        XCTAssertFalse(room.contains("ZoneAxisOverlay.labelled("))
        XCTAssertTrue(room.contains("if shown.contains(spot.id), let text = labels[spot.id]"))
        XCTAssertTrue(room.contains("if !entries.isEmpty, plan.keyOnPicture.isEmpty { DiffractionMarkKey(entries: entries, shown: plan.key) }"),
                      "the key is the header's")
        XCTAssertTrue(room.contains("if !key.isEmpty { DiffractionKeyPlate(entries: key).padding(DiffractionHeaderPlan.keyMargin) }"),
                      "and the picture's where the header has no room")
        for plate in ["DiffractionHeaderPlan.keyPlate(key)", "PicturePlates.scaleBar(", "PicturePlates.zoomBadge(", "PicturePlates.zoomButtons(",
                      "offset: DiffractionMarkLabels.ringOffset", "offset: DiffractionMarkLabels.spotOffset"] {
            XCTAssertTrue(room.contains(plate), "no name under \(plate)")
        }
        XCTAssertTrue(room.contains("for mark in [SpotMark.found, .unexplained] {"), "an unexplained spot has the suite's own mark, as the key does")
        XCTAssertEqual(room.components(separatedBy: "ctx.labelsOnPicture { layer in").count - 1, 2, "the d and the hkl keep a dark outline, one layer each")
    }
}
