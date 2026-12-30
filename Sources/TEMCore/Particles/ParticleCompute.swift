// The Particles view's compute, on ImagoKit: Gaussian smoothing (`SeparableFilters.gaussianFilter`), a threshold on the raw range,
// connected-component labelling (`Segmentation.label`) and the objects' moments (`Segmentation.objectMoments`). Nothing here is a
// number of macTEM's own: the automatic outlines are `ObjectDetection.find` (what stands above the image's own noise; the kit's
// docs/parity.md counts it on public images), the threshold is `Thresholding.level` (a fraction of the raw range) or `Thresholding.otsu`, the compare is
// `.mask`, objects below the minimum area are removed from the mask by `BinaryMorphology.removeSmallObjects`, touching objects are parted
// at their necks (`ObjectDetection.separate`) or by scikit-image's recipe on the kit's functions (`ParticleCompute.split`: `DistanceTransform.euclidean`, `PeakLocalMax.find`,
// `Segmentation.watershed`, #1315), the summary (counts, a median
// and a mean of the kit's lengths and widths, the Miles–Lantuéjoul areal density) is `ObjectStatistics.arealDensity`, and the labels and
// every length, width, angle and centroid are ImagoKit's.
import Foundation
import ImagoCore
import ImagoFilters
import TEMBase
import TEMImages

package nonisolated struct ParticleSettings: Equatable, Sendable {
    package enum Polarity: String, Sendable, CaseIterable, Identifiable {
        /// Read from the image: the side whose outlines are sharper against the noise, or with a level the side that covers less of it.
        case automatic
        case bright, dark
        package var id: String { rawValue }
        package var title: String {
            switch self {
            case .automatic: "Auto"
            case .bright: "Bright"
            case .dark: "Dark"
            }
        }
    }

    /// How the objects are told from the background.
    package enum Method: String, Sendable, CaseIterable, Identifiable {
        /// What stands above the image's own noise, each object outlined at half its own height (`ObjectDetection.find`).
        case automatic
        /// The slider's fraction of the range.
        case manual
        /// Otsu's level of the pixels the objects are cut from.
        case otsu
        package var id: String { rawValue }
        package var title: String {
            switch self {
            case .automatic: "Auto"
            case .manual: "Manual"
            case .otsu: "Otsu"
            }
        }
    }

    /// Where touching objects are parted.
    package enum Split: String, Sendable, CaseIterable, Identifiable {
        /// Where the outline narrows to a neck: a long precipitate stays in one piece (`ObjectDetection.separate`).
        case necks
        /// One object for each centre, at least `minimumCentreDistance` apart: a long object is cut into pieces of that length (#1375).
        case centres
        package var id: String { rawValue }
        package var title: String { self == .necks ? "Necks" : "Distance" }
    }

    /// With `.automatic`: how many objects are expected in 100 images of noise alone.
    package static let falseObjectsInHundredImages = 1
    /// With `.automatic`: how high an object must be against the typical one, not to be left out as weaker.
    package static let leastHeight = 0.5

    package var polarity: Polarity = .automatic
    package var method: Method = .automatic
    /// The threshold as a fraction of the raw finite range: 0 is the minimum, 1 the maximum (`.manual` only).
    package var thresholdFraction = 0.5
    /// Gaussian smoothing before the threshold, in pixels; 0 is none, and with `.automatic` the one that suits the image.
    package var sigma = 0.0
    /// Levels the image first: a slope, a bowl or a lens's fall-off (`.automatic` only).
    package var unevenBackground = false
    /// Leaves out what is under half as high as the typical object, scratches of the support for one, and counts it (`.automatic` only).
    package var leavesOutWeaker = true
    package var connectivity: Segmentation.Connectivity = .eight
    /// An object of fewer pixels is removed from the mask before the objects are labelled.
    package var minimumArea = 4
    /// Parts objects that touch.
    package var splitsTouching = true
    package var split: Split = .necks
    /// With `.centres`: the smallest distance between the centres of two parts, in pixels, `peak_local_max`'s `min_distance`.
    package var minimumCentreDistance = 10
    /// Leaves an object cut by the image's edge, or by the region's border, out of the objects, the count and the statistics.
    package var leavesOutEdge = false
    /// The region to analyse (#110, ImageJ's rectangle selection): only its pixels are labelled, an object cut by its border is an edge
    /// object, Otsu's level is of its pixels and the areal density is per its area. nil is the whole image. The manual level stays a
    /// fraction of the WHOLE image's raw range, the range the Level slider shows.
    package var region: PixelCrop?
    package init() {}
}

