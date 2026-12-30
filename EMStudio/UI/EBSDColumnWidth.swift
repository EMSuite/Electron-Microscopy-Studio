//
//  EBSDColumnWidth.swift
//  Role: how wide the columns of the EBSD rooms' tables stand (Results, Bands, Grains): each as its longest value and its title need in the
//        table's text, so no number is cut ("180,…" is no angle, "0,78…" no width) and the columns read first stand beside each other in
//        half a window.
//

import ShellLayout
import SwiftUI

/// A column's least and first width. A number's are one: it never gets narrower than its figures. A name's column may.
nonisolated struct EBSDColumnWidth: Equatable, Sendable {
    let min: CGFloat
    let ideal: CGFloat

    /// The advance of a figure, a decimal sign and a minus sign in the system's 13 pt text with figures of one width (measured on screen).
    static let figure: CGFloat = 8.05
    static let decimalSign: CGFloat = 3.7
    static let minusSign: CGFloat = 6.1
    /// What a title takes beyond its words in a column: the sort arrow (12 pt), less what a title may run into the gap (5 pt).
    static let sortArrow: CGFloat = 7
    /// The same in the Bands table, which does not sort: "Family", 33 pt, was cut in 36.
    static let titleRoom: CGFloat = 8

    /// `title`: how wide the column's title is, for one that is wider than the figures under it, and what it takes beyond its words.
    static func number(figures: Int, decimal: Bool = true, signed: Bool = false, title: CGFloat = 0, room: CGFloat = sortArrow) -> EBSDColumnWidth {
        let text = CGFloat(figures) * figure + (decimal ? decimalSign : 0) + (signed ? minusSign : 0)
        let width = Swift.max(text.rounded(.up) + 1, title > 0 ? (title + room).rounded(.up) : 0)
        return EBSDColumnWidth(min: width, ideal: width)
    }

    /// A row or a column among `count`: the figures of the highest, at least "Row" and its arrow, so that small scans look alike.
    static func place(among count: Int) -> EBSDColumnWidth {
        number(figures: String(Swift.max(count - 1, 0)).count, decimal: false, title: 22)
    }

    /// "356.6" or "0.823".
    static let fourFigures = number(figures: 4)
    /// "0.83" under "CI".
    static let threeFigures = number(figures: 3)
    /// "1.42" under the Results table's "Fit (°)".
    static let fit = number(figures: 3, title: 28)
    /// "12.50" under "OSM": how many of its kept matches a point shares with its neighbours, on average.
    static let similarity = number(figures: 4, title: 25)
    /// "9" under "Bands".
    static let bandCount = number(figures: 2, decimal: false, title: 33)
    /// "11935" under "Simulation".
    static let simulation = number(figures: 5, decimal: false, title: 57)
    /// A pattern quality, of any size at four significant figures: "12350", "812.4", "0.0812".
    static let quality = number(figures: 5)
    /// A band's peak (`IndexingTableFormat.peakPlaces`): "12350", "95.0", "0.950".
    static let peak = number(figures: 5, decimal: false)
    /// A band's distance from the pattern's centre: "-845.3".
    static let signedPixels = number(figures: 4, signed: true)
    /// A band's rank: "10".
    static let rank = number(figures: 2, decimal: false)
    /// "0.78" under the Bands table's "Width".
    static let bandWidth = number(figures: 3, title: 31, room: titleRoom)
    /// "0.33" under its "Fit (°)".
    static let bandFit = number(figures: 3, title: 28, room: titleRoom)
    /// "Ferrite"; a longer name is cut and whole on hover.
    static let phase = EBSDColumnWidth(min: 38, ideal: 46)
    /// The same in the Results, whose columns share out the room that is left: all of it goes here, up to "not indexed".
    static let resultsPhase = EBSDColumnWidth(min: 38, ideal: 74)
    /// "{200}", "{10-11}" under "Family" (33 pt). One width: given a lesser one, the system's table took it in every window and wrote "Fam…".
    static let family = EBSDColumnWidth(min: 48, ideal: 48)

    /// The Bands table's columns, in their order.
    static let bands: [EBSDColumnWidth] = [.rank, .signedPixels, .fourFigures, .peak, .bandWidth, .family, .bandFit]

    // The Grains table's own.
    /// A grain's number among `count`.
    static func grain(among count: Int) -> EBSDColumnWidth { number(figures: String(Swift.max(count, 1)).count, decimal: false, title: 30) }
    /// "124906" under "Points".
    static let points = number(figures: 7, decimal: false, title: 33)
    /// "128.45" under "ECD (µm)".
    static let diameter = number(figures: 5, title: 50)
    /// "0.42" under "GOS (°)".
    static let spread = number(figures: 4, title: 40)
    /// "0.486" under "Schmid".
    static let schmid = number(figures: 4, title: 40)
    /// "12" under "Neighbours".
    static let neighbours = number(figures: 3, decimal: false, title: 61)

    /// What the system's table (Bands, Grains) puts before its first column and between two; the Results have their own (`LongTable`).
    static let leading: CGFloat = 18
    static let between: CGFloat = 17

    /// What the Indexing room leaves on each side of its two tables.
    static let margin: CGFloat = 8

    /// Where the last of `columns` ends in a table that shows them at their first widths.
    static func end(of columns: [EBSDColumnWidth]) -> CGFloat {
        columns.reduce(leading) { $0 + $1.ideal } + between * CGFloat(Swift.max(columns.count - 1, 0))
    }

    /// The Results' share of the Indexing room's lower part, `width` points wide, until its divider is dragged: their ten columns and the seven
    /// of the Bands stand whole beside each other in a new window. In a narrower one the Bands keep the room for theirs, and the Results, whose
    /// first columns say where, which phase and how it lies, scroll sideways. The Bands have the room for their first widths: the system's
    /// table does not always squeeze a column that may get narrower, and cut the last one instead.
    static func resultsShare(in width: CGFloat) -> Double {
        guard width > 0 else { return 0.55 }
        // The split's divider, and half a point its rounding may give to the Results.
        let tables = Swift.max(width - LayoutPolicy.sciencePaneDividerWidth, 1)
        return Swift.min(0.56, Swift.max(0.45, 1 - (end(of: bands) + 2 * margin + 0.5) / tables))
    }
}

extension TableColumn {
    /// As wide as `needed`.
    func sized(_ needed: EBSDColumnWidth) -> Self { width(min: needed.min, ideal: needed.ideal) }
}
