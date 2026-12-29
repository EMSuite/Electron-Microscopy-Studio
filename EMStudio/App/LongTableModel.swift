//
//  LongTableModel.swift
//  Role: what a table of any length needs beside its views (`UI/LongTable.swift`): its columns, the rows as something asked for by place, which
//        rows to build for a scroll position, what a click or a key selects. SwiftUI's `Table` keeps an entry for every row it is given: a scan of
//        206,250 points held the window for up to 76 s when a second run replaced its rows (#1416). Here nothing is made per row but the rows
//        in view and a screen's worth beside them. No AppKit: the same table serves the Mac and the iPad.
//

import CoreGraphics
import SwiftUI

/// A column: its title as drawn and copied, the words VoiceOver says for it, and its widths. A number's two widths are one; a name's column may
/// get narrower than its words.
nonisolated struct LongTableColumn: Equatable, Sendable {
    let title: String
    let spoken: String
    let minimum: CGFloat
    let ideal: CGFloat

    var mayCut: Bool { minimum < ideal }
}

/// The column the rows are sorted by, named by its title, and the direction.
nonisolated struct LongTableSort: Equatable, Sendable {
    let title: String
    var ascending = true

    /// A click on a column's title: its rows in rising order, and on a second click in falling order.
    static func clicked(_ title: String, now: Self?) -> Self {
        guard let now, now.title == title else { return Self(title: title) }
        return Self(title: title, ascending: !now.ascending)
    }
}

/// The rows, each asked for by its place in the table's order when it comes into view. A class, so that SwiftUI tells a new table from the last by
/// its identity and never compares rows.
nonisolated protocol LongTableSource: AnyObject, Sendable {
    var count: Int { get }
    /// The row's lasting name, whatever the order.
    func id(at place: Int) -> Int
    func place(of id: Int) -> Int?
    /// The cells as text, in the columns' order.
    func cells(at place: Int) -> [String]
}

extension [LongTableColumn] {
    /// A row's cells for VoiceOver, each after its column's words.
    nonisolated func spoken(_ cells: [String]) -> String { zip(self, cells).map { "\($0.spoken) \($1)" }.joined(separator: ", ") }
}

/// Which rows a scroll position needs, where one must scroll to, and how wide the columns are.
nonisolated enum LongTableGeometry {
    /// The rows are built in steps of this many, so that most of a scroll changes nothing.
    static let step = 16
    /// What is built before the scroll view has said its size.
    static let firstRows = 0..<96

    /// The rows in view, out to whole steps and one more step either side. Not cut to the table's length: rows may land without a scroll.
    static func built(top: CGFloat, height: CGFloat, rowHeight: CGFloat) -> Range<Int> {
        guard rowHeight > 0, top.isFinite, height.isFinite else { return firstRows }
        let first = Int(max(top, 0) / rowHeight), last = Int(max(top + height, 0) / rowHeight)
        return max(first / step - 1, 0) * step..<(last / step + 2) * step
    }

    /// The scroll position that shows the row at `place`: nil when it is in view, the least scroll when it is less than a screen away, else
    /// the row in the middle.
    static func top(toShow place: Int, visible: CGRect, rowHeight: CGFloat) -> CGFloat? {
        let top = CGFloat(place) * rowHeight, bottom = top + rowHeight
        if top >= visible.minY, bottom <= visible.maxY { return nil }
        if bottom < visible.minY - visible.height || top > visible.maxY + visible.height { return max(top - (visible.height - rowHeight) / 2, 0) }
        return top < visible.minY ? top : max(bottom - visible.height, 0)
    }

    /// The columns' widths in a table `available` wide, 0 before that is known. A column dragged to a width keeps it (`dragged`, by title), and the
    /// others share what is left. `scale` is the text size's.
    static func widths(_ columns: [LongTableColumn], in available: CGFloat, scale: CGFloat = 1, dragged: [String: CGFloat] = [:]) -> [CGFloat] {
        let free = columns.filter { dragged[$0.title] == nil }
        guard available > 0 else { return columns.map { dragged[$0.title] ?? $0.ideal * scale } }
        let kept = columns.reduce(0) { $0 + (dragged[$1.title] ?? 0) }
        var shared = share(available - kept, among: free, scale: scale)[...]
        return columns.map { dragged[$0.title] ?? shared.removeFirst() }
    }

    /// The columns fill `available` exactly: wider than ideal in proportion, or between their least and their ideal widths. In less than the least
    /// widths' sum they take those, and the table scrolls sideways.
    private static func share(_ available: CGFloat, among columns: [LongTableColumn], scale: CGFloat) -> [CGFloat] {
        let least = columns.map { $0.minimum * scale }, ideal = columns.map { $0.ideal * scale }
        let leastSum = least.reduce(0, +), idealSum = ideal.reduce(0, +)
        guard !columns.isEmpty, available > leastSum else { return least }
        var widths = if available >= idealSum {
            ideal.map { ($0 * available / idealSum).rounded(.down) }
        } else {
            zip(least, ideal).map { ($0 + ($1 - $0) * (available - leastSum) / (idealSum - leastSum)).rounded(.down) }
        }
        // What the rounding left goes to the last, so that the row is as wide as the table and nothing scrolls sideways.
        widths[widths.count - 1] += available - widths.reduce(0, +)
        return widths
    }
}