package nonisolated struct ParticleObject: Equatable, Sendable, Identifiable {
    /// ImagoKit's moments, measured in the region analysed (its top-left pixel is 0, 0).
    package let moments: Segmentation.ObjectMoments
    /// The region's top-left pixel in the image (0, 0 for the whole image): what `centroidCol` and `centroidRow` add.
    package let originCol: Int
    package let originRow: Int
    package init(moments: Segmentation.ObjectMoments, originCol: Int = 0, originRow: Int = 0) {
        self.moments = moments; self.originCol = originCol; self.originRow = originRow
    }
    package var id: Int32 { moments.label }
    /// The centroid in IMAGE pixels.
    package var centroidCol: Double { moments.centroidCol + Double(originCol) }
    package var centroidRow: Double { moments.centroidRow + Double(originRow) }
    package var touchesEdge: Bool { moments.touchesEdge }
    /// Counted in the statistics: not on the image edge (cut by it). Objects below the minimum area are not objects.
    package var isCounted: Bool { !touchesEdge }
}

package nonisolated struct ParticleSummary: Equatable, Sendable {
    /// The objects found, and the small ones removed: `counted + edge + small`; without the edge objects left out.
    package var total = 0
    package var counted = 0
    /// Touching the image edge, or the region's border (whatever their size).
    package var edge = 0
    /// Below the minimum area, removed from the mask (not listed); with the parts a split left below it.
    package var small = 0
    /// Cut by the edge and left out (`ParticleSettings.leavesOutEdge`): in no other count, and not listed.
    package var edgeLeftOut = 0
    /// Whether the objects were told from the noise (`.automatic`), not by a level: what an empty list says.
    package var isAgainstNoise = false
    /// Above the noise, but weaker than half the typical object and left out (`ParticleSettings.leavesOutWeaker`): in no other count either.
    package var weakerLeftOut = 0
    /// Over the counted objects, in pixels; nil with none.
    package var medianLengthPx: Double?
    package var meanLengthPx: Double?
    package var meanWidthPx: Double?
    /// Counted objects per unit area of the scale's unit, edge-corrected (Miles–Lantuéjoul); nil when the image is not calibrated.
    package var arealDensity: Double?
    package init() {}
}

package nonisolated struct ParticleReport: Equatable, Sendable {
    package let settings: ParticleSettings
    package let width: Int
    package let height: Int
    /// The raw value of the level; nil when each object has its own (`.automatic`).
    package let thresholdValue: Float?
    /// The side the objects lie on, `.bright` or `.dark`: the one asked for, or the one found.
    package let side: ParticleSettings.Polarity
    /// What `.automatic` chose; nil with a level, and when nothing stands above the noise.
    package let limit: ParticleNoiseLimit?
    package let objects: [ParticleObject]
    package let summary: ParticleSummary
    /// The image's size, zero outside the region analysed.
    package let labels: Segmentation.LabelImage
    /// The rows of the databar that the image analysed was cut free of (`ImageDatabar`); 0 for none.
    package let databarRows: Int
}

/// What the automatic outlines were found with (`ObjectDetection.Detection`), in the image's own intensity and pixels.
package nonisolated struct ParticleNoiseLimit: Equatable, Sendable {
    /// The Gaussian smoothing the objects were found at.
    package let smoothing: Double
    /// The noise left after it, one standard deviation.
    package let noise: Double
    /// How far above that image's background something must rise to be an object.
    package let height: Double
    /// The scale the background was levelled at; nil when it was not.
    package let backgroundScale: Double?
    package let weaker: Int
}

/// The mask the objects are labelled in, and how it came about.
package nonisolated struct ParticleCut: Sendable {
    package let mask: [Bool]
    package let threshold: Float?
    package let side: ParticleSettings.Polarity
    package let limit: ParticleNoiseLimit?
}

