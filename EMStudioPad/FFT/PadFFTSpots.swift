//
//  PadFFTSpots.swift
//  Role: the FFT step's results in the tray: the spots as a table, a block for each where the window is narrow or the text large. A press
//        selects a spot, on the transform too. The words and the numbers are the Mac's (`FFTRoomFormat`).
//

import ImagoFFT
import ShellPad
import SwiftUI
import TEMCore
import TEMSession
import UIKit

struct PadFFTSpots: View {
    let page: PadFFTPage

    var body: some View {
        let spots = page.spots, angles = FFTSpotAngles.angles(spots)
        if spots.isEmpty {
            Text("Touch a spot in the transform to measure it, or press Find Spots.")
                .foregroundStyle(.padSecondary)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.horizontal, 12)
        } else {
            // One choice for all rows, so the columns stay in line.
            ViewThatFits(in: .horizontal) {
                VStack(spacing: 0) {
                    header(spots, angles)
                    ForEach(spots) { PadFFTSpotRow(page: page, spot: $0, angle: angles[$0.id], isWide: true) }
                }
                VStack(spacing: 0) {
                    ForEach(spots) { PadFFTSpotRow(page: page, spot: $0, angle: angles[$0.id], isWide: false) }
                }
            }
            .accessibilityIdentifier("pad.fft.spots")
        }
    }

    private func header(_ spots: [FFTSpot], _ angles: [FFTSpot.ID: FFTSpotAngles.Angle]) -> some View {
        PadFFTColumns {
            Text("Spot")
            Text("Spacing")
            Text("Spatial frequency")
            Text("Angle")
            Text(spots.contains { $0.falseAlarms != nil } ? "Noise chance" : "Contrast")
        }
        .font(.subheadline)
        .foregroundStyle(.padSecondary)
        .padding(.bottom, 4)
        .accessibilityHidden(true)
    }
}

/// Five columns, the first as wide as a number needs, the others alike.
private struct PadFFTColumns<Content: View>: View {
    @ViewBuilder let content: Content
    @ScaledMetric private var number = 44.0
    @ScaledMetric private var value = 104.0

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Group(subviews: content) { columns in
                ForEach(Array(columns.enumerated()), id: \.offset) { index, column in
                    if index == 0 {
                        column.frame(width: number, alignment: .leading)
                    } else {
                        column.lineLimit(1).fixedSize().frame(minWidth: value, maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
    }
}

private struct PadFFTSpotRow: View {
    let page: PadFFTPage
    let spot: FFTSpot
    let angle: FFTSpotAngles.Angle?
    let isWide: Bool

    var body: some View {
        let isSelected = page.analysis.selection == spot.id
        Button { page.select(spot) } label: {
            Group { if isWide { row } else { block } }
                .monospacedDigit()
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .background(isSelected ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 10))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .contextMenu {
            if spot.measured != nil {
                Button("Copy", systemImage: "document.on.document") { UIPasteboard.general.string = FFTRoomFormat.spotValue(spot) }
            }
            Button("Remove", systemImage: "trash", role: .destructive) { page.remove([spot.id]) }
        }
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction(named: "Remove") { page.remove([spot.id]) }
        .accessibilityIdentifier("pad.fft.spot.\(spot.number)")
    }

    private var spoken: String {
        guard case .refused(let failure) = spot.outcome else {
            return [FFTRoomFormat.spotSpoken(spot), angle.map { FFTRoomFormat.angleText($0) }, spot.measured?.neighbour == true ? FFTRoomFormat.neighbourNote : nil]
                .compactMap { $0 }.joined(separator: ", ")
        }
        return "Spot \(spot.number), \(FFTRoomFormat.touchRefusal(failure))"
    }

    @ViewBuilder private var row: some View {
        if let measured = spot.measured {
            PadFFTColumns {
                number
                HStack(spacing: 6) {
                    Text(FFTRoomFormat.length(measured.d, unit: measured.units))
                    if measured.neighbour { doubt }
                }
                Text(FFTRoomFormat.reciprocal(measured.q, realUnit: measured.units))
                Text(angle.map { FFTRoomFormat.angleText($0) } ?? "\u{2013}")
                Text(FFTRoomFormat.evidenceText(spot) ?? "\u{2013}")
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                number.frame(minWidth: 44, alignment: .leading)
                unmeasured
            }
            .padding(.horizontal, 12)
        }
    }

    private var block: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            number.frame(minWidth: 24, alignment: .leading)
            if let measured = spot.measured {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(FFTRoomFormat.length(measured.d, unit: measured.units)).fontWeight(.semibold)
                        if measured.neighbour { doubt }
                    }
                    Text(FFTRoomFormat.reciprocal(measured.q, realUnit: measured.units))
                    if let angle { Text(FFTRoomFormat.angleText(angle)) }
                }
            } else {
                unmeasured
            }
        }
        .padding(.horizontal, 12)
    }

    private var number: some View { Text(String(spot.number)).foregroundStyle(.padSecondary) }

    private var doubt: some View { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).imageScale(.small) }

    @ViewBuilder private var unmeasured: some View {
        if case .refused(let failure) = spot.outcome {
            Text(FFTRoomFormat.touchRefusal(failure)).multilineTextAlignment(.leading)
        } else {
            Text(FFTRoomFormat.spotValue(spot)).foregroundStyle(.padSecondary)
        }
    }
}
