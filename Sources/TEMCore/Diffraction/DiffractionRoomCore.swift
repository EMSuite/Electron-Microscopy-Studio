//
//  DiffractionRoomCore.swift
//  Role: the Diffraction room's facts and flow without a view: the centre, the
//        calibration it resolves (a ring fit on a standard, else the file's reciprocal axis, else a typed Δq), a measured ring, a
//        measured spot, the camera pixel pitches, the words of a kit refusal. Every number is DiffractoKit's (`RingFitCalibration`,
//        `RingScale`, `IndexingDisplay`, `RingOverlay`); the app holds the flow.
//

import Foundation
import ImagoCore
import DiffractoCore
import DiffractoGeometry
import DiffractoScattering
import TEMBase

/// The pattern centre in pixels (row, column; a pixel's centre is at its integer), and where it came from.
package nonisolated struct DiffractionCentre: Sendable, Equatable {
    /// `spots`: refined by Index on opposite spots (`PatternIndexing.symmetryCentre`, #1377).
    package enum Source: Sendable, Equatable { case fileCentre, typed, ring, beam, spots }
    package var row: Double
    package var column: Double
    package var source: Source
    package init(row: Double, column: Double, source: Source) { self.row = row; self.column = column; self.source = source }

    /// The image centre: the middle pixel (256 of 512), never a brightest-pixel guess.
    package static func imageCentre(width: Int, height: Int) -> DiffractionCentre {
        DiffractionCentre(row: Double(height / 2), column: Double(width / 2), source: .fileCentre)
    }
}

/// Which scale the room uses, and the numbers it gives q from a radius.
package nonisolated struct DiffractionCalibration: Sendable, Equatable {
    package enum Source: Sendable, Equatable {
        case ringFit(standard: String, family: String)
        case fileAxis
        case typed
    }
    package var source: Source
    /// Å⁻¹ per pixel (the linear scale; for a ring fit with a beam energy the exact form is used for q).
    package var deltaQ: Double
    /// The kit's calibration when the scale comes from a ring fit.
    package var ring: RingCalibration?
    package init(source: Source, deltaQ: Double, ring: RingCalibration?) { self.source = source; self.deltaQ = deltaQ; self.ring = ring }

    /// |q| (Å⁻¹) of a radius (px): the kit's exact form with a camera length and wavelength, else Δq · R.
    package func q(radius: Double) -> Double {
        if let ring { return RingScale.q(radius: radius, calibration: ring) }
        return RingScale.linear(radius: radius, deltaQ: deltaQ)
    }

    /// "fit Au {111}", "the file's axis", "typed".
    package var sourceText: String {
        switch source {
        case .ringFit(let standard, let family): "fit \(standard) \(family)"
        case .fileAxis: "the file's axis"
        case .typed: "typed"
        }
    }

    /// Δq from the file's reciprocal axis in Å⁻¹, when it states 1/nm or 1/Å; nil otherwise.
    package static func fileDeltaQ(_ axis: AxisCalibration?) -> Double? { UnitDisplay.reciprocalAngstromsPerPixel(axis) }
}

/// The camera pixel pitches the room knows until FormatoKit reads them (mac4DSTEM/FormatoKit#10): nominal values from the vendors' data sheets, typed
/// over when a detector differs. Only L in mm uses them; nothing else does.
package nonisolated enum CameraPitches {
    package struct Camera: Sendable, Equatable { package let name: String; package let pitchMM: Double }
    package static let all: [Camera] = [
        Camera(name: "Thermo Ceta (14 µm)", pitchMM: 0.014),
        Camera(name: "Gatan OneView (15 µm)", pitchMM: 0.015),
        Camera(name: "Dectris ARINA (75 µm)", pitchMM: 0.075),
        Camera(name: "EMPAD (150 µm)", pitchMM: 0.150),
    ]
}

/// A ring the user fitted: the annulus, the kit's radius fit, and the refusal in words when it is not usable.
package nonisolated struct MeasuredRing: Sendable, Equatable, Identifiable {
    package let id: UUID
    package var innerRadius: Double
    package var outerRadius: Double
    package var fit: RingRadiusFit?
    /// "annulus holds no ring", the kit's own sentence; nil for a usable ring.
    package var refusal: String?
    /// This ring set the calibration.
    package var isCalibrating: Bool
    package init(id: UUID = UUID(), innerRadius: Double, outerRadius: Double, fit: RingRadiusFit?, refusal: String?, isCalibrating: Bool) {
        self.id = id; self.innerRadius = innerRadius; self.outerRadius = outerRadius
        self.fit = fit; self.refusal = refusal; self.isCalibrating = isCalibrating
    }
    package var radius: Double? { fit?.isUsable == true ? fit?.radius : nil }
    package var ellipse: RingEllipse? { fit?.fit.map { RingOverlay.ellipse(of: $0) } }
}

