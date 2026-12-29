//
//  FFTStrain.swift
//  Role: strain maps of a lattice image (geometric phase analysis, Hÿtch, Snoeck and Kilaas, Ultramicroscopy 74 (1998) 131),
//        the FFT room's thin slice of MA16 (#917): two measured spots are the reflections g₁ and g₂, a reference window of the
//        transformed pixels has zero mean distortion, and ImagoKit's `GeometricPhaseAnalysis` answers the strain components and
//        the rotation as maps the source pane draws. The numbers are the kit's; this file only keys, runs and packs them.
//
//        Checked on planted fields and on one published simulated image whose atoms are known; no recorded lattice image with a
//        known strain has been compared (ImagoKit#109, ImagoKit#115), so the room says so beside the maps.
//

import Foundation
import ImagoCore
import ImagoFFT
import ImagoFilters
import TEMCore

/// The sentence the room and every export of a strain map carry (ImagoKit#109).
package nonisolated let strainValidationNote = "Checked on planted fields and on one published simulated image with known atom positions. No recorded image with a known strain has been compared yet."

/// One reflection for GPA: (g_row, g_col) in cycles per pixel of the transformed pixels, and the spot it came from.
package nonisolated struct FFTStrainReflection: Sendable, Equatable {
    package let row: Double
    package let column: Double
    /// The spot's number, as the Spots list shows it.
    package let spot: Int

    package init(row: Double, column: Double, spot: Int) {
        self.row = row
        self.column = column
        self.spot = spot
    }

    /// A measured spot's centroid as a reflection: the centred spectrum's zero frequency sits at index ⌊n / 2⌋ on each axis
    /// (`fftshift`), so g = (centroid − ⌊n / 2⌋) / n cycles per pixel.
    package init(_ measurement: SpotMeasurement, spot: Int) {
        let h = measurement.height, w = measurement.width
        self.init(row: (measurement.centroidRow - Double(h / 2)) / Double(h),
                  column: (measurement.centroidCol - Double(w / 2)) / Double(w), spot: spot)
    }

    /// g₁ is the first measured spot of the list on the spectrum `key`; g₂ the next measured one at an angle to it, so a Friedel
    /// partner or a higher order of g₁ (Find Spots lists them side by side) is passed over. At an angle is the kit's own bound,
    /// |sin| ≥ 0.02. A spot at the centre (no frequency) is no reflection and is passed over too. Nil when there are not two such.
    package static func firstTwo(of spots: [FFTSpot], on key: FFTSpectrumKey) -> (FFTStrainReflection, FFTStrainReflection)? {
        firstTwo(of: spots.filter { $0.spectrumKey == key }.compactMap { spot in spot.measured.map { FFTStrainReflection($0, spot: spot.number) } })
    }

    /// The same two of `all`, the places of spots in the list's order.
    static func firstTwo(of all: [FFTStrainReflection]) -> (FFTStrainReflection, FFTStrainReflection)? {
        let measured = all.filter { $0.row != 0 || $0.column != 0 }
        guard let g1 = measured.first else { return nil }
        let n1 = (g1.row * g1.row + g1.column * g1.column).squareRoot()
        let g2 = measured.dropFirst().first { g in
            let n = (g.row * g.row + g.column * g.column).squareRoot()
            return abs(g1.row * g.column - g1.column * g.row) >= 0.02 * n1 * n
        }
        return g2.map { (g1, $0) }
    }
}

/// The part of the transformed pixels taken as undistorted: GPA subtracts its mean distortion where the fringes of both spots show,
/// so there its mean strain and rotation are zero. All of them, or their centred quarter (half the side each way).
package nonisolated enum FFTStrainReference: String, CaseIterable, Sendable {
    case whole, centredQuarter

    package var title: String {
        switch self {
        case .whole: "Whole Region"
        case .centredQuarter: "Centred Quarter"
        }
    }

    /// The window in the transformed pixels' own rows and columns.
    package func window(rows: Int, columns: Int) -> GeometricPhaseAnalysis.ReferenceWindow {
        switch self {
        case .whole:
            GeometricPhaseAnalysis.ReferenceWindow(rows: 0..<rows, columns: 0..<columns)
        case .centredQuarter:
            GeometricPhaseAnalysis.ReferenceWindow(rows: rows / 4..<(rows / 4 + max(rows / 2, 1)),
                                                   columns: columns / 4..<(columns / 4 + max(columns / 2, 1)))
        }
    }
}

