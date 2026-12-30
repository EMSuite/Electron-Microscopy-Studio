//
//  ColumnPicture.swift
//  Role: what the Atom Columns step draws on the picture and in its chart, and the rows of its table, as plain values: the Mac's and the iPad's
//        views draw the same marks in the same colours, and a test holds them. Places are image pixels, a pixel's middle at a whole number.
//        Marks of one colour are one group, so a thousand of them cost a few strokes and not a thousand.
//

import Foundation
import ImagoColumns
import ImagoCore
import TEMBase

/// What a colour scale spans: white in the middle, the diverging map to both sides.
package nonisolated struct ColumnRange: Equatable, Sendable {
    package let middle: Double
    package let reach: Double
    package let unit: String

    package init(middle: Double, reach: Double, unit: String) { self.middle = middle; self.reach = reach; self.unit = unit }

    package var low: Double { middle - reach }
    package var high: Double { middle + reach }

    /// The least of 1, 1.5, 2, 3, 5 and 7.5 times a power of ten that is not under `value`: ends of a scale a person can read.
    package static func readable(_ value: Double) -> Double {
        guard value.isFinite, value > 0 else { return 1 }
        let power = pow(10, floor(log10(value)))
        let factor = [1, 1.5, 2, 3, 5, 7.5].first { $0 * power >= value * (1 - 1e-9) } ?? 10
        return factor * power
    }

    /// `middle` to a hundredth of the reach's first digit: the ends read 0.255 and not 0.25501, and no colour moves by more than a shade.
    package static func readable(middle: Double, reach: Double) -> Double {
        guard middle.isFinite, reach.isFinite, reach > 0 else { return middle }
        let perUnit = pow(10, 2 - floor(log10(reach)))
        return (middle * perUnit).rounded() / perUnit
    }
}

