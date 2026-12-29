//
//  ColumnFormat.swift
//  Role: the words and files of the Atom Columns step: the result line, what to know before the numbers are used, the three tables as CSV
//        and the record of the method. Both systems' views and the agent door show these sentences, so they cannot disagree.
//        A length on screen has its uncertainty beside it; a file has every digit (`CSVText.number`) and the settings above the table.
//

import FormatoCore
import Foundation
import ImagoColumns
import ImagoCore
import ShellExport
import TEMBase

package nonisolated enum ColumnFormat {
    // MARK: - Lengths

    /// "0.2754 nm" for a mean over many columns, "0.275 nm" for one: `digits` significant digits in the image's unit, or pixels.
    package static func length(_ pixels: Double, scale: ParticleScale, digits: Int = 3, locale: Locale = UnitDisplay.reader) -> String {
        "\(figures(pixels * scale.perPixel, digits: digits, locale: locale)) \(scale.unit)"
    }

    /// `value` with `digits` significant digits, its last zeros kept ("0.200"): they are known too.
    private static func figures(_ value: Double, digits: Int, locale: Locale) -> String {
        guard value.isFinite, value != 0 else { return UnitDisplay.number(value, digits: digits, locale: locale) }
        let exponent = String(format: "%.\(digits - 1)e", value).split(separator: "e").last.flatMap { Int($0) } ?? 0
        return UnitDisplay.fixed(value, places: digits - 1 - exponent, locale: locale)
    }

    /// No uncertainty is given smaller, in pixels: it is what a fit of a perfect image is good to.
    package static let leastUncertainty = 0.01

    /// An uncertainty with the digits it deserves, in the unit that makes it readable: "6 pm", "1.4 pm", "0.5 px".
    package static func uncertainty(_ pixels: Double, scale: ParticleScale, locale: Locale = UnitDisplay.reader) -> String {
        let value = rounded(max(pixels, leastUncertainty) * scale.perPixel)
        guard scale.isCalibrated else { return "\(UnitDisplay.number(value, digits: 2, locale: locale)) px" }
        let shown = UnitDisplay.pixelSize(value, unit: scale.unit, locale: locale)
        return "\(shown.number) \(shown.unit)"
    }

    /// One significant digit, two where the first is a 1: an uncertainty is not known better.
    static func rounded(_ value: Double) -> Double {
        guard value.isFinite, value != 0 else { return value }
        let first = Int(String(format: "%.1e", abs(value)).prefix(1)) ?? 0
        return Double(String(format: first == 1 ? "%.1e" : "%.0e", value)) ?? value
    }

    /// The decimal places `rounded` leaves: 4 for 0.0016, 3 for 0.006, 0 for 20.
    private static func places(_ uncertainty: Double) -> Int {
        guard uncertainty.isFinite, uncertainty > 0 else { return 0 }
        let parts = String(format: "%.1e", uncertainty).split(separator: "e")
        guard let exponent = parts.last.flatMap({ Int($0) }) else { return 0 }
        return max(0, (parts[0].hasPrefix("1") ? 1 : 0) - exponent)
    }

    /// "0.275 nm, −60°": a direction by its step and its angle, counter-clockwise from the right as the image is seen, from −90° to 90°.
    package static func direction(_ direction: ColumnDirection, scale: ParticleScale, locale: Locale = UnitDisplay.reader) -> String {
        "\(length(direction.length, scale: scale, locale: locale)), \(degrees(angle(direction), locale: locale))"
    }

    /// The direction's angle in degrees, above −90 and up to 90.
    package static func angle(_ direction: ColumnDirection) -> Double { angle(direction.vector) }

    package static func angle(_ vector: ColumnPosition) -> Double {
        var angle = atan2(-vector.y, vector.x) * 180 / .pi
        if angle > 90 { angle -= 180 } else if angle <= -90 { angle += 180 }
        return angle
    }

    private static func degrees(_ value: Double, locale: Locale) -> String {
        UnitDisplay.fixed(value, places: 0, locale: locale).replacingOccurrences(of: "-", with: "−") + "°"
    }

    // MARK: - The result line

    package static func count(_ report: ColumnReport) -> String { "\(report.columns.count) column\(report.columns.count == 1 ? "" : "s")" }

    /// "1007 columns · repeat 0.277 nm · positions repeat to ± 6 pm": the shortest step of the lattice, which is not the nearest distance in a dumbbell.
    package static func headline(_ report: ColumnReport, locale: Locale = UnitDisplay.reader) -> String {
        var parts = [count(report)]
        if let first = report.directions.first { parts.append("shortest repeat \(length(first.length, scale: report.scale, locale: locale))") }
        if let scatter = report.scatter { parts.append("positions good to ± \(uncertainty(scatter.position, scale: report.scale, locale: locale))") }
        return parts.joined(separator: " · ")
    }

    /// "Column 501: nearest 0.274 nm", and what its position is.
    package static func column(_ column: FoundColumn, in report: ColumnReport, locale: Locale = UnitDisplay.reader) -> (title: String, detail: String) {
        let title = "Column \(column.id)" + (column.nearest.map { ": nearest \(length($0, scale: report.scale, locale: locale))" } ?? "")
        guard column.isFitted else { return (title, "The fit failed: the position is the centre of mass, and there is no width") }
        guard let scatter = report.scatter else { return (title, "Position from a fit") }
        let good = uncertainty(scatter.position, scale: report.scale, locale: locale)
        if column.height < report.weakHeight { return (title, "Position from a fit. A weak column: less sure than the ± \(good) of the others") }
        return (title, "Position from a fit, good to about ± \(good)")
    }

    /// "Rows 0.2255 nm apart", and the range of the rows' means with the error of the two it names, or that they are all the same.
    package static func distances(_ distances: ColumnDistances, in report: ColumnReport, locale: Locale = UnitDisplay.reader) -> (title: String, detail: String) {
        let what = distances.kind == .rowToRow ? "Rows" : "Columns"
        let title = "\(what) \(length(distances.mean, scale: report.scale, digits: 4, locale: locale)) apart"
        var parts: [String] = []
        let rows = rowMeans(distances, in: report)
        if rows.count > 1, let low = rows.min(by: { $0.mean < $1.mean }), let high = rows.max(by: { $0.mean < $1.mean }) {
            if rows.allSatisfy({ abs($0.mean - distances.mean) <= 3 * $0.error }) {
                let errors = rows.map(\.error).sorted()
                parts.append("The means of all rows agree within three times their error, ± \(uncertainty(errors[errors.count / 2], scale: report.scale, locale: locale))")
            } else {
                let error = max(low.error, high.error)
                // The means have as many places as their error.
                let places = min(places(rounded(error * report.scale.perPixel)), 6)
                func mean(_ v: Double) -> String { UnitDisplay.fixed(v * report.scale.perPixel, places: places, locale: locale) }
                parts.append("Means of rows go from \(mean(low.mean)) to \(mean(high.mean)) \(report.scale.unit), each ± \(uncertainty(error, scale: report.scale, locale: locale))")
            }
        }
        if let one = report.uncertainty(of: distances.kind, direction: distances.direction) {
            parts.append("One distance alone: ± \(uncertainty(one, scale: report.scale, locale: locale))")
        }
        if distances.omitted > 0 { parts.append("Left out: \(distances.omitted) of \(distances.omitted + distances.links.count), where there is no one next row") }
        return (title, parts.joined(separator: ". "))
    }

    /// The mean of each row of three distances or more, in pixels, with its error: the spread of its values over the square root of their number, or what the
    /// scatter of the positions makes of it where that is more. The values of a row share the errors of its neighbour, and a few may agree by chance.
    package static func rowMeans(_ distances: ColumnDistances, in report: ColumnReport) -> [(position: Double, mean: Double, error: Double)] {
        let one = report.positionUncertainty(of: distances.kind, direction: distances.direction) ?? 0
        return distances.rows.filter { $0.count >= 3 }.map { row in
            let least = one * (2 / Double(row.count)).squareRoot()
            return (row.position, row.mean, max(row.standardError, least, 0.01))
        }
    }

    /// "εyy from −1.4 to +1.5 %", of the rows' means.
    package static func strain(_ map: ColumnStrainMap, _ component: ColumnStrainMap.Component, locale: Locale = UnitDisplay.reader) -> (title: String, detail: String) {
        let sure = map.rows(component).filter { $0.count >= 3 }.map(\.mean)
        let title = if let low = sure.min(), let high = sure.max() {
            "\(component.title) from \(amount(low, component, locale: locale)) to \(amount(high, component, locale: locale))\(joined(component))"
        } else {
            component.title
        }
        var parts = [map.reference == nil ? "Means of rows, against the whole image" : "Means of rows, against the box"]
        if let one = map.scatter(component) {
            let spread = "± \(UnitDisplay.number(rounded(one * factor(component)), digits: 2, locale: locale))\(joined(component))"
            // Only in a reference that is unstrained is the spread a column's own uncertainty.
            parts.append(map.reference == nil ? "Single columns spread by \(spread), real differences included" : "One column alone: \(spread)")
        }
        return (title, parts.joined(separator: ". "))
    }

    /// Strain is shown in percent, a rotation in degrees.
    package static func unit(_ component: ColumnStrainMap.Component) -> String { component == .rotation ? "°" : "%" }
    package static func factor(_ component: ColumnStrainMap.Component) -> Double { component == .rotation ? 180 / .pi : 100 }

    /// The unit behind a number: a space before a percent sign, none before a degree sign.
    private static func joined(_ component: ColumnStrainMap.Component) -> String { component == .rotation ? "°" : " %" }

    private static func amount(_ value: Double, _ component: ColumnStrainMap.Component, locale: Locale) -> String {
        let text = UnitDisplay.fixed(value * factor(component), places: 1, locale: locale)
        if text.hasPrefix("-") { return "−" + text.dropFirst() }
        return Double(String(format: "%.1f", value * factor(component))) == 0 ? text : "+" + text
    }

    // MARK: - What to know first

    /// Why something could not be made, as a sentence.
    package static func words(_ error: any Error) -> String {
        switch error as? ColumnError {
        case nil: (error as? any LocalizedError)?.errorDescription ?? "\(error)"
        case .circleTooLarge, .groupTooLarge: "The columns lie too far apart to be fitted. Crop the image, or bin it."
        case .noLattice: ColumnFailure.noLattice.errorDescription ?? ""
        case .noNeighbour: ColumnFailure.noColumns.errorDescription ?? ""
        case .nonFinitePixel, .nonPositivePixel, .parameter, .invalidColumn: "The columns could not be fitted in this image."
        }
    }

    /// More than one fit in twenty failed.
    package static func failsOften(_ report: ColumnReport) -> Bool { 20 * report.failedFits > report.columns.count }

    /// Whether the step has a result to build on: columns that repeat, whose fits mostly worked.
    package static func isSound(_ report: ColumnReport) -> Bool { !report.directions.isEmpty && !failsOften(report) }

    /// `notes`: the image's own, which say when it is a render.
    package static func warnings(_ report: ColumnReport, notes: [String] = []) -> [String] {
        var out: [String] = []
        let failed = report.failedFits
        if failed > 0 {
            out.append("\(failed) of \(report.columns.count) fits failed: " + (failed == 1 ? "that column has" : "those columns have")
                + " a centre of mass and no width")
        }
        if report.directions.isEmpty { out.append("The columns repeat in no direction, so there are no distances along rows and no strain") }
        if !report.scale.isCalibrated { out.append("The image has no scale: lengths are in pixels") }
        if ParticleFormat.renderNote(notes: notes) != nil {
            out.append("This image is a render: burnt-in labels and scale bars are pixels, and parts of them may count as columns")
        }
        if report.contrast == .reversed { out.append("The image has pixels near or below zero, so it was reversed instead of taking 1 / intensity") }
        return out
    }

    /// What holds for every result, for the help beside it.
    package static let notes = [
        "A position is the centre of a 2D Gaussian fitted to the column, not a pixel.",
        "How well positions repeat is read from the columns: how far each lies from the middle of its two neighbours in the row. The error a fit reports is "
            + "several times too small on most recorded images. A real alternation from column to column counts as scatter, and a jitter that moves whole rows is seen only in part.",
        "An error of the image's scale adds to every distance. It does not change a strain.",
        "Scan distortion and drift are part of both distances and strain.",
    ]

    // MARK: - Files

    private static func head(_ what: String, _ report: ColumnReport, fileName: String) -> [String] {
        func g(_ v: Double) -> String { CSVText.number(v) }
        let s = report.settings, scale = report.scale
        let distance = "\(report.search.separation) px\(s.separation == nil ? " (read from the image)" : "")"
        let added = report.columns.count(where: \.isAdded), deleted = report.found.count - (report.columns.count - added)
        let edits = report.edits.isEmpty ? "none" : "\(added) added, \(deleted) deleted"
        return ["# \(AppName.writer) atom columns, \(what), file: \(CSVText.headerValue(fileName))",
                "# columns: \(s.polarity.rawValue), \(pixels(report.contrast)); smallest distance \(distance); blur before the search \(g(report.search.blur)) px; weakest "
                    + "\(g(report.search.relativeThreshold)) of the brightest pixel; background levelled: \(s.levelsBackground ? "yes" : "no")",
                "# positions: 2D Gaussian fits in a circle of \(g(s.fitRadius)) of the distance to the nearest column (ImagoKit ImagoColumns, after Atomap)",
                "# changed by hand: \(edits)",
                "# a position repeats to: " + (report.scatter.map { "\(g($0.x)) px along x, \(g($0.y)) px along y (one standard deviation, from \($0.count) threes of neighbours)" }
                    ?? "not known (too few columns in rows)"),
                "# pixel size: " + (scale.isCalibrated ? "\(g(scale.perPixel)) \(scale.unit)" : "none (the image is not calibrated)")]
    }

    private static func pixels(_ contrast: ColumnContrast) -> String {
        switch contrast {
        case .recorded: "the image as recorded"
        case .raised: "the image less its lowest pixel, which is below zero"
        case .reciprocal: "searched and fitted as 1 / intensity"
        case .reversed: "searched and fitted with the intensity reversed"
        }
    }

    /// Every column: its place in pixels (the first pixel's middle is 0, 0) and in the image's unit, and its Gaussian. A failed fit has no width.
    package static func csv(_ report: ColumnReport, fileName: String) -> String {
        func g(_ v: Double) -> String { CSVText.number(v) }
        let scale = report.scale, u = scale.unit
        var lines = head("positions", report, fileName: fileName)
        lines.append("# x to the right, y down; widths are standard deviations and include the probe; angle of the larger width in degrees, counter-clockwise from the right")
        let inUnit = scale.isCalibrated ? ["x_\(u)", "y_\(u)", "sigma_major_\(u)", "sigma_minor_\(u)", "nearest_\(u)"] : []
        lines.append((["column", "x_px", "y_px", "sigma_major_px", "sigma_minor_px", "angle_deg", "volume", "nearest_px", "position_from", "added_by_hand"] + inUnit).joined(separator: ","))
        for c in report.columns {
            let a = c.column
            func width(_ v: Double) -> String { c.isFitted ? g(v) : "" }
            var cells = ["\(c.id)", g(a.x), g(a.y), width(a.majorSigma), width(a.minorSigma), width(a.majorAxisAngle * 180 / .pi), width(a.volume),
                         c.nearest.map(g) ?? "", c.isFitted ? "fit" : "centre of mass", c.isAdded ? "1" : "0"]
            if scale.isCalibrated {
                cells += [g(a.x * scale.perPixel), g(a.y * scale.perPixel), width(a.majorSigma * scale.perPixel), width(a.minorSigma * scale.perPixel),
                          c.nearest.map { g($0 * scale.perPixel) } ?? ""]
            }
            lines.append(cells.joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    package static func csv(_ distances: ColumnDistances, in report: ColumnReport, fileName: String) -> String {
        func g(_ v: Double) -> String { CSVText.number(v) }
        let scale = report.scale, along = report.directions[distances.direction]
        var lines = head(distances.kind == .rowToRow ? "distances from row to row" : "distances from column to column", report, fileName: fileName)
        lines.append("# along: step \(g(along.length)) px at \(g(angle(along))) degrees, counter-clockwise from the right")
        lines.append("# mean: \(g(distances.mean)) px, standard deviation \(g(distances.deviation)) px, \(distances.links.count) distances"
            + (distances.omitted > 0 ? "; \(distances.omitted) left out where there is no one next row" : ""))
        lines.append((["column", "from_x_px", "from_y_px", "to_x_px", "to_y_px", "distance_px"] + (scale.isCalibrated ? ["distance_\(scale.unit)"] : [])).joined(separator: ","))
        for d in distances.links {
            let cells = ["\(report.columns[d.column].id)", g(d.from.x), g(d.from.y), g(d.to.x), g(d.to.y), g(d.length)]
            lines.append((cells + (scale.isCalibrated ? [g(d.length * scale.perPixel)] : [])).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    package static func csv(_ map: ColumnStrainMap, in report: ColumnReport, fileName: String) -> String {
        func g(_ v: Double) -> String { CSVText.number(v) }
        var lines = head("strain", report, fileName: fileName)
        lines.append("# reference: \(ParticleRegion.text(map.reference)), the mean lattice of \(map.referenceCount) columns, strain 0")
        lines.append("# strain as a fraction, x to the right and y down; rotation in degrees, clockwise; neighbours: how many of a column's four were there")
        lines.append("column,x_px,y_px,exx,eyy,exy,rotation_deg,neighbours")
        for v in map.values {
            let c = report.columns[v.column]
            lines.append(["\(c.id)", g(c.column.x), g(c.column.y), g(v.strainCC), g(v.strainRR), g(v.strainRC), g(v.rotation * 180 / .pi), "\(v.neighbours)"].joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The method record of an export of this step (`exportKind`: "atom-columns-csv" and so on).
    package static func record(_ report: ColumnReport, distances: ColumnDistances? = nil, strain: ColumnStrainMap? = nil, app: MethodsRecord.Software,
                               source: MethodsRecord.Source, exportKind: String, drawn: [String] = []) -> MethodsRecord {
        let atomap = MethodsRecord.Software(name: "Atomap", version: "0.4.2")
        let s = report.settings
        func number(_ name: String, _ value: Double, _ units: String? = nil) -> MethodsRecord.Quantity {
            MethodsRecord.Quantity(name: name, value: .number(value), units: units)
        }
        func text(_ name: String, _ value: String) -> MethodsRecord.Quantity { MethodsRecord.Quantity(name: name, value: .text(value)) }
        var steps = [
            MethodsRecord.Step(name: "Atom columns found", method: "the brightest pixel of every neighbourhood", reference: atomap, settings: [
                text("columns", s.polarity.rawValue), text("pixels", pixels(report.contrast)),
                number("smallest distance", Double(report.search.separation), "px"), MethodsRecord.Quantity(name: "distance read from the image", value: .flag(s.separation == nil)),
                number("blur before the search", report.search.blur, "px"), number("weakest, of the brightest pixel", report.search.relativeThreshold),
                MethodsRecord.Quantity(name: "background levelled", value: .flag(s.levelsBackground)),
            ]),
            MethodsRecord.Step(name: "Positions", method: "a 2D Gaussian fitted to each column", reference: atomap,
                               settings: [number("circle, of the distance to the nearest column", s.fitRadius), number("changes by hand", Double(report.edits.count))]),
        ]
        var results = [number("columns", Double(report.columns.count)), number("failed fits", Double(report.failedFits))]
        if let scatter = report.scatter { results.append(number("positions repeat to", scatter.position, "px")) }
        if let distances {
            let along = report.directions[distances.direction]
            steps.append(MethodsRecord.Step(name: "Distances", method: distances.kind == .rowToRow ? "from each column to the line through the next row"
                                                : "from each column to the next in its row", reference: atomap,
                                            settings: [number("step of the direction", along.length, "px"), number("angle of the direction", angle(along), "°")]))
            results += [number("mean distance", distances.mean, "px"), number("standard deviation", distances.deviation, "px")]
        }
        if let strain {
            steps.append(MethodsRecord.Step(name: "Strain", method: "the steps to a column's four neighbours against the mean lattice of the reference", reference: nil,
                                            settings: [text("reference", ParticleRegion.text(strain.reference)), number("columns in the reference", Double(strain.referenceCount))]))
        }
        return MethodsRecord(app: app, room: "image", exportKind: exportKind, kits: ExportMethods.kits, references: [atomap], sources: [source],
                             steps: steps, results: results, drawn: drawn)
    }
}
