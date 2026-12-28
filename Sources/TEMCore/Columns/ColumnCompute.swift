//
//  ColumnCompute.swift
//  Role: the Atom Columns step's compute, on ImagoKit's ImagoColumns, which gives Atomap's numbers (M. Nord et al., Adv. Struct. Chem.
//        Imaging 3 (2017) 9): the points a search starts from, a 2D Gaussian fit of every column, the lattice's repeat directions, how
//        well the positions repeat, distances and strain. The kit works in pixels, and so do the results here; `ColumnFormat` writes them
//        in the image's unit.
//
//        A position is a fit, not a pixel. Its uncertainty here is the scatter of the columns about the middle of their neighbours
//        (`ColumnScatter`), never the fit's own error: that is several times too small on an image whose noise is blurred from pixel to pixel.
//

import Foundation
import ImagoColumns
import ImagoCore
import TEMBase

package nonisolated struct ColumnSettings: Codable, Equatable, Sendable {
    package enum Polarity: String, Codable, Sendable, CaseIterable, Identifiable {
        case bright, dark
        package var id: String { rawValue }
        package var title: String { self == .bright ? "Bright" : "Dark" }
    }

    package var polarity: Polarity = .bright
    /// The smallest distance between two columns, in pixels; nil: read from the image (`ColumnFinder.readSeparation`).
    package var separation: Int?
    /// The weakest column, as a fraction of the brightest pixel; nil: what the reading of the image says, Atomap's 0.02 mostly.
    package var weakest: Double?
    /// Subtracts the image's own blur before the search, for a wedge or an uneven background. The fit is of the image itself.
    package var levelsBackground = false
    /// The circle of pixels a column is fitted in, as a part of the distance to its nearest neighbour: Atomap's 0.4.
    package var fitRadius = 0.4

    /// The ranges the section and the agent door take.
    package static let separations = 1...200
    package static let fitRadii = 0.2...0.5

    package init() {}
}

/// A change made by hand: a place in pixels, so it can be made again on the columns of another search.
package nonisolated enum ColumnEdit: Codable, Equatable, Sendable {
    case add(x: Double, y: Double)
    case remove(x: Double, y: Double)
}

/// What a search starts from, shown while the settings are changed.
package nonisolated final class ColumnPreview: Sendable {
    package let settings: ColumnSettings
    /// The number of columns against the smallest distance.
    package let reading: ColumnFinder.SeparationReading
    /// The search the settings and the reading give; nil where the image gives no distance and none is set.
    package let search: ColumnFinder.Search?
    package let points: [ColumnPosition]
    package let contrast: ColumnContrast

    init(settings: ColumnSettings, reading: ColumnFinder.SeparationReading, search: ColumnFinder.Search?, points: [ColumnPosition], contrast: ColumnContrast) {
        self.settings = settings; self.reading = reading; self.search = search; self.points = points; self.contrast = contrast
    }
}

/// The pixels the columns are bright in.
package nonisolated enum ColumnContrast: String, Sendable {
    case recorded
    /// 1 / intensity, as Atomap's tutorial does for a bright-field image.
    case reciprocal
    /// The brightest pixel plus the darkest less each: for dark columns on an image with pixels at or below zero, which have no reciprocal.
    case reversed
}

/// One column of a report.
package nonisolated struct FoundColumn: Equatable, Sendable, Identifiable {
    /// Its number, from 1, brightest first; a column added by hand has the next one. It stays when others are deleted.
    package let id: Int
    package let column: AtomColumn
    package let isAdded: Bool
    /// To the nearest other column, in pixels.
    package let nearest: Double?

    package var isFitted: Bool { column.origin != .failedFit }
}