/// A spot the user clicked or Index found (#784: found spots are ordinary marks): the click (a found spot's own centre), the refined
/// centre, its radius from the pattern centre (ellipse-corrected when a calibrating ring gave an ellipse), and a found spot's intensity.
package nonisolated struct MeasuredSpot: Sendable, Equatable, Identifiable {
    package let id: UUID
    package var clickRow: Double
    package var clickColumn: Double
    package var row: Double?
    package var column: Double?
    package var radius: Double?
    package var refusal: String?
    /// The kit's intensity of a spot Index found (`FoundSpot.intensity`); nil for a clicked spot, which carries none (#784).
    package var intensity: Double?
    package init(id: UUID = UUID(), clickRow: Double, clickColumn: Double, row: Double?, column: Double?, radius: Double?, refusal: String?,
                 intensity: Double? = nil) {
        self.id = id; self.clickRow = clickRow; self.clickColumn = clickColumn
        self.row = row; self.column = column; self.radius = radius; self.refusal = refusal; self.intensity = intensity
    }
}

package nonisolated enum DiffractionCompute {

    /// The kit's input pattern from the image's pixels.
    package static func pattern(of image: CalibratedImage) -> DiffractoGeometry.DiffractionPattern {
        DiffractoGeometry.DiffractionPattern(width: image.width, height: image.height, pixels: image.pixels)
    }

    /// The longest side the beam finder reads, px: the kit's symmetry check transforms the pattern at twice its size, which on a 4k camera
    /// takes gigabytes.
    package static let beamSearchSide = 1024

    /// The unscattered beam's centre, found (`PatternCentre.find` at its defaults: the brightest region's centroid, taken only where it
    /// is the pattern's symmetry centre too); nil where the kit refuses: no beam, or one behind a stop. The centre found must itself be lit
    /// (`isLit`). A pattern longer than `beamSearchSide` is searched on its mean over whole blocks; the centroid keeps the centre to a fraction of a block.
    package static func beamCentre(in image: CalibratedImage) -> DiffractionCentre? { BeamSearch(image).centre() }

    /// `beamCentre` in its two steps: what it searches, then the search. The first is all that needs the image, so a caller can let go of
    /// a large one before the slow second.
    package nonisolated struct BeamSearch: Sendable {
        /// The pattern, or its mean over whole blocks; no side over `beamSearchSide`.
        package let pattern: DiffractoGeometry.DiffractionPattern
        private let block: Int

        package init(_ image: CalibratedImage) {
            block = (max(image.width, image.height) + beamSearchSide - 1) / beamSearchSide
            let whole = DiffractionCompute.pattern(of: image)
            pattern = block > 1 ? blockMean(whole, block: block) : whole
        }

        package func centre() -> DiffractionCentre? {
            guard let found = litCentre(of: pattern) else { return nil }
            // Block k covers the pixels k * block to (k + 1) * block - 1: its middle is half a block less half a pixel in.
            let middle = Double(block - 1) / 2
            return DiffractionCentre(row: found.row * Double(block) + middle, column: found.column * Double(block) + middle, source: .beam)
        }
    }

    private static func litCentre(of pattern: DiffractoGeometry.DiffractionPattern) -> PatternCentreFit? {
        PatternCentre.find(pattern: pattern).flatMap { isLit($0, in: pattern) ? $0 : nil }
    }

    /// Whether the pattern is lit at the centre found: a tenth of the way or more from its median to its brightest 3 x 3 mean. A stop's shadow
    /// lies at the median or below; the middle of a CBED disc dark with fringes lies above. With a beam stop and its arm over a ring
    /// pattern the brightest region is the cut ring, and its centroid, 2 to 4 px from the centre, lies in the stop's shadow (#1375).
    /// A round stop without an arm is refused too, though the kit's centre is right there: nothing in the pattern tells the two apart.
    /// INTERIM, delete at the DiffractoKit release whose `PatternCentre.find` refuses a dark centre.
    private static func isLit(_ fit: PatternCentreFit, in pattern: DiffractoGeometry.DiffractionPattern) -> Bool {
        let w = pattern.width, h = pattern.height
        let row = Int(fit.row.rounded()), column = Int(fit.column.rounded())
        guard w > 2, h > 2, (1..<h - 1).contains(row), (1..<w - 1).contains(column) else { return false }
        // Of the finite pixels, so a dead one at the beam does not refuse it; NaN with none.
        func mean(_ y: Int, _ x: Int) -> Float {
            var sum: Float = 0, count: Float = 0
            for dy in -1...1 {
                for dx in -1...1 {
                    let value = pattern.pixels[(y + dy) * w + x + dx]
                    if value.isFinite { sum += value; count += 1 }
                }
            }
            return sum / count
        }
        var brightest = -Float.infinity
        for y in 1..<h - 1 {
            for x in 1..<w - 1 {
                let value = mean(y, x)
                if value.isFinite { brightest = max(brightest, value) }
            }
        }
        var finite = pattern.pixels.filter(\.isFinite)
        finite.sort()
        guard !finite.isEmpty else { return false }
        let median = finite[finite.count / 2]
        return mean(row, column) > median + (brightest - median) / 10
    }

    /// The mean of each whole `block` x `block` square of the pattern; rows and columns past the last whole one are left out.
    private static func blockMean(_ pattern: DiffractoGeometry.DiffractionPattern, block: Int) -> DiffractoGeometry.DiffractionPattern {
        let width = pattern.width / block, height = pattern.height / block
        var mean = [Float](repeating: 0, count: width * height)
        for y in 0..<height * block {
            let from = y * pattern.width, to = y / block * width
            for x in 0..<width * block { mean[to + x / block] += pattern.pixels[from + x] }
        }
        let area = Float(block * block)
        for k in mean.indices { mean[k] /= area }
        return DiffractoGeometry.DiffractionPattern(width: width, height: height, pixels: mean)
    }

    /// A clicked spot's subpixel centre (`PatternSpot.refine`, window half `half`), read from a crop about the click rather than the whole
    /// image, so a click copies a few hundred pixels and not a uint8 or uint16 image's whole Float32 widening (#928). Three recentrings move
    /// the window at most `2 half` from the click and it reaches `half` beyond that, so a crop of `4 half` holds every pixel the whole image
    /// would have given; the crop is clamped where the image is, so the answer is the whole image's to rounding.
    package static func refineSpot(in image: CalibratedImage, row: Double, column: Double, half: Int = 5) -> (row: Double, column: Double)? {
        guard row.isFinite, column.isFinite, abs(row) < 1e9, abs(column) < 1e9, half >= 1, half < 10_000 else { return nil }
        let reach = 4 * half, w = image.width, h = image.height
        let r0 = max(Int(row.rounded()) - reach, 0), r1 = min(Int(row.rounded()) + reach, h - 1)
        let c0 = max(Int(column.rounded()) - reach, 0), c1 = min(Int(column.rounded()) + reach, w - 1)
        guard r0 <= r1, c0 <= c1 else { return nil }
        let cw = c1 - c0 + 1, ch = r1 - r0 + 1
        var pixels = [Float](repeating: 0, count: cw * ch)
        for y in 0 ..< ch { for x in 0 ..< cw { pixels[y * cw + x] = image.value(at: (r0 + y) * w + c0 + x) } }
        let crop = DiffractoGeometry.DiffractionPattern(width: cw, height: ch, pixels: pixels)
        guard let local = PatternSpot.refine(pattern: crop, row: row - Double(r0), column: column - Double(c0), half: half) else { return nil }
        return (local.row + Double(r0), local.column + Double(c0))
    }

    /// A ring in the annulus about the centre, by the kit (`RingFitCalibration.fitRing`), with its refusal in the kit's words.
    package static func fitRing(pattern: DiffractoGeometry.DiffractionPattern, centre: DiffractionCentre, inner: Double, outer: Double,
                                isCancelled: @escaping @Sendable () -> Bool) -> (fit: RingRadiusFit?, refusal: String?) {
        do {
            let fit = try RingCalibration.fitRing(pattern: pattern, centerQX: centre.row, centerQY: centre.column,
                                                  innerRadius: inner, outerRadius: outer, isCancelled: isCancelled)
            if fit.isUsable { return (fit, nil) }
            return (fit, fit.refusals.first?.reason ?? "the ring was not usable")
        } catch {
            return (nil, error.localizedDescription)
        }
    }

    /// The calibration of a fitted ring against the spacing d (Å) of a standard's family, by the kit.
    package static func calibrate(_ ring: RingRadiusFit, d: Double, volts: Double?, pitchMM: Double?) throws -> RingFitCalibration {
        try RingCalibration.calibrating(ring, d: d, highTensionVolts: volts, pixelPitchMM: pitchMM)
    }

    /// The room's own display choice (no Python reference computes it, so it stays in the app): a median/MAD estimate. DISPLAY ONLY (no measurement): how far from the centre the pattern has signal, so the view can open on it instead of on a sixth of the
    /// pane. The farthest pixel above the median by eight median absolute deviations (a floor of one grey level), scaled by 1.15; nil
    /// when that is under 48 px (nothing, or the central beam alone) or reaches the image's own edge (noise or a full-frame pattern): show everything. Subsampled for large images.
    package static func contentRadius(pixels: [Float], width: Int, height: Int, centre: DiffractionCentre) -> Double? {
        guard width > 8, height > 8, pixels.count == width * height else { return nil }
        let step = max(1, Int((Double(width * height) / 1_000_000).squareRoot().rounded(.up)))
        var sample: [Float] = []
        for y in stride(from: 0, to: height, by: step) { for x in stride(from: 0, to: width, by: step) where pixels[y * width + x].isFinite { sample.append(pixels[y * width + x]) } }
        guard sample.count > 16 else { return nil }
        sample.sort()
        let median = sample[sample.count / 2]
        var deviations = sample.map { abs($0 - median) }
        deviations.sort()
        let mad = deviations[deviations.count / 2]
        let threshold = median + 8 * max(mad, 1)
        var farthest = 0.0
        for y in stride(from: 0, to: height, by: step) {
            for x in stride(from: 0, to: width, by: step) where pixels[y * width + x] > threshold {
                let dy = Double(y) - centre.row, dx = Double(x) - centre.column
                farthest = max(farthest, (dx * dx + dy * dy).squareRoot())
            }
        }
        // Only the central beam stands out: that says nothing of where the rings are, and a view cut to it hid them (#1312).
        let extent = farthest * 1.15
        guard extent >= 48 else { return nil }
        return extent < 0.9 * Double(min(width, height)) / 2 ? extent : nil
    }

    /// The radius (px) of a point about the centre, corrected by the calibrating ring's ellipse when there is one: the length of
    /// `offset`, the radius a circle of the calibration's scale would have. The one radius the readout, Index and the simulated
    /// spots share (#1231).
    package static func radius(row: Double, column: Double, centre: DiffractionCentre, ellipse: RingEllipse?) -> Double {
        let o = offset(row: row, column: column, centre: centre, ellipse: ellipse)
        return (o.row * o.row + o.column * o.column).squareRoot()
    }

    /// The factor that puts the kit's ellipse-corrected offsets on the calibration's scale. `EllipseTransform` (py4DSTEM's matrix)
    /// shrinks the a axis by b/a and leaves the other, so the calibrating ellipse becomes a circle of radius b; Δq was calibrated on
    /// the ring's radius (a + b)/2 (`RingCalibration.radius`). Times (a + b)/(2b), the calibrating ring keeps that radius.
    static func ellipseScale(_ ellipse: RingEllipse) -> Double { (ellipse.a + ellipse.b) / (2 * ellipse.b) }

    /// The offset (px) of a point from the centre with the calibrating ring's ellipse taken out, on the calibration's scale
    /// (`ellipseScale`); the plain offset without an ellipse.
    package static func offset(row: Double, column: Double, centre: DiffractionCentre, ellipse: RingEllipse?) -> (row: Double, column: Double) {
        let dRow = row - centre.row, dColumn = column - centre.column
        guard let ellipse, ellipse.a > 0, ellipse.b > 0, ellipse.a.isFinite, ellipse.b.isFinite,
              let transform = EllipseTransform(a: ellipse.a, b: ellipse.b, theta: ellipse.theta) else { return (dRow, dColumn) }
        let corrected = transform.correctedOffset(dx: Float(dColumn), dy: Float(dRow))
        let scale = ellipseScale(ellipse)
        return (Double(corrected.y) * scale, Double(corrected.x) * scale)
    }

    /// The inverse of `offset`: where on the detector a corrected offset (px, on the calibration's scale) lies from the centre, so
    /// a simulated spot is drawn on the measured one of the same q.
    package static func detectorOffset(row: Double, column: Double, ellipse: RingEllipse?) -> (row: Double, column: Double) {
        guard let ellipse, ellipse.a > 0, ellipse.b > 0, ellipse.a.isFinite, ellipse.b.isFinite,
              let transform = EllipseTransform(a: ellipse.a, b: ellipse.b, theta: ellipse.theta) else { return (row, column) }
        let scale = ellipseScale(ellipse)
        let raw = transform.uncorrectedOffset(dx: Float(column / scale), dy: Float(row / scale))
        return (Double(raw.y), Double(raw.x))
    }

    /// The kinematic list of a structure to k_max (Å⁻¹), by the kit.
    package static func list(of structure: CrystalStructure, kMax: Double) throws -> KinematicReflectionList {
        try structure.kinematicReflections(kMax: kMax)
    }

    /// "{111}": the kit's family name without its spaces.
    package static func familyName(_ family: ReflectionFamily) -> String { family.name.replacingOccurrences(of: " ", with: "") }
}