/// What a click or a key selects, by the platform's rules: a click one row, ⌘ adds or removes one, ⇧ all from the anchor to the row.
nonisolated enum LongTablePicking {
    static func clicked(_ place: Int, modifiers: EventModifiers, selection: Set<Int>, anchor: Int?, in rows: some LongTableSource) -> Set<Int> {
        let id = rows.id(at: place)
        if modifiers.contains(.command) { return selection.symmetricDifference([id]) }
        guard modifiers.contains(.shift), let from = anchor.flatMap(rows.place) else { return [id] }
        return Set((min(from, place)...max(from, place)).map(rows.id))
    }

    /// The place ↑ or ↓ goes to from the row last picked; the first or the last row without one. nil at the table's end.
    static func stepped(from place: Int?, down: Bool, count: Int) -> Int? {
        guard count > 0 else { return nil }
        guard let place else { return down ? 0 : count - 1 }
        let next = place + (down ? 1 : -1)
        return (0..<count).contains(next) ? next : nil
    }

    /// The scroll position Home, End, Page Up and Page Down go to: they scroll and leave the selection, as in the Mac's tables. nil for another key.
    static func scrolled(by key: KeyEquivalent, visible: CGRect, rows: Int, rowHeight: CGFloat) -> CGFloat? {
        let end = max(CGFloat(rows) * rowHeight - visible.height, 0), page = max(visible.height - rowHeight, rowHeight)
        switch key {
        case .home: return 0
        case .end: return end
        case .pageUp: return max(visible.minY - page, 0)
        case .pageDown: return min(visible.minY + page, end)
        default: return nil
        }
    }
}

/// Where the table is scrolled to, in the parts its views follow: the rows read `built`, the titles `x` and the columns `width`; the exact
/// place moves none of them.
@Observable
final class LongTableScroll {
    private(set) var built = LongTableGeometry.firstRows
    private(set) var x: CGFloat = 0
    private(set) var width: CGFloat = 0
    /// A row VoiceOver was asked to pick, until the table has picked it.
    var asked: Int?
    @ObservationIgnored private(set) var visible = CGRect.zero

    func moved(to visible: CGRect, rowHeight: CGFloat) {
        self.visible = visible
        let rows = LongTableGeometry.built(top: visible.minY, height: visible.height, rowHeight: rowHeight)
        if rows != built { built = rows }
        if visible.minX != x { x = visible.minX }
        if visible.width != width { width = visible.width }
    }
}