/// What a strain map is of: the spectrum's pixels, the two reflections and the reference.
package nonisolated struct FFTStrainKey: Sendable, Equatable {
    package let spectrum: FFTSpectrumKey
    package let g1: FFTStrainReflection
    package let g2: FFTStrainReflection
    package let reference: FFTStrainReference

    package init(spectrum: FFTSpectrumKey, g1: FFTStrainReflection, g2: FFTStrainReflection, reference: FFTStrainReference) {
        self.spectrum = spectrum
        self.g1 = g1
        self.g2 = g2
        self.reference = reference
    }
}

/// How far a strain map's colours reach, in the map's own values (a fraction, radians): from minus to plus `extent`, so white is no strain.
package nonisolated struct FFTStrainRange: Sendable, Equatable {
    package let extent: Float
    /// The share (0 to 1) of the points with a value that lie beyond it, drawn in the end colours.
    package let beyond: Double

    package init(extent: Float, beyond: Double) {
        self.extent = extent
        self.beyond = beyond
    }
}

/// The maps of one run. Each canvas holds every value, linear and symmetric about zero (`FFTStrainWork.drawn`); the range it is drawn over
/// is beside it.
package nonisolated final class FFTStrainProduct: Sendable {
    /// x is along the columns, y along the rows (down the image); rotation is in radians, positive clockwise on screen (the kit's
    /// ½(∂u_row/∂col − ∂u_col/∂row) with rows running down).
    package enum Component: String, CaseIterable, Sendable {
        case exx, eyy, exy, rotation
    }

    package let key: FFTStrainKey
    package let exx: CanvasPixels
    package let eyy: CanvasPixels
    package let exy: CanvasPixels
    package let rotation: CanvasPixels
    /// The pixels with no phase (the filtered amplitude below the kit's floor): drawn masked, counted here.
    package let unmeasured: Int
    /// The range each map opens on (`FFTStrainWork.openingRange`).
    private let ranges: [Component: FFTStrainRange]

    package init(key: FFTStrainKey, exx: CanvasPixels, eyy: CanvasPixels, exy: CanvasPixels, rotation: CanvasPixels,
                 unmeasured: Int, ranges: [Component: FFTStrainRange] = [:]) {
        self.ranges = ranges
        self.key = key
        self.exx = exx
        self.eyy = eyy
        self.exy = exy
        self.rotation = rotation
        self.unmeasured = unmeasured
    }

    package func canvas(_ component: Component) -> CanvasPixels {
        switch component {
        case .exx: exx
        case .eyy: eyy
        case .exy: exy
        case .rotation: rotation
        }
    }

    /// The range `component` is drawn over: the one it opens on, or every value it holds (`whole`, the image's Contrast on Full Range).
    /// nil for a map without a value.
    package func range(_ component: Component, whole: Bool) -> FFTStrainRange? {
        if !whole, let opening = ranges[component] { return opening }
        return canvas(component).rawRange.map { FFTStrainRange(extent: $0.upperBound, beyond: 0) }
    }
}