/// The columns of one search with the changes made by hand. Never changed: each change makes a new one, and views hold it by reference.
package nonisolated final class ColumnReport: Sendable {
    package let settings: ColumnSettings
    package let edits: [ColumnEdit]
    package let search: ColumnFinder.Search
    package let contrast: ColumnContrast
    package let width: Int
    package let height: Int
    package let scale: ParticleScale
    package let columns: [FoundColumn]
    /// The repeat directions, shortest first, at most `ColumnCompute.shownDirections`; none where the columns are no lattice.
    package let directions: [ColumnDirection]
    /// How well the positions repeat along the two shortest directions; nil where too few columns stand in rows.
    package let scatter: ColumnScatter.Value?
    /// The columns as they were found, before any change by hand.
    let found: [AtomColumn]
    private let indices: [Int: Int]

    init(settings: ColumnSettings, edits: [ColumnEdit], search: ColumnFinder.Search, contrast: ColumnContrast, width: Int, height: Int,
         scale: ParticleScale, columns: [FoundColumn], directions: [ColumnDirection], scatter: ColumnScatter.Value?, found: [AtomColumn]) {
        self.settings = settings; self.edits = edits; self.search = search; self.contrast = contrast
        self.width = width; self.height = height; self.scale = scale
        self.columns = columns; self.directions = directions; self.scatter = scatter; self.found = found
        indices = Dictionary(uniqueKeysWithValues: columns.enumerated().map { ($1.id, $0) })
    }

    package func column(_ id: Int) -> FoundColumn? { indices[id].map { columns[$0] } }
    package var failedFits: Int { columns.count { !$0.isFitted } }
    var atoms: [AtomColumn] { columns.map(\.column) }

    /// The second direction of a strain: the shortest at more than 20 degrees to the first.
    package var strainDirections: (a: Int, b: Int)? {
        guard let a = directions.first?.vector else { return nil }
        let b = directions.firstIndex { d in
            abs(a.x * d.vector.y - a.y * d.vector.x) > sin(20 * Double.pi / 180) * hypot(a.x, a.y) * d.length
        }
        return b.map { (0, $0) }
    }
}

/// The distances along one direction.
package nonisolated final class ColumnDistances: Sendable {
    package enum Kind: String, Codable, Sendable, CaseIterable, Identifiable {
        case columnToColumn, rowToRow
        package var id: String { rawValue }
        package var title: String { self == .columnToColumn ? "Column to column" : "Row to row" }
    }

    /// One distance in pixels, with its two ends: the column it is measured from, and the next one or the nearest point of the next row.
    package struct Link: Equatable, Sendable {
        package let column: Int
        package let from: ColumnPosition
        package let to: ColumnPosition
        package let length: Double
    }

    package let kind: Kind
    /// An index into the report's directions.
    package let direction: Int
    package let links: [Link]
    package let mean: Double
    /// The standard deviation of all distances: real differences and scatter together.
    package let deviation: Double
    /// The mean along each row, in order across the image.
    package let rows: [ColumnPlanes.PlaneMean]
    /// Distances left out because the two rows are pieces of one: a row that is broken where a column is missing.
    package let omitted: Int

    init(kind: Kind, direction: Int, links: [Link], mean: Double, deviation: Double, rows: [ColumnPlanes.PlaneMean], omitted: Int) {
        self.kind = kind; self.direction = direction; self.links = links; self.mean = mean; self.deviation = deviation; self.rows = rows
        self.omitted = omitted
    }
}

/// The strain at every column against a reference part of the image.
package nonisolated final class ColumnStrainMap: Sendable {
    /// x is to the right and y down the image; the rotation is positive clockwise as the image is seen: the FFT room's conventions.
    package enum Component: String, Codable, Sendable, CaseIterable, Identifiable {
        case exx, eyy, exy, rotation
        package var id: String { rawValue }
        package var title: String {
            switch self {
            case .exx: "εxx"
            case .eyy: "εyy"
            case .exy: "εxy"
            case .rotation: "Rotation"
            }
        }
    }

    package let reference: PixelCrop?
    package let values: [ColumnStrain.Value]
    /// How many columns of the reference have a value, and how much those scatter: what one column's value is good to.
    package let referenceCount: Int
    private let scatter: [Component: Double]
    private let rows: [Component: [ColumnPlanes.PlaneMean]]
    package let direction: Int

    init(reference: PixelCrop?, values: [ColumnStrain.Value], referenceCount: Int, scatter: [Component: Double],
         rows: [Component: [ColumnPlanes.PlaneMean]], direction: Int) {
        self.reference = reference; self.values = values; self.referenceCount = referenceCount
        self.scatter = scatter; self.rows = rows; self.direction = direction
    }

    package static func value(_ component: Component, of value: ColumnStrain.Value) -> Double {
        switch component {
        case .exx: value.strainCC
        case .eyy: value.strainRR
        case .exy: value.strainRC
        case .rotation: value.rotation
        }
    }

    /// The standard deviation inside the reference; nil with fewer than ten columns there.
    package func scatter(_ component: Component) -> Double? { scatter[component] }
    /// The mean along each row of the direction, in order across the image.
    package func rows(_ component: Component) -> [ColumnPlanes.PlaneMean] { rows[component] ?? [] }
}

