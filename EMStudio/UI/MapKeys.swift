//
//  MapKeys.swift
//  Role: the parts of a colour key that the EBSD rooms share, all drawn on the ground beside a map: orix's IPF triangle with the names of
//        its corners (`IPFKeyCell`), a colour with its words (`MapKeyRow`) and the bar of a quantity (`MapQuantityBar`).
//

import DiffractoOrientation
import ShellControls
import ShellLayout
import SwiftUI
import TEMCore
import TEMSession

// MARK: - The orientation key

/// One IPF colour key: orix's TSL triangle, `width` points wide, with the direction at each corner in a band above or below it, so no
/// name covers a colour (`MapsKeyLayout`). The one view that draws a key in the Maps and Indexing rooms, so that a shared key of
/// EMSuiteUI can take its place here alone.
struct IPFKeyCell: View {
    let image: IPFKeyImage
    let labels: [OrientationMaps.KeyLabel]
    /// orix's name of the point group ("m-3m"), which the key's picture is kept under.
    let pointGroup: String
    let width: CGFloat

    var body: some View {
        let layout = MapsKeyLayout(imageWidth: image.width, imageHeight: image.height, width: width)
        ZStack(alignment: .topLeading) {
            if let picture = MapsFigure.keyPicture(image, pointGroup: pointGroup) {
                Image(decorative: picture, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: layout.keySize.width, height: layout.keySize.height)
                    .offset(x: layout.keyOrigin.x, y: layout.keyOrigin.y)
            }
            ForEach(Array(labels.enumerated()), id: \.offset) { _, label in
                Text(verbatim: label.text)
                    .font(.caption2.monospacedDigit())
                    .fixedSize()
                    .position(layout.labelCentre(column: label.column, row: label.row))
            }
        }
        .frame(width: layout.cellSize.width, height: layout.cellSize.height, alignment: .topLeading)
    }
}

// MARK: - The bar of a quantity

/// The colour bar of a map of a quantity (`Colorbar`): the shown window's two ends in the map's own values, in the map's colormap and gamma;
/// nothing before the map has a value.
struct MapQuantityBar: View {
    let presentation: ImagePresentation
    let unitLabel: String

    var body: some View {
        if let range = presentation.canvas?.rawRange {
            let span = Double(range.upperBound - range.lowerBound)
            let shown = presentation.displayFractions
            Colorbar(colormap: presentation.colormap, low: Double(range.lowerBound) + Double(shown.low) * span,
                     high: Double(range.lowerBound) + Double(shown.high) * span, unitLabel: unitLabel, gamma: Float(presentation.gamma))
                .allowsHitTesting(false)
        }
    }
}

// MARK: - A colour and its words

/// One line of a map's key on the ground: the colour as the map draws it, with an edge that keeps white on a light window and black on a
/// dark one visible, then its words.
struct MapKeyRow: View {
    let colour: SIMD3<Double>
    let text: String

    /// The points a map draws black because they carry no orientation.
    static func notIndexed(_ count: Int) -> MapKeyRow {
        MapKeyRow(colour: .zero, text: "not indexed · \(IndexingInfoFormat.count(count)) \(UnitDisplay.noun(count, "point", "points"))")
    }

    var body: some View {
        HStack(spacing: 6) {
            MapKeySwatch(colour: colour)
            Text(verbatim: text).font(.caption2.monospacedDigit()).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A colour of a map on the ground of the window.
struct MapKeySwatch: View {
    let colour: SIMD3<Double>

    var body: some View {
        RoundedRectangle(cornerRadius: 3)
            .fill(Color(red: colour.x, green: colour.y, blue: colour.z))
            .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(.secondary.opacity(0.5), lineWidth: 0.5) }
            .frame(width: LayoutPolicy.mapsPhaseSwatchSize, height: LayoutPolicy.mapsPhaseSwatchSize)
            .accessibilityHidden(true)
    }
}
