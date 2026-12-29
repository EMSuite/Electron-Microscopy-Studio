//
//  MapArrangement.swift
//  Role: where an EBSD map and what belongs beside it stand, so that the map is as large as the space allows. `MapArrangement`: the Maps
//        room's detail in a band under a wide map, or beside a high one. `MapKeyPlacement` and `MapWithKey`: a map's colour key on the
//        ground under the map or at its right, never on the map. `ZoomPan.follow` keeps the place looked at when the map's box changes. All
//        pure, so tests hold them.
//

import ShellControls
import ShellLayout
import ShellSpectroscopy
import SwiftUI

// MARK: - A map and its detail

/// How the Maps room's centre shares its space between the map and its detail.
nonisolated enum MapArrangement: Equatable, Sendable {
    /// The map takes the full width, its detail stands in a band below it.
    case below
    /// The map and its detail stand side by side.
    case beside

    /// The map's share of the height until the person drags the divider.
    static let mapShare = 0.74
    /// The band holds its tabs and one row with the pattern, its words and the colour key.
    static let bandMinimum: CGFloat = 192
    static let mapMinimum: CGFloat = 240
    /// The other arrangement has to draw the map this much larger before the room changes to it: dragging the window's edge or the
    /// bottom area's across the point where both are equal would switch to and fro.
    static let gain: CGFloat = 1.1

    /// The arrangement that draws the larger map in a centre of `centre` points; `aspect` is the map's width over its height and `current`
    /// the arrangement on screen. It asks with the dividers where they first stand, so dragging a divider never changes the arrangement.
    static func choose(aspect: CGFloat, centre: CGSize, current: MapArrangement? = nil) -> MapArrangement {
        func area(_ arrangement: MapArrangement) -> CGFloat {
            let box = arrangement.mapBox(aspect: aspect, centre: centre)
            return box.width * box.height
        }
        let below = area(.below), beside = area(.beside)
        return switch current {
        case .below: beside > gain * below ? .beside : .below
        case .beside: below > gain * beside ? .below : .beside
        case nil: below >= beside ? .below : .beside
        }
    }

    /// The map as this arrangement draws it, in a panel with its padding and its header (`CentrePanel`).
    func mapBox(aspect: CGFloat, centre: CGSize) -> CGSize {
        var panel = centre
        switch self {
        case .below:
            let limits = VerticalPaneSplit<EmptyView, EmptyView>.bounds(usable: centre.height, minimumTop: Self.mapMinimum,
                                                                        minimumBottom: Self.bandMinimum)
            panel.height = centre.height * min(max(Self.mapShare, limits.smallest), limits.largest)
        case .beside:
            panel.width = centre.width * MapsRoomLayout.defaultFraction
        }
        let padding = 2 * LayoutPolicy.centrePanelPadding
        let room = CGSize(width: max(panel.width - padding, 0),
                          height: max(panel.height - padding - LayoutPolicy.paneHeaderHeight - LayoutPolicy.centrePanelHeaderSpacing, 0))
        return LayoutPolicy.fitted(in: room, aspect: aspect)
    }
}

// MARK: - The place looked at

nonisolated extension ZoomPan {
    /// The picture's box changed from `old` to `box`: the point in the middle of the pane stays there. The offset is in screen points, so
    /// it changes in the box's proportion, through the pan's own clamp.
    mutating func follow(box old: CGSize, to box: CGSize) {
        guard old.width > 0, old.height > 0, box.width > 0, box.height > 0, old != box else { return }
        offset = Self.clampedOffset(CGSize(width: offset.width * box.width / old.width, height: offset.height * box.height / old.height),
                                    zoom: zoom, in: box)
    }

    /// The same from the last box that had a size, which `placed` keeps: a layout on its way passes through a box without one, and
    /// remembering that one lost the place.
    mutating func follow(from placed: inout CGSize, to box: CGSize) {
        guard box.width > 0, box.height > 0 else { return }
        follow(box: placed, to: box)
        placed = box
    }
}

// MARK: - The keyboard across a change of the arrangement

