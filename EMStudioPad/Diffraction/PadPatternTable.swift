//
//  PadPatternTable.swift
//  Role: the fitted rings and the spots with their spacings, in the tray: the Mac's readout with its digits. A press selects one,
//        and then it can be deleted there: a ring that was refused has no mark on the picture to hold.
//

import ShellPad
import SwiftUI
import TEMCore
import TEMSession

struct PadPatternTable: View {
    let page: PadPatternPage
    @Environment(\.dynamicTypeSize) private var textSize
    private static let deleteWidth = 44.0

    var body: some View {
        let rows = page.rows, hasScale = rows.contains { $0.d != nil }, expects = hasScale && page.expects
        ScrollView {
            // At the accessibility sizes a table becomes one block for each row.
            if textSize.isAccessibilitySize {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        line(row) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(PadPatternFormat.name(row)).fontWeight(.semibold)
                                if row.radiusPx == nil { Text(row.verdictWords.asSentence) }
                                ForEach(cells(row, hasScale: hasScale, expects: expects).filter { !$0.value.isEmpty }, id: \.title) {
                                    Text("\($0.title) \($0.value)")
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            } else {
                VStack(spacing: 0) {
                    // Refused rings alone have no columns.
                    PadPatternColumns(words: [""] + (rows.contains { $0.radiusPx != nil } ? titles(hasScale: hasScale, expects: expects) : []))
                        .padding(.trailing, Self.deleteWidth)
                        .foregroundStyle(.padSecondary)
                        .accessibilityHidden(true)
                    ForEach(rows) { row in
                        line(row) {
                            if row.radiusPx == nil {
                                Text("\(PadPatternFormat.name(row)): \(row.verdictWords.asSentence)")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 8)
                            } else {
                                let cells = cells(row, hasScale: hasScale, expects: expects)
                                PadPatternColumns(words: [PadPatternFormat.name(row)] + cells.map(\.value))
                                    // The headings are hidden from VoiceOver: each value says its own.
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel(([PadPatternFormat.name(row)] + cells.filter { !$0.value.isEmpty }.map { "\($0.title) \($0.value)" })
                                        .joined(separator: ", "))
                            }
                        }
                    }
                }
            }
        }
        .font(.subheadline.monospacedDigit())
    }

    private func line(_ row: DiffractionReadoutRow, @ViewBuilder _ content: () -> some View) -> some View {
        let isSelected = page.view.selection == row.id
        return HStack(spacing: 0) {
            Button { page.select(isSelected ? nil : row.id) } label: {
                content()
                    .padding(.vertical, 4)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier("pad.pattern.row.\(PadPatternFormat.name(row))")
            // The place is free beside every row, so that the columns stay in line.
            if isSelected {
                Button("Delete \(PadPatternFormat.name(row))", systemImage: "trash", role: .destructive) { page.remove(row.id) }
                    .labelStyle(.iconOnly)
                    .frame(width: Self.deleteWidth, height: Self.deleteWidth)
                    .contentShape(Rectangle())
                    .accessibilityIdentifier("pad.pattern.delete")
            } else {
                Color.clear.frame(width: Self.deleteWidth, height: 1)
            }
        }
        .background(isSelected ? AnyShapeStyle(.tint.opacity(0.25)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))
    }

    /// Spacing and q once there is a scale, the radius, and against the standard its nearest ring and the difference from it.
    private func cells(_ row: DiffractionReadoutRow, hasScale: Bool, expects: Bool) -> [(title: String, value: String)] {
        guard let radius = row.radiusPx else { return [] }
        let values = (hasScale ? [row.d.map(PadPatternFormat.spacing) ?? "", row.q.map(PadPatternFormat.q) ?? ""] : []) + [PadPatternFormat.radius(radius)]
            + (expects ? [PadPatternFormat.listed(row) ?? PadPatternFormat.unlisted(row), PadPatternFormat.difference(row) ?? ""] : [])
        return zip(titles(hasScale: hasScale, expects: expects), values).map { ($0, $1) }
    }

    private func titles(hasScale: Bool, expects: Bool) -> [String] {
        (hasScale ? ["Spacing", "q"] : []) + ["Radius"] + (expects ? ["Listed", "Difference"] : [])
    }
}

/// One line of the room's tables: columns of one width, the first to the left and the numbers to the right.
struct PadPatternColumns: View {
    let words: [String]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(words.indices, id: \.self) { index in
                Text(words[index]).lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, alignment: index == 0 ? .leading : .trailing)
            }
        }
        .padding(.horizontal, 8)
    }
}
