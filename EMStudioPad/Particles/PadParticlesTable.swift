//
//  PadParticlesTable.swift
//  Role: the Particles step's results in the tray: how many there are, and every particle as a row of a table, a block where the window is
//        narrow or the text large. A press selects one, on the picture too. The words and the numbers are the Mac's (`ParticleTableFormat`).
//

import ShellPad
import SwiftUI
import TEMCore
import TEMSession
import UIKit

struct PadParticlesTable: View {
    @Bindable var page: PadParticlesPage
    @State private var width: CGFloat = 0
    /// Six columns as `PadTableColumns` sets them, with the gaps between them.
    @ScaledMetric private var columns = 44.0 + 5 * 104

    /// Marks a row for scrolling to it.
    nonisolated struct RowID: Hashable { let label: Int32 }

    var body: some View {
        if let report = page.analysis.report, let scale = page.scale {
            let rows = page.rows, isWide = width >= columns + 5 * 12 + 24
            VStack(alignment: .leading, spacing: 0) {
                summary(report)
                if isWide, !rows.isEmpty {
                    PadTableColumns { ForEach(ParticleTableFormat.titles(unit: scale.unit), id: \.self) { Text($0) } }
                        .padTableHeader()
                }
                // Thousands of rows are made as they come into sight.
                LazyVStack(spacing: 0) {
                    ForEach(rows, id: \.rowID) { row in
                        PadParticleRow(page: page, row: row, unit: scale.unit, isWide: isWide)
                    }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .accessibilityIdentifier("pad.particles.table")
        }
    }

    private func summary(_ report: ParticleReport) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 12) {
                words(report).fixedSize()
                Spacer(minLength: 12)
                orderMenu
            }
            VStack(alignment: .leading, spacing: 0) {
                words(report).fixedSize(horizontal: false, vertical: true)
                orderMenu
            }
        }
        .padding(.horizontal, 12)
    }

    private func words(_ report: ParticleReport) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(ParticleFormat.counts(report.summary))
            // The density is per the image's own unit, whatever the lengths are read in.
            if let image = page.image { Text(ParticleFormat.density(report.summary, scale: ParticleCompute.scale(of: image))).foregroundStyle(.padSecondary) }
            if let databar = ParticleFormat.databar(report) { Text(databar).foregroundStyle(.padSecondary) }
        }
        .font(.subheadline)
        .monospacedDigit()
    }

    private var orderMenu: some View {
        Menu {
            Picker("Sort by", selection: $page.order) { ForEach(ParticleOrder.allCases) { Text($0.rawValue).tag($0) } }
            Toggle("Counted Only", isOn: $page.showsCountedOnly)
        } label: {
            Label("Sort by \(page.order.rawValue)", systemImage: "arrow.up.arrow.down").frame(minHeight: 44).contentShape(.rect)
        }
        .accessibilityIdentifier("pad.particles.order")
    }
}

private nonisolated extension ParticleRow {
    /// The list's own identity for it, so that a row not made yet can be scrolled to.
    var rowID: PadParticlesTable.RowID { PadParticlesTable.RowID(label: id) }
}

private struct PadParticleRow: View {
    let page: PadParticlesPage
    let row: ParticleRow
    let unit: String
    let isWide: Bool

    var body: some View {
        let isSelected = page.analysis.selectedLabel == row.id
        Button { page.select(row) } label: {
            Group { if isWide { cells } else { block } }
                .padTableRow(isSelected: isSelected)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .contextMenu {
            Button("Copy", systemImage: "document.on.document") { UIPasteboard.general.string = words.joined(separator: ", ") }
        }
        .accessibilityLabel("Particle \(row.id), " + words.joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("pad.particles.row.\(row.id)")
    }

    private var cells: some View {
        PadTableColumns {
            ForEach(Array(ParticleTableFormat.cells(row).enumerated()), id: \.offset) { index, cell in
                Text(verbatim: cell).foregroundStyle(index == 0 || (index == 5 && row.counted) ? AnyShapeStyle(.padSecondary) : AnyShapeStyle(.primary))
            }
        }
    }

    private var block: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(verbatim: "\(row.id)").foregroundStyle(.padSecondary).frame(minWidth: 24, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(words[0]).fontWeight(.semibold)
                Text(words.dropFirst().joined(separator: ", ")).multilineTextAlignment(.leading)
            }
        }
        .padding(.horizontal, 12)
    }

    /// "12.4 nm long", then the width, the area, the angle, and that the edge cuts it.
    private var words: [String] {
        ["\(ParticleFormat.number(row.length)) \(unit) long", "\(ParticleFormat.number(row.width)) \(unit) wide", "\(ParticleFormat.number(row.area)) \(unit)\u{00B2}",
         "\(ParticleTableFormat.angle(row))\u{00B0}"] + (row.counted ? [] : ["cut by the edge, not counted"])
    }
}
