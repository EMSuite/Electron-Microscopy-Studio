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

package nonisolated struct ColumnSettings: Equatable, Sendable {
    package enum Polarity: String, Sendable, CaseIterable, Identifiable {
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
package nonisolated enum ColumnEdit: Equatable, Sendable {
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
    /// The image less its lowest pixel, where that is below zero: the weakest column is a fraction of the brightest pixel, counted from zero.
    case raised
    /// 1 / intensity, as Atomap's tutorial does for a bright-field image.
    case reciprocal
    /// The brightest pixel less each: for dark columns on an image with pixels below, at or next to zero, whose reciprocal is no picture of the columns.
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

    package init(id: Int, column: AtomColumn, isAdded: Bool, nearest: Double?) {
        self.id = id; self.column = column; self.isAdded = isAdded; self.nearest = nearest
    }

    package var isFitted: Bool { column.origin != .failedFit }
    /// The Gaussian's height above its background, in the units of the pixels it was fitted in.
    var height: Double { column.volume / (2 * .pi * column.sigmaX * column.sigmaY) }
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
    /// A column under half as high as the middle one is less sure than `scatter`, which the strong ones decide.
    package let weakHeight: Double
    /// The columns as they were found, before any change by hand.
    let found: [AtomColumn]
    private let indices: [Int: Int]

    package init(settings: ColumnSettings, edits: [ColumnEdit], search: ColumnFinder.Search, contrast: ColumnContrast, width: Int, height: Int,
         scale: ParticleScale, columns: [FoundColumn], directions: [ColumnDirection], scatter: ColumnScatter.Value?, found: [AtomColumn]) {
        self.settings = settings; self.edits = edits; self.search = search; self.contrast = contrast
        self.width = width; self.height = height; self.scale = scale
        self.columns = columns; self.directions = directions; self.scatter = scatter; self.found = found
        let heights = columns.filter(\.isFitted).map(\.height).sorted()
        weakHeight = heights.isEmpty ? 0 : heights[heights.count / 2] / 2
        indices = Dictionary(uniqueKeysWithValues: columns.enumerated().map { ($1.id, $0) })
    }

    package func column(_ id: Int) -> FoundColumn? { indices[id].map { columns[$0] } }
    package var failedFits: Int { columns.count { !$0.isFitted } }

    /// What one distance is good to, in pixels, one standard deviation: from the scatter of the positions along the way it is measured.
    package func uncertainty(of kind: ColumnDistances.Kind, direction index: Int) -> Double? {
        // From row to row the other end lies between two columns of the next row, or on one of them: as unsure as one where the columns face each other, and
        // down to 13 % less over the whole distance where they stand half a step apart. Here it is the larger one.
        positionUncertainty(of: kind, direction: index).map { $0 * 2.0.squareRoot() }
    }

    /// The scatter of one position along the direction (from column to column) or across it (from row to row).
    func positionUncertainty(of kind: ColumnDistances.Kind, direction index: Int) -> Double? {
        guard let scatter, directions.indices.contains(index) else { return nil }
        let step = directions[index].vector, length = directions[index].length
        let along = kind == .columnToColumn ? (x: step.x / length, y: step.y / length) : (x: step.y / length, y: step.x / length)
        return hypot(along.x * scatter.x, along.y * scatter.y)
    }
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
    package enum Kind: String, Sendable, CaseIterable, Identifiable {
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
    /// Distances left out because there is no one next row at that place: a row is broken there, by missing columns or a fault, or two rows lie on one line.
    package let omitted: Int

    init(kind: Kind, direction: Int, links: [Link], mean: Double, deviation: Double, rows: [ColumnPlanes.PlaneMean], omitted: Int) {
        self.kind = kind; self.direction = direction; self.links = links; self.mean = mean; self.deviation = deviation; self.rows = rows
        self.omitted = omitted
    }
}

/// The strain at every column against a reference part of the image.
package nonisolated final class ColumnStrainMap: Sendable {
    /// x is to the right and y down the image; the rotation is positive clockwise as the image is seen: the FFT room's conventions.
    package enum Component: String, Sendable, CaseIterable, Identifiable {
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
    case alreadyThere, noFit, noPixels, brokenRows

    package var errorDescription: String? {
        switch self {
        case .noFiniteValues: "The image holds no finite value."
        case .unequalPixels: "The pixels are not square, so distances and angles between columns would be wrong."
        case .noSeparation: "No smallest distance gives a steady number of columns here. Set Smallest Distance by hand until each column has one dot."
        case .noColumns: "Fewer than two columns were found. Try a smaller distance, or Dark for a bright-field image."
        case .tooManyColumns(let count): "\(count) places look like columns, which is mostly noise. Set a larger Smallest Distance."
        case .noLattice: "The columns repeat in no direction, so there are no rows to measure along."
        case .oneDirection: "The columns repeat in one direction only, and a strain needs two."
        case .emptyReference: "The reference holds too few columns. Make it larger, or use the whole image."
        case .alreadyThere: "There is a column here already."
        case .noFit: "No column could be fitted here."
        case .brokenRows: "The rows are too broken along this direction to measure from one to the next: by missing columns, by a fault, or because the step is long. "
            + "Measure from column to column, or along another direction."
        case .noPixels: "The image is not loaded, so no column can be fitted."
        }
    }
}

package nonisolated enum ColumnCompute {
    /// The directions kept: longer ones come broken into pieces.
    package static let shownDirections = 6
    /// The most columns fitted: an image of 8192 pixels with a column every 13.
    package static let largestCount = 400_000

    // MARK: - Finding

    /// The pixels the columns are fitted in, bright: a value that is not finite is read as the darkest of them.
    static func prepared(_ image: CalibratedImage, _ polarity: ColumnSettings.Polarity) throws -> (image: Micrograph, contrast: ColumnContrast) {
        guard isNearlySquare(image) else { throw ColumnFailure.unequalPixels }
        var pixels = image.pixels
        guard let range = ParticleCompute.range(pixels) else { throw ColumnFailure.noFiniteValues }
        let empty = polarity == .bright ? range.lowerBound : range.upperBound
        for i in pixels.indices where !pixels[i].isFinite { pixels[i] = empty }
        func micrograph(_ pixels: [Float]) throws -> Micrograph { try Micrograph(width: image.width, height: image.height, pixels: pixels) }
        let low = Double(range.lowerBound), high = Double(range.upperBound)
        switch polarity {
        case .bright:
            if low >= 0 { return (try micrograph(pixels), .recorded) }
            return (try micrograph(pixels.map { Float(Double($0) - low) }), .raised)
        case .dark:
            // One dead pixel next to zero would outshine every column in the reciprocal.
            if low > 0, low > 0.2 * darkest(pixels) { return (try ColumnFinder.reciprocal(of: micrograph(pixels)), .reciprocal) }
            return (try micrograph(pixels.map { Float(high - Double($0)) }), .reversed)
        }
    }

    /// The value one pixel in a thousand is under, from at most about 100 000 of them.
    private static func darkest(_ pixels: [Float]) -> Double {
        let sample = stride(from: 0, to: pixels.count, by: max(1, pixels.count / 100_000)).map { pixels[$0] }.sorted()
        return Double(sample[sample.count / 1000])
    }

    /// Whether distances and angles in pixels are those of the specimen: both axes the same within a thousandth, or no scale to tell.
    private static func isNearlySquare(_ image: CalibratedImage) -> Bool {
        guard image.hasSquarePixels == false, let x = image.x, let y = image.y else { return true }
        return x.unit == y.unit && abs(x.scale - y.scale) <= 1e-3 * abs(x.scale)
    }

    /// `ParticleCompute.scale`, for axes that differ by less than a thousandth too.
    package static func scale(of image: CalibratedImage) -> ParticleScale {
        ParticleCompute.scale(of: isNearlySquare(image) && image.hasSquarePixels == false ? image.withAxes(x: image.x, y: image.x) : image)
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
        let found = try fitted(start.points.map(AtomColumn.init), fitRadius: settings.fitRadius, in: bright)
        try Task.checkCancellation()
        return try report(found, edits: edits, adding: nil, bright: bright, settings: settings, search: search, contrast: contrast, scale: scale(of: image),
                          size: (image.width, image.height))
    }

    /// Every column by a centre of mass and a Gaussian, in a circle that its nearest neighbour gives. One far from all others (a spot in the vacuum) takes the
    /// circle of a usual column.
    private static func fitted(_ columns: [AtomColumn], fitRadius: Double, in image: Micrograph) throws -> [AtomColumn] {
        let nearest = try nearestDistances(columns), usual = try medianNearest(columns) ?? 1
        let isAlone = nearest.map { ($0 ?? .infinity) > 3 * usual }
        let near = columns.indices.filter { !isAlone[$0] }, alone = columns.indices.filter { isAlone[$0] }
        var out = columns
        for (indices, circle) in [(near, nil), (alone, usual)] where !indices.isEmpty {
            let own = indices.map { columns[$0] }, neighbours = try ColumnNeighbours(of: own)
            let small: ColumnMask = circle.map { .radius(max(1, 0.25 * $0)) } ?? .neighbourFraction(0.25)
            let large: ColumnMask = circle.map { .radius(max(2, fitRadius * $0)) } ?? .neighbourFraction(fitRadius)
            let centred = try ColumnRefinement.centreOfMass(own, neighbours: neighbours, in: image, mask: small)
            for (i, column) in zip(indices, try ColumnRefinement.gaussian(centred, neighbours: neighbours, in: image, mask: large)) { out[i] = column }
        }
        return out
    }

    /// Whether these changes need the image: a column added by hand is fitted again.
    package static func needPixels(_ edits: [ColumnEdit]) -> Bool { edits.contains { if case .add = $0 { true } else { false } } }

    /// `report` with other changes made by hand, from its own columns as they were found, and one more, `adding`, whose failure is thrown: the person
    /// has just asked for it. `image` may be nil when nothing is added (`needPixels`).
    package static func edited(_ report: ColumnReport, edits: [ColumnEdit], adding: ColumnEdit? = nil, image: CalibratedImage?) throws -> ColumnReport {
        let bright = needPixels(edits + (adding.map { [$0] } ?? [])) ? try image.map { try prepared($0, report.settings.polarity).image } : nil
        return try self.report(report.found, edits: edits, adding: adding, bright: bright, settings: report.settings, search: report.search,
                               contrast: report.contrast, scale: report.scale, size: (report.width, report.height))
    }

    private static func report(_ found: [AtomColumn], edits old: [ColumnEdit], adding: ColumnEdit?, bright: Micrograph?, settings: ColumnSettings,
                               search: ColumnFinder.Search, contrast: ColumnContrast, scale: ParticleScale, size: (width: Int, height: Int)) throws -> ColumnReport {
        let edits = old + (adding.map { [$0] } ?? [])
        var kept = found.enumerated().map { (id: $0 + 1, column: $1, isAdded: false) }
        // Columns stand at about this distance: the median to the nearest neighbour, as found.
        let spacing = try medianNearest(found) ?? Double(search.separation)
        // A deleted column is where it was, give or take what another circle or noise moves a fit; anything further off is another column.
        let same = max(min(1.5, spacing / 3), spacing / 8)
        var next = found.count + 1
        for (k, edit) in edits.enumerated() {
            switch edit {
            case .remove(let x, let y):
                let near = kept.indices.min { hypot(kept[$0].column.x - x, kept[$0].column.y - y) < hypot(kept[$1].column.x - x, kept[$1].column.y - y) }
                if let near, hypot(kept[near].column.x - x, kept[near].column.y - y) <= same { kept.remove(at: near) }
            case .add(let x, let y):
                guard let bright else { continue }
                do {
                    let column = try fitted(x: x, y: y, spacing: spacing, among: kept.map(\.column), fitRadius: settings.fitRadius, in: bright)
                    kept.append((next, column, true))
                } catch let failure as ColumnFailure {
                    if adding != nil, k == edits.count - 1 { throw failure }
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
        return ColumnReport(settings: settings, edits: edits, search: search, contrast: contrast, width: size.width,
                            height: size.height, scale: scale, columns: columns, directions: directions, scatter: scatter, found: found)
    }

    /// A column fitted where a person tapped: uphill from there to the nearest top, at most a quarter of a spacing away, then by the course every column takes,
    /// in the circle its nearest neighbour or the usual spacing gives. Uphill and not the brightest pixel around: that one may be a strong neighbour's flank.
    /// And uphill on means of a few pixels, as a single one may be noise. Where the columns are so close that a mean reaches the neighbour, a weak one may be found
    /// on single pixels only.
    private static func fitted(x: Double, y: Double, spacing: Double, among columns: [AtomColumn], fitRadius: Double, in image: Micrograph) throws -> AtomColumn {
        guard x >= 0, y >= 0, x <= Double(image.width - 1), y <= Double(image.height - 1) else { throw ColumnFailure.noFit }
        func distance(_ c: AtomColumn) -> Double { columns.map { hypot($0.x - c.x, $0.y - c.y) }.min() ?? .infinity }
        func column(from start: AtomColumn) throws -> AtomColumn {
            guard distance(start) > spacing / 4 else { throw ColumnFailure.noFit }
            let room = min(spacing, distance(start)), alone = try ColumnNeighbours(of: [start])
            let centred = try ColumnRefinement.centreOfMass([start], neighbours: alone, in: image, mask: .radius(max(1, 0.25 * room)))
            let fit = try ColumnRefinement.gaussian(centred, neighbours: alone, in: image, mask: .radius(max(2, fitRadius * room)))[0]
            guard fit.origin != .failedFit, hypot(fit.x - x, fit.y - y) < spacing / 2, distance(fit) > spacing / 4 else { throw ColumnFailure.noFit }
            return fit
        }
        let around = max(1, Int(spacing / 12)), isOnOne = distance(AtomColumn(x: x, y: y)) <= spacing / 4
        do {
            return try column(from: top(near: x, y, spacing: spacing, around: around, in: image))
        } catch ColumnFailure.noFit {
            // From beside a column the way may have led to it, and that is not one where the finger was.
            if isOnOne { throw ColumnFailure.alreadyThere }
            guard spacing < 12 else { throw ColumnFailure.noFit }
            return try column(from: top(near: x, y, spacing: spacing, around: 0, in: image))
        }
    }

    /// The nearest top uphill from a place, on means over `around` pixels to each side.
    private static func top(near x: Double, _ y: Double, spacing: Double, around: Int, in image: Micrograph) -> AtomColumn {
        let reach = max(1, Int(spacing / 4)), px = Int(x.rounded()), py = Int(y.rounded()), stride = max(1, around)
        let rows = max(0, py - reach)...min(image.height - 1, py + reach), columnsNear = max(0, px - reach)...min(image.width - 1, px + reach)
        func level(_ x: Int, _ y: Int) -> Double {
            var sum = 0.0, n = 0.0
            for row in max(0, y - around)...min(image.height - 1, y + around) {
                for column in max(0, x - around)...min(image.width - 1, x + around) {
                    sum += Double(image.pixels[row * image.width + column])
                    n += 1
                }
            }
            return sum / n
        }
        var start = (x: px, y: py), height = level(px, py), isTop = false
        while !isTop {
            var best = start
            for row in max(rows.lowerBound, start.y - stride)...min(rows.upperBound, start.y + stride) {
                for column in max(columnsNear.lowerBound, start.x - stride)...min(columnsNear.upperBound, start.x + stride) {
                    let here = level(column, row)
                    if here > height { best = (column, row); height = here }
                }
            }
            isTop = best == start
            start = best
        }
        return AtomColumn(x: Double(start.x), y: Double(start.y))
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
            let all = distances.count
            // Among the directions shown, real rows are about half a neighbour's distance apart or more.
            distances = reachingARow(distances, atoms, direction, least: (try medianNearest(atoms) ?? 0) / 10)
            omitted = all - distances.count
            // Across a fault the few left stand between pieces as often as between rows. Where many columns are missing they may be right, but nothing tells.
            guard 4 * distances.count >= all else { throw ColumnFailure.brokenRows }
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

    /// The distances to the next row that end where that row is: one of its columns stands within half a step of the end, as beside a real row. The kit (as Atomap) measures to
    /// the line through the next row however far that is; a row broken where columns are missing is several rows there, and the line through a piece of two or
    /// three columns is far off at the other side of the image. Across a fault the next piece is the other half of the same row, moved. Two pieces of one row are no rows apart at all (`least` pixels tell), and a column that stands in two rows, in
    /// a lattice with columns too many or too few, has no one next row.
    private static func reachingARow(_ distances: [ColumnPlanes.Distance], _ atoms: [AtomColumn], _ direction: ColumnDirection,
                                      least: Double) -> [ColumnPlanes.Distance] {
        var rows = [Int](repeating: 0, count: atoms.count)
        for row in direction.planes { for i in row { rows[i] += 1 } }
        var out: [ColumnPlanes.Distance] = [], k = 0
        // The kit gives one distance for each column of each row but the last, in this order.
        for (row, next) in zip(direction.planes, direction.planes.dropFirst()) {
            for i in row where k < distances.count {
                let d = distances[k], x = 2 * d.x - atoms[i].x, y = 2 * d.y - atoms[i].y
                k += 1
                if rows[i] == 1, d.distance >= least, next.contains(where: { hypot(atoms[$0].x - x, atoms[$0].y - y) <= 0.6 * direction.length }) { out.append(d) }
            }
        }
        return out
    }

    /// The mean and the standard deviation (of a sample; 0 for one value).
    private static func statistics(_ values: [Double]) -> (mean: Double, deviation: Double) {
        let n = Double(values.count), mean = values.reduce(0, +) / n
        guard values.count > 1 else { return (mean, 0) }
        return (mean, (values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / (n - 1)).squareRoot())
    }

    // MARK: - Strain

    /// Whether a reference lies beside the image: `ParticleRegion.clamped` gives nil for that as for one over the whole image.
    package static func isBeside(_ reference: PixelCrop?, _ report: ColumnReport) -> Bool {
        guard let box = reference, ParticleRegion.clamped(box, width: report.width, height: report.height) == nil else { return false }
        return box.width <= 0 || box.height <= 0 || box.col >= report.width || box.row >= report.height
            // Numbers from a file or an agent may be anything: these two sums cannot overflow, a changed sign could.
            || box.col < 0 && box.col + box.width <= 0 || box.row < 0 && box.row + box.height <= 0
    }

    /// The strain against the mean lattice of the columns in `reference` (nil: of all of them). The chart's rows run along `rows`, an index into the directions.
    package static func strain(_ report: ColumnReport, reference: PixelCrop?, rows direction: Int = 0) throws -> ColumnStrainMap {
        guard report.directions.indices.contains(direction) else { throw ColumnFailure.noLattice }
        guard let (a, b) = report.strainDirections else { throw ColumnFailure.oneDirection }
        let atoms = report.atoms, first = report.directions[a], second = report.directions[b]
        let region = ParticleRegion.clamped(reference, width: report.width, height: report.height)
        if isBeside(reference, report) { throw ColumnFailure.emptyReference }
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