/// The marks of one view of the step. Made once for a result and drawn at any zoom.
package nonisolated final class ColumnPicture: Sendable {
    package struct Line: Equatable, Sendable {
        package let from: ImagePoint
        package let to: ImagePoint
        package init(from: ImagePoint, to: ImagePoint) { self.from = from; self.to = to }
    }

    /// Lines of one colour: `shade` counts along the diverging map from 0 to `shades` − 1.
    package struct Group: Sendable {
        package let shade: Int
        package let lines: [Line]
    }

    package struct Ellipse: Equatable, Sendable {
        package let centre: ImagePoint
        /// Half the axes: twice the Gaussian's two widths.
        package let major: Double, minor: Double
        /// The larger axis, in radians counter-clockwise from the right as the image is seen.
        package let angle: Double

        package init(centre: ImagePoint, major: Double, minor: Double, angle: Double) {
            self.centre = centre; self.major = major; self.minor = minor; self.angle = angle
        }
    }

    /// An odd number, so there is a white one in the middle.
    package static let shades = 65

    /// Columns without a colour of their own: the points a search starts from, or the fitted positions.
    package let dots: [ImagePoint]
    package let ellipses: [Ellipse]
    /// Columns whose fit failed: there is a centre of mass and no width.
    package let failed: [ImagePoint]
    package let groups: [Group]
    package let range: ColumnRange?
    /// The width of a coloured mark in image pixels: a line's, or a disc's diameter where a line's two ends are one place.
    package let markWidth: Double
    /// The usual distance to the nearest column in pixels; the ellipses are drawn once it is wide enough on screen.
    package let spacing: Double

    private init(dots: [ImagePoint] = [], ellipses: [Ellipse] = [], failed: [ImagePoint] = [], groups: [Group] = [], range: ColumnRange? = nil,
                 markWidth: Double = 0, spacing: Double = 0) {
        self.dots = dots; self.ellipses = ellipses; self.failed = failed; self.groups = groups; self.range = range
        self.markWidth = markWidth; self.spacing = spacing
    }

    /// The points a search would start from.
    package convenience init(_ preview: ColumnPreview) { self.init(dots: preview.points.map(Self.point)) }

    /// The fitted columns.
    package convenience init(_ report: ColumnReport) {
        let fitted = report.columns.filter(\.isFitted)
        self.init(dots: fitted.map { Self.point($0.column.position) }, ellipses: fitted.map { Self.ellipse($0.column) },
                  failed: report.columns.filter { !$0.isFitted }.map { Self.point($0.column.position) }, spacing: Self.spacing(report))
    }

    /// The distances, each a line shortened at both ends so it touches no other, coloured by its length around the mean.
    package convenience init(_ distances: ColumnDistances, in report: ColumnReport) {
        let scale = report.scale.perPixel, spacing = Self.spacing(report)
        // Two standard deviations: one odd distance does not take the colour from all others.
        let reach = ColumnRange.readable(max(2 * distances.deviation, 1e-3 * distances.mean) * scale)
        let range = ColumnRange(middle: ColumnRange.readable(middle: distances.mean * scale, reach: reach), reach: reach, unit: report.scale.unit)
        let lines = distances.links.map { link in
            (value: link.length * scale, line: Self.shortened(from: Self.point(link.from), to: Self.point(link.to)))
        }
        self.init(groups: Self.grouped(lines, range), range: range, markWidth: 0.3 * min(spacing, distances.mean), spacing: spacing)
    }

    /// The strain or rotation: a disc on every column that has one, white where it is as the reference.
    package convenience init(_ map: ColumnStrainMap, _ component: ColumnStrainMap.Component, in report: ColumnReport) {
        let factor = ColumnFormat.factor(component), spacing = Self.spacing(report)
        let values = map.values.map { value in
            (value: factor * ColumnStrainMap.value(component, of: value), line: Self.dot(at: Self.point(report.columns[value.column].column.position)))
        }
        let sorted = values.map { abs($0.value) }.sorted()
        let reach = sorted.isEmpty ? 1 : ColumnRange.readable(max(sorted[(sorted.count - 1) * 49 / 50], 0.01))
        let range = ColumnRange(middle: 0, reach: reach, unit: ColumnFormat.unit(component))
        self.init(groups: Self.grouped(values, range), range: range, markWidth: 0.7 * spacing, spacing: spacing)
    }

    // MARK: How it is drawn, in points on screen

    /// How dark the image is under coloured marks, so that white among them is seen.
    package static let dimming = 0.45
    /// How far from a column a press still means it.
    package static let reach = 12.0

    /// Whether neighbours are far enough apart on screen for their ellipses to stand free of each other.
    package func showsEllipses(pointsPerPixel: Double) -> Bool { !ellipses.isEmpty && spacing * pointsPerPixel > 58 }

    /// The width of a coloured mark: it grows with the image, stays visible in a small one and does not cover a large one.
    package func width(pointsPerPixel: Double) -> Double { min(max(markWidth * pointsPerPixel, 2.5), 24) }

    package static func ellipse(_ column: AtomColumn) -> Ellipse {
        Ellipse(centre: point(column.position), major: 2 * column.majorSigma, minor: 2 * column.minorSigma, angle: column.majorAxisAngle)
    }

    private static func point(_ place: ColumnPosition) -> ImagePoint { ImagePoint(x: place.x, y: place.y) }

    private static func dot(at place: ImagePoint) -> Line { Line(from: place, to: place) }

    private static func shortened(from a: ImagePoint, to b: ImagePoint) -> Line {
        let dx = 0.22 * (b.x - a.x), dy = 0.22 * (b.y - a.y)
        return Line(from: ImagePoint(x: a.x + dx, y: a.y + dy), to: ImagePoint(x: b.x - dx, y: b.y - dy))
    }

    private static func spacing(_ report: ColumnReport) -> Double {
        let sorted = report.columns.compactMap(\.nearest).sorted()
        return sorted.isEmpty ? 0 : sorted[sorted.count / 2]
    }

    /// The shade of a value; one beyond the scale has the scale's end.
    package static func shade(_ value: Double, _ range: ColumnRange) -> Int {
        let along = (value - range.low) / (2 * range.reach) * Double(shades - 1)
        return along.isFinite ? Int(min(max(along, 0), Double(shades - 1)).rounded()) : shades / 2
    }

    private static func grouped(_ marks: [(value: Double, line: Line)], _ range: ColumnRange) -> [Group] {
        var lines = [[Line]](repeating: [], count: shades)
        for mark in marks where mark.value.isFinite { lines[shade(mark.value, range)].append(mark.line) }
        return lines.indices.filter { !lines[$0].isEmpty }.map { Group(shade: $0, lines: lines[$0]) }
    }
}

