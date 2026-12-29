//
//  LongTable.swift
//  Role: a table for as many rows as a scan has points. It builds the rows in view and a few beside them, each made when it is asked for
//        (`LongTableSource`), so a table of 200,000 rows costs what one of a hundred does: when its rows are replaced, when the room is left and
//        entered again, when it is scrolled to its end. The titles sort and their edges drag, a click picks and takes the keys, ⌘ and ⇧ extend,
//        ↑ and ↓ step, ⌘A and ⌘C are the Edit menu's. SwiftUI alone but for the Mac's commands, for the Mac and the iPad.
//

import CoreGraphics
import ShellLayout
import SwiftUI

struct LongTable<Rows: LongTableSource>: View {
    let columns: [LongTableColumn]
    let rows: Rows?
    @Binding var selection: Set<Int>
    @Binding var sort: LongTableSort?
    /// The room's name: a row's accessibility identifier is "indexing.results.row.10", with its place.
    let identifier: String
    /// The selected rows as text, for Copy.
    let copied: () -> String
    @State private var scroll = LongTableScroll()
    @State private var position = ScrollPosition()
    /// The row last picked alone, where ⇧ extends from; and the row the arrows go on from.
    @State private var anchor: Int?
    @State private var cursor: Int?
    /// The selection this table made last, to tell one made elsewhere from it.
    @State private var mine: Set<Int> = []
    /// A row picked elsewhere before it was listed: shown once it is.
    @State private var awaited: Int?
    /// The columns' widths the person dragged, by title.
    @State private var dragged: [String: CGFloat] = [:]
    @ScaledMetric(relativeTo: .body) private var rowHeight = LayoutPolicy.longTableRowHeight
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    @FocusState private var hasKeys: Bool

    init(columns: [LongTableColumn], rows: Rows?, selection: Binding<Set<Int>>, sort: Binding<LongTableSort?>, identifier: String,
         copied: @escaping () -> String) {
        self.columns = columns
        self.rows = rows
        _selection = selection
        _sort = sort
        self.identifier = identifier
        self.copied = copied
    }

    /// ⌘ and ⇧ as they are at a click, which a tap does not carry.
    private var held: EventModifiers {
        #if os(macOS)
        ModifierKeys.selecting
        #else
        []
        #endif
    }

