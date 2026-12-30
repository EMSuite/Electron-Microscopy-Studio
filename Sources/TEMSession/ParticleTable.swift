//
//  ParticleTable.swift
//  Role: the found objects as a table reads them, the same on the Mac and on iPad: a row's values in the picture's unit, the columns' titles,
//        the cells' words, and the order the rows can be brought into.
//

import Foundation
import ImagoCore
import TEMCore

package nonisolated struct ParticleRow: Identifiable, Hashable, Sendable {
    package let id: Int32
    package let counted: Bool
    package let note: String
    package let area: Double
    package let length: Double
    package let width: Double
    package let angle: Double

    package init(_ o: ParticleObject, scale: ParticleScale) {
        id = o.id; counted = o.isCounted
        note = o.touchesEdge ? "edge" : ""
        area = Double(o.moments.area) * scale.perPixel * scale.perPixel
        length = o.moments.lengthPx * scale.perPixel
        width = o.moments.widthPx * scale.perPixel
        angle = o.moments.orientationDegrees
    }

    /// A row from its values as shown (lengths already in the scale's unit): what a test of the table's words builds without a report.
    package init(id: Int32, counted: Bool, note: String, area: Double, length: Double, width: Double, angle: Double) {
        self.id = id
        self.counted = counted
        self.note = note
        self.area = area
        self.length = length
        self.width = width
        self.angle = angle
    }
}

/// The object table (Image room, Particles): its column titles and a row's cells as the table shows them.
package nonisolated enum ParticleTableFormat {
    /// The titles, with the unit the lengths are shown in ("nm", or "px" for an image that is not calibrated).
    package static func titles(unit: String) -> [String] {
        ["#", "Length (\(unit))", "Width (\(unit))", "Angle (°)", "Area (\(unit)²)", "Note"]
    }

    /// The long axis' angle, one decimal.
    package static func angle(_ row: ParticleRow, locale: Locale = UnitDisplay.reader) -> String { UnitDisplay.fixed(row.angle, places: 1, locale: locale) }

    /// "counted", or why the object is not ("edge").
    package static func note(_ row: ParticleRow) -> String { row.note.isEmpty ? "counted" : row.note }

    /// A row's cells in `titles` order: the object's number as it is (never grouped), then length, width and area to three
    /// significant digits (`ParticleFormat.number`), the angle and the note.
    package static func cells(_ row: ParticleRow, locale: Locale = UnitDisplay.reader) -> [String] {
        ["\(row.id)", ParticleFormat.number(row.length, locale: locale), ParticleFormat.number(row.width, locale: locale),
         angle(row, locale: locale), ParticleFormat.number(row.area, locale: locale), note(row)]
    }
}

/// The order of the rows where the table has no columns to press: as they were found, or the largest first.
package nonisolated enum ParticleOrder: String, CaseIterable, Identifiable, Sendable {
    case number = "Number", length = "Length", width = "Width", area = "Area"

    package var id: String { rawValue }

    package func rows(_ report: ParticleReport, scale: ParticleScale, countedOnly: Bool) -> [ParticleRow] {
        let rows = report.objects.map { ParticleRow($0, scale: scale) }.filter { !countedOnly || $0.counted }
        return switch self {
        case .number: rows.sorted { $0.id < $1.id }
        case .length: rows.sorted { ($0.length, $1.id) > ($1.length, $0.id) }
        case .width: rows.sorted { ($0.width, $1.id) > ($1.width, $0.id) }
        case .area: rows.sorted { ($0.area, $1.id) > ($1.area, $0.id) }
        }
    }
}
