//
//  LongTable.swift
//  Role: a table for as many rows as a scan has points. It builds the rows in view and a few beside them, each made when it is asked for
//        (`LongTableSource`), so a table of 200,000 rows costs what one of a hundred does: when its rows are replaced, when the room is left and
//        entered again, when it is scrolled to its end. The titles sort, a click picks and takes the keys, ⌘ and ⇧ extend, ↑ and ↓ step; Copy is
//        the room's. SwiftUI alone, for the Mac and the iPad.
//

import SwiftUI

struct LongTable<Rows: LongTableSource>: View {
    let columns: [LongTableColumn]
    let rows: Rows?
    @Binding var selection: Set<Int>
    @Binding var sort: LongTableSort?
    /// The rows' accessibility identifiers are this and the row's place: "indexing.results.row.10".
    let identifier: String
    @State private var scroll = LongTableScroll()
    @State private var position = ScrollPosition()
    /// The row last picked alone, where ⇧ extends from; and the row the arrows go on from.
    @State private var anchor: Int?
    @State private var cursor: Int?
    /// The selection this table made last, to tell one made elsewhere from it.
    @State private var mine: Set<Int> = []
    @ScaledMetric(relativeTo: .body) private var rowHeight = LayoutPolicy.longTableRowHeight
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    @FocusState private var hasKeys: Bool

    init(columns: [LongTableColumn], rows: Rows?, selection: Binding<Set<Int>>, sort: Binding<LongTableSort?>, identifier: String) {
        self.columns = columns
        self.rows = rows
        _selection = selection
        _sort = sort
        self.identifier = identifier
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
        let widths = LongTableGeometry.widths(columns, in: scroll.width, scale: scale)
        VStack(alignment: .leading, spacing: 0) {
            LongTableTitles(columns: columns, widths: widths, scroll: scroll, height: rowHeight, sort: $sort)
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
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGRect.self, of: \.visibleRect) { _, visible in scroll.moved(to: visible, rowHeight: rowHeight) }
        }
        .focusable()
        .focused($hasKeys)
        // No ring around the whole table: the picked rows' colour says that the keys are here.
        .focusEffectDisabled()
        .modifier(SelectsAllRows(isOn: (rows?.count ?? 0) > 0) { if let rows { selection = Set((0..<rows.count).map(rows.id)) } })
        .onKeyPress(phases: [.down, .repeat]) { pressed($0) }
        .onChange(of: scroll.asked) { _, place in
            guard let place else { return }
            pick(place, holding: [])
            scroll.asked = nil
        }
        .onChange(of: selection) { _, picked in
            // One row, picked elsewhere (the map): in view, and where the arrows and ⇧ go on from.
            guard picked != mine, picked.count == 1, let id = picked.first else { return }
            anchor = id
            cursor = id
            if let place = rows?.place(of: id) { show(place) }
        }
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

    private func pressed(_ press: KeyPress) -> KeyPress.Result {
        guard let rows, press.modifiers.isDisjoint(with: [.command, .control, .option]) else { return .ignored }
        switch press.key {
        case .upArrow, .downArrow:
            if let place = LongTablePicking.stepped(from: cursor.flatMap(rows.place), down: press.key == .downArrow, count: rows.count) {
                pick(place, holding: press.modifiers.intersection(.shift))
                show(place)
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

/// Edit › Select All, where the platform has the menu; off for an empty table.
private struct SelectsAllRows: ViewModifier {
    let isOn: Bool
    let selectAll: () -> Void

    func body(content: Content) -> some View {
        #if os(macOS)
        content.onSelectAllCommand(perform: isOn ? selectAll : nil)
        #else
        content
        #endif
    }
}

/// The titles, each a button that sorts by its column; they stay on top and follow the rows sideways.
private struct LongTableTitles: View {
    let columns: [LongTableColumn]
    let widths: [CGFloat]
    let scroll: LongTableScroll
    let height: CGFloat
    @Binding var sort: LongTableSort?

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
                    .padding(.horizontal, LayoutPolicy.longTableCellInset)
                    .frame(width: widths[at], height: height, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(column.spoken)
                .accessibilityValue(sort?.title == column.title ? (sort?.ascending == true ? "rising order" : "falling order") : "")
                .accessibilityHint("Sorts the rows by this column")
            }
        }
        .offset(x: -scroll.x)
        // The least width is said: a wide table must not widen its pane.
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .clipped()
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
                        .accessibilityIdentifier("\(identifier).row.\(place)")
                }
            }
        }
        .padding(.top, CGFloat(built.lowerBound) * height)
        .frame(width: widths.reduce(0, +), height: CGFloat(count) * height, alignment: .topLeading)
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
        // The rows may be fewer than when this one was built.
        let cells = place < rows.count ? rows.cells(at: place) : []
        HStack(spacing: 0) {
            ForEach(Array(zip(cells, widths).enumerated()), id: \.offset) { _, cell in
                Text(verbatim: cell.0).monospacedDigit().lineLimit(1).truncationMode(.tail)
                    .padding(.horizontal, LayoutPolicy.longTableCellInset)
                    .frame(width: cell.1, height: height, alignment: .leading)
            }
        }
        .background { shade }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(zip(columns, cells).map { "\($0.spoken) \($1)" }.joined(separator: ", "))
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
