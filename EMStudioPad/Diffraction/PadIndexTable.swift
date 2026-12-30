//
//  PadIndexTable.swift
//  Role: Index's answer in the tray: how many spots it explains and how well, and each spot with its hkl, its measured and its expected spacing.
//        The numbers and their digits are the Mac's Spots table's.
//

import ShellPad
import SwiftUI
import TEMCore
import TEMSession

struct PadIndexTable: View {
    let page: PadPatternPage
    @Environment(\.dynamicTypeSize) private var textSize

    private static let titles = ["Spot", "hkl", "Measured", "Expected", "Difference"]

    var body: some View {
        let rows = page.analysis.indexSpotRows
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let outcome = page.analysis.indexOutcome { summary(outcome) }
                if !textSize.isAccessibilitySize {
                    PadPatternColumns(words: Self.titles)
                        .foregroundStyle(.padSecondary)
                        .padding(.bottom, 4)
                        .accessibilityHidden(true)
                }
                ForEach(rows) { line($0) }
            }
        }
        .font(.subheadline.monospacedDigit())
    }

    @ViewBuilder
    private func summary(_ outcome: PatternIndexing.Outcome) -> some View {
        if outcome.orientation != nil {
            let facts = [("Spots explained", "\(outcome.explained) of \(outcome.indexed)")]
                + (outcome.misfitPercent.map { [("Misfit", "\(UnitDisplay.fixed($0, places: 2)) %")] } ?? [])
            let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 28))
            layout {
                ForEach(facts, id: \.0) { name, value in
                    HStack(spacing: 8) {
                        Text(name).foregroundStyle(.padSecondary)
                        Text(value).fontWeight(.semibold)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 10)
        }
    }

    private func line(_ row: PatternIndexing.SpotRow) -> some View {
        let isSelected = page.view.selection == row.id, cells = Self.cells(row)
        return Button { page.select(isSelected ? nil : row.id) } label: {
            Group {
                if textSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Spot \(row.number)").fontWeight(.semibold)
                        if row.hkl == nil { Text("Not explained") }
                        ForEach(Array(zip(Self.titles, cells)).dropFirst().filter { $0.1 != UnitDisplay.noValue }, id: \.0) { Text("\($0) \($1)") }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                } else {
                    PadPatternColumns(words: cells)
                }
            }
            .padding(.vertical, 4)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background(isSelected ? AnyShapeStyle(.tint.opacity(0.25)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(row))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { page.select(isSelected ? nil : row.id) }
        .accessibilityIdentifier("pad.pattern.index.row.\(row.number)")
    }

    static func cells(_ row: PatternIndexing.SpotRow) -> [String] {
        func with(_ unit: String, _ text: String) -> String { text == UnitDisplay.noValue ? text : "\(text) \(unit)" }
        return ["\(row.number)", DiffractionSpotFormat.cell(.hkl, row), with("Å", DiffractionSpotFormat.cell(.d, row)),
                with("Å", DiffractionSpotFormat.cell(.dExpected, row)), with("%", DiffractionSpotFormat.cell(.delta, row))]
    }

    private static func spoken(_ row: PatternIndexing.SpotRow) -> String {
        let cells = cells(row)
        let words = ["Spot \(row.number)", DiffractionSpotFormat.spokenHKL(row), "measured \(cells[2])"]
        return (row.hkl == nil ? words : words + ["expected \(cells[3])", "difference \(cells[4])"]).joined(separator: ", ")
    }
}