    var body: some View {
        let widths = LongTableGeometry.widths(columns, in: scroll.width, scale: scale, dragged: dragged)
        VStack(alignment: .leading, spacing: 0) {
            LongTableTitles(columns: columns, widths: widths, scale: scale, scroll: scroll, height: rowHeight, sort: $sort, dragged: $dragged)
            Divider()
            ScrollView([.horizontal, .vertical]) {
                LongTableRows(rows: rows, columns: columns, widths: widths, scroll: scroll, height: rowHeight, selection: selection, hasKeys: hasKeys,
                              identifier: identifier)
                    .contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { tap in
                        hasKeys = true
                        pick(Int(tap.location.y / rowHeight), holding: held)
                    })
            }
            // A scroll view of both axes would else open on its content's middle.
            .defaultScrollAnchor(.topLeading)
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGRect.self, of: \.visibleRect) { _, visible in scroll.moved(to: visible, rowHeight: rowHeight) }
        }
        .focusable()
        // No ring around the whole table: the picked rows' colour says that the keys are here.
        .focusEffectDisabled()
        .onKeyPress(phases: [.down, .repeat]) { pressed($0) }
        // On the focusable view itself: around the focus modifier they are never asked (`SEMRoomFocus`).
        .modifier(EditCommands(copy: selection.isEmpty ? nil : copied, selectAll: (rows?.count ?? 0) > 0 ? { selectAll() } : nil))
        .focused($hasKeys)
        .onChange(of: scroll.asked) { _, place in
            guard let place else { return }
            pick(place, holding: [])
            scroll.asked = nil
        }
        .onChange(of: selection) { _, picked in
            defer { mine = picked }
            // One row, picked elsewhere (the map): in view, and where the arrows and ⇧ go on from.
            guard picked != mine, picked.count == 1, let id = picked.first else { return }
            anchor = id
            cursor = id
            if let place = rows?.place(of: id) { show(place) } else { awaited = id }
        }
        .onChange(of: rows.map(ObjectIdentifier.init)) {
            guard let id = awaited, let place = rows?.place(of: id) else { return }
            awaited = nil
            if selection == [id] { show(place) }
        }
        // Another text size makes other rows the ones in view.
        .onChange(of: rowHeight) { scroll.moved(to: scroll.visible, rowHeight: rowHeight) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\((rows?.count ?? 0).formatted()) rows")
    }

    private func pick(_ place: Int, holding modifiers: EventModifiers) {
        guard let rows, (0..<rows.count).contains(place) else { return }
        let picked = LongTablePicking.clicked(place, modifiers: modifiers, selection: selection, anchor: anchor, in: rows)
        cursor = rows.id(at: place)
        if !modifiers.contains(.shift) || anchor == nil { anchor = cursor }
        mine = picked
        if picked != selection { selection = picked }
    }

    private func selectAll() {
        guard let rows else { return }
        selection = Set((0..<rows.count).map(rows.id))
    }

    private func pressed(_ press: KeyPress) -> KeyPress.Result {
        #if os(macOS)
        // ⌘C as a key too, as the rooms' containers take it (PaneKeys, "the key path of ⌘C").
        if PaneKey(key: press.key, modifiers: press.modifiers) == .copy, !selection.isEmpty {
            // Nothing for a picked row not listed yet: the clipboard keeps what it holds.
            let text = copied()
            guard !text.isEmpty else { return .ignored }
            SystemPaneTextWriter().write(text)
            return .handled
        }
        #endif
        guard let rows, press.modifiers.isDisjoint(with: [.command, .control, .option]) else { return .ignored }
        switch press.key {
        case .upArrow, .downArrow:
            if let place = LongTablePicking.stepped(from: cursor.flatMap(rows.place), down: press.key == .downArrow, count: rows.count) {
                pick(place, holding: press.modifiers.intersection(.shift))
                show(place)
                AccessibilityNotification.Announcement(columns.spoken(rows.cells(at: place))).post()
            }
            return .handled
        default:
            guard let top = LongTablePicking.scrolled(by: press.key, visible: scroll.visible, rows: rows.count, rowHeight: rowHeight) else { return .ignored }
            position.scrollTo(point: CGPoint(x: scroll.visible.minX, y: top))
            return .handled
        }
    }

    private func show(_ place: Int) {
        guard let top = LongTableGeometry.top(toShow: place, visible: scroll.visible, rowHeight: rowHeight) else { return }
        position.scrollTo(point: CGPoint(x: scroll.visible.minX, y: top))
    }
}

/// Edit › Copy and Select All, where the platform has the menu; nil turns an item off.
private struct EditCommands: ViewModifier {
    let copy: (() -> String)?
    let selectAll: (() -> Void)?

    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .onCopyCommand(perform: copy.map { copied in { [copied()].filter { !$0.isEmpty }.map { NSItemProvider(object: $0 as NSString) } } })
            .onSelectAllCommand(perform: selectAll)
        #else
        content
        #endif
    }
}