/// The region to analyse as pixels (pure): the rectangle a drag covers, and the region held to an image.
package nonisolated enum ParticleRegion {
    /// The pixels a drag from `a` to `b` covers (image coordinates, a pixel's centre at whole numbers), held to the image; nil when
    /// it is under 2 pixels either way (a click is not a region).
    package static func drawn(from a: ImagePoint, to b: ImagePoint, width: Int, height: Int) -> PixelCrop? {
        guard width > 0, height > 0 else { return nil }
        func index(_ v: Double, _ n: Int) -> Int { min(max(Int(v.rounded()), 0), n - 1) }
        let c0 = index(min(a.x, b.x), width), c1 = index(max(a.x, b.x), width)
        let r0 = index(min(a.y, b.y), height), r1 = index(max(a.y, b.y), height)
        guard c1 - c0 + 1 >= 2, r1 - r0 + 1 >= 2 else { return nil }
        return PixelCrop(row: r0, col: c0, height: r1 - r0 + 1, width: c1 - c0 + 1)
    }

    /// `region` held to a `width` × `height` image; nil (the whole image) when there is none, or nothing of it is on the image,
    /// or it covers the whole image.
    package static func clamped(_ region: PixelCrop?, width: Int, height: Int) -> PixelCrop? {
        guard let region else { return nil }
        let c0 = max(region.col, 0), r0 = max(region.row, 0)
        // The far edges saturate: a region typed through the agent door may hold any Int, and a plain sum traps (#924).
        let c1 = min(farEdge(region.col, region.width), width), r1 = min(farEdge(region.row, region.height), height)
        guard c1 > c0, r1 > r0 else { return nil }
        if c0 == 0, r0 == 0, c1 == width, r1 == height { return nil }
        return PixelCrop(row: r0, col: c0, height: r1 - r0, width: c1 - c0)
    }

    /// `start + length`, held to Int's range where the sum would overflow.
    private static func farEdge(_ start: Int, _ length: Int) -> Int {
        let (sum, overflow) = start.addingReportingOverflow(length)
        return overflow ? (length > 0 ? Int.max : Int.min) : sum
    }

    /// "x 10, y 20 · 500 × 400 px", or "Whole image".
    package static func text(_ region: PixelCrop?) -> String {
        guard let r = region else { return "Whole image" }
        return "x \(r.col), y \(r.row) · \(r.width) × \(r.height) px"
    }

    /// The values of `values` (row-major, `width` wide) inside `region`.
    package static func crop<T>(_ values: [T], width: Int, to region: PixelCrop) -> [T] {
        var out: [T] = []
        out.reserveCapacity(region.width * region.height)
        for row in region.row..<(region.row + region.height) {
            let start = row * width + region.col
            out.append(contentsOf: values[start..<(start + region.width)])
        }
        return out
    }
}

/// A pixel size for lengths: units per pixel, and the unit ("px" when the image is not calibrated or its pixels are not square).
package nonisolated struct ParticleScale: Equatable, Sendable {
    package let perPixel: Double
    package let unit: String
    package init(perPixel: Double, unit: String) { self.perPixel = perPixel; self.unit = unit }
    package var isCalibrated: Bool { unit != "px" }
}

package nonisolated enum ParticleError: Error, Equatable, LocalizedError {
    case noFiniteValues
    package var errorDescription: String? { "The image holds no finite value to threshold." }
}

