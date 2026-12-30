//
//  PadMeasurements.swift
//  Role: the Measure step's results in the tray: the values along the selected profile, else every distance, angle and profile of the image as
//        a table. A press selects one, on the picture too. Names and numbers are those of the picture and the results CSV.
//

import ImagoCore
import ShellCanvas
import ShellPad
import SwiftUI
import TEMCore
import TEMSession
import UIKit

struct PadMeasurements: View {
    let page: PadImagePage

    var body: some View {
        let marks = page.measurements.marks
        if page.current?.kind == .profile {
            PadProfileChart(page: page)
        } else if let image = page.image {
            if marks.isEmpty {
                Text("Distances, angles and profiles are listed here.")
                    .foregroundStyle(.padSecondary)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.horizontal, 12)
            } else {
                PadMeasurementTable(page: page, rows: PadMeasurement.rows(of: marks, on: image))
            }
        }
    }
}

/// One line of the table.
struct PadMeasurement: Identifiable, Equatable {
    let id: ImageMark.ID
    let name: String
    let value: String
    /// A line's length in pixels, where its value has another unit.
    let pixels: String?
    let spoken: String

    static func rows(of marks: [ImageMark], on image: CalibratedImage) -> [PadMeasurement] {
        zip(marks, ResultsLedger.markLabels(marks)).map { mark, name in
            let value = MarkFormat.alone(mark, x: image.x, y: image.y)
            let pixels = mark.kind == .angle ? nil : MarkFormat.short(mark, x: nil, y: nil)
            // What VoiceOver says of the mark starts with its kind, which the name has already.
            let spoken = MarkFormat.spoken(mark, x: image.x, y: image.y).dropFirst(MarkFormat.kindName(mark.kind).count)
            return PadMeasurement(id: mark.id, name: name, value: value, pixels: pixels == value ? nil : pixels, spoken: name + spoken)
        }
    }
}

private struct PadMeasurementTable: View {
    let page: PadImagePage
    let rows: [PadMeasurement]

    var body: some View {
        let hasPixels = rows.contains { $0.pixels != nil }
        ScrollViewReader { scroller in
            ScrollView(.vertical) {
                // One choice for all rows, so the columns stay in line.
                ViewThatFits(in: .horizontal) {
                    VStack(spacing: 0) {
                        PadTableColumns(first: PadMeasurementRow.nameWidth) {
                            Text("Measurement")
                            Text("Value")
                            if hasPixels { Text("Pixels") }
                        }
                        .padTableHeader()
                        list(isWide: true, hasPixels: hasPixels)
                    }
                    list(isWide: false, hasPixels: hasPixels)
                }
                if rows.count > 1 {
                    Button("Delete All", systemImage: "trash", role: .destructive) { page.removeAll() }
                        .frame(minHeight: 44)
                        .hoverEffect(.highlight)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("pad.image.deleteAll")
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            // The tray stands still for a plot, and says so to everything in it.
            .scrollDisabled(false)
            // The mark just drawn or touched on the picture is in sight.
            .onChange(of: page.measurements.selection, initial: true) { _, mark in if let mark { scroller.scrollTo(mark) } }
        }
    }

    private func list(isWide: Bool, hasPixels: Bool) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { place, row in
                PadMeasurementRow(page: page, row: row, isWide: isWide, hasPixels: hasPixels)
                    .accessibilityIdentifier("pad.image.mark.\(place + 1)")
            }
        }
    }
}

private struct PadMeasurementRow: View {
    let page: PadImagePage
    let row: PadMeasurement
    let isWide: Bool
    let hasPixels: Bool
    /// "Measurement", the column's own name, is the widest word in it.
    static let nameWidth: CGFloat = 116

    var body: some View {
        let isSelected = page.measurements.selection == row.id
        Button { page.canvas.selection = row.id } label: {
            Group { if isWide { columns } else { block } }.padTableRow(isSelected: isSelected)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .contextMenu {
            Button("Copy", systemImage: "document.on.document") { UIPasteboard.general.string = row.value }
            Button("Delete", systemImage: "trash", role: .destructive) { page.remove(row.id) }
        }
        .accessibilityLabel(row.spoken)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction(named: "Delete") { page.remove(row.id) }
    }

    private var columns: some View {
        PadTableColumns(first: Self.nameWidth) {
            Text(row.name)
            Text(row.value)
            if hasPixels { Text(row.pixels ?? "\u{2013}") }
        }
    }

    private var block: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.name).foregroundStyle(.padSecondary)
            Text(row.value).fontWeight(.semibold)
            if let pixels = row.pixels { Text(pixels) }
        }
        .padding(.horizontal, 12)
    }
}
