//
//  ColumnFigure.swift
//  Role: the marks of the Atom Columns step for an export (#1443): what the screen draws over the image, its colours and the words of its
//        colour key, taken when the export is asked for. The image's PNG and the vector figure draw it (`ImageExport+Columns.swift`).
//

import Foundation
import ShellExport
import TEMBase

package nonisolated struct ColumnFigure: Sendable {
    package let picture: ColumnPicture
    /// The colour of each of the picture's shades.
    package let shades: [FigureColor]
    /// The colour key's title: "Row to row (nm)", "εyy (%)"; empty where the marks have one colour.
    package let title: String
    /// What it is, for the file's record: "the fitted atom columns".
    package let what: String

    /// `lut`: the diverging map with one RGBA texel per shade, as the screen has it.
    package init(_ picture: ColumnPicture, quantity: String, what: String, lut: [UInt8]) {
        self.picture = picture
        self.what = what
        title = picture.range.map { "\(quantity) (\(UnitDisplay.label($0.unit)))" } ?? ""
        shades = lut.count == 4 * ColumnPicture.shades ? (0..<ColumnPicture.shades).map { index in
            FigureColor(red: Double(lut[4 * index]) / 255, green: Double(lut[4 * index + 1]) / 255, blue: Double(lut[4 * index + 2]) / 255)
        } : []
    }

    /// The numbers under the colour key, its low end, its middle and its high end: with a decimal point, as every number in a file.
    package var numbers: [String] {
        guard let range = picture.range, range.reach > 0, range.reach.isFinite else { return [] }
        let places = min(max(1 - Int(floor(log10(range.reach) + 1e-9)), 0), 9)
        return [range.low, range.middle, range.high].map { value in
            let text = UnitDisplay.fixed(value, places: places, locale: UnitDisplay.point).replacingOccurrences(of: "-", with: "−")
            return value == 0 ? "0" : text
        }
    }

    /// How dark the image is under the marks.
    package var dimming: Double { picture.groups.isEmpty ? 0 : ColumnPicture.dimming }

    // As the screen's `MarkInk.spot` and `.unexplained`, and `PictureLook`'s dark edge around a mark.
    static let dotColor = FigureColor(red: 90.0 / 255, green: 216.0 / 255, blue: 1)
    static let failedColor = FigureColor(red: 1, green: 162.0 / 255, blue: 31.0 / 255)
    /// Under the colour key: darker than under the scale bar, for a field of bright marks lies behind its words.
    static let plateOpacity = 0.9
    static let edge = 1.0, edgeOpacity = 0.6, dotDiameter = 3.6
}