package nonisolated enum ParticleCompute {
    /// The raw finite range of `pixels`; nil when none is finite.
    package static func range(_ pixels: [Float]) -> ClosedRange<Float>? {
        var lo = Float.infinity, hi = -Float.infinity
        for v in pixels where v.isFinite { lo = min(lo, v); hi = max(hi, v) }
        return lo <= hi ? lo...hi : nil
    }

    /// The pixels the objects are cut from: smoothed when sigma > 0 (a non-finite pixel is read as the range's low end first).
    package static func smoothed(_ pixels: [Float], width: Int, height: Int, sigma: Double, low: Float) throws -> [Float] {
        guard sigma > 0 else { return pixels }
        let clean = pixels.map { $0.isFinite ? $0 : low }
        return try SeparableFilters.gaussianFilter(clean, rows: height, columns: width, sigma: (row: sigma, column: sigma))
    }

    /// The objects' pixels under `settings`: what stands above the noise (`.automatic`), or what is on the object side of a level.
    package static func mask(pixels: [Float], width: Int, height: Int, range: ClosedRange<Float>, settings: ParticleSettings) throws -> ParticleCut {
        settings.method == .automatic ? try aboveNoise(pixels: pixels, width: width, height: height, settings: settings)
            : try beyondLevel(pixels: pixels, width: width, height: height, range: range, settings: settings)
    }

    /// `ObjectDetection.find` on the image, or on the region's pixels alone. A pixel that is not finite is read as the median of the others:
    /// the low end would be a dark object.
    private static func aboveNoise(pixels: [Float], width: Int, height: Int, settings: ParticleSettings) throws -> ParticleCut {
        let region = ParticleRegion.clamped(settings.region, width: width, height: height)
        var data = region.map { ParticleRegion.crop(pixels, width: width, to: $0) } ?? pixels
        if !data.allSatisfy(\.isFinite) {
            let finite = data.filter(\.isFinite).sorted()
            guard !finite.isEmpty else { throw ParticleError.noFiniteValues }
            data = data.map { $0.isFinite ? $0 : finite[finite.count / 2] }
        }
        let asked: ObjectDetection.Side? = switch settings.polarity {
        case .automatic: nil
        case .bright: .brighter
        case .dark: .darker
        }
        let found = try ObjectDetection.find(data, rows: region?.height ?? height, columns: region?.width ?? width, settings: .init(
            side: asked, smoothing: settings.sigma > 0 ? min(settings.sigma, 1024) : nil, unevenBackground: settings.unevenBackground,
            falseAlarmRate: Double(ParticleSettings.falseObjectsInHundredImages) / 100, leastHeight: settings.leavesOutWeaker ? ParticleSettings.leastHeight : 0))
        guard let found else {
            // Nothing found lies on no side; the one asked for, or bright, is what the report says of its empty list.
            return ParticleCut(mask: [Bool](repeating: false, count: pixels.count), threshold: nil,
                               side: settings.polarity == .dark ? .dark : .bright, limit: nil)
        }
        var mask = found.mask
        if let region {
            mask = [Bool](repeating: false, count: pixels.count)
            for row in 0..<region.height {
                let to = (region.row + row) * width + region.col
                mask.replaceSubrange(to..<(to + region.width), with: found.mask[(row * region.width)..<((row + 1) * region.width)])
            }
        }
        return ParticleCut(mask: mask, threshold: nil, side: found.side == .brighter ? .bright : .dark,
                           limit: ParticleNoiseLimit(smoothing: found.smoothing, noise: found.noise, height: found.limit,
                                                     backgroundScale: found.backgroundScale, weaker: found.weaker))
    }

    /// `true` where the (smoothed) pixel is on the object side of the threshold. The manual level is a fraction of the raw range;
    /// Otsu's is ImagoKit's `threshold_otsu` of the finite pixels the mask is cut from (the smoothed ones when sigma > 0).
    /// With a region (`settings.region`), Otsu's level is of the region's pixels and the mask is false outside it; the image is smoothed
    /// whole first, so the region's border is not an edge of the filter.
    private static func beyondLevel(pixels: [Float], width: Int, height: Int, range: ClosedRange<Float>, settings: ParticleSettings) throws -> ParticleCut {
        let region = ParticleRegion.clamped(settings.region, width: width, height: height)
        let data = try smoothed(pixels, width: width, height: height, sigma: settings.sigma, low: range.lowerBound)
        // The pixels the level is judged by; made only where they are needed.
        func finite() throws -> [Float] {
            let values = (region.map { ParticleRegion.crop(data, width: width, to: $0) } ?? data).filter(\.isFinite)
            guard !values.isEmpty else { throw ParticleError.noFiniteValues }
            return values
        }
        let t: Float
        if settings.method == .otsu {
            t = Float(try Thresholding.otsu(.float32(finite())))
        } else {
            guard let level = Thresholding.level(pixels, atFraction: settings.thresholdFraction) else { throw ParticleError.noFiniteValues }
            t = level
        }
        var side = settings.polarity
        if side == .automatic {
            // Objects cover less of an image than what they lie on.
            let values = try finite()
            side = 2 * values.count { $0 > t } <= values.count ? .bright : .dark
        }
        var mask = Thresholding.mask(data, threshold: t, polarity: side == .bright ? .bright : .dark)
        if let region {
            for row in 0..<height {
                let inRows = row >= region.row && row < region.row + region.height
                for col in 0..<width where mask[row * width + col]
                    && !(inRows && col >= region.col && col < region.col + region.width) { mask[row * width + col] = false }
            }
        }
        return ParticleCut(mask: mask, threshold: t, side: side, limit: nil)
    }

    /// `components`, the connected components of `mask`, with touching objects parted, as scikit-image's watershed example does it:
    /// `distance = distance_transform_edt(mask)`, `peak_local_max(distance, min_distance=, labels=components, exclude_border=False)`
    /// as the markers, `watershed(-distance, markers, mask=mask, connectivity=)`. An object with one centre stays whole, and every
    /// object has at least one, so the parts cover the mask.
    package static func split(_ components: Segmentation.LabelImage, mask: [Bool], minimumCentreDistance: Int,
                              connectivity: Segmentation.Connectivity) throws -> Segmentation.LabelImage {
        // A mask without background has no distance, and one object.
        guard components.count > 0, mask.contains(false) else { return components }
        let w = components.width, h = components.height
        let distance = try DistanceTransform.euclidean(foreground: mask, rows: h, columns: w)
        try Task.checkCancellation()
        let peaks = try PeakLocalMax.find(distance, rows: h, columns: w, minDistance: minimumCentreDistance,
                                          excludeBorder: .width(row: 0, column: 0), labels: components.labels.map { Int($0) })
        try Task.checkCancellation()
        // One centre an object: the watershed would give the components back.
        if peaks.count == components.count { return components }
        let markers = try Segmentation.markers(peakRows: peaks.map(\.row), peakColumns: peaks.map(\.column), rows: h, columns: w)
        let labels = try Segmentation.watershed(image: distance.map { -$0 }, markers: markers, rows: h, columns: w, mask: mask,
                                                connectivity: connectivity)
        return Segmentation.LabelImage(width: w, height: h, labels: labels, count: peaks.count)
    }

    /// `components`, the connected components of `mask`, parted where they narrow to a neck (`ObjectDetection.separate`). The kit's parts are
    /// 8-connected: with 4-connected components a part that holds two of them is two objects.
    package static func splitAtNecks(_ components: Segmentation.LabelImage, mask: [Bool]) throws -> Segmentation.LabelImage {
        guard components.count > 0 else { return components }
        let parts = try ObjectDetection.separate(mask, rows: components.height, columns: components.width)
        struct Pair: Hashable { let part: Int32, component: Int32 }
        var numbers: [Pair: Int32] = [:]
        let labels = zip(parts.labels, components.labels).map { part, component -> Int32 in
            guard component > 0 else { return 0 }
            let pair = Pair(part: part, component: component)
            if let number = numbers[pair] { return number }
            let number = Int32(numbers.count + 1)
            numbers[pair] = number
            return number
        }
        return Segmentation.LabelImage(width: components.width, height: components.height, labels: labels, count: numbers.count)
    }

    /// The largest hole taken for noise, in pixels. Fixed, not the minimum area: raised past the gaps of a packed cluster, that closed them
    /// and the cluster was one object.
    private static let pinhole = 3

    /// `mask` with its holes of up to `pinhole` pixels closed, none larger than what is dropped as too small an object. The background's
    /// connectivity is the other one, as a hole must be cut off from it. With `.centres` allowed closer than the default the person is after
    /// small particles, whose gaps when packed are no larger than a pinhole (0.16 r² px between three discs of radius r): nothing is closed.
    private static func closingPinholes(_ mask: [Bool], width: Int, height: Int, settings: ParticleSettings) throws -> [Bool] {
        guard settings.split == .necks || settings.minimumCentreDistance >= ParticleSettings().minimumCentreDistance else { return mask }
        return try BinaryMorphology.removeSmallObjects(mask.map { !$0 }, width: width, height: height, maxSize: min(settings.minimumArea - 1, pinhole),
                                                connectivity: settings.connectivity == .eight ? .four : .eight).map { !$0 }
    }

    /// `labels` with only the objects `keeps` holds true for (index: the label less one), numbered again from 1 in the same order.
    private static func keeping(_ labels: Segmentation.LabelImage, _ keeps: [Bool]) -> Segmentation.LabelImage {
        guard keeps.contains(false) else { return labels }
        var number = [Int32](repeating: 0, count: keeps.count + 1)
        var count = 0
        for (i, kept) in keeps.enumerated() where kept {
            count += 1
            number[i + 1] = Int32(count)
        }
        return Segmentation.LabelImage(width: labels.width, height: labels.height, labels: labels.labels.map { number[Int($0)] }, count: count)
    }

    /// The objects of at least `area` pixels.
    private static func atLeast(_ area: Int, in labels: Segmentation.LabelImage) -> [Bool] {
        var areas = [Int](repeating: 0, count: labels.count + 1)
        for label in labels.labels { areas[Int(label)] += 1 }
        return areas.dropFirst().map { $0 >= area }
    }

    /// The objects with no pixel on the frame's outermost rows and columns.
    private static func clearOfEdge(in labels: Segmentation.LabelImage) -> [Bool] {
        let w = labels.width, h = labels.height
        var clear = [Bool](repeating: true, count: labels.count + 1)
        for col in 0..<w {
            clear[Int(labels.labels[col])] = false
            clear[Int(labels.labels[(h - 1) * w + col])] = false
        }
        for row in 0..<h {
            clear[Int(labels.labels[row * w])] = false
            clear[Int(labels.labels[row * w + w - 1])] = false
        }
        return Array(clear.dropFirst())
    }

    /// The objects of `pixels` under `settings`. `pixelSize` (units per pixel, nil when not calibrated) gives the areal density;
    /// `databarRows` are the rows of the databar already cut off `pixels`, for the report to name.
    package static func analyse(pixels: [Float], width: Int, height: Int, settings: ParticleSettings,
                                pixelSize: Double? = nil, databarRows: Int = 0) throws -> ParticleReport {
        guard let range = range(pixels) else { throw ParticleError.noFiniteValues }
        let full = try mask(pixels: pixels, width: width, height: height, range: range, settings: settings)
        // With a region, the objects are found in its pixels alone: its border is the frame (edge objects, the density's area).
        let region = ParticleRegion.clamped(settings.region, width: width, height: height)
        let mask = region.map { ParticleRegion.crop(full.mask, width: width, to: $0) } ?? full.mask
        let w = region?.width ?? width, h = region?.height ?? height
        // A cancelled run (its file closed, #618) stops between stages and lets go of the image it took.
        try Task.checkCancellation()
        let found = try Segmentation.label(mask, width: w, height: h, connectivity: settings.connectivity)
        try Task.checkCancellation()
        // scikit-image's `remove_small_objects(max_size=)` clears objects of at most max_size pixels: below the minimum is minimum − 1.
        let kept = try BinaryMorphology.removeSmallObjects(mask, width: w, height: h, maxSize: settings.minimumArea - 1,
                                                           connectivity: settings.connectivity)
        try Task.checkCancellation()
        let components = try Segmentation.label(kept, width: w, height: h, connectivity: settings.connectivity)
        try Task.checkCancellation()
        var labels = components
        if settings.splitsTouching {
            // The centres are looked for with the pinholes noise leaves in an object closed: each moved the distance's maxima, and one noisy
            // disc came back as many (#1375). The objects keep their own pixels.
            let whole = try closingPinholes(kept, width: w, height: h, settings: settings)
            let connected = try Segmentation.label(whole, width: w, height: h, connectivity: settings.connectivity)
            let parted = settings.split == .necks ? try splitAtNecks(connected, mask: whole)
                : try split(connected, mask: whole, minimumCentreDistance: settings.minimumCentreDistance, connectivity: settings.connectivity)
            labels = Segmentation.LabelImage(width: w, height: h, labels: zip(parted.labels, kept).map { $1 ? $0 : 0 }, count: parted.count)
        }
        // A part below the minimum area is removed as any small object is.
        let parts = labels.count
        labels = keeping(labels, atLeast(settings.minimumArea, in: labels))
        let small = found.count - components.count + parts - labels.count
        let withEdge = labels.count
        if settings.leavesOutEdge { labels = keeping(labels, clearOfEdge(in: labels)) }
        let edgeLeftOut = withEdge - labels.count
        try Task.checkCancellation()
        let objects = try Segmentation.objectMoments(labels).map {
            ParticleObject(moments: $0, originCol: region?.col ?? 0, originRow: region?.row ?? 0)
        }
        let density = try ObjectStatistics.arealDensity(labels: labels, pixelSize: pixelSize)
        var s = ParticleSummary()
        s.counted = density.counted
        s.edge = density.edgeExcluded
        s.small = small
        s.edgeLeftOut = edgeLeftOut
        s.isAgainstNoise = settings.method == .automatic
        s.weakerLeftOut = full.limit?.weaker ?? 0
        s.total = s.counted + s.edge + s.small
        s.medianLengthPx = density.medianLength
        let lengths = objects.filter(\.isCounted).map(\.moments.lengthPx)
        s.meanLengthPx = lengths.isEmpty ? nil : lengths.reduce(0, +) / Double(lengths.count)
        s.meanWidthPx = density.meanWidth
        s.arealDensity = density.arealDensity
        // The labels on the image's own grid (zero outside the region), so the pointer readout and the overlay need no offset.
        var placed = labels
        if let region {
            var grid = [Int32](repeating: 0, count: width * height)
            for row in 0..<region.height {
                let to = (region.row + row) * width + region.col
                grid.replaceSubrange(to..<(to + region.width), with: labels.labels[(row * region.width)..<((row + 1) * region.width)])
            }
            placed = Segmentation.LabelImage(width: width, height: height, labels: grid, count: labels.count)
        }
        return ParticleReport(settings: settings, width: width, height: height, thresholdValue: full.threshold, side: full.side, limit: full.limit,
                              objects: objects, summary: s, labels: placed, databarRows: databarRows)
    }

    /// The scale lengths are shown in: the x axis (ImagoKit's `ScaleBarMath.sampling`), or pixels when the image is not calibrated
    /// or its two axes differ.
    package static func scale(of image: CalibratedImage) -> ParticleScale {
        guard image.hasSquarePixels == true else { return ParticleScale(perPixel: 1, unit: "px") }
        let s = ScaleBarMath.sampling(x: image.x, y: image.y, width: image.width, height: image.height, unitLabel: UnitDisplay.label)
        return ParticleScale(perPixel: s.perPixel, unit: s.unit)
    }
}