/// Whether the map keeps the arrow keys when the arrangement changes. The change takes the old panel away and the keyboard with it, and
/// SwiftUI says so before or after the new panel stands. So it counts under which arrangement the room had the keys and under which it lost
/// them: under the same, the person went elsewhere (a field, a table); under another, the change took them and the new panel asks for them.
nonisolated struct MapKeysAcrossArrangements: Equatable, Sendable {
    private var heldIn: MapArrangement?

    /// The room's focus state changed while `arrangement` was the one drawn.
    mutating func focusChanged(isRoom: Bool, in arrangement: MapArrangement) {
        if isRoom {
            heldIn = arrangement
        } else if heldIn == arrangement {
            heldIn = nil
        }
    }

    /// The map's panel of `arrangement` stands: whether it takes the keyboard back.
    mutating func panelAppeared(in arrangement: MapArrangement) -> Bool {
        guard let heldIn, heldIn != arrangement else { return false }
        self.heldIn = arrangement
        return true
    }
}

// MARK: - A map and its colour key

/// Where a map and its key stand in a pane. The key gets a strip under the map or a column at its right, whichever leaves the larger map,
/// and the strip and the column have one size for every key of the pane: choosing another layer never moves or resizes the map.
nonisolated enum MapKeyPlacement {
    /// The strip's height and the column's width.
    struct Slot: Equatable, Sendable {
        var strip: CGFloat
        var column: CGFloat

        /// An orientation key with its corner names, the phases' names, or a colour bar with a line under it.
        static let orientation = Slot(strip: 88, column: 168)
        /// A colour bar alone.
        static let colourBar = Slot(strip: 42, column: 168)
        /// A map that needs no key: the whole pane is the map's.
        static let none = Slot(strip: 0, column: 0)

        /// The key's share of the pane with the gap to the map.
        var under: CGFloat { strip > 0 ? strip + gap : 0 }
        var right: CGFloat { column > 0 ? column + gap : 0 }
    }

    static let gap: CGFloat = 8

    /// The map's and the key's frames in a pane of `pane` points; the two stand together in its middle.
    ///
    /// - Parameters:
    ///   - aspect: The map's width over its height.
    ///   - seam: Width inside the map's frame that does not grow with the map: the gap between two maps compared side by side.
    static func frames(aspect: CGFloat, seam: CGFloat = 0, slot: Slot, in pane: CGSize) -> (map: CGRect, key: CGRect, keyIsUnder: Bool) {
        func map(width: CGFloat, height: CGFloat) -> CGSize {
            let box = LayoutPolicy.fitted(in: CGSize(width: max(width - seam, 0), height: max(height, 0)), aspect: aspect)
            return CGSize(width: box.width + (box.width > 0 ? seam : 0), height: box.height)
        }
        let over = map(width: pane.width, height: pane.height - slot.under)
        let left = map(width: pane.width - slot.right, height: pane.height)
        if over.width * over.height >= left.width * left.height {
            let origin = CGPoint(x: (pane.width - over.width) / 2, y: max((pane.height - over.height - slot.under) / 2, 0))
            return (CGRect(origin: origin, size: over),
                    CGRect(x: origin.x, y: origin.y + over.height + slot.under - slot.strip, width: over.width, height: slot.strip), true)
        }
        let origin = CGPoint(x: max((pane.width - left.width - slot.right) / 2, 0), y: (pane.height - left.height) / 2)
        return (CGRect(origin: origin, size: left),
                CGRect(x: origin.x + left.width + slot.right - slot.column, y: origin.y, width: slot.column, height: left.height), false)
    }
}

/// A map and its colour key as `MapKeyPlacement` puts them: the first view is the map (the pane with its own marks and scale bar), the
/// second its key, at its own size at the right end of the strip or at the top of the column. The key can be missing; its place stays.
struct MapWithKey: Layout {
    let aspect: CGFloat
    var seam: CGFloat = 0
    let slot: MapKeyPlacement.Slot

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let map = subviews.first else { return }
        let frames = MapKeyPlacement.frames(aspect: aspect, seam: seam, slot: slot, in: bounds.size)
        map.place(at: CGPoint(x: bounds.minX + frames.map.minX, y: bounds.minY + frames.map.minY), proposal: ProposedViewSize(frames.map.size))
        guard let key = subviews.dropFirst().first else { return }
        // A strip narrower than its key (a high, narrow map) gives the key the pane's width, from the map's right end leftwards.
        let room = CGSize(width: frames.keyIsUnder ? max(frames.key.maxX, frames.key.width) : frames.key.width, height: frames.key.height)
        let size = key.sizeThatFits(ProposedViewSize(room))
        let x = frames.keyIsUnder ? max(frames.key.maxX - size.width, 0) : frames.key.minX
        key.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + frames.key.minY),
                  proposal: ProposedViewSize(width: min(size.width, room.width), height: min(size.height, room.height)))
    }
}
