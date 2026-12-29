//
//  PadTable.swift
//  Role: the look every table in the iPad's tray shares: columns in line from row to row, rows a finger can press, the selected one tinted.
//        What a table lists, and what a press does, is its room's.
//

import ShellPad
import SwiftUI

/// The first column as wide as its numbers or names need, the others alike.
struct PadTableColumns<Content: View>: View {
    private let content: Content
    @ScaledMetric private var first: CGFloat
    @ScaledMetric private var value = 104.0

    /// - Parameter first: The first column's width at the standard text size.
    init(first: CGFloat = 44, @ViewBuilder content: () -> Content) {
        _first = ScaledMetric(wrappedValue: first)
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Group(subviews: content) { columns in
                ForEach(Array(columns.enumerated()), id: \.offset) { index, column in
                    if index == 0 {
                        column.frame(width: first, alignment: .leading)
                    } else {
                        column.lineLimit(1).fixedSize().frame(minWidth: value, maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
    }
}

extension View {
    /// A row's label, inside its button.
    func padTableRow(isSelected: Bool) -> some View {
        monospacedDigit()
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(isSelected ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 10))
            .contentShape(.rect)
    }

    /// The names over the columns. Each row says them itself.
    func padTableHeader() -> some View {
        font(.subheadline)
            .foregroundStyle(.padSecondary)
            .padding(.bottom, 4)
            .accessibilityHidden(true)
    }
}
