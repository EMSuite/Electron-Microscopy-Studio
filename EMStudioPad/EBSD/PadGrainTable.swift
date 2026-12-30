//
//  PadGrainTable.swift
//  Role: the tray's tables in the EBSD room: the grains with the Mac's numbers, a press selects one on the map; and the boundary angles bar by bar.
//

import ShellControls
import ShellOrientation
import ShellPad
import SwiftUI
import TEMCore
import TEMSession

struct PadGrainTable: View {
    let room: PadMaps
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        if let analysis = room.session.analysis {
            let places = MapsRoomFormat.lengthPlaces(analysis), unit = PadMapFormat.unit(analysis.scanUnit)
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: MapsRoomFormat.grainHeadline(analysis))
                    .font(.subheadline.monospacedDigit())
                    .padding(.horizontal, 12)
                    .accessibilityIdentifier("pad.maps.grains.summary")
                if !textSize.isAccessibilitySize {
                    PadTableColumns(first: 56) {
                        Text("Grain")
                        Text("Diameter")
                        Text("Points")
                        Text("Phase")
                        Text("Mean \u{03C6}\u{2081}, \u{03A6}, \u{03C6}\u{2082}")
                    }
                    .padTableHeader()
                }
                ScrollViewReader { list in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(analysis.table) { row in line(row, places: places, unit: unit).id(row.id) }
                        }
                    }
                    .scrollDisabled(false)
                    // A grain picked on the map comes into the list's view.
                    .onChange(of: room.session.selectedGrain) { _, grain in if let grain { list.scrollTo(grain) } }
                }
            }
        }
    }

    private func line(_ row: GrainRow, places: Int, unit: String) -> some View {
        let isSelected = room.hasPoint && room.session.selectedGrains.contains(row.id)
        let diameter = "\(MapsRoomFormat.length(row.diameter, places: places)) \(unit)", euler = PadMapFormat.euler(row)
        return Button { room.pick(grain: row.id) } label: {
            Group {
                // At the accessibility sizes a row becomes a block.
                if textSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Grain \(row.id)").fontWeight(.semibold)
                        Text(verbatim: diameter)
                        Text(verbatim: UnitDisplay.count(row.points, "point", "points"))
                        Text(verbatim: row.phaseName)
                        Text(verbatim: MapsRoomFormat.eulerLine(euler))
                    }
                    .padding(.horizontal, 12)
                } else {
                    PadTableColumns(first: 56) {
                        Text(verbatim: "\(row.id)")
                        Text(verbatim: diameter)
                        Text(verbatim: "\(row.points)")
                        Text(verbatim: row.phaseName)
                        Text(verbatim: euler.joined(separator: ", "))
                    }
                }
            }
            .padTableRow(isSelected: isSelected)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Grain \(row.id), diameter \(diameter), \(UnitDisplay.count(row.points, "point", "points")), \(row.phaseName), \(SEMColumnSpeech.spokenEuler(euler))")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("pad.maps.grain.\(row.id)")
    }
}

struct PadBoundaryTable: View {
    let room: PadMaps

    var body: some View {
        if let histogram = room.facts?.histogram {
            VStack(alignment: .leading, spacing: 0) {
                PadTableColumns(first: 120) {
                    Text("Angle")
                    Text("Boundaries")
                    Text("Share")
                }
                .padTableHeader()
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(histogram.bins) { bin in
                            PadTableColumns(first: 120) {
                                Text(verbatim: PadMapFormat.range(bin.range))
                                Text(verbatim: bin.count.formatted())
                                Text(verbatim: PadMapFormat.percent(bin.percent))
                            }
                            .padTableRow(isSelected: false)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(PadMapFormat.range(bin.range)), \(UnitDisplay.count(bin.count, "boundary", "boundaries")), \(PadMapFormat.percent(bin.percent))")
                        }
                    }
                }
                .scrollDisabled(false)
            }
        }
    }
}

extension PadMapFormat {
    static func range(_ range: Range<Double>) -> String {
        "\(UnitDisplay.fixed(range.lowerBound, places: 1)) to \(UnitDisplay.fixed(range.upperBound, places: 1))\u{00B0}"
    }
    static func percent(_ value: Double) -> String { "\(UnitDisplay.fixed(value, places: 1)) %" }
}