/// The step's chart: a curve before the search, the means of the rows after it.
package nonisolated struct ColumnChart: Equatable, Sendable {
    package struct Point: Equatable, Sendable, Identifiable {
        package let id: Int
        package let x: Double
        package let y: Double
        /// What `y` is good to, one standard deviation; nil where it is a count.
        package let error: Double?
    }

    package let points: [Point]
    package let xTitle: String
    package let yTitle: String
    /// The place on x that is chosen: the smallest distance a search uses.
    package let chosen: Double?
    /// A line at zero belongs in it: strain.
    package let marksZero: Bool
    /// What the bars are and what is in the numbers, for the line below the chart.
    package let note: String

    /// How many columns there are against the smallest distance: a person picks one where the curve is flat. The reading
    /// counts in one inner part of the image for all of them, so there are fewer than a search finds.
    package init(_ preview: ColumnPreview, scale: ParticleScale) {
        points = zip(preview.reading.separations, preview.reading.counts).enumerated().map { index, pair in
            Point(id: index, x: Double(pair.0) * scale.perPixel, y: Double(pair.1), error: nil)
        }
        xTitle = "Smallest distance (\(scale.unit))"
        yTitle = "Columns away from the edges"
        chosen = preview.search.map { Double($0.separation) * scale.perPixel }
        marksZero = false
        note = ""
    }

    package init(_ distances: ColumnDistances, in report: ColumnReport) {
        let across = Across(report, direction: distances.direction), scale = report.scale
        // From a row to the next: the point stands in the middle of the gap it is of.
        let rows = ColumnFormat.rowMeans(distances, in: report).map { row in
            (position: distances.kind == .rowToRow ? row.position + row.mean / 2 : row.position, mean: row.mean, error: row.error)
        }
        points = across.points(rows, by: scale.perPixel)
        xTitle = across.title
        yTitle = "\(distances.kind.title) (\(scale.unit)), mean of each row"
        chosen = nil
        marksZero = false
        note = "Bars: the error of each row's mean. An error of the image's scale and distortion of the scan are part of every distance."
    }

    package init(_ map: ColumnStrainMap, _ component: ColumnStrainMap.Component, in report: ColumnReport) {
        let across = Across(report, direction: map.direction)
        let rows = map.rows(component).filter { $0.count >= 3 }.map { (position: $0.position, mean: $0.mean, error: $0.standardError) }
        points = across.points(rows, by: ColumnFormat.factor(component))
        xTitle = across.title
        yTitle = "\(component.title) (\(ColumnFormat.unit(component))), mean of each row"
        chosen = nil
        marksZero = true
        note = "Bars: the error of each row's mean. Distortion of the scan is part of the strain."
    }

    /// Where a row lies on the chart: from the left of the image to the right where the rows are steep, from the top down where they are flat, so
    /// that a layer is on the same side in both. The kit counts from one end or the other, as the direction happens to point.
    private struct Across {
        let title: String
        private let perPixel: Double
        /// From the kit's first row to its last in pixels, where it counts the other way round; nil where it counts as the chart does.
        private let end: Double?

        init(_ report: ColumnReport, direction: Int) {
            let v = report.directions[direction].vector, length = hypot(v.x, v.y)
            // The way the kit's positions grow, at right angles to the rows.
            let way = (x: -v.y / length, y: v.x / length)
            let isSteep = abs(v.y) > abs(v.x)
            title = "Across the rows, from the \(isSteep ? "left" : "top") (\(report.scale.unit))"
            perPixel = report.scale.perPixel
            if (isSteep ? way.x : way.y) < 0 {
                let along = report.directions[direction].planes.map { row in
                    row.reduce(0) { $0 + report.columns[$1].column.x * way.x + report.columns[$1].column.y * way.y } / Double(row.count)
                }
                end = (along.max() ?? 0) - (along.first ?? 0)
            } else {
                end = nil
            }
        }

        func points(_ rows: [(position: Double, mean: Double, error: Double)], by factor: Double) -> [Point] {
            let ordered = end == nil ? rows : rows.reversed()
            return ordered.enumerated().map { index, row in
                Point(id: index, x: (end.map { $0 - row.position } ?? row.position) * perPixel, y: row.mean * factor, error: row.error.isFinite ? row.error * factor : nil)
            }
        }
    }

    /// One axis: where it begins and ends, its numbers, and how many decimals they all have.
    package struct Axis: Equatable, Sendable {
        package let domain: ClosedRange<Double>
        package let ticks: [Double]
        package let places: Int

        /// `isWhole`: the axis ends on numbers of its own; else where the values do.
        package init(_ values: [Double], isWhole: Bool) {
            let least = values.min() ?? 0, most = values.max() ?? 1
            // Equal values, or one alone, still get an axis around them.
            let low = most > least ? least : least - max(abs(least) * 0.01, 1e-3), high = most > least ? most : most + max(abs(most) * 0.01, 1e-3)
            let raw = (high - low) / 5, power = pow(10, floor(log10(raw)))
            let step = ([1, 2, 5].first { $0 * power >= raw * (1 - 1e-9) } ?? 10) * power
            let slack = 1e-9 * (high - low)
            let first = isWhole ? floor((low + slack) / step) : ceil((low - slack) / step), last = isWhole ? ceil((high - slack) / step) : floor((high + slack) / step)
            ticks = first <= last ? stride(from: first, through: last, by: 1).map { $0 * step } : []
            domain = isWhole ? first * step...last * step : low...high
            places = min(max(-Int(floor(log10(step) + 1e-9)), 0), 9)
        }

        package func text(_ value: Double, locale: Locale = UnitDisplay.reader) -> String {
            UnitDisplay.fixed(value, places: places, locale: locale).replacingOccurrences(of: "-", with: "−")
        }
    }

    package var xAxis: Axis { Axis(points.map(\.x), isWhole: false) }

    /// With room for the bars, and zero where it means something: a count and a strain.
    package var yAxis: Axis {
        let ends = points.flatMap { [$0.y - ($0.error ?? 0), $0.y + ($0.error ?? 0)] }
        return Axis(marksZero || chosen != nil ? ends + [0] : ends, isWhole: true)
    }
}