/// The run, off the main actor.
package nonisolated enum FFTStrainWork {
    /// The most pixels a run takes: 2048 × 2048. The kit peaks near 200 bytes a pixel (about 0.8 GB here); a larger region is
    /// refused with words that say to draw one, never cropped behind the person's back.
    package static let largestPixelCount = 2048 * 2048

    /// A map ready to draw: every value, linear between minus and plus the largest magnitude, non-finite pixels masked.
    package static func drawn(_ values: [Double], width: Int, height: Int, range: FFTStrainRange? = nil) -> CanvasPixels {
        let pixels = values.map(Float.init)
        var largest = pixels.reduce(Float(0)) { $1.isFinite ? max($0, abs($1)) : $0 }
        // A point on a dislocation of the phase can reach any value. Past 100 000 times the opening range the Float32 display values would
        // run out of steps between its ends, so such a point is drawn at the end of the whole range as well.
        if let range, range.extent > 0 { largest = min(largest, 100_000 * range.extent) }
        let normalized = pixels.map { v -> Float in
            guard v.isFinite else { return FloatImage.invalidDisplayValue }
            return largest > 0 ? min(max(0.5 + 0.5 * v / largest, 0), 1) : 0.5
        }
        return CanvasPixels(width: width, height: height, normalized: normalized, contentVersion: FFTProductVersion.next(),
                            rawRange: pixels.contains(where: \.isFinite) ? -largest...largest : nil)
    }

    /// Where the lattice is seen: both reflections' fringes reach half the amplitude that all but the strongest hundredth of the points
    /// stay under. Elsewhere (vacuum, amorphous film, a grain of another orientation) the phase is noise and its slope takes any value.
    package static func latticeIsSeen(_ amplitude1: [Double], _ amplitude2: [Double]) -> [Bool] {
        let least1 = quantile(amplitude1.sorted(), 0.99) / 2, least2 = quantile(amplitude2.sorted(), 0.99) / 2
        return zip(amplitude1, amplitude2).map { $0 >= least1 && $1 >= least2 }
    }

    /// The range a map opens on: the 1st to 99th percentile, as every map of a quantity, of the values where the lattice is seen, made
    /// symmetric by its larger end. Over all points the noise beside a crystal sets it (±63 % on a real image with a crystal across its
    /// middle), and the crystal is white. Every point is drawn, and `beyond` counts all of them. Where fewer than one point in a hundred
    /// shows both reflections, the percentiles are of all points; nil without a finite value.
    package static func openingRange(of values: [Double], where seen: [Bool]) -> FFTStrainRange? {
        let finite = values.filter(\.isFinite)
        guard !finite.isEmpty else { return nil }
        var counted = zip(values, seen).compactMap { $1 && $0.isFinite ? $0 : nil }
        if counted.count * 100 < finite.count { counted = finite }
        counted.sort()
        var extent = max(-quantile(counted, 0.01), quantile(counted, 0.99))
        if !(extent > 0) { extent = finite.reduce(0) { max($0, abs($1)) } }
        // Counted against the value that is drawn and written: rounded to Float32, it can lie a hair inside.
        let drawn = Double(Float(extent))
        return FFTStrainRange(extent: Float(extent), beyond: Double(finite.reduce(0) { abs($1) > drawn ? $0 + 1 : $0 }) / Double(finite.count))
    }

    /// The value at fraction `q` of the ascending `sorted`, linear between ranks as numpy's `percentile`; 0 of nothing.
    private static func quantile(_ sorted: [Double], _ q: Double) -> Double {
        guard let last = sorted.indices.last else { return 0 }
        let position = q * Double(last), below = Int(position)
        return sorted[below] + (sorted[min(below + 1, last)] - sorted[below]) * (position - Double(below))
    }

    package typealias Compute = @Sendable (_ image: CalibratedImage, _ key: FFTStrainKey) async throws -> FFTStrainProduct

    package static let live: Compute = { image, key in try await strain(image, key) }

    @concurrent static func strain(_ image: CalibratedImage, _ key: FFTStrainKey) async throws -> FFTStrainProduct {
        let interval = Signposts.begin("fft.strain"); defer { Signposts.end(interval) }
        // The region as it is: GPA filters its own reflections, so the spectrum's smoothing, band-pass and window stay out.
        let source = try FFTWork.transformed(image, key.spectrum.crop)
        let rows = source.height, columns = source.width
        try Task.checkCancellation()
        let result = try GeometricPhaseAnalysis.analyze(source.pixels.map(Double.init), rows: rows, columns: columns,
                                                        g1: (key.g1.row, key.g1.column), g2: (key.g2.row, key.g2.column),
                                                        reference: key.reference.window(rows: rows, columns: columns))
        try Task.checkCancellation()
        let seen = latticeIsSeen(result.amplitude1, result.amplitude2)
        var ranges: [FFTStrainProduct.Component: FFTStrainRange] = [:]
        func map(_ component: FFTStrainProduct.Component, _ values: [Double]) -> CanvasPixels {
            ranges[component] = openingRange(of: values, where: seen)
            return drawn(values, width: columns, height: rows, range: ranges[component])
        }
        let exx = map(.exx, result.strainCC), eyy = map(.eyy, result.strainRR), exy = map(.exy, result.strainRC)
        let rotation = map(.rotation, result.rotation)
        return FFTStrainProduct(key: key, exx: exx, eyy: eyy, exy: exy, rotation: rotation,
                                unmeasured: result.strainRR.reduce(0) { $1.isFinite ? $0 : $0 + 1 }, ranges: ranges)
    }
}
