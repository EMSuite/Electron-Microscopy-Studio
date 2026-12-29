//
//  MapArrangementTests.swift
//  An EBSD map is drawn as large as the space allows and what belongs beside it never lies on it: the Maps room's detail in a band under a
//  wide map or beside a high one (`MapArrangement`), a colour key in its place on the ground (`MapKeyPlacement`), and the sizes in the
//  band (`MapsBandLayout`). Red before: the map side by side with its detail whatever its shape, the Indexing room's key on the map.
//

import CoreGraphics
import ShellLayout
import ShellControls
import XCTest
@testable import EMStudio

nonisolated final class MapArrangementTests: XCTestCase {
    private func area(_ size: CGSize) -> CGFloat { size.width * size.height }

    // MARK: The map and its detail

    /// A wide map takes the centre's full width; a high one stands beside its detail, as large as the centre is high.
    func testAWideMapTakesTheWidthAndAHighOneTheHeight() {
        let centre = CGSize(width: 860, height: 780)
        XCTAssertEqual(MapArrangement.choose(aspect: 2, centre: centre), .below)
        XCTAssertEqual(MapArrangement.below.mapBox(aspect: 2, centre: centre).width, centre.width - 2 * LayoutPolicy.centrePanelPadding, accuracy: 1e-9)
        XCTAssertEqual(MapArrangement.choose(aspect: 117.0 / 100, centre: centre), .below, "the demo steel's 117 × 100")
        XCTAssertEqual(MapArrangement.choose(aspect: 0.5, centre: centre), .beside)
        XCTAssertEqual(MapArrangement.choose(aspect: 117.0 / 100, centre: CGSize(width: 1500, height: 500)), .beside, "a low, wide centre")
    }

    /// Whatever the map and the window, the arrangement chosen first draws the larger map. Mutation: a fixed aspect or window size as the
    /// limit.
    func testTheChoiceIsTheLargerMap() {
        for aspect in [0.2, 0.5, 0.8, 1, 1.17, 1.5, 2, 4, 10] as [CGFloat] {
            for width in stride(from: 400, through: 2400, by: 200) as StrideThrough<CGFloat> {
                for height in stride(from: 300, through: 1500, by: 150) as StrideThrough<CGFloat> {
                    let centre = CGSize(width: width, height: height)
                    let chosen = MapArrangement.choose(aspect: aspect, centre: centre)
                    let other: MapArrangement = chosen == .below ? .beside : .below
                    XCTAssertGreaterThanOrEqual(area(chosen.mapBox(aspect: aspect, centre: centre)), area(other.mapBox(aspect: aspect, centre: centre)),
                                                "\(aspect) in \(centre)")
                }
            }
        }
    }

    /// Dragging the window's edge or the bottom area's across the point where both maps are equal does not switch to and fro: the
    /// arrangement on screen stays until the other draws a map a tenth larger. Mutation: the current arrangement ignored.
    func testTheArrangementOnScreenStaysAcrossTheLimit() throws {
        let aspect: CGFloat = 1.17, width: CGFloat = 1100
        let heights = Array(stride(from: 400 as CGFloat, through: 1200, by: 1))
        let limit = try XCTUnwrap(heights.first { MapArrangement.choose(aspect: aspect, centre: CGSize(width: width, height: $0)) == .below })
        for height in [limit - 4, limit, limit + 4] {
            let centre = CGSize(width: width, height: height)
            XCTAssertEqual(MapArrangement.choose(aspect: aspect, centre: centre, current: .below), .below)
            XCTAssertEqual(MapArrangement.choose(aspect: aspect, centre: centre, current: .beside), .beside)
        }
        XCTAssertEqual(MapArrangement.choose(aspect: aspect, centre: CGSize(width: width, height: 400), current: .below), .beside)
        XCTAssertEqual(MapArrangement.choose(aspect: aspect, centre: CGSize(width: width, height: 1200), current: .beside), .below)
        XCTAssertEqual(MapArrangement.choose(aspect: aspect, centre: .zero, current: .beside), .beside, "no size yet: nothing changes")
    }

    /// The band keeps the height of its tabs and one row of pictures; in a centre too low for both the two halve it.
    func testTheBandKeepsItsHeight() {
        let chrome = 2 * LayoutPolicy.centrePanelPadding + LayoutPolicy.paneHeaderHeight + LayoutPolicy.centrePanelHeaderSpacing
        let low = MapArrangement.below.mapBox(aspect: 0.1, centre: CGSize(width: 900, height: 600))
        XCTAssertEqual(low.height, 600 - MapArrangement.bandMinimum - chrome, accuracy: 1e-9)
        let high = MapArrangement.below.mapBox(aspect: 0.1, centre: CGSize(width: 900, height: 1000))
        XCTAssertEqual(high.height, 1000 * MapArrangement.mapShare - chrome, accuracy: 1e-9)
        XCTAssertEqual(MapArrangement.below.mapBox(aspect: 0.1, centre: CGSize(width: 900, height: 300)).height, 150 - chrome, accuracy: 1e-9)
    }

    // MARK: The map and its key

    /// The key never lies on the map, both stay in the pane, the map keeps its aspect, and the key's place is the one that leaves the larger
    /// map. Mutation: the key always under the map.
    func testTheKeyHasItsPlaceBesideTheMap() {
        for aspect in [0.3, 0.8, 1.17, 2, 5] as [CGFloat] {
            for pane in [CGSize(width: 420, height: 460), CGSize(width: 900, height: 320), CGSize(width: 300, height: 700)] {
                let slot = MapKeyPlacement.Slot.orientation
                let frames = MapKeyPlacement.frames(aspect: aspect, slot: slot, in: pane)
                let whole = CGRect(origin: .zero, size: pane).insetBy(dx: -1e-6, dy: -1e-6)
                XCTAssertTrue(whole.contains(frames.map) && whole.contains(frames.key), "\(aspect) in \(pane): \(frames)")
                XCTAssertFalse(frames.map.intersects(frames.key), "\(aspect) in \(pane): \(frames)")
                XCTAssertEqual(frames.map.width / frames.map.height, aspect, accuracy: 1e-6)
                let under = LayoutPolicy.fitted(in: CGSize(width: pane.width, height: pane.height - slot.under), aspect: aspect)
                let right = LayoutPolicy.fitted(in: CGSize(width: pane.width - slot.right, height: pane.height), aspect: aspect)
                XCTAssertEqual(area(frames.map.size), max(area(under), area(right)), accuracy: 1e-6)
                XCTAssertEqual(frames.keyIsUnder, area(under) >= area(right))
            }
        }
    }

    /// A map without a key fills its pane; two maps compared share one key, and the gap between them stays the gap.
    func testNoKeyAndTwoMaps() {
        let pane = CGSize(width: 800, height: 500)
        let alone = MapKeyPlacement.frames(aspect: 1.5, slot: .none, in: pane)
        XCTAssertEqual(alone.map.size, LayoutPolicy.fitted(in: pane, aspect: 1.5))
        XCTAssertEqual(alone.map.midX, 400, accuracy: 1e-9)
        XCTAssertEqual(alone.map.midY, 250, accuracy: 1e-9)
        let pair = MapKeyPlacement.frames(aspect: 2 * 1.2, seam: 6, slot: .orientation, in: pane)
        XCTAssertEqual((pair.map.width - 6) / 2 / pair.map.height, 1.2, accuracy: 1e-6)
        XCTAssertEqual(MapKeyPlacement.frames(aspect: 1.5, slot: .orientation, in: .zero).map.size, .zero)
    }

    // MARK: The band

    /// In the band the keys stand with their corner names and lines inside its height and their share of its width; the pattern is as high
    /// as the band. Mutation: the key's own width from the panel (it was cut at the band's foot).
    @MainActor func testTheBandsPicturesFit() {
        for height in [110, 146, 220, 400] as [CGFloat] {
            for width in [600, 860, 1400] as [CGFloat] {
                let band = CGSize(width: width, height: height)
                XCTAssertEqual(MapsBandLayout.pointSide(in: band), min(height, width / 3), accuracy: 1e-9)
                let room = CGSize(width: width * MapsBandLayout.keyShare, height: height)
                for count in 1...2 {
                    let key = MapsBandLayout.keyWidth(imageWidth: 240, imageHeight: 212, count: count, lines: 2, in: room)
                    let cell = MapsKeyLayout(imageWidth: 240, imageHeight: 212, width: key).cellSize
                    XCTAssertLessThanOrEqual(cell.height + 2 * MapsBandLayout.line, height + 1e-6, "\(count) in \(band)")
                    XCTAssertLessThanOrEqual(CGFloat(count) * cell.width + CGFloat(count - 1) * MapsBandLayout.keyGap, room.width + 1e-6, "\(count) in \(band)")
                    XCTAssertLessThanOrEqual(key, LayoutPolicy.mapsKeyWidth)
                }
            }
        }
        XCTAssertGreaterThan(MapsBandLayout.keyWidth(imageWidth: 240, imageHeight: 212, count: 1, lines: 0, in: .zero), 0, "no size yet")
    }

    // MARK: - The place looked at

    /// The point in the middle of the pane stays there when the map's box changes, as when the Detail goes from the band to the map's
    /// side: at 4× the box goes from 538 × 460 to 419 × 358, and the pan is within its limit again. Red before: the offset kept its points.
    func testThePlaceLookedAtStaysInTheMiddle() {
        let old = CGSize(width: 538, height: 460), box = CGSize(width: 419, height: 358)
        /// The point in the middle, as a share of the box: `middle + zoom · (p − middle) + offset` is the middle.
        func middle(_ zoom: ZoomPan, in box: CGSize) -> CGPoint {
            CGPoint(x: 0.5 - zoom.offset.width / zoom.zoom / box.width, y: 0.5 - zoom.offset.height / zoom.zoom / box.height)
        }
        for offset in [CGSize(width: 807, height: -690), CGSize(width: -200, height: 35)] {
            var zoom = ZoomPan()
            zoom.zoom = 4
            zoom.offset = offset
            let before = middle(zoom, in: old)
            zoom.follow(box: old, to: box)
            XCTAssertEqual(middle(zoom, in: box).x, before.x, accuracy: 1e-9)
            XCTAssertEqual(middle(zoom, in: box).y, before.y, accuracy: 1e-9)
            XCTAssertEqual(zoom.offset, ZoomPan.clampedOffset(zoom.offset, zoom: 4, in: box), "inside the pan's limit")
        }
    }

    /// The first box, a box without points and the same box leave the pan alone.
    func testAnUnknownBoxLeavesThePan() {
        var zoom = ZoomPan()
        zoom.zoom = 4
        zoom.offset = CGSize(width: 100, height: 50)
        let box = CGSize(width: 419, height: 358)
        for (old, new) in [(CGSize.zero, box), (box, .zero), (box, box)] { zoom.follow(box: old, to: new) }
        XCTAssertEqual(zoom.offset, CGSize(width: 100, height: 50))
    }

    /// A layout passes through a box without a size on its way to the next one: the place looked at is the one before it. Red before: the
    /// empty box was remembered, and the pan kept its points in a box of another size.
    func testABoxWithoutASizeIsPassedOver() {
        let old = CGSize(width: 538, height: 460), box = CGSize(width: 419, height: 358)
        var straight = ZoomPan()
        straight.zoom = 4
        straight.offset = CGSize(width: -200, height: 35)
        var through = straight
        straight.follow(box: old, to: box)
        var placed = old
        for next in [CGSize(width: 0, height: 460), .zero, box] { through.follow(from: &placed, to: next) }
        XCTAssertEqual(through, straight)
        XCTAssertEqual(placed, box)
    }

    // MARK: - The keyboard across a flip

    /// The room had the arrow keys and the map changes its arrangement: the new panel asks for them, whichever SwiftUI reports first, the
    /// old panel's loss or the new panel. Red before: the loss first, and the keys were gone.
    func testTheArrowsGoOnAfterAFlip() {
        var lossFirst = MapKeysAcrossArrangements()
        lossFirst.focusChanged(isRoom: true, in: .below)
        lossFirst.focusChanged(isRoom: false, in: .beside)
        XCTAssertTrue(lossFirst.panelAppeared(in: .beside))
        var panelFirst = MapKeysAcrossArrangements()
        panelFirst.focusChanged(isRoom: true, in: .below)
        XCTAssertTrue(panelFirst.panelAppeared(in: .beside))
        panelFirst.focusChanged(isRoom: false, in: .beside)
        panelFirst.focusChanged(isRoom: true, in: .beside)
        XCTAssertTrue(panelFirst.panelAppeared(in: .below), "and back")
    }

    /// A field or a table that has the keyboard keeps it through a flip, and the room's first panel takes nothing (`defaultFocus` does).
    func testAFlipTakesTheKeyboardFromNobody() {
        var keys = MapKeysAcrossArrangements()
        XCTAssertFalse(keys.panelAppeared(in: .below))
        keys.focusChanged(isRoom: true, in: .below)
        keys.focusChanged(isRoom: false, in: .below)
        XCTAssertFalse(keys.panelAppeared(in: .beside))
    }

    // MARK: - The keys of two point groups

    /// The column beside a high map holds two point groups' keys over each other with the points not indexed under them, also with the
    /// widest sector (6/mmm, 1 : 0.5). Red before: that key at full height is 188 pt wide in 168, so the second key was scrolled away.
    @MainActor func testTwoKeysAndTheirLineFitTheColumn() {
        let column = MapKeyPlacement.Slot.orientation.column, name: CGFloat = 40   // "6/mmm" in caption2 and its gap
        func width(_ aspect: CGFloat, _ height: CGFloat) -> CGFloat { name + height * aspect + 2 * LayoutPolicy.mapsKeyLabelInset }
        XCTAssertGreaterThan(width(2, LayoutPolicy.indexingKeyHeight), column)
        for aspect in [1, 1.2, 1.42, 2] as [CGFloat] { XCTAssertLessThanOrEqual(width(aspect, IndexingKeyLayout.narrowHeight), column) }
        let stack = 2 * (IndexingKeyLayout.narrowHeight + 2 * MapsKeyLayout.band + IndexingKeyLayout.lineSpacing) + IndexingKeyLayout.line
        XCTAssertLessThanOrEqual(stack, MapArrangement.mapMinimum)
    }

    /// A narrow window's strip (331 pt under a high map) holds two point groups' keys in one row with the points not indexed on a line of
    /// their own: 6/mmm's sector is the widest key, 1 : 0.5. Red before: two rows of 88 pt and the line in 88 pt.
    @MainActor func testTwoKeysAndTheirLineFitANarrowStrip() {
        let strip = MapKeyPlacement.Slot.orientation.strip, height = IndexingKeyLayout.narrowHeight
        XCTAssertLessThanOrEqual(height + 2 * MapsKeyLayout.band + IndexingKeyLayout.lineSpacing + IndexingKeyLayout.line, strip)
        XCTAssertGreaterThanOrEqual(height, 32, "a key is read")
        let name: CGFloat = 40   // "6/mmm" in caption2 and its gap
        let keys = [1.2, 2.0].map { name + height * $0 + 2 * LayoutPolicy.mapsKeyLabelInset }
        XCTAssertLessThanOrEqual(keys.reduce(IndexingKeyLayout.gap, +), 331)
    }
}