/// A column as the table shows it, lengths in the image's unit.
package nonisolated struct ColumnRow: Equatable, Hashable, Sendable, Identifiable {
    package let id: Int
    package let x: Double
    package let y: Double
    /// The two widths of the Gaussian, one standard deviation; nil where the fit failed.
    package let major: Double?
    package let minor: Double?
    package let nearest: Double?
    package let note: String

    package init(_ column: FoundColumn, scale: ParticleScale) {
        id = column.id
        x = column.column.x * scale.perPixel
        y = column.column.y * scale.perPixel
        major = column.isFitted ? column.column.majorSigma * scale.perPixel : nil
        minor = column.isFitted ? column.column.minorSigma * scale.perPixel : nil
        nearest = column.nearest.map { $0 * scale.perPixel }
        note = [column.isAdded ? "added" : nil, column.isFitted ? nil : "fit failed"].compactMap(\.self).joined(separator: ", ")
    }

    package static func rows(_ report: ColumnReport) -> [ColumnRow] { report.columns.map { ColumnRow($0, scale: report.scale) } }

    // For a table's sorting, which wants a value for every row.
    package var majorOrder: Double { major ?? -1 }
    package var minorOrder: Double { minor ?? -1 }
    package var nearestOrder: Double { nearest ?? -1 }

    /// The rows by one of their numbers, equal ones as they were. By plain numbers: comparing key paths takes a second for a hundred thousand rows.
    package static func sorted(_ rows: [ColumnRow], by value: (ColumnRow) -> Double, descending: Bool) -> [ColumnRow] {
        let keys = rows.map(value)
        let order = descending ? rows.indices.sorted { keys[$0] != keys[$1] ? keys[$0] > keys[$1] : $0 < $1 }
            : rows.indices.sorted { keys[$0] != keys[$1] ? keys[$0] < keys[$1] : $0 < $1 }
        return order.map { rows[$0] }
    }
}

/// The table's titles and cells, the same on screen and copied.
package nonisolated enum ColumnTableFormat {
    package static func titles(unit: String) -> [String] {
        ["Column", "x (\(unit))", "y (\(unit))", "Larger Width (\(unit))", "Smaller Width (\(unit))", "Nearest (\(unit))", "Note"]
    }

    /// Decimals down to a tenth of a pixel and beyond, not to where only noise is.
    package static func places(_ scale: ParticleScale) -> Int {
        guard scale.perPixel > 0, scale.perPixel.isFinite else { return 1 }
        return min(max(1 - Int(floor(log10(scale.perPixel))), 0), 6)
    }

    /// A length in the image's unit; a width that a failed fit does not have is a dash.
    package static func length(_ value: Double?, _ scale: ParticleScale, locale: Locale = UnitDisplay.reader) -> String {
        value.map { UnitDisplay.fixed($0, places: places(scale), locale: locale) } ?? UnitDisplay.noValue
    }

    package static func cells(_ row: ColumnRow, _ scale: ParticleScale, locale: Locale = UnitDisplay.reader) -> [String] {
        ["\(row.id)"] + [row.x, row.y, row.major, row.minor, row.nearest].map { length($0, scale, locale: locale) } + [row.note]
    }
}