/// The titles, each a button that sorts by its column; they stay on top and follow the rows sideways.
private struct LongTableTitles: View {
    let columns: [LongTableColumn]
    let widths: [CGFloat]
    let scale: CGFloat
    let scroll: LongTableScroll
    let height: CGFloat
    @Binding var sort: LongTableSort?
    @Binding var dragged: [String: CGFloat]
    /// The width the column being dragged had when the drag began; nothing again when the drag ends or is cancelled.
    @GestureState private var start: CGFloat?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(columns.enumerated()), id: \.element.title) { at, column in
                Button { sort = LongTableSort.clicked(column.title, now: sort) } label: {
                    HStack(spacing: 2) {
                        Text(column.title).lineLimit(1)
                        if let sort, sort.title == column.title {
                            Image(systemName: sort.ascending ? "chevron.up" : "chevron.down").imageScale(.small)
                        }
                    }
                    .font(.subheadline.weight(sort?.title == column.title ? .semibold : .regular))
                    // The arrow may stand up to the column's edge: a title and its arrow need not make the figures' column wider.
                    .padding(.leading, LayoutPolicy.longTableCellInset)
                    .frame(width: widths[at], height: height, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(column.spoken)
                .accessibilityValue(sort?.title == column.title ? (sort?.ascending == true ? "rising order" : "falling order") : "")
                .accessibilityHint("Sorts the rows by this column")
                .overlay(alignment: .trailing) { edge(at: at) }
            }
        }
        .offset(x: -scroll.x)
        // The least width is said: a wide table must not widen its pane.
        .frame(minWidth: .zero, maxWidth: .infinity, alignment: .leading)
        // The titles beyond the table's edge are neither drawn nor pressed.
        .clipped()
        .contentShape(Rectangle())
    }

    /// The line at a title's right edge: dragged, it makes the column wider or narrower.
    private func edge(at place: Int) -> some View {
        Divider()
            .padding(.vertical, LayoutPolicy.longTableCellInset)
            .frame(width: LayoutPolicy.longTableEdgeWidth, alignment: .trailing)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .updating($start) { _, start, _ in start = start ?? widths[place] }
                .onChanged { drag in
                    let column = columns[place]
                    // The columns before it stay as they are, so that the edge follows the pointer.
                    for before in 0..<place { dragged[columns[before].title] = widths[before] }
                    dragged[column.title] = max((start ?? widths[place]) + drag.translation.width, column.minimum * scale)
                })
            #if os(macOS)
            .pointerStyle(.columnResize)
            #endif
            .accessibilityHidden(true)
    }
}

/// The rows built now, at their places in a space as tall as the whole table.
private struct LongTableRows<Rows: LongTableSource>: View {
    let rows: Rows?
    let columns: [LongTableColumn]
    let widths: [CGFloat]
    let scroll: LongTableScroll
    let height: CGFloat
    let selection: Set<Int>
    let hasKeys: Bool
    let identifier: String

    var body: some View {
        let count = rows?.count ?? 0, built = scroll.built.clamped(to: 0..<count)
        VStack(alignment: .leading, spacing: 0) {
            if let rows {
                ForEach(built, id: \.self) { place in
                    LongTableRow(rows: rows, place: place, columns: columns, widths: widths, height: height,
                                 isSelected: selection.contains(rows.id(at: place)), hasKeys: hasKeys, scroll: scroll)
                        .accessibilityIdentifier("\(identifier).results.row.\(place)")
                }
            }
        }
        .padding(.top, CGFloat(built.lowerBound) * height)
        .frame(width: widths.reduce(0, +), height: CGFloat(count) * height, alignment: .topLeading)
    }
}

/// A cell whose words may be cut (a phase's name) says them whole under the pointer.
private struct WholeOnHover: ViewModifier {
    let text: String?

    func body(content: Content) -> some View {
        if let text { content.help(text) } else { content }
    }
}

private struct LongTableRow<Rows: LongTableSource>: View {
    let rows: Rows
    let place: Int
    let columns: [LongTableColumn]
    let widths: [CGFloat]
    let height: CGFloat
    let isSelected: Bool
    let hasKeys: Bool
    let scroll: LongTableScroll

    var body: some View {
        let cells = rows.cells(at: place)
        HStack(spacing: 0) {
            ForEach(Array(zip(cells, widths).enumerated()), id: \.offset) { at, cell in
                Text(verbatim: cell.0).monospacedDigit().lineLimit(1).truncationMode(.tail)
                    .padding(.horizontal, LayoutPolicy.longTableCellInset)
                    .frame(width: cell.1, height: height, alignment: .leading)
                    .modifier(WholeOnHover(text: columns[at].mayCut ? cell.0 : nil))
            }
        }
        .background { shade }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(columns.spoken(cells))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { scroll.asked = place }
    }

    /// The picked rows in the accent colour while the table has the keys, in grey while another pane has them; every second row shaded.
    @ViewBuilder private var shade: some View {
        if isSelected {
            Rectangle().fill(hasKeys ? AnyShapeStyle(TintShapeStyle().tertiary) : AnyShapeStyle(.tertiary))
        } else if !place.isMultiple(of: 2) {
            Rectangle().fill(.quinary)
        }
    }
}