package nonisolated enum ColumnFailure: Error, Equatable, LocalizedError {
    case noFiniteValues, unequalPixels, noSeparation, noColumns, tooManyColumns(Int), noLattice, oneDirection, emptyReference
    case alreadyThere, noFit

    package var errorDescription: String? {
        switch self {
        case .noFiniteValues: "The image holds no finite value."
        case .unequalPixels: "The pixels are not square, so distances and angles between columns would be wrong."
        case .noSeparation: "No smallest distance gives a steady number of columns here. Set Smallest Distance by hand until each column has one dot."
        case .noColumns: "No columns were found. Try a smaller distance, or Dark for a bright-field image."
        case .tooManyColumns(let count): "\(count) places look like columns, which is mostly noise. Set a larger Smallest Distance."
        case .noLattice: "The columns repeat in no direction, so there are no rows to measure along."
        case .oneDirection: "The columns repeat in one direction only, and a strain needs two."
        case .emptyReference: "The reference holds too few columns. Make it larger, or use the whole image."
        case .alreadyThere: "There is a column here already."
        case .noFit: "No column could be fitted here."
        }
    }
}

package nonisolated enum ColumnCompute {
    /// The directions kept: longer ones come broken into pieces.
    package static let shownDirections = 6
    /// The most columns fitted: an image of 8192 pixels with a column every 13.
    package static let largestCount = 400_000

    // MARK: - Finding

    /// The pixels the columns are fitted in, bright: a value that is not finite is read as the image's lowest.
    static func prepared(_ image: CalibratedImage, _ polarity: ColumnSettings.Polarity) throws -> (image: Micrograph, contrast: ColumnContrast) {
        if image.hasSquarePixels == false { throw ColumnFailure.unequalPixels }
        var pixels = image.pixels
        guard let range = ParticleCompute.range(pixels) else { throw ColumnFailure.noFiniteValues }
        for i in pixels.indices where !pixels[i].isFinite { pixels[i] = range.lowerBound }
        let recorded = try Micrograph(width: image.width, height: image.height, pixels: pixels)
        guard polarity == .dark else { return (recorded, .recorded) }
        if range.lowerBound > 0 { return (try ColumnFinder.reciprocal(of: recorded), .reciprocal) }
        let sum = Double(range.lowerBound) + Double(range.upperBound)
        return (try Micrograph(width: image.width, height: image.height, pixels: pixels.map { Float(sum - Double($0)) }), .reversed)
    }

    /// The points a search with these settings starts from. `reading` is an earlier preview's, for settings that differ from it only in what the
    /// reading does not depend on (`readsTheSame`), so moving Smallest Distance reads the image once.
    package static func preview(_ image: CalibratedImage, settings: ColumnSettings, earlier: ColumnPreview? = nil) throws -> ColumnPreview {
        let (bright, contrast) = try prepared(image, settings.polarity)
        return try preview(bright, contrast, settings: settings, earlier: earlier)
    }

    private static func preview(_ bright: Micrograph, _ contrast: ColumnContrast, settings: ColumnSettings, earlier: ColumnPreview?) throws -> ColumnPreview {
        try Task.checkCancellation()
        let level = settings.levelsBackground ? try ColumnFinder.subtractingBackground(of: bright) : bright
        try Task.checkCancellation()
        let reading = if let earlier, readsTheSame(earlier.settings, settings) {
            earlier.reading
        } else {
            try ColumnFinder.readSeparation(of: level, relativeThreshold: settings.weakest ?? standardThreshold)
        }
        var search = reading.suggestion
        if let separation = settings.separation {
            search = ColumnFinder.Search(separation: separation, blur: reading.suggestion?.blur ?? 0,
                                         relativeThreshold: settings.weakest ?? reading.suggestion?.relativeThreshold ?? standardThreshold)
        } else if let weakest = settings.weakest {
            search?.relativeThreshold = weakest
        }
        try Task.checkCancellation()
        let points = try search.map { try ColumnFinder.find(in: level, by: $0).map(\.position) } ?? []
        return ColumnPreview(settings: settings, reading: reading, search: search, points: points, contrast: contrast)
    }

    private static let standardThreshold = 0.02

    private static func readsTheSame(_ a: ColumnSettings, _ b: ColumnSettings) -> Bool {
        a.polarity == b.polarity && a.weakest == b.weakest && a.levelsBackground == b.levelsBackground
    }

    /// Finds and fits the columns, then makes the changes made by hand again. One that no longer applies (the column is not there, or is there
    /// already) is passed over.
    package static func find(_ image: CalibratedImage, settings: ColumnSettings, edits: [ColumnEdit] = [], earlier: ColumnPreview? = nil) throws -> ColumnReport {
        let (bright, contrast) = try prepared(image, settings.polarity)
        let start = try preview(bright, contrast, settings: settings, earlier: earlier)
        guard let search = start.search else { throw ColumnFailure.noSeparation }
        guard start.points.count > 1 else { throw ColumnFailure.noColumns }
        guard start.points.count <= largestCount else { throw ColumnFailure.tooManyColumns(start.points.count) }
        try Task.checkCancellation()
        let columns = start.points.map(AtomColumn.init)
        let neighbours = try ColumnNeighbours(of: columns)
        let centred = try ColumnRefinement.centreOfMass(columns, neighbours: neighbours, in: bright)
        let found = try ColumnRefinement.gaussian(centred, neighbours: neighbours, in: bright, mask: .neighbourFraction(settings.fitRadius))
        try Task.checkCancellation()
        return try report(found, edits: edits, bright: bright, settings: settings, search: search, contrast: contrast, scale: ParticleCompute.scale(of: image))
    }

    /// `report` with other changes made by hand, from its own columns as they were found. The last one's failure is thrown when it adds a column that
    /// cannot be: the person has just asked for it.
    package static func edited(_ report: ColumnReport, edits: [ColumnEdit], image: CalibratedImage) throws -> ColumnReport {
        let needsPixels = edits.contains { if case .add = $0 { true } else { false } }
        let bright = needsPixels ? try prepared(image, report.settings.polarity).image : nil
        let isNew = edits.count > report.edits.count
        return try self.report(report.found, edits: edits, bright: bright, settings: report.settings, search: report.search, contrast: report.contrast,
                               scale: report.scale, size: (report.width, report.height), throwsLast: isNew)
    }

    private static func report(_ found: [AtomColumn], edits: [ColumnEdit], bright: Micrograph?, settings: ColumnSettings, search: ColumnFinder.Search,
                               contrast: ColumnContrast, scale: ParticleScale, size: (Int, Int)? = nil, throwsLast: Bool = false) throws -> ColumnReport {
        var kept = found.enumerated().map { (id: $0 + 1, column: $1, isAdded: false) }
        // Columns stand at about this distance: the median to the nearest neighbour, as found.
        let spacing = try medianNearest(found) ?? Double(search.separation)
        var next = found.count + 1
        for (k, edit) in edits.enumerated() {
            switch edit {
            case .remove(let x, let y):
                let near = kept.indices.min { hypot(kept[$0].column.x - x, kept[$0].column.y - y) < hypot(kept[$1].column.x - x, kept[$1].column.y - y) }
                if let near, hypot(kept[near].column.x - x, kept[near].column.y - y) < spacing / 2 { kept.remove(at: near) }
            case .add(let x, let y):
                guard let bright else { continue }
                do {
                    let column = try fitted(x: x, y: y, spacing: spacing, among: kept.map(\.column), fitRadius: settings.fitRadius, in: bright)
                    kept.append((next, column, true))
                } catch let failure as ColumnFailure {
                    if throwsLast, k == edits.count - 1 { throw failure }
                }
                // The number is taken also when the column could not be, so the others keep theirs through an undo.
                next += 1
            }
        }
        let atoms = kept.map(\.column)
        let nearest = try nearestDistances(atoms)
        let columns = kept.enumerated().map { FoundColumn(id: $1.id, column: $1.column, isAdded: $1.isAdded, nearest: nearest[$0]) }
        try Task.checkCancellation()
        var directions: [ColumnDirection] = []
        do {
            directions = try Array(ColumnPlanes.directions(of: atoms).prefix(shownDirections))
        } catch ColumnError.noLattice {}
        let scatter = try ColumnScatter.value(of: atoms, along: Array(directions.prefix(2)))
        return ColumnReport(settings: settings, edits: edits, search: search, contrast: contrast, width: size?.0 ?? bright?.width ?? 0,
                            height: size?.1 ?? bright?.height ?? 0, scale: scale, columns: columns, directions: directions, scatter: scatter, found: found)
    }

    /// A column fitted where a person tapped: from the brightest pixel within a quarter of a spacing, by the course every column takes, in the circle its
    /// nearest neighbour or the usual spacing gives.
    private static func fitted(x: Double, y: Double, spacing: Double, among columns: [AtomColumn], fitRadius: Double, in image: Micrograph) throws -> AtomColumn {
        guard x >= 0, y >= 0, x <= Double(image.width - 1), y <= Double(image.height - 1) else { throw ColumnFailure.noFit }
        let reach = max(1, Int(spacing / 4)), px = Int(x.rounded()), py = Int(y.rounded())
        var start = (x: px, y: py)
        for row in max(0, py - reach)...min(image.height - 1, py + reach) {
            for column in max(0, px - reach)...min(image.width - 1, px + reach)
            where image.pixels[row * image.width + column] > image.pixels[start.y * image.width + start.x] { start = (column, row) }
        }
        func distance(_ c: AtomColumn) -> Double { columns.map { hypot($0.x - c.x, $0.y - c.y) }.min() ?? .infinity }
        let first = AtomColumn(x: Double(start.x), y: Double(start.y))
        guard distance(first) > spacing / 4 else { throw ColumnFailure.alreadyThere }
        let room = min(spacing, distance(first))
        let alone = try ColumnNeighbours(of: [first])
        let centred = try ColumnRefinement.centreOfMass([first], neighbours: alone, in: image, mask: .radius(max(1, 0.25 * room)))
        let fit = try ColumnRefinement.gaussian(centred, neighbours: alone, in: image, mask: .radius(max(2, fitRadius * room)))[0]
        guard fit.origin != .failedFit, hypot(fit.x - x, fit.y - y) < spacing / 2 else { throw ColumnFailure.noFit }
        guard distance(fit) > spacing / 4 else { throw ColumnFailure.alreadyThere }
        return fit
    }

    private static func nearestDistances(_ columns: [AtomColumn]) throws -> [Double?] {
        guard columns.count > 1 else { return columns.map { _ in nil } }
        let near = try ColumnNeighbours(of: columns, count: 1)
        return columns.indices.map { i in near.of(i).first.map { hypot(columns[$0].x - columns[i].x, columns[$0].y - columns[i].y) } }
    }

    /// The middle distance to the nearest neighbour, in pixels.
    package static func medianNearest(_ columns: [AtomColumn]) throws -> Double? {
        let sorted = try nearestDistances(columns).compactMap(\.self).sorted()
        return sorted.isEmpty ? nil : sorted[sorted.count / 2]
    }

    // MARK: - Distances

    package static func distances(_ report: ColumnReport, kind: ColumnDistances.Kind, direction index: Int) throws -> ColumnDistances {
        guard report.directions.indices.contains(index) else { throw ColumnFailure.noLattice }
        let direction = report.directions[index], atoms = report.atoms
        var distances: [ColumnPlanes.Distance]
        var omitted = 0
        switch kind {
        case .columnToColumn: distances = try ColumnPlanes.columnDistances(atoms, along: direction)
        case .rowToRow:
            distances = try ColumnPlanes.planeDistances(atoms, along: direction)
            // Two rows this close would hold columns nearer to each other than any are, unless a row's step is nearly twice the nearest distance:
            // they are one row in pieces.
            if let nearest = try medianNearest(atoms), direction.length < 1.9 * nearest {
                let all = distances.count
                distances.removeAll { $0.distance < nearest / 4 }
                omitted = all - distances.count
            }
        }
        guard !distances.isEmpty else { throw ColumnFailure.noLattice }
        let links = distances.map { d in
            let from = atoms[d.column].position
            // The kit gives the middle between the two ends.
            return ColumnDistances.Link(column: d.column, from: from, to: ColumnPosition(x: 2 * d.x - from.x, y: 2 * d.y - from.y), length: d.distance)
        }
        let (mean, deviation) = statistics(distances.map(\.distance))
        return ColumnDistances(kind: kind, direction: index, links: links, mean: mean, deviation: deviation,
                               rows: try ColumnPlanes.means(of: distances, over: atoms, along: direction), omitted: omitted)
    }

    /// The mean and the standard deviation (of a sample; 0 for one value).
    private static func statistics(_ values: [Double]) -> (mean: Double, deviation: Double) {
        let n = Double(values.count), mean = values.reduce(0, +) / n
        guard values.count > 1 else { return (mean, 0) }
        return (mean, (values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / (n - 1)).squareRoot())
    }

    // MARK: - Strain

    /// The strain against the mean lattice of the columns in `reference` (nil: of all of them). The chart's rows run along `rows`, an index into the directions.
    package static func strain(_ report: ColumnReport, reference: PixelCrop?, rows direction: Int = 0) throws -> ColumnStrainMap {
        guard report.directions.indices.contains(direction) else { throw ColumnFailure.noLattice }
        guard let (a, b) = report.strainDirections else { throw ColumnFailure.oneDirection }
        let atoms = report.atoms, first = report.directions[a], second = report.directions[b]
        let region = ParticleRegion.clamped(reference, width: report.width, height: report.height)
        /// A pixel reaches half a pixel to each side of its middle.
        func isInside(_ c: AtomColumn) -> Bool {
            guard let region else { return true }
            return c.x >= Double(region.col) - 0.5 && c.y >= Double(region.row) - 0.5
                && c.x < Double(region.col + region.width) - 0.5 && c.y < Double(region.row + region.height) - 0.5
        }
        // Too few steps, and the reference would be as uncertain as a single column.
        guard atoms.count(where: isInside) >= 6 else { throw ColumnFailure.emptyReference }
        let lattice: ColumnStrain.Reference
        do {
            lattice = try ColumnStrain.Reference(atoms, a: first, b: second, where: isInside)
        } catch ColumnError.parameter {
            throw ColumnFailure.emptyReference
        }
        let values = try ColumnStrain.values(atoms, a: first, b: second, reference: lattice)
        guard !values.isEmpty else { throw ColumnFailure.noLattice }
        let inside = values.filter { isInside(atoms[$0.column]) }
        var scatter: [ColumnStrainMap.Component: Double] = [:], means: [ColumnStrainMap.Component: [ColumnPlanes.PlaneMean]] = [:]
        for component in ColumnStrainMap.Component.allCases {
            if inside.count >= 10 { scatter[component] = statistics(inside.map { ColumnStrainMap.value(component, of: $0) }).deviation }
            var each = [Double](repeating: .nan, count: atoms.count)
            for v in values { each[v.column] = ColumnStrainMap.value(component, of: v) }
            means[component] = try ColumnPlanes.means(of: each, over: atoms, along: report.directions[direction])
        }
        return ColumnStrainMap(reference: region, values: values, referenceCount: inside.count, scatter: scatter, rows: means, direction: direction)
    }
}
