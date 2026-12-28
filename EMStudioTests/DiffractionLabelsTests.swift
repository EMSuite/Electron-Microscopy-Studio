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
                                radius: { Double(DiffractionMarks.radius($0)) }, beam: SIMD2(0, 0))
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
            XCTAssertEqual(strongest.first?.spot, spots[0], "the strongest spot is always labelled (spacing \(spacing))")
            XCTAssertEqual(all.first?.spot, spots[0])
            XCTAssertTrue(place(spots, .off).isEmpty)
        }
        // Room for every label: Strongest stops at its cap, All goes on.
        let sparse = lattice(count: 52, spacing: 50)
        XCTAssertEqual(place(sparse, .strongest).count, HKLLabelPlacement.strongestCap)
        XCTAssertGreaterThan(place(sparse, .all).count, place(sparse, .strongest).count)
    }

    /// No label crosses the ring of a found spot, though the ring stands off the predicted places (#1030's rule for the predicted spots'
    /// own marks). Here a found spot sits where each label's first place would be; the label goes to a free corner.
    /// Mutation: `found` ignored by the placement - red.
    func testNoLabelCrossesAFoundRing() {
        let spots = lattice(count: 24, spacing: 60)
        let radius = Double(SpotMark.ringRadius + PictureLook.edge)
        let found = spots.map { (centre: SIMD2($0.column + 24, $0.row + 6), radius: radius) }
        let placed = HKLLabelPlacement.place(spots, mode: .all, point: { SIMD2($0.column, $0.row) },
                                             radius: { Double(DiffractionMarks.radius($0)) }, beam: SIMD2(0, 0), found: found)
        XCTAssertGreaterThan(placed.count, 12, "there is room on the other side")
        for label in placed.dropFirst() {
            for ring in found {
                let d = pointwiseMin(pointwiseMax(ring.centre, label.low), label.high) - ring.centre
                XCTAssertGreaterThanOrEqual((d * d).sum(), ring.radius * ring.radius, "\(label.spot.label) crosses a found ring")
            }
        }
    }

    /// A square net of ringed spots about the beam, weaker outwards, as after Index: at 30, 34 and 38 points between spots the 16 strongest
    /// are the ones named, and no label covers a ring, another label or the centre's mark. Below that, nothing has room beside the strongest,
    /// and no weak spot of the rim is named in its stead.
    /// Red before: at 34 points the ranks 1, 5, 6 and 45 to 61 were named, at 30 one of the 16 strongest.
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
        for spacing in [22.0, 26, 30, 34, 38] {
            let spots = net(spacing)
            // Each found spot a little beside its prediction, as measured ones are.
            let found = spots.map { (centre: SIMD2($0.column + 0.8, $0.row), radius: clearance) }
            let placed = HKLLabelPlacement.place(spots, mode: .strongest, point: { SIMD2($0.column, $0.row) }, radius: { _ in clearance },
                                                 beam: SIMD2(0, 0), found: found)
            let ranks = placed.compactMap { label in spots.firstIndex { $0 == label.spot } }
            XCTAssertLessThan(ranks.max() ?? 0, HKLLabelPlacement.strongestTried, "\(spacing) points: never the rim")
            guard spacing >= 30 else { continue }
            XCTAssertEqual(ranks, Array(0 ..< HKLLabelPlacement.strongestCap), "\(spacing) points between spots")
            assertNoOverprint(placed)
            for label in placed {
                for ring in found {
                    let d = pointwiseMin(pointwiseMax(ring.centre, label.low), label.high) - ring.centre
                    XCTAssertGreaterThanOrEqual((d * d).sum(), ring.radius * ring.radius - 1e-9, "\(label.spot.label) crosses a ring at \(spacing)")
                }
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

        let ring = (centre: SIMD2(103.0, 100), radius: 9.5)
        let ringed = try XCTUnwrap(HKLLabelPlacement.place([one], mode: .strongest, point: { SIMD2($0.column, $0.row) }, radius: { _ in 9.5 }, beam: nil,
                                                           found: [ring]).first)
        XCTAssertEqual(ringed.middle.x, 103, accuracy: 1e-9)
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

    /// A narrow header drops whole entries: "found" first, the phase next, "unexplained" last, then the key is gone; never half a word.
    /// Mutation: an entry cut, "unexplained" dropped before the phase, or a key that never gives way - red.
    func testTheKeyGivesWayWholeEntriesAtATime() {
        let all = DiffractionLegend.entries(overlayShown: true, phase: "Si", hasFound: true, hasUnexplained: true)
        XCTAssertEqual(DiffractionLegend.levels(all).map { $0.map(\.mark) },
                       [[.found, .unexplained, .predicted], [.unexplained, .predicted], [.unexplained], []])
        let one = DiffractionLegend.entries(overlayShown: true, phase: "Si", hasFound: false, hasUnexplained: false)
        XCTAssertEqual(DiffractionLegend.levels(one).map { $0.map(\.mark) }, [[.predicted], []])
    }

    /// The header's readout slot is one list, longest first: the key gives way entry by entry beside the whole summary of the scale, then
    /// the summary gets shorter, then nothing; no level is longer than the one before it, so the first that fits is the fullest.
    /// Mutation: the summary gone before the key, a level twice, or no empty one at the end - red.
    func testTheScaleAndTheKeyGiveWayAsOneList() {
        let all = DiffractionLegend.entries(overlayShown: true, phase: "Si", hasFound: true, hasUnexplained: true)
        let scale = ["300 kV · scale: typed · Δq 0.03200 Å⁻¹/px", "300 kV · scale: typed", ""]
        let levels = DiffractionHeaderReadout.levels(scale: scale, entries: all)
        XCTAssertEqual(levels.map(\.scale), [scale[0], scale[0], scale[0], scale[0], scale[1], ""])
        XCTAssertEqual(levels.map { $0.key.map(\.mark) }, [[.found, .unexplained, .predicted], [.unexplained, .predicted], [.unexplained], [], [], []])
        for (longer, shorter) in zip(levels, levels.dropFirst()) {
            XCTAssertNotEqual(longer, shorter)
            XCTAssertGreaterThanOrEqual(longer.scale.count, shorter.scale.count)
            XCTAssertGreaterThanOrEqual(longer.key.count, shorter.key.count)
        }
        // No overlay, no key: the scale's own levels. No scale's words: the key alone, then nothing.
        XCTAssertEqual(DiffractionHeaderReadout.levels(scale: scale, entries: []), scale.map { DiffractionHeaderReadout.Level(scale: $0, key: []) })
        XCTAssertEqual(DiffractionHeaderReadout.levels(scale: [""], entries: all).last, DiffractionHeaderReadout.Level(scale: "", key: []))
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
        XCTAssertTrue(room.contains("ForEach(shown, id: \\.mark) { entry in"), "the key is the header's")
        XCTAssertTrue(room.contains("let levels = DiffractionHeaderReadout.levels(scale: scale, entries: entries)"), "in one list with the scale")
        XCTAssertTrue(room.contains("if !entries.isEmpty { DiffractionMarkKey(entries: entries, shown: levels[i].key) }"),
                      "at every level, so its words are reachable when it shows none")
        XCTAssertFalse(room.contains("DiffractionLegendChip"), "nothing on the pattern but its marks")
        XCTAssertTrue(room.contains("for mark in [SpotMark.found, .unexplained] {"), "an unexplained spot has the suite's own mark, as the key does")
        XCTAssertEqual(room.components(separatedBy: "ctx.labelsOnPicture { layer in").count - 1, 2, "the d and the hkl keep a dark outline, one layer each")
    }
}