package nonisolated enum ParticleFormat {
    /// A number a person reads (the object table, the inspector, the pointer readout): three significant digits in the locale's decimal
    /// mark, never grouped, as `UnitDisplay.number` writes every other number in the Image room ("0,873" in de_DE).
    package static func number(_ v: Double, locale: Locale = UnitDisplay.reader) -> String { UnitDisplay.number(v, digits: 3, locale: locale) }

    /// The same number for the CSV a script reads: printf's `%.3g`, always a point.
    package static func csvNumber(_ v: Double) -> String { String(format: "%.3g", v) }

    /// "128 objects · 97 counted · 19 edge · 12 small", or with the edge particles left out "109 objects · 97 counted · 19 edge left
    /// out · 12 small".
    package static func counts(_ s: ParticleSummary) -> String {
        let edge = s.edgeLeftOut > 0 ? "\(s.edgeLeftOut) edge left out" : "\(s.edge) edge"
        return "\(s.total) object\(s.total == 1 ? "" : "s") · \(s.counted) counted · \(edge) · \(s.small) small"
            + (s.weakerLeftOut > 0 ? " · \(s.weakerLeftOut) weaker left out" : "")
    }

    /// "Databar left out (128 px)"; nil when none was.
    package static func databar(_ r: ParticleReport) -> String? {
        r.databarRows > 0 ? "Databar left out (\(r.databarRows) px)" : nil
    }

    /// The three choices of what is counted (#1315), for the CSV's provenance.
    package static func separation(_ r: ParticleReport) -> String {
        let s = r.settings
        let split = !s.splitsTouching ? "off" : s.split == .necks
            ? "on, at necks under 0.9 of the smaller part's half-width and 1.5 px narrower than it (ImagoKit ObjectDetection.separate)"
            : "on, smallest distance between centres \(s.minimumCentreDistance) px (watershed of the distance to the background: ImagoKit Segmentation.watershed)"
        return "split touching particles: \(split); edge particles left out: \(s.leavesOutEdge ? "yes" : "no"); "
            + "databar left out: \(r.databarRows > 0 ? "\(r.databarRows) px" : "none")"
    }

    /// "median length 18.2 nm · mean length 19.6 nm · mean width 5.9 nm", or why there is none.
    package static func sizes(_ s: ParticleSummary, scale: ParticleScale, locale: Locale = UnitDisplay.reader) -> String {
        guard let median = s.medianLengthPx, let width = s.meanWidthPx else { return noSizes(s) }
        func length(_ px: Double) -> String { "\(number(px * scale.perPixel, locale: locale)) \(scale.unit)" }
        return ["median length \(length(median))", s.meanLengthPx.map { "mean length \(length($0))" }, "mean width \(length(width))"]
            .compactMap(\.self).joined(separator: " · ")
    }

    /// A simulated or drawn image has no noise to measure against.
    package static let nothingAboveNoise = "Nothing stands out from this image's noise. For an image without noise, such as a simulation, choose Otsu or Manual."

    /// Why no size is given: nothing found, or every object cut by the edge, whose size is not the object's.
    private static func noSizes(_ s: ParticleSummary) -> String {
        // Edge objects left out are not in the total: they are why nothing is counted all the same.
        let cut = s.edge + s.edgeLeftOut
        if cut > 0 { return "No object is counted: the edge cuts \(cut == 1 ? "the one found" : "all \(cut)"), so no size is given." }
        guard s.total == 0 else { return "No object is counted: all are below the minimum area." }
        return s.isAgainstNoise ? nothingAboveNoise : "No objects above the threshold."
    }

    /// Why the sizes are in pixels; nil for a calibrated image.
    package static func uncalibratedNote(_ scale: ParticleScale) -> String? {
        scale.isCalibrated ? nil : "The image is not calibrated (or its pixels are not square): sizes are in pixels."
    }

    /// The note for an image that is a render (a TIFF of the screen, #110): its burnt-in labels and scale bar are pixels and are found as
    /// objects. nil for any other image.
    package static func renderNote(notes: [String]) -> String? {
        guard OpeningContrast.isRendered(notes: notes) else { return nil }
        return "This image is a render: burnt-in labels and scale bars are pixels and are found as objects. Draw a region that leaves them out."
    }

    /// "areal density 0.00123 /nm² (edge-corrected)", or why there is none.
    package static func density(_ s: ParticleSummary, scale: ParticleScale) -> String {
        guard scale.isCalibrated, let d = s.arealDensity else { return "No areal density: the image is not calibrated." }
        return "areal density \(number(d)) /\(scale.unit)² (edge-corrected)"
    }

    /// "Dark objects, found at smoothing σ 1.4 px": what `.automatic` chose; nil with a level, and when nothing was found.
    package static func chosen(_ r: ParticleReport, locale: Locale = UnitDisplay.reader) -> String? {
        guard let limit = r.limit else { return nil }
        let side = r.side == .dark ? "Dark" : "Bright"
        return "\(side) objects, found at smoothing σ \(number(limit.smoothing, locale: locale)) px"
            + (limit.backgroundScale.map { ", background levelled at \(number($0, locale: locale)) px" } ?? "")
    }

    /// How the threshold was chosen, for the CSV's provenance line (point decimals: `csvNumber`).
    package static func threshold(_ r: ParticleReport) -> String {
        let level = r.thresholdValue.map { csvNumber(Double($0)) } ?? "none"
        return switch r.settings.method {
        case .automatic: automatic(r)
        case .manual: "fraction \(csvNumber(r.settings.thresholdFraction)) of the raw range = \(level)"
        case .otsu: "Otsu (ImagoKit Thresholding.otsu, 256 bins) = \(level)"
        }
    }

    private static func automatic(_ r: ParticleReport) -> String {
        let rate = "\(ParticleSettings.falseObjectsInHundredImages) false object expected in 100 images of noise (ImagoKit ObjectDetection.find)"
        guard let limit = r.limit else { return "nothing above the noise at \(rate)" }
        return "above the noise at \(rate): noise \(csvNumber(limit.noise)) and limit \(csvNumber(limit.height)) over the background in the smoothed image; "
            + "each outlined at half its own height, "
            + (r.settings.leavesOutWeaker ? "\(limit.weaker) under half the typical height left out" : "weaker ones kept")
            + (limit.backgroundScale.map { "; background levelled at \(csvNumber($0)) px" } ?? "")
    }

    /// The side the objects lie on, and whether it was asked for or found.
    package static func side(_ r: ParticleReport) -> String {
        r.side.rawValue + (r.settings.polarity == .automatic ? " (from the image)" : "")
    }

    /// " region x 10 y 20 500 x 400 px (its border is the edge, the density per its area)," with a region; empty for the whole image, so
    /// that file is as before.
    package static func regionNote(_ r: ParticleReport) -> String {
        guard let g = ParticleRegion.clamped(r.settings.region, width: r.width, height: r.height) else { return "" }
        return " region analysed x \(g.col) y \(g.row) \(g.width) x \(g.height) px (its border is the edge; the density is per its area),"
    }

    /// The objects as CSV with provenance comment lines; lengths in the scale's unit beside the pixels.
    package static func csv(_ r: ParticleReport, scale: ParticleScale, fileName: String) -> String {
        let u = scale.isCalibrated ? scale.unit : "px"
        let density = scale.isCalibrated ? r.summary.arealDensity : nil
        let densityLine = density != nil
            ? "# areal density: \(String(format: "%.6g", density ?? 0)) per \(scale.unit)^2, counted objects weighted by Miles-Lantuejoul's edge correction (ImagoKit ObjectStatistics.arealDensity)"
            : "# areal density: none (the image is not calibrated)"
        var out = ["# \(AppName.writer) particles, file: \(CSVText.headerValue(fileName))",
                   "# threshold: \(side(r)) objects, \(threshold(r)),\(regionNote(r)) smoothing sigma \(csvNumber(r.limit?.smoothing ?? r.settings.sigma)) px, connectivity \(r.settings.connectivity.rawValue), minimum area \(r.settings.minimumArea) px (smaller objects removed: ImagoKit BinaryMorphology.removeSmallObjects)",
                   "# \(ParticleFormat.counts(r.summary)); labels, centroids, lengths, widths and angles: ImagoKit Segmentation.objectMoments; counted = not touching the image edge",
                   "# \(separation(r))",
                   densityLine,
                   "# length_ and width_ in \(u) (pixel size \(csvNumber(scale.perPixel)) \(scale.unit)/px); angle: long axis from +x toward +y, degrees",
                   // `small` stays so a script reading the columns by position keeps working: objects below the minimum area are now removed before
                   // labelling, so a listed object is never small (always 0); the count removed is in the summary line above.
                   "label,counted,touches_edge,small,area_px,centroid_x_px,centroid_y_px,length_px,width_px,angle_deg,length_\(u),width_\(u),area_\(u)2"]
        for o in r.objects {
            let m = o.moments
            let cells: [String] = ["\(m.label)", o.isCounted ? "1" : "0", m.touchesEdge ? "1" : "0", "0", "\(m.area)",
                                   String(format: "%.4f", o.centroidCol), String(format: "%.4f", o.centroidRow),
                                   String(format: "%.4f", m.lengthPx), String(format: "%.4f", m.widthPx), String(format: "%.3f", m.orientationDegrees),
                                   String(format: "%.5g", m.lengthPx * scale.perPixel), String(format: "%.5g", m.widthPx * scale.perPixel),
                                   String(format: "%.5g", Double(m.area) * scale.perPixel * scale.perPixel)]
            out.append(cells.joined(separator: ","))
        }
        return out.joined(separator: "\n") + "\n"
    }
}
