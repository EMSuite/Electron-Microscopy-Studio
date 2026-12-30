//
//  FFTAnalysis.swift
//  Role: the one owner of the FFT room's state for one open file: the region transformed, the spots measured on its transform, what
//        the source pane shows, the mask's radius and edge, the HRTEM filters' parameters and the spectrum's display
//        window — small values, kept while the file is cold, as the marks are (`OpenItem.fft`, beside `measurements`) —
//        and, while the room shows the file, the products: the spectrum ready to draw with its radial profile, the
//        masked inverse, ABSF and Wiener, GPA's strain maps (`FFTStrain.swift`). The numbers are ImagoKit's (`PowerSpectrum`, `RadialProfile`, `SpotMeasurement`,
//        `MaskedInverseFFT`, `HRTEMFilter`; the room's region, bin and unit rules are ImagoFFT's `FFTRegion`, `SpectrumBin`, `FFTUnits`; `FFTMask` is ImagoFFT's); this owner asks for them and
//        publishes what it is answered, by the live-update rule R2.
//
//        SAVED: the region, the spots and the settings are kept with the file's work (`FFTSavedWork`, `WorkKeeping`) and come back when it
//        opens again; the products are made again from them.
//
//  R2, THE LANES: five kinds of work — the spectrum (with its profile and display), a spot, the masked inverse, the
//  filters, the strain maps — each a lane that runs at most one job. A request while its job runs replaces the lane's pending key (the
//  newest wins); a job's answer is published only if its key still equals the lane's wanted key AND the room still shows
//  the file (`release()` bumps the lane's generation), otherwise it is dropped; then the pending key, if it is still
//  wanted and is not what just landed, runs. A newer key never interrupts a running job (its answer is dropped); `release()`
//  cancels it, and the live work stops at its next stage, so a closed file's pixels go without waiting for its FFT (#618).
//  Spots are the one FIFO lane: each click is its own job, in order, one at a time. Jobs are Tasks started on the main
//  actor that await the injected `FFTCompute` closures; the live ones run TEMCore in `@concurrent` functions below.
//

import Foundation
import Observation
import Synchronization
import ImagoCore
import ImagoFFT
import ImagoFilters
import ShellUndo
import TEMCore

// MARK: - Keys

/// What a spectrum is of: the file's pixels as last read (its canvas's content version) and the region (nil: the whole
/// image).
package nonisolated struct FFTSpectrumKey: Sendable, Equatable {
    package let contentVersion: Int
    package let crop: PixelCrop?
    /// What is done to the region's pixels before the transform (smoothing, band-pass, window); none by default.
    package let preprocess: FFTPreprocess

    package init(contentVersion: Int, crop: PixelCrop?, preprocess: FFTPreprocess = FFTPreprocess()) {
        self.contentVersion = contentVersion
        self.crop = crop
        self.preprocess = preprocess
    }
}

/// What a masked inverse is of: a spectrum's key and the mask's spots (centres, radius and edge, R4).
package nonisolated struct FFTMaskKey: Sendable, Equatable {
    package let spectrum: FFTSpectrumKey
    package let spots: [MaskedInverseFFT.Spot]

    package init(spectrum: FFTSpectrumKey, spots: [MaskedInverseFFT.Spot]) {
        self.spectrum = spectrum
        self.spots = spots
    }
}

/// What a filter run is of: the file's pixels, the region and the parameters.
package nonisolated struct FFTFilterKey: Sendable, Equatable {
    package let spectrum: FFTSpectrumKey
    package let parameters: HRTEMFilter.Parameters

    package init(spectrum: FFTSpectrumKey, parameters: HRTEMFilter.Parameters) {
        self.spectrum = spectrum
        self.parameters = parameters
    }
}

// MARK: - Spots

/// One spot: the bin clicked, on which spectrum, and what the estimator answered.
package nonisolated struct FFTSpot: Sendable, Identifiable {
    package enum Outcome: Sendable {
        case measuring
        case measured(SpotMeasurement)
        /// The kit's reason: `.noPower` for a window with no power (a constant region) and `.nonFinite` for an image with a NaN or an
        /// infinity (ImagoKit 0.6.0 refuses both where it answered NaN before), as well as its other refusals.
        case refused(SpotMeasurementError)
    }

    package let id: UUID
    /// As listed and drawn, from 1; not reused while the spots stand.
    package let number: Int
    /// The bin clicked, in the centred spectrum.
    package let row: Int
    package let col: Int
    /// The spectrum the click was on.
    package let spectrumKey: FFTSpectrumKey
    package var outcome: Outcome
    /// Whether the masked inverse passes this spot (only a measured one: a refused spot, or one with no peak, has no centroid).
    package var inMask: Bool
    /// The finder's local contrast for a found spot (`FFTSpotFinder.Found.contrast`, display units); nil for a clicked one.
    package let contrast: Float?
    /// How many spots this strong the noise alone would give (`FFTSpotFinder.Found.falseAlarms`); nil for a clicked one.
    package let falseAlarms: Double?

    package init(id: UUID = UUID(), number: Int, row: Int, col: Int, spectrumKey: FFTSpectrumKey,
                 outcome: Outcome = .measuring, inMask: Bool = true, contrast: Float? = nil, falseAlarms: Double? = nil) {
        self.id = id
        self.falseAlarms = falseAlarms
        self.contrast = contrast
        self.number = number
        self.row = row
        self.col = col
        self.spectrumKey = spectrumKey
        self.outcome = outcome
        self.inMask = inMask
    }

    package var measured: SpotMeasurement? {
        if case .measured(let m) = outcome { return m }
        return nil
    }

    /// The same spot, to be measured again.
    fileprivate var unanswered: FFTSpot {
        var spot = self
        spot.outcome = .measuring
        return spot
    }
}

// MARK: - The angle between spots

/// A measured spot's angle to the first measured spot of the list (the reference): the kit's `SpotMeasurement.angle`, in degrees 0...180. Adding or removing a later spot
/// never changes another's angle; removing the reference moves the reference to the next measured spot.
package nonisolated enum FFTSpotAngles {
    package struct Angle: Equatable, Sendable {
        package let degrees: Double
        /// The reference spot's number, as the list shows it.
        package let reference: Int
        package init(degrees: Double, reference: Int) { self.degrees = degrees; self.reference = reference }
    }

    package static func angles(_ spots: [FFTSpot]) -> [UUID: Angle] {
        guard let reference = spots.first(where: { $0.measured != nil }), let base = reference.measured else { return [:] }
        var out: [UUID: Angle] = [:]
        for spot in spots where spot.id != reference.id {
            guard let m = spot.measured, let degrees = try? SpotMeasurement.angle(base, m) else { continue }
            out[spot.id] = Angle(degrees: degrees, reference: reference.number)
        }
        return out
    }
}

// MARK: - Products (reference-held: observation compares their identity, never megabytes)
//
// `nonisolated` so a `@concurrent` job can build one: they are immutable values whose members are all `Sendable`.

/// A spectrum ready to draw.
package nonisolated final class FFTSpectrumProduct: Sendable {
    package let key: FFTSpectrumKey
    package let width: Int
    package let height: Int
    /// `PowerSpectrum`'s frequency step per bin and unit on each axis.
    package let spacingX: Double
    package let spacingY: Double
    package let unitsX: String
    package let unitsY: String
    /// `SpectrumDisplay`'s values as 16-bit levels over their finite range (`CanvasPixels.displayLevels`, NaN drawn masked; two
    /// bytes a pixel, not four, macEM#579); `rawRange` is that range and
    /// `histogram` the histogram of the finite values (the Spectrum Display section).
    package let canvas: CanvasPixels
    package let defaultWindow: SpectrumDisplay.Window?
    /// `RadialProfile.compute` at its default width; nil when refused (the axes in different units).
    package let profile: RadialProfile?
    /// The transformed pixels alone, linear over their own finite range: the source pane's Region view. Nil when they are the file's own
    /// pixels (the whole image, no preprocessing): the view draws the file's canvas over its range, and no second full-size copy is
    /// held (12 Nov: the whole-image FFT of the 187 MP alite SEM image held one more 750 MB array).
    package let region: CanvasPixels?

    package init(key: FFTSpectrumKey, width: Int, height: Int, spacingX: Double, spacingY: Double, unitsX: String,
                 unitsY: String, canvas: CanvasPixels, defaultWindow: SpectrumDisplay.Window?, profile: RadialProfile?,
                 region: CanvasPixels?) {
        self.key = key
        self.width = width
        self.height = height
        self.spacingX = spacingX
        self.spacingY = spacingY
        self.unitsX = unitsX
        self.unitsY = unitsY
        self.canvas = canvas
        self.defaultWindow = defaultWindow
        self.profile = profile
        self.region = region
    }
}

/// The masked inverse of the transformed pixels, ready to draw.
package nonisolated final class FFTMaskedInverseProduct: Sendable {
    package let key: FFTMaskKey
    /// Linear over its own finite range.
    package let canvas: CanvasPixels
    /// `MaskedInverseFFT.imaginaryMax`: what the inverse left in the imaginary part.
    package let imaginaryMax: Double

    package init(key: FFTMaskKey, canvas: CanvasPixels, imaginaryMax: Double) {
        self.key = key
        self.canvas = canvas
        self.imaginaryMax = imaginaryMax
    }
}

/// One filter run: ABSF and Wiener of the transformed pixels, ready to draw, and the run's counts.
package nonisolated final class FFTFilterProduct: Sendable {
    package let key: FFTFilterKey
    package let absf: CanvasPixels
    package let wiener: CanvasPixels
    package let n: Int
    package let passes: Int
    /// The share of the n² bins flagged as background when the loop stopped, percent.
    package let finalDelta: Double

    package init(key: FFTFilterKey, absf: CanvasPixels, wiener: CanvasPixels, n: Int, passes: Int, finalDelta: Double) {
        self.key = key
        self.absf = absf
        self.wiener = wiener
        self.n = n
        self.passes = passes
        self.finalDelta = finalDelta
    }
}

// MARK: - The compute the owner asks (injected: tests pass jobs they finish in their own order)

package nonisolated struct FFTCompute: Sendable {
    package var spectrum: @Sendable (_ image: CalibratedImage, _ key: FFTSpectrumKey) async throws -> FFTSpectrumProduct
    package var spot: @Sendable (_ image: CalibratedImage, _ key: FFTSpectrumKey, _ row: Int, _ col: Int) async
        -> FFTSpot.Outcome
    package var maskedInverse: @Sendable (_ image: CalibratedImage, _ key: FFTMaskKey) async throws
        -> FFTMaskedInverseProduct
    package var filter: @Sendable (_ image: CalibratedImage, _ key: FFTFilterKey) async throws -> FFTFilterProduct
    /// Find Spots on a transform; a test holds it to act while it runs.
    package var find: @Sendable (_ image: CalibratedImage, _ transform: FFTSpectrumProduct, _ settings: FFTSpotFinder.Settings) async throws
        -> [FFTSpotFinder.Found] = { try await FFTWork.find($0, $1, $2) }

    package init(spectrum: @escaping @Sendable (CalibratedImage, FFTSpectrumKey) async throws -> FFTSpectrumProduct,
                 keyedSpot: @escaping @Sendable (CalibratedImage, FFTSpectrumKey, Int, Int) async -> FFTSpot.Outcome,
                 maskedInverse: @escaping @Sendable (CalibratedImage, FFTMaskKey) async throws -> FFTMaskedInverseProduct,
                 filter: @escaping @Sendable (CalibratedImage, FFTFilterKey) async throws -> FFTFilterProduct) {
        self.spectrum = spectrum
        self.spot = keyedSpot
        self.maskedInverse = maskedInverse
        self.filter = filter
    }

    /// A spot job that needs only the region (a test's): the key's preprocess is not its concern.
    package init(spectrum: @escaping @Sendable (CalibratedImage, FFTSpectrumKey) async throws -> FFTSpectrumProduct,
                 spot: @escaping @Sendable (CalibratedImage, PixelCrop?, Int, Int) async -> FFTSpot.Outcome,
                 maskedInverse: @escaping @Sendable (CalibratedImage, FFTMaskKey) async throws -> FFTMaskedInverseProduct,
                 filter: @escaping @Sendable (CalibratedImage, FFTFilterKey) async throws -> FFTFilterProduct) {
        self.init(spectrum: spectrum, keyedSpot: { image, key, row, col in await spot(image, key.crop, row, col) },
                  maskedInverse: maskedInverse, filter: filter)
    }

    /// TEMCore's cores, each in a `@concurrent` function, off the main actor.
    package static var live: FFTCompute {
        FFTCompute(
            spectrum: { image, key in try await FFTWork.spectrum(image, key) },
            keyedSpot: { image, key, row, col in await FFTWork.spot(image, key, row, col) },
            maskedInverse: { image, key in try await FFTWork.maskedInverse(image, key) },
            filter: { image, key in try await FFTWork.filter(image, key) })
    }
}

// MARK: - The live compute

/// A fresh content version for a product's canvas. `MetalImageView` re-uploads its texture when a canvas's version
/// changes, and a product is a new array each time, so every canvas takes the next number of a process-wide counter: a
/// serial, never a hash of the pixels (hashing megabytes per live drag sample buys nothing, and two products that are
/// equal in value are still two uploads). It starts at 2⁶², far from the small integers a test or a reader might use,
/// and `MetalImageView`'s FNV versions are uniform over all 64 bits, so a serial meets one only with a probability of
/// 2⁻⁶⁴ per product.
nonisolated enum FFTProductVersion {
    private static let counter = Atomic<Int>(1 << 62)

    static func next() -> Int { counter.wrappingAdd(1, ordering: .relaxed).oldValue }
}

/// TEMCore's cores for the room's four lanes. Each is `@concurrent`, so the main actor is never the one transforming;
/// each returns `Sendable` products and keeps none of a core's intermediates (a `PowerSpectrum`'s magnitude and power,
/// `HRTEMFilter.Result`'s ≈ 73 B/px).
nonisolated enum FFTWork {
    /// The pixels `crop` transforms: its crop of `image`, or the image (nil), as the kit's image.
    static func transformed(_ image: CalibratedImage, _ crop: PixelCrop?) throws -> Micrograph {
        guard let crop else { return image.micrograph }
        guard let cropped = image.micrograph.cropped(crop) else { throw PowerSpectrumError.crop(crop) }
        return cropped
    }

    /// `pixels` ready to draw: normalised over their finite range (non-finite pixels masked), with that range and, if
    /// asked, the histogram of the finite values.
    static func canvas(_ pixels: [Float], width: Int, height: Int, histogram: Bool) -> CanvasPixels {
        let image = FloatImage(width: width, height: height, pixels: pixels)
        let range: ClosedRange<Float>? = pixels.contains(where: \.isFinite) ? image.minMax.0...image.minMax.1 : nil
        return CanvasPixels(width: width, height: height, normalized: image.normalized(),
                            contentVersion: FFTProductVersion.next(), rawRange: range,
                            histogram: histogram ? IntensityHistogram.compute(pixels) : nil)
    }

    @concurrent static func spectrum(_ image: CalibratedImage, _ key: FFTSpectrumKey) async throws -> FFTSpectrumProduct {
        let interval = Signposts.begin("fft.spectrum"); defer { Signposts.end(interval) }
        let display: SpectrumDisplay
        let profile: RadialProfile?
        let spacingX: Double, spacingY: Double
        let unitsX: String, unitsY: String
        // The region drawn beside the transform; none for the whole image as it is, so that image is widened to Float32 once (#566).
        let source: Micrograph? = key.crop == nil && key.preprocess.isNone ? nil : try prepared(image, key)
        try Task.checkCancellation()            // the file closed: stop between stages (#618)
        do {                                    // the core's arrays go out of scope here, before the canvases exist
            // The widened pixels are a temporary handed to the kit, which frees them after the transform's row step; the
            // display then takes the power's own storage for its values (#686: the 375 MP alite image peaked at 5.15 GiB).
            let spectrum = key.preprocess.isNone || source == nil ? try PowerSpectrum.compute(image.micrograph, crop: key.crop)
                                                                  : try PowerSpectrum.compute(source!, crop: nil)
            profile = try? RadialProfile.compute(spectrum)       // the kit throws where the copy answered nil: the same refusals
            spacingX = spectrum.spacingX
            spacingY = spectrum.spacingY
            unitsX = spectrum.unitsX
            unitsY = spectrum.unitsY
            display = SpectrumDisplay.make(consume spectrum)
        }
        try Task.checkCancellation()
        return FFTSpectrumProduct(
            key: key, width: display.width, height: display.height, spacingX: spacingX, spacingY: spacingY,
            unitsX: unitsX, unitsY: unitsY,
            canvas: CanvasPixels.displayLevels(display.values, width: display.width, height: display.height,
                                               contentVersion: FFTProductVersion.next(),
                                               histogram: IntensityHistogram.compute(display.values)),
            defaultWindow: display.defaultWindow, profile: profile,
            region: source.map { canvas($0.pixels, width: $0.width, height: $0.height, histogram: false) })
    }

    /// The pixels the transform sees for `key`: the region, then the key's smoothing, band-pass and window.
    static func prepared(_ image: CalibratedImage, _ key: FFTSpectrumKey) throws -> Micrograph {
        try key.preprocess.apply(transformed(image, key.crop))
    }

    @concurrent static func spot(_ image: CalibratedImage, _ key: FFTSpectrumKey, _ row: Int, _ col: Int) async
        -> FFTSpot.Outcome {
        let interval = Signposts.begin("fft.spot"); defer { Signposts.end(interval) }
        let crop = key.crop
        do {
            return .measured(key.preprocess.isNone
                ? try SpotMeasurement.measure(image.micrograph, crop: crop, clickRow: row, clickColumn: col)
                : try SpotMeasurement.measure(prepared(image, key), crop: nil, clickRow: row, clickColumn: col))
        } catch let failure as SpotMeasurementError {
            return .refused(failure)
        } catch {
            // `SpotMeasurement.measure` throws nothing but its own `SpotMeasurementError` (an outcome has no case for another error), so
            // this is unreachable; the nearest honest word for "could not be computed" is the transform's setup.
            return .refused(.fftSetup(width: crop?.width ?? image.width, height: crop?.height ?? image.height))
        }
    }

    /// Above the noise, the finder takes the pixels themselves. For the strongest, the canvas holds native levels (#685): its Float copy is
    /// made here too, off the main actor (#928).
    @concurrent static func find(_ image: CalibratedImage, _ transform: FFTSpectrumProduct, _ settings: FFTSpotFinder.Settings) async throws
        -> [FFTSpotFinder.Found] {
        let interval = Signposts.begin("fft.find"); defer { Signposts.end(interval) }
        if settings.method == .noise {
            return try FFTSpotFinder.aboveNoise(transformed(image, transform.key.crop), window: transform.key.preprocess.window, settings: settings)
        }
        return try FFTSpotFinder.find(values: transform.canvas.normalized, width: transform.width, height: transform.height, settings: settings)
    }

    @concurrent static func maskedInverse(_ image: CalibratedImage, _ key: FFTMaskKey) async throws
        -> FFTMaskedInverseProduct {
        let source = try transformed(image, key.spectrum.crop)
        try Task.checkCancellation()
        let inverse = try MaskedInverseFFT.compute(source, spots: key.spots)
        try Task.checkCancellation()
        return FFTMaskedInverseProduct(
            key: key, canvas: canvas(inverse.image.float32Values, width: inverse.width, height: inverse.height, histogram: false),
            imaginaryMax: inverse.imaginaryMax)
    }

    @concurrent static func filter(_ image: CalibratedImage, _ key: FFTFilterKey) async throws -> FFTFilterProduct {
        let source = try transformed(image, key.spectrum.crop)
        try Task.checkCancellation()
        let result = try HRTEMFilter.filter(source, parameters: key.parameters)
        try Task.checkCancellation()
        let outputs = try HRTEMFilter.outputs(result, like: source)
        return FFTFilterProduct(
            key: key,
            absf: canvas(outputs.absf.pixels, width: outputs.absf.width, height: outputs.absf.height, histogram: false),
            wiener: canvas(outputs.wiener.pixels, width: outputs.wiener.width, height: outputs.wiener.height,
                           histogram: false),
            n: result.n, passes: result.passes, finalDelta: result.finalDelta)
    }
}

// MARK: - One lane

/// One lane of R2 for a kind of work keyed by `Key`: at most one job at a time, the newest wanted key pending behind it.
private final class Lane<Key: Equatable & Sendable, Output: Sendable> {
    typealias Job = @Sendable () async -> Result<Output, any Error>

    /// The key the owner wants of this lane now; nil when it wants nothing.
    var wanted: () -> Key? = { nil }
    /// The job for `key`, made when it starts so it holds the image as it is then; nil when it cannot run.
    var makeJob: (Key) -> Job? = { _ in nil }
    /// Takes an answer whose key is still wanted.
    var land: (Key, Result<Output, any Error>) -> Void = { _, _ in }

    private var isRunning = false
    private var pending: Key?
    private var generation = 0
    /// The job running now, held so `invalidate` can cancel it: it holds the image it was made with.
    private var task: Task<Void, Never>?

    /// Asks for `key`: it runs now if the lane is idle, else it replaces the pending key.
    func request(_ key: Key) {
        if isRunning { pending = key } else { start(key) }
    }

    /// Every answer still to come is dropped, nothing waits, and the running job is cancelled: the live work stops at its next stage
    /// and lets go of the image. The lane stays busy until it has ended, so two jobs never overlap.
    func invalidate() {
        generation += 1
        pending = nil
        task?.cancel()
    }

    private func start(_ key: Key) {
        guard let job = makeJob(key) else { return }
        isRunning = true
        let ticket = generation
        task = Task { [weak self] in
            let result = await job()
            self?.finish(key, result, ticket)
        }
    }

    private func finish(_ key: Key, _ result: Result<Output, any Error>, _ ticket: Int) {
        isRunning = false
        task = nil
        let landed = ticket == generation && wanted() == key
        if landed { land(key, result) }
        guard !isRunning, let next = pending else { return }
        pending = nil
        // A pending key equal to what just landed was asked for while it ran: the answer is its answer.
        if wanted() == next, !(landed && next == key) { start(next) }
    }
}

// MARK: - The owner

@Observable
package final class FFTAnalysis {
    /// What the source pane (left) shows: the file as the Image room draws it, the transformed pixels alone, or a
    /// product of them.
    package nonisolated enum SourceView: String, CaseIterable, Sendable {
        case original, region, maskedInverse, absf, wiener
        /// GPA's maps (MA16): εxx, εyy, εxy and the rotation, after a strain run.
        case strainXX, strainYY, strainXY, rotation

        /// The strain map this view shows; nil for the others.
        package var strainComponent: FFTStrainProduct.Component? {
            switch self {
            case .strainXX: .exx
            case .strainYY: .eyy
            case .strainXY: .exy
            case .rotation: .rotation
            case .original, .region, .maskedInverse, .absf, .wiener: nil
            }
        }

        /// This view where there is no filter run to show.
        fileprivate var withoutFilter: SourceView { self == .absf || self == .wiener ? .original : self }

        /// A product of Filter or Map Strain.
        fileprivate var isOfARun: Bool { strainComponent != nil || withoutFilter != self }
    }

    // Settings, kept while the file is cold.

    /// The square transformed (R1: even side, at least 32 px, inside the image); nil is the whole image.
    package private(set) var region: PixelCrop?
    package private(set) var sourceView = SourceView.original
    /// The masked inverse's spot radius and raised-cosine edge, in bins (R4).
    package private(set) var maskRadius: Double = FFTMask.defaultRadius
    package private(set) var maskEdge: Double = FFTMask.defaultEdge
    /// Mitchell's defaults until changed; out of range is refused by the filter, never clamped.
    package private(set) var filterParameters = HRTEMFilter.Parameters.defaults
    /// GPA's reference window: the whole of the transformed pixels until changed.
    package private(set) var strainReference = FFTStrainReference.whole
    /// Smoothing, band-pass and window applied to the transformed pixels before the transform.
    package private(set) var preprocess = FFTPreprocess()
    /// "Find spots": the settings of the finder and the number of spots it put on the spectrum last time.
    package private(set) var spotFinder = FFTSpotFinder.Settings()
    package private(set) var findSpotsFailure: String?
    /// True while Find Spots runs (off the main actor, #623).
    package private(set) var isFindingSpots = false
    @ObservationIgnored private var findRun: Task<Void, Never>?
    /// The room finds the spots itself, once, on the first transform of a file it opens (#1350); off for an analysis with no room.
    @ObservationIgnored package var findsSpotsOnOpen = false
    @ObservationIgnored private var openFind = OpenFind.none

    /// Where that search is: it waits for the first transform (due), then runs. A region or a preprocess calls it off, and the undo of that
    /// has it again (`SpotList.isFindDue`). A spot clicked meanwhile, or the person's own Find Spots, ends it for good: its spots would take
    /// the place the redo of a click needs.
    private enum OpenFind { case none, due, running }

    /// The rows and columns of the picture last shown.
    @ObservationIgnored private var pictureSize = (rows: 0, columns: 0)
    /// Its scale: the spots' spacings are in it, and a scale set by hand changes it with the same pixels.
    @ObservationIgnored private var pictureAxes = PictureAxes()
    /// The spots listed are the ones found when the file opened.
    package private(set) var spotsWereFoundOnOpen = false
    /// The spots the search on open listed, while it is the last thing that made the list: a list that still is these, all in the mask,
    /// is not the person's work (`work`).
    private var foundOnOpen: [FFTSpot.ID] = []
    /// The finder's settings then: with others the search on the next open would list other spots.
    private var foundOnOpenWith: FFTSavedWork.Finder?
    /// The person removed every spot: the empty list is their work, so the room does not search again when the file reopens.
    private var clearedByHand = false
    /// The work of an earlier opening, until the room first shows the file (`restore(_:)`).
    private var workToRestore: FFTSavedWork?
    /// The picture it was done on (`CanvasPixels.contentVersion`); nil when not said.
    private var pictureToRestoreOn: Int?
    /// The spectrum's display window in its displayed values; nil is the default window's edge.
    package var spectrumWindowLow: Float?
    package var spectrumWindowHigh: Float?

    // The spots, on the spectrum of the committed region.

    package private(set) var spots: [FFTSpot] = []
    package var selection: FFTSpot.ID?

    // Products, held while the room shows the file.

    package private(set) var spectrum: FFTSpectrumProduct?
    package private(set) var maskedInverse: FFTMaskedInverseProduct?
    package private(set) var filtered: FFTFilterProduct?
    package private(set) var strain: FFTStrainProduct?
    package private(set) var isComputingStrain = false
    package private(set) var strainFailure: String?
    /// The spectrum asked for: the region now, on the file's pixels as last shown.
    package private(set) var wantedSpectrumKey: FFTSpectrumKey?
    package private(set) var isFiltering = false
    /// Why the last spectrum, masked inverse or filter run failed, in the core's words; nil after a success.
    package private(set) var spectrumFailure: String?
    package private(set) var maskFailure: String?
    package private(set) var filterFailure: String?

    /// The spectrum shown is the one asked for.
    package var isSpectrumCurrent: Bool { spectrum != nil && spectrum?.key == wantedSpectrumKey }

    /// The masked inverse asked for: nil unless the source pane shows it, the spectrum shown is the one asked for, and
    /// at least one spot measured on it is in the mask. Its spots are the measured, in-mask ones (R4: a refused spot has
    /// no centroid), as `SpotMeasurement.maskSpot` places them on that spectrum with the mask's radius and edge.
    package var wantedMaskKey: FFTMaskKey? {
        guard sourceView == .maskedInverse, isSpectrumCurrent, let spectrum else { return nil }
        let inMask = spots.filter { $0.inMask && $0.spectrumKey == spectrum.key }.compactMap(\.measured).map {
            $0.maskSpot(radius: maskRadius, edge: maskEdge)
        }
        // A centre that is not a number can never equal itself (the key would never match its own answer): no such spot.
        .filter { $0.kx.isFinite && $0.ky.isFinite }
        guard !inMask.isEmpty else { return nil }
        return FFTMaskKey(spectrum: spectrum.key, spots: inMask)
    }

    /// A spot has been measured (a refused one, one with no peak and one still measuring have no centroid).
    package var hasMeasuredSpot: Bool { spots.contains { $0.measured != nil } }

    /// The two reflections a strain run would take: the first two spots measured on the spectrum asked for that are at an angle.
    package var strainReflections: (FFTStrainReflection, FFTStrainReflection)? {
        guard let key = wantedSpectrumKey else { return nil }
        return FFTStrainReflection.firstTwo(of: spots, on: key)
    }

    /// A measured spot is in the mask: the masked inverse has something to pass.
    package var hasMaskSpot: Bool { spots.contains { $0.inMask && $0.measured != nil } }

    /// The masked inverse shown is the one asked for.
    package var isMaskedInverseCurrent: Bool { maskedInverse != nil && maskedInverse?.key == wantedMaskKey }

    @ObservationIgnored private let compute: FFTCompute
    /// The file's pixels while the room shows it (`show` … `release`).
    @ObservationIgnored private var image: CalibratedImage?
    /// The content version last shown; kept through `release`, so the room's return to an unchanged file keeps its spots.
    @ObservationIgnored private var contentVersion: Int?
    /// The region last committed (a drag's end, a typed field, a button); a committed region that differs clears the spots.
    @ObservationIgnored private var committedRegion: PixelCrop?
    @ObservationIgnored private var lastSpotNumber = 0
    @ObservationIgnored private var wantedFilterKey: FFTFilterKey?
    @ObservationIgnored private let strainCompute: FFTStrainWork.Compute
    @ObservationIgnored private var wantedStrainKey: FFTStrainKey?
    /// The file had strain maps when it was closed or its room left: they are asked for once its spots are measured.
    private var strainIsDue = false
    /// What was made when the room stopped showing the file (`release` drops the products): made again when it shows it, and the
    /// file's work meanwhile.
    private var leftWith: Made?
    /// The view to come back to when products made again land, instead of the one a new run shows; nil after any choice since.
    private var viewToReturnTo: SourceView?
    /// How long the filter run shown took, or the one it is made again from: with the file opened or its room entered anew, only a quick one is
    /// made again by itself (`FFTSavedWork.quickSeconds`).
    private var filterSeconds: Double?
    @ObservationIgnored private var filterBegan = ContinuousClock.now
    /// The last filter run and the last strain maps that a change took away, while the room shows the file: an undo, or the same run asked for
    /// again, has them back at once. One of each: older ones are made again, for a list of steps must not keep pictures alive.
    @ObservationIgnored private var keptFilter: FFTFilterProduct?
    @ObservationIgnored private var keptStrain: FFTStrainProduct?
    /// How long `keptFilter`'s run took.
    @ObservationIgnored private var keptFilterSeconds: Double?

    /// The room's Edit > Undo (`FFTSetupChange`): every control changes the room through it.
    @ObservationIgnored package private(set) lazy var steps = UndoRecorder<FFTAnalysis, FFTSetupChange>(
        self, scope: { $0.contentVersion }, read: { $0.setup }, write: { analysis, setup, _ in analysis.bringBack(setup) },
        commit: { if $0.region != $0.committedRegion || $0.beforeDrag != nil { $0.setRegion($0.region, committed: true) } })
    /// The room as a drag of the region found it, from the first sample that left the committed region until the region is committed.
    @ObservationIgnored private var beforeDrag: Setup?
    /// The runs the last undo or redo ended, for the status line.
    @ObservationIgnored package private(set) var stoppedByUndo: [StoppedRun] = []

    @ObservationIgnored private let spectrumLane = Lane<FFTSpectrumKey, FFTSpectrumProduct>()
    @ObservationIgnored private let maskLane = Lane<FFTMaskKey, FFTMaskedInverseProduct>()
    @ObservationIgnored private let filterLane = Lane<FFTFilterKey, FFTFilterProduct>()
    @ObservationIgnored private let strainLane = Lane<FFTStrainKey, FFTStrainProduct>()
    /// The spot lane: the spots waiting for their turn, the one running, whether a job is out (it can outlive a
    /// `release`), and the generation `release` bumps so that job's answer is dropped.
    @ObservationIgnored private var spotQueue: [FFTSpot.ID] = []
    @ObservationIgnored private var spotRunning: FFTSpot.ID?
    @ObservationIgnored private var spotJobOut = false
    /// The spot job running now, held so `release` can cancel it (it holds the image).
    @ObservationIgnored private var spotTask: Task<Void, Never>?
    @ObservationIgnored private var spotGeneration = 0

    /// `strain` is GPA's run (MA16), apart from `compute` so its tests can finish runs in their own order too.
    package init(compute: FFTCompute = .live, strain: @escaping FFTStrainWork.Compute = FFTStrainWork.live) {
        self.compute = compute
        self.strainCompute = strain

        spectrumLane.wanted = { [weak self] in self?.wantedSpectrumKey }
        spectrumLane.makeJob = { [weak self] key in
            guard let self, let image = self.image else { return nil }
            let compute = self.compute
            return { await Self.attempt { try await compute.spectrum(image, key) } }
        }
        spectrumLane.land = { [weak self] _, result in
            guard let self else { return }
            switch result {
            case .success(let product):
                spectrum = product
                spectrumFailure = nil
                if openFind == .due { findSpots(onOpen: true) }
            case .failure(let error):
                spectrum = nil
                spectrumFailure = Self.words(error)
            }
            reconcileMask()
        }

        maskLane.wanted = { [weak self] in self?.wantedMaskKey }
        maskLane.makeJob = { [weak self] key in
            guard let self, let image = self.image else { return nil }
            let compute = self.compute
            return { await Self.attempt { try await compute.maskedInverse(image, key) } }
        }
        maskLane.land = { [weak self] _, result in
            guard let self else { return }
            switch result {
            case .success(let product):
                maskedInverse = product
                maskFailure = nil
            case .failure(let error):
                maskedInverse = nil
                maskFailure = Self.words(error)
            }
        }

        // The run asked for, only while it is of the spectrum asked for now: a region that moved on makes it unwanted at once,
        // whether or not the move was committed (R2: a result is published only if its key still equals the wanted one).
        filterLane.wanted = { [weak self] in
            guard let self, let key = self.wantedFilterKey, key.spectrum == self.wantedSpectrumKey else { return nil }
            return key
        }
        filterLane.makeJob = { [weak self] key in
            guard let self, let image = self.image else { return nil }
            filterBegan = .now   // not the wait for a run before it to end
            let compute = self.compute
            return { await Self.attempt { try await compute.filter(image, key) } }
        }
        filterLane.land = { [weak self] _, result in
            guard let self else { return }
            isFiltering = false
            switch result {
            case .success(let product):
                filtered = product
                filterFailure = nil
                filterSeconds = secondsKept(of: (ContinuousClock.now - filterBegan) / .seconds(1))
                if let view = viewToReturnTo {
                    if view == .absf || view == .wiener { sourceView = view }
                } else {
                    sourceView = .absf
                }
            case .failure(let error):
                filtered = nil
                filterFailure = Self.words(error)
            }
        }

        // As the filters' lane: a run is wanted only while it is of the spectrum asked for now.
        strainLane.wanted = { [weak self] in
            guard let self, let key = self.wantedStrainKey, key.spectrum == self.wantedSpectrumKey else { return nil }
            return key
        }
        strainLane.makeJob = { [weak self] key in
            guard let self, let image = self.image else { return nil }
            let strain = self.strainCompute
            return { await Self.attempt { try await strain(image, key) } }
        }
        strainLane.land = { [weak self] _, result in
            guard let self else { return }
            isComputingStrain = false
            switch result {
            case .success(let product):
                self.strain = product
                strainFailure = nil
                if let view = viewToReturnTo {
                    if view.strainComponent != nil { sourceView = view }
                } else {
                    sourceView = .strainXX
                }
            case .failure(let error):
                self.strain = nil
                strainFailure = Self.words(error)
            }
        }
    }

    // MARK: Intents

    /// What the room shows now, nil when it shows nothing. Another image or another scale of the same pixels is to be shown anew.
    package var shown: Shown? {
        guard image != nil, let contentVersion else { return nil }
        return Shown(contentVersion: contentVersion, axes: pictureAxes)
    }

    /// The room shows this file — it appeared, or the file was read again: a region that no longer fits is cleared, the
    /// spots and products go when `contentVersion` differs from the last one shown, and the spectrum is asked for. The same pixels in
    /// another scale (Set Scale) keep their spots, which are measured again.
    package func show(_ image: CalibratedImage, contentVersion: Int) {
        self.image = image
        pictureSize = (image.height, image.width)
        let changed = contentVersion != self.contentVersion
        self.contentVersion = contentVersion
        let axes = PictureAxes(x: image.x, y: image.y), isRescaled = axes != pictureAxes
        pictureAxes = axes
        if isRescaled, !changed { measureInNewScale() }
        if changed {
            steps.forget()
            openFind = findsSpotsOnOpen ? .due : .none
            dropSpots()
            spectrum = nil
            spectrumFailure = nil
            dropDerivedProducts()
            forgetKeptResults()                             // after the drop, which keeps what it takes
            committedRegion = region                        // of a drag still going: its steps are forgotten, the region shown stays
            beforeDrag = nil
            leftWith = nil
        }
        if let region, !FFTRegion.isValid(region, width: image.width, height: image.height) {
            self.region = nil
            committedRegion = nil
            if !changed {                               // a region gone is a committed region change
                dropSpots()
                dropDerivedProducts()
            }
        }
        if let work = workToRestore {
            workToRestore = nil
            apply(pictureToRestoreOn.map { $0 == contentVersion } ?? true ? work : work.forAnotherPicture)
        }
        wantedSpectrumKey = FFTSpectrumKey(contentVersion: contentVersion, crop: region, preprocess: preprocess)
        requestSpectrum()
        measureSpotsWaiting()
        reconcileMask()
        if let left = leftWith {
            leftWith = nil
            let runsFilter = left.isFiltered && filterIsQuick
            if runsFilter { runFilterAgain(tookBefore: filterSeconds) }
            strainIsDue = left.isStrained
            viewToReturnTo = left.isFiltered && !runsFilter ? left.view.withoutFilter : left.view
            runDueStrain()
        }
        findOnOpenIfDue()
    }

    // MARK: The work kept with the file (#1378)

    /// What the person did here, nil when it is nothing: the settings as the room starts, no region, and no spot but the ones it found
    /// itself. The work still to be restored until the room has shown the file.
    package var work: FFTSavedWork? { work(on: nil) }

    /// The same with `picture` (its `contentVersion`) shown in the Image room: the spots and what was made from them are left out when they
    /// are another picture's, as the room drops them when it next shows this one.
    package func work(on picture: Int?) -> FFTSavedWork? {
        let own = workToRestore ?? currentWork, of = workToRestore == nil ? contentVersion : pictureToRestoreOn
        let work = if let picture, let of, picture != of { own.forAnotherPicture } else { own }
        return work == FFTSavedWork() ? nil : work
    }

    /// How many spots the room has, those still to come back included: the sidebar counts them before the room is opened.
    package var spotCount: Int { workToRestore?.spots?.count ?? spots.count }

    private var currentWork: FFTSavedWork {
        var work = FFTSavedWork()
        work.region = region.map(FFTSavedWork.Region.init)
        work.preprocess = FFTSavedWork.Preprocess(preprocess)
        work.finder = FFTSavedWork.Finder(spotFinder)
        if spots.isEmpty ? clearedByHand : (spots.map(\.id) != foundOnOpen || !spots.allSatisfy(\.inMask) || work.finder != foundOnOpenWith) {
            work.spots = spots.map(FFTSavedWork.Spot.init)
        }
        work.maskRadius = maskRadius
        work.maskEdge = maskEdge
        work.filter = FFTSavedWork.Filter(filterParameters)
        work.strainReference = strainReference.rawValue
        work.windowLow = spectrumWindowLow
        work.windowHigh = spectrumWindowHigh
        let made = leftWith ?? made
        work.view = made.view.rawValue
        work.isFiltered = made.isFiltered
        work.filterSeconds = made.isFiltered ? secondsNow : nil
        work.isStrained = made.isStrained
        return work
    }

    private var made: Made {
        Made(isFiltered: filtered != nil || isFiltering, isStrained: strain != nil || isComputingStrain || strainIsDue,
             filterSeconds: filtered != nil || isFiltering ? secondsNow : nil, view: viewToReturnTo ?? sourceView)
    }

    private var filterIsQuick: Bool { filterSeconds.map { $0 <= FFTSavedWork.quickSeconds } ?? false }

    /// `filterSeconds`, or the whole seconds the run going has taken so far.
    private var secondsNow: Double? {
        isFiltering ? secondsKept(of: ((ContinuousClock.now - filterBegan) / .seconds(1)).rounded(.down)) : filterSeconds
    }

    private func secondsKept(of took: Double) -> Double? {
        FFTSavedWork.filterSeconds(took: took, isMadeAgain: viewToReturnTo != nil, before: filterSeconds)
    }

    /// Takes the work of an earlier opening, done on `picture`: set at once when the room shows that picture, else when it next shows one.
    package func restore(_ work: FFTSavedWork, on picture: Int? = nil) {
        steps.forget()
        beforeDrag = nil
        if image != nil, picture == nil || picture == contentVersion {
            workToRestore = nil
            apply(work)
        } else {
            workToRestore = work
            pictureToRestoreOn = picture
        }
    }

    /// Sets the room to `work`: its spots are measured again on the same bins of the same pixels, and the masked inverse, a quick filter
    /// run and the strain maps it had are asked for again, as an undo asks for them (`take`). A long filter run waits for Filter.
    private func apply(_ work: FFTSavedWork) {
        guard let contentVersion else { return }
        steps.forget()
        stopFinding()
        let key = FFTSpectrumKey(contentVersion: contentVersion, crop: work.region?.crop, preprocess: work.preprocess.settings)
        let kept = (work.spots ?? []).map {
            FFTSpot(number: $0.number, row: $0.row, col: $0.column, spectrumKey: key, inMask: $0.inMask, contrast: $0.contrast,
                    falseAlarms: $0.falseAlarms)
        }
        filterSeconds = work.filterSeconds
        let runsFilter = work.isFiltered && filterIsQuick
        var view = SourceView(rawValue: work.view) ?? .original
        if work.isFiltered, !runsFilter { view = view.withoutFilter }
        if view == .region, work.region == nil { view = .original }
        spectrumWindowLow = work.windowLow
        spectrumWindowHigh = work.windowHigh
        setMask(radius: work.maskRadius, edge: work.maskEdge)
        dropSpots()
        dropDerivedProducts()
        leftWith = nil
        take(Setup(region: work.region?.crop, preprocess: work.preprocess.settings,
                   spots: SpotList(spots: kept, selection: nil, lastNumber: kept.map(\.number).max() ?? 0, foundOnOpen: [], foundOnOpenWith: nil,
                                   wereFoundOnOpen: false, clearedByHand: work.spots?.isEmpty ?? false, isFindDue: false,
                                   pictureRows: pictureSize.rows, pictureColumns: pictureSize.columns, axes: pictureAxes),
                   finder: work.finder.settings, maskRadius: maskRadius, maskEdge: maskEdge, filterParameters: work.filter.parameters,
                   strainReference: FFTStrainReference(rawValue: work.strainReference) ?? .whole,
                   made: Made(isFiltered: runsFilter, isStrained: work.isStrained, filterSeconds: runsFilter ? work.filterSeconds : nil, view: view)))
        // Nil spots are the ones the room finds itself: it finds them again.
        openFind = work.spots == nil && findsSpotsOnOpen && work.region == nil && preprocess.isNone ? .due : .none
        findOnOpenIfDue()
    }

    /// A restored strain run waits for its two reflections to be measured again.
    private func runDueStrain() {
        guard strainIsDue, !spots.contains(where: { if case .measuring = $0.outcome { true } else { false } }) else { return }
        strainIsDue = false
        guard strainReflections != nil else { return }
        let view = viewToReturnTo, shown = sourceView
        runStrain()
        viewToReturnTo = view
        // The maps kept are here at once: the view is the one to come back to, as when a run lands.
        if strain != nil, let view { sourceView = view.strainComponent == nil ? shown : view }
    }

    /// A region drag's sample (`committed` false: the spectrum follows, live), or a committed region (a drag's end, a
    /// typed field, Clear Region, Use Centred Square): the spots, the masked inverse and the filters' result go when it
    /// differs from the last committed region. A drag that ends where it began brings back what its samples took away: it is no
    /// step, so no undo could.
    package func setRegion(_ crop: PixelCrop?, committed: Bool) {
        if !committed, crop != committedRegion, beforeDrag == nil { beforeDrag = setup }
        // The region there already changes nothing the room's own search reads.
        if crop != committedRegion || beforeDrag != nil { openFind = .none }
        let before = committed ? beforeDrag : nil
        if committed { beforeDrag = nil }
        region = crop
        // The filters' result, and a run asked for, belong to the crop they were made for: any change of region — a drag's
        // sample as much as a committed one — takes them away, so none is published for a region no longer transformed.
        var filterCrops: [PixelCrop?] = []
        if let filtered { filterCrops.append(filtered.key.spectrum.crop) }
        if let wantedFilterKey { filterCrops.append(wantedFilterKey.spectrum.crop) }
        if filterCrops.contains(where: { $0 != crop }) { dropFilterResult() }
        var strainCrops: [PixelCrop?] = []
        if let strain { strainCrops.append(strain.key.spectrum.crop) }
        if let wantedStrainKey { strainCrops.append(wantedStrainKey.spectrum.crop) }
        if strainCrops.contains(where: { $0 != crop }) { dropStrainResult() }
        if committed, crop != committedRegion {
            committedRegion = crop
            dropSpots()
            dropDerivedProducts()
        }
        if image != nil, let contentVersion {
            wantedSpectrumKey = FFTSpectrumKey(contentVersion: contentVersion, crop: crop, preprocess: preprocess)
        }
        requestSpectrum()
        reconcileMask()
        if let before, before.region == crop { bringBack(before) }
    }

    /// A new preprocess: the spectrum is asked for again, and the spots, the masked inverse and the filters' result, which belong to
    /// the old transform, go with it.
    package func setPreprocess(_ new: FFTPreprocess) {
        guard new != preprocess else { return }
        openFind = .none
        preprocess = new
        dropSpots()
        dropDerivedProducts()
        if let contentVersion, image != nil {
            wantedSpectrumKey = FFTSpectrumKey(contentVersion: contentVersion, crop: region, preprocess: preprocess)
        }
        requestSpectrum()
        reconcileMask()
    }

    /// The finder's settings, kept inside what the finder accepts: a threshold between 5 % and 99 % of the display's range, a minimum
    /// distance of 2 to 64 bins, 1 to 40 spots. Changing them finds nothing by itself; Find Spots uses them.
    package func setSpotFinder(method: FFTSpotFinder.Method? = nil, thresholdFraction: Double? = nil, minDistance: Int? = nil, count: Int? = nil) {
        if let method { spotFinder.method = method }
        if let thresholdFraction, thresholdFraction.isFinite { spotFinder.thresholdFraction = min(max(thresholdFraction, 0.05), 0.99) }
        if let minDistance { spotFinder.minDistance = min(max(minDistance, 2), 64) }
        if let count { spotFinder.count = min(max(count, 1), 40) }
    }

    /// Find spots: the finder's strongest reflections on the spectrum shown, each measured as a click would be (the existing spot
    /// lane). Replaces the spots already there; a spectrum not yet current finds none. The finder scans the whole spectrum, so it runs
    /// off the main actor (#623); its peaks land only on the spectrum they were found on, and a newer Find Spots supersedes it.
    /// One step of Edit > Undo on `undoManager`, made when the peaks land.
    /// `onOpen`: the search the room runs by itself when a file opens; it leaves spots put on the transform meanwhile alone. Either selects none.
    @discardableResult
    package func findSpots(onOpen: Bool = false, undoManager: UndoManager? = nil) -> Task<Void, Never> {
        openFind = .none
        findSpotsFailure = nil
        findRun?.cancel()
        guard isSpectrumCurrent, let product = spectrum, let image else { findRun = nil; isFindingSpots = false; return Task {} }
        let settings = spotFinder, key = product.key
        let find = compute.find
        isFindingSpots = true
        if onOpen { openFind = .running }
        let run = Task { [weak self, weak undoManager] in
            let found = await Self.attempt { try await find(image, product, settings) }
            guard let self, !Task.isCancelled else { return }
            isFindingSpots = false
            // The transform changed while the finder ran: its peaks belong to the old one.
            guard isSpectrumCurrent, spectrum?.key == key else { return }
            if onOpen, openFind == .running { openFind = .none }
            if onOpen, !spots.isEmpty { return }
            switch found {
            case .success(let peaks):
                if onOpen { list(peaks) } else { steps.perform(.findSpots, in: undoManager) { $0.list(peaks) } }
                if onOpen {
                    spotsWereFoundOnOpen = !peaks.isEmpty
                    foundOnOpen = spots.map(\.id)
                    foundOnOpenWith = FFTSavedWork.Finder(spotFinder)
                }
            case .failure(let error):
                findSpotsFailure = (error as? LocalizedError)?.errorDescription ?? "The finder could not run: \(error)"
            }
        }
        findRun = run
        return run
    }

    /// The finder's peaks as the spots, instead of the ones there.
    private func list(_ peaks: [FFTSpotFinder.Found]) {
        let wasClearedByHand = clearedByHand
        dropSpots()
        clearedByHand = wasClearedByHand && peaks.isEmpty       // none before, none now: no change
        reconcileMask()
        reconcileStrain()
        if peaks.isEmpty {
            findSpotsFailure = spotFinder.method == .noise ? "No spot stands out from the noise of this transform."
                : "No spot stands out of the transform: lower the threshold or the minimum distance."
        }
        for p in peaks { measureSpot(row: p.row, col: p.column, contrast: p.contrast, falseAlarms: p.falseAlarms) }
        selection = nil                                     // the last measured is the weakest
    }

    /// A click on the spectrum shown (or Measure at…): a new spot at that bin, measured off the main actor. A click on
    /// the bin of a spot already there selects that spot.
    package func measureSpot(row: Int, col: Int, contrast: Float? = nil, falseAlarms: Double? = nil) {
        guard isSpectrumCurrent, let key = spectrum?.key else { return }
        if let existing = spots.first(where: { $0.row == row && $0.col == col && $0.spectrumKey == key }) {
            selection = existing.id
            return
        }
        if openFind != .none {
            stopFinding()
            openFind = .none
        }
        findSpotsFailure = nil                              // a spot is there now
        lastSpotNumber += 1
        let spot = FFTSpot(number: lastSpotNumber, row: row, col: col, spectrumKey: key, contrast: contrast, falseAlarms: falseAlarms)
        spots.append(spot)
        selection = spot.id
        spotQueue.append(spot.id)
        runNextSpot()
    }

    package func removeSpot(_ id: FFTSpot.ID) {
        guard spots.contains(where: { $0.id == id }) else { return }
        let pair = strainIsDue ? setup.spots.strainPair : nil
        remove(spotWithID: id)
        clearedByHand = spots.isEmpty
        reconcileMask()
        reconcileStrain()
        if strainIsDue, setup.spots.strainPair != pair { dropStrainResult() }
        runDueStrain()                                      // the spot they waited for may be the one taken away
    }

    package func removeAllSpots() {
        dropSpots()
        clearedByHand = true
        reconcileMask()
        reconcileStrain()
    }

    /// The strain maps name their two reflections by spot number: when either spot leaves the list, or the list is replaced (Find
    /// Spots numbers from 1 again), the maps and their plate go, as the masked inverse does (#1221). They would otherwise name
    /// reflections they were not computed from.
    private func reconcileStrain() {
        guard let key = wantedStrainKey else { return }
        func held(_ g: FFTStrainReflection) -> Bool {
            spots.contains { spot in
                spot.number == g.spot && spot.spectrumKey == key.spectrum && spot.measured.map { FFTStrainReflection($0, spot: spot.number) } == g
            }
        }
        if !held(key.g1) || !held(key.g2) { dropStrainResult() }
    }

    /// What the person sets here now, and the results that stand with it, for Edit > Undo.
    package var setup: Setup {
        var made = image == nil ? leftWith ?? Made(view: sourceView) : made
        // A run going shows its product when it lands, unless it is one made again.
        if viewToReturnTo == nil, isFiltering { made.view = .absf }
        if viewToReturnTo == nil, isComputingStrain { made.view = .strainXX }
        return Setup(region: committedRegion, preprocess: preprocess,
                     spots: SpotList(spots: spots, selection: selection, lastNumber: lastSpotNumber, foundOnOpen: foundOnOpen,
                                     foundOnOpenWith: foundOnOpenWith, wereFoundOnOpen: spotsWereFoundOnOpen, clearedByHand: clearedByHand, isFindDue: openFind != .none,
                                     pictureRows: pictureSize.rows, pictureColumns: pictureSize.columns, axes: pictureAxes),
                     finder: spotFinder, maskRadius: maskRadius, maskEdge: maskEdge, filterParameters: filterParameters,
                     strainReference: strainReference, made: made)
    }

    /// `take` for an undo, a redo, and a drag that ends where it began.
    private func bringBack(_ setup: Setup) {
        take(setup)
        findOnOpenIfDue()
    }

    /// With the transform here already, no landing of it starts the search.
    private func findOnOpenIfDue() {
        if openFind == .due, isSpectrumCurrent { findSpots(onOpen: true) }
    }

    /// Sets the room to `new`, changing only what differs. A result made from something that differs goes, and one `new` had is there again: the
    /// one kept, or a new run. The spots keep their answers; one that was still measuring is asked again.
    func take(_ new: Setup) {
        let old = setup, results = Results(from: old, to: new)
        let wasFiltering = isFiltering, wasMapping = isComputingStrain
        // Taken before the results that go now are kept in their place.
        let filterAgain = results.endsFilter && new.made.isFiltered ? keptFilter.flatMap { isOf(new, $0) ? $0 : nil } : nil
        let strainAgain = results.endsStrain && new.made.isStrained ? keptStrain.flatMap { isOf(new, $0) ? $0 : nil } : nil
        spotFinder = new.finder
        maskRadius = new.maskRadius
        maskEdge = new.maskEdge
        if results.endsFilter { dropFilterResult() }
        if results.endsStrain { dropStrainResult() }
        filterParameters = new.filterParameters
        strainReference = new.strainReference
        let isAnotherTransform = region != new.region || committedRegion != new.region || preprocess != new.preprocess
        if isAnotherTransform {
            region = new.region
            committedRegion = new.region
            preprocess = new.preprocess
            maskedInverse = nil
            maskFailure = nil
        }
        // Also with the transform as it was: a file reopened (`apply`) has asked for none yet, and its spots wait for it.
        if image != nil { wantedSpectrumKey = spectrumKey(of: new) }
        if isAnotherTransform || old.spots != new.spots || old.spots.isFindDue != new.spots.isFindDue { take(new.spots) }
        if let filterAgain { show(again: filterAgain, tookBefore: new.made.filterSeconds) }
        if let strainAgain { show(again: strainAgain) }
        requestSpectrum()
        measureSpotsWaiting()
        bringBack(new.made, from: old.made,
                  endsResult: (results.endsFilter && old.made.isFiltered) || (results.endsStrain && old.made.isStrained))
        runDueStrain()                                      // the spot they waited for may be the one taken away
        reconcileMask()
        stoppedByUndo = (wasFiltering && results.endsFilter ? [.filter] : []) + (wasMapping && results.endsStrain ? [.strain] : [])
    }

    private func isOf(_ setup: Setup, _ product: FFTFilterProduct) -> Bool {
        product.key.spectrum == spectrumKey(of: setup) && product.key.parameters == setup.filterParameters
    }

    private func isOf(_ setup: Setup, _ product: FFTStrainProduct) -> Bool {
        product.key.spectrum == spectrumKey(of: setup) && product.key.reference == setup.strainReference
            && setup.spots.reflections == [product.key.g1, product.key.g2]
    }

    private func spectrumKey(of setup: Setup) -> FFTSpectrumKey? {
        contentVersion.map { FFTSpectrumKey(contentVersion: $0, crop: setup.region, preprocess: setup.preprocess) }
    }

    private func show(again product: FFTFilterProduct, tookBefore seconds: Double?) {
        if keptFilter?.key == product.key { keptFilter = nil }
        wantedFilterKey = product.key
        filtered = product
        filterSeconds = seconds
    }

    private func show(again product: FFTStrainProduct) {
        if keptStrain?.key == product.key { keptStrain = nil }
        wantedStrainKey = product.key
        strain = product
    }

    private func take(_ list: SpotList) {
        openFind = list.isFindDue ? .due : .none
        findSpotsFailure = nil
        spots = list.axes == pictureAxes ? list.spots : list.spots.map(\.unanswered)
        lastSpotNumber = list.lastNumber
        if !spots.contains(where: { $0.id == selection }) { selection = spots.first { $0.id == list.selection }?.id }
        foundOnOpen = list.foundOnOpen
        foundOnOpenWith = list.foundOnOpenWith
        spotsWereFoundOnOpen = list.wereFoundOnOpen
        clearedByHand = list.clearedByHand
    }

    /// Asks for the results of `made` that are not here, and shows its view.
    private func bringBack(_ made: Made, from old: Made, endsResult: Bool) {
        guard image != nil else {                           // the room makes them when it shows the file (`show`)
            leftWith = made == Made() ? nil : made
            if made.isFiltered { filterSeconds = made.filterSeconds }
            sourceView = made.view.isOfARun ? .original : made.view
            return
        }
        let needsFilter = made.isFiltered && filtered == nil && !isFiltering
        let needsStrain = made.isStrained && strain == nil && !isComputingStrain && !strainIsDue
        guard needsFilter || needsStrain || endsResult || made.view != old.view else { return }
        if needsFilter { runFilterAgain(tookBefore: made.filterSeconds) }
        if needsStrain {
            strainIsDue = true
            runDueStrain()
        }
        let isWaiting = isFiltering || isComputingStrain || strainIsDue
        let isHere = switch made.view {
        case .absf, .wiener: filtered != nil
        case .strainXX, .strainYY, .strainXY, .rotation: strain != nil
        case .original, .region, .maskedInverse: true
        }
        if isHere { sourceView = made.view } else if made.view != old.view { sourceView = .original }
        viewToReturnTo = isWaiting ? made.view : nil
    }

    package func setInMask(_ id: FFTSpot.ID, _ inMask: Bool) {
        guard let index = spots.firstIndex(where: { $0.id == id }), spots[index].inMask != inMask else { return }
        spots[index].inMask = inMask
        reconcileMask()
    }

    /// The mask's radius and edge in bins, clamped to `FFTMask`'s ranges (a value that is not a number leaves the
    /// current one).
    package func setMask(radius: Double, edge: Double) {
        func clamped(_ value: Double, _ range: ClosedRange<Double>, keeping current: Double) -> Double {
            value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : current
        }
        let newRadius = clamped(radius, FFTMask.radiusRange, keeping: maskRadius)
        let newEdge = clamped(edge, FFTMask.edgeRange, keeping: maskEdge)
        guard newRadius != maskRadius || newEdge != maskEdge else { return }
        maskRadius = newRadius
        maskEdge = newEdge
        reconcileMask()
    }

    /// Choosing what the source pane shows; the masked inverse is computed while it is shown. ABSF and Wiener exist only
    /// after a filter run: asking for one before it is ignored.
    package func setSourceView(_ view: SourceView) {
        if (view == .absf || view == .wiener) && filtered == nil { return }
        if view.strainComponent != nil && strain == nil { return }
        viewToReturnTo = nil
        sourceView = view
        reconcileMask()
    }

    /// Filter: one run gives ABSF and Wiener; the source pane shows ABSF when it lands.
    package func runFilter() {
        viewToReturnTo = nil
        guard let image, let spectrumKey = wantedSpectrumKey else { return }
        let width = region?.width ?? image.width, height = region?.height ?? image.height
        guard FFTRegion.filterable(width: width, height: height) else {
            filterFailure = Self.filterRefusal(width: width, height: height)
            return
        }
        if let name = filterParameters.outOfRange {
            filterFailure = HRTEMFilterError.parameterOutOfRange(name).errorDescription
            return
        }
        filterFailure = nil
        let key = FFTFilterKey(spectrum: spectrumKey, parameters: filterParameters)
        if filtered?.key == key {                           // this very run is on screen: show it
            sourceView = .absf
            return
        }
        wantedFilterKey = key
        if let kept = keptFilter, kept.key == key {
            keptFilter = nil
            filtered = kept
            filterSeconds = keptFilterSeconds
            isFiltering = false
            sourceView = .absf
            return
        }
        filterBegan = .now
        filterSeconds = nil
        isFiltering = true
        filterLane.request(key)
    }

    /// The same for a run made before, which took `seconds`.
    private func runFilterAgain(tookBefore seconds: Double?) {
        runFilter()
        if isFiltering { filterSeconds = seconds }
    }

    /// New parameters remove the last run's result.
    package func setFilterParameters(_ parameters: HRTEMFilter.Parameters) {
        guard parameters != filterParameters else { return }
        filterParameters = parameters
        dropFilterResult()
    }

    /// Map Strain: GPA of the transformed pixels with the first two measured spots as g₁ and g₂ (MA16); the source pane shows
    /// εxx when it lands. The kit refuses collinear spots and a reflection at Nyquist, in its own words.
    package func runStrain() {
        viewToReturnTo = nil
        guard let image, let spectrumKey = wantedSpectrumKey else { return }
        let width = region?.width ?? image.width, height = region?.height ?? image.height
        guard width * height <= FFTStrainWork.largestPixelCount else {
            strainFailure = "Strain maps take at most 2048 × 2048 px; the pixels transformed are \(width) × \(height) px. Draw a region of at most that size in the Region section."
            return
        }
        guard let reflections = strainReflections else {
            strainFailure = "Map Strain needs two measured spots at an angle to each other on this transform: click two reflections, or Find Spots."
            return
        }
        strainFailure = nil
        let key = FFTStrainKey(spectrum: spectrumKey, g1: reflections.0, g2: reflections.1, reference: strainReference)
        if strain?.key == key {                             // this very run is on screen: show it
            sourceView = .strainXX
            return
        }
        wantedStrainKey = key
        if let kept = keptStrain, kept.key == key {
            keptStrain = nil
            strain = kept
            isComputingStrain = false
            sourceView = .strainXX
            return
        }
        isComputingStrain = true
        strainLane.request(key)
    }

    /// Another picture is shown in the file: the room's steps go, unless it is the one they were made on.
    package func forgetSteps(unlessOn picture: Int) {
        guard contentVersion != picture else { return }
        stopFinding()
        steps.forget()
    }

    /// A Find Spots still running lists nothing. The room's own search has to be made again when the picture is shown.
    package func stopFinding() {
        findRun?.cancel()
        isFindingSpots = false
        if openFind == .running { openFind = .due }
    }

    /// A new reference window removes the last run's maps.
    package func setStrainReference(_ reference: FFTStrainReference) {
        guard reference != strainReference else { return }
        strainReference = reference
        dropStrainResult()
    }

    /// The room stopped showing this file: every product and the image held for the lanes go; answers still running
    /// are dropped when they land. The settings and the spots' bins stay, and which products there were (`leftWith`).
    package func release() {
        let left = image == nil ? leftWith : made
        filterSeconds = secondsNow
        spectrumLane.invalidate()
        maskLane.invalidate()
        filterLane.invalidate()
        strainLane.invalidate()
        spotTask?.cancel()
        spotGeneration += 1
        spotQueue = []
        spotRunning = nil
        if openFind == .running { stopFinding() }           // what it finds has no transform to go on now
        image = nil
        spectrum = nil
        spectrumFailure = nil
        wantedSpectrumKey = nil
        maskedInverse = nil
        maskFailure = nil
        dropFilterResult()
        dropStrainResult()
        forgetKeptResults()
        leftWith = left == Made() ? nil : left
    }

    // MARK: The lanes

    private func requestSpectrum() {
        guard let key = wantedSpectrumKey, image != nil, spectrum?.key != key else { return }
        spectrumFailure = nil                               // a new ask: the last one's failure is not this one's news
        spectrumLane.request(key)
    }

    /// Brings the masked inverse in line with what is wanted: none when nothing is wanted (it is held only while shown),
    /// else the key asked for unless it is the one held.
    private func reconcileMask() {
        guard let key = wantedMaskKey else {
            maskedInverse = nil
            maskFailure = nil
            return
        }
        if maskedInverse?.key != key { maskLane.request(key) }
    }

    /// The spot lane: the next waiting spot whose spectrum is still the one asked for, when no job is out. A waiting spot
    /// whose spectrum is no longer asked for can never be answered and goes.
    private func runNextSpot() {
        guard !spotJobOut, let image else { return }
        while !spotQueue.isEmpty {
            let id = spotQueue.removeFirst()
            guard let spot = spots.first(where: { $0.id == id }), case .measuring = spot.outcome else { continue }
            guard spot.spectrumKey == wantedSpectrumKey else {
                remove(spotWithID: id)
                reconcileMask()
                continue
            }
            spotJobOut = true
            spotRunning = id
            let ticket = spotGeneration
            let compute = self.compute
            spotTask = Task { [weak self] in
                let outcome = await compute.spot(image, spot.spectrumKey, spot.row, spot.col)
                self?.spotEnded(id, outcome, ticket)
            }
            return
        }
    }

    private func spotEnded(_ id: FFTSpot.ID, _ outcome: FFTSpot.Outcome, _ ticket: Int) {
        spotJobOut = false
        spotTask = nil
        if ticket == spotGeneration {
            spotRunning = nil
            if let index = spots.firstIndex(where: { $0.id == id }) {
                if spots[index].spectrumKey == wantedSpectrumKey {
                    spots[index].outcome = outcome
                } else {                                    // answered for a spectrum no longer asked for: dropped
                    remove(spotWithID: id)
                }
                reconcileMask()
                runDueStrain()
            }
        }
        runNextSpot()
    }

    /// The transform and the answers in the old scale go; the answers still running are dropped when they land. A search still running has
    /// lost its transform: the room's own is made again, the person's says so.
    private func measureInNewScale() {
        if isFindingSpots {
            if openFind != .running { findSpotsFailure = "The scale changed during the search. Find the spots again." }
            stopFinding()
        }
        spectrumLane.invalidate()
        spectrum = nil
        spotTask?.cancel()
        spotGeneration += 1
        spotQueue = []
        spotRunning = nil
        spots = spots.map(\.unanswered)
    }

    /// The scale was changed while another room is in front: the spots' answers, which the results list has too, are of the old one. They are
    /// asked again when the room is shown, or are there again when the undo of the scale comes first.
    package func scaleChanged(to image: CalibratedImage) {
        let axes = PictureAxes(x: image.x, y: image.y)
        guard self.image == nil, axes != pictureAxes else { return }
        pictureAxes = axes
        spots = spots.map(\.unanswered)
    }

    /// The room is shown again: spots whose answer was lost with a `release` are asked again.
    private func measureSpotsWaiting() {
        for spot in spots where spot.id != spotRunning && !spotQueue.contains(spot.id) {
            if case .measuring = spot.outcome { spotQueue.append(spot.id) }
        }
        runNextSpot()
    }

    // MARK: What a change removes

    private func remove(spotWithID id: FFTSpot.ID) {
        spots.removeAll { $0.id == id }
        spotQueue.removeAll { $0 == id }
        if selection == id { selection = nil }
        if spots.isEmpty { lastSpotNumber = 0 }
    }

    private func dropSpots() {
        findSpotsFailure = nil
        spotsWereFoundOnOpen = false
        foundOnOpen = []
        clearedByHand = false
        strainIsDue = false
        spots = []
        selection = nil
        spotQueue = []
        lastSpotNumber = 0
    }

    /// A committed region, or a new read of the file, removes the masked inverse and the filters' result (the spots go
    /// with `dropSpots`); a source view of a product that no longer exists falls back to the file.
    private func dropDerivedProducts() {
        maskedInverse = nil
        maskFailure = nil
        dropFilterResult()
        dropStrainResult()
        if sourceView == .maskedInverse { sourceView = .original }
    }

    private func dropFilterResult() {
        if let filtered {
            keptFilter = filtered
            keptFilterSeconds = filterSeconds
        }
        filtered = nil
        filterFailure = nil
        wantedFilterKey = nil
        isFiltering = false
        leftWith?.isFiltered = false
        leftWith?.filterSeconds = nil
        if sourceView == .absf || sourceView == .wiener { sourceView = .original }
        returnToView(whileGoing: isComputingStrain || strainIsDue)
    }

    /// Results of another picture, or of a room that shows the file no longer.
    private func forgetKeptResults() {
        keptFilter = nil
        keptStrain = nil
    }

    private func dropStrainResult() {
        keptStrain = strain ?? keptStrain
        strain = nil
        strainFailure = nil
        wantedStrainKey = nil
        isComputingStrain = false
        strainIsDue = false
        leftWith?.isStrained = false
        if sourceView.strainComponent != nil { sourceView = .original }
        returnToView(whileGoing: isFiltering)
    }

    /// One result was dropped: the view to come back to stays for the other, `whileGoing`, or that would show itself as a new run does.
    /// If it was a view of the dropped one, it is the view shown now.
    private func returnToView(whileGoing: Bool) {
        guard whileGoing, let view = viewToReturnTo else { viewToReturnTo = nil; return }
        let isOfTheFilter = view == .absf || view == .wiener
        if isOfTheFilter ? !isFiltering : view.strainComponent != nil && !isComputingStrain && !strainIsDue { viewToReturnTo = sourceView }
    }

    // MARK: Words

    private nonisolated static func attempt<T: Sendable>(_ work: () async throws -> T) async -> Result<T, any Error> {
        do { return .success(try await work()) } catch { return .failure(error) }
    }

    /// A failure in plain words: the core's own text where it has one, else a sentence written here.
    private static func words(_ error: any Error) -> String {
        if let failure = error as? PowerSpectrumError {
            switch failure {
            case .crop(let crop):
                return "The region (\(crop.width) × \(crop.height) px at column \(crop.col), row \(crop.row)) does not lie inside the image, so it was not transformed."
            case .fftSetup(let width, let height):
                return "The Fourier transform of \(width) × \(height) px could not be set up."
            }
        }
        if let failure = error as? MaskedInverseFFTError {
            switch failure {
            case .fftSetup(let width, let height):
                return "The inverse transform of \(width) × \(height) px could not be set up."
            }
        }
        if let failure = error as? GeometricPhaseAnalysisError { return strainWords(failure) }
        if let described = (error as? any LocalizedError)?.errorDescription { return described }
        return error.localizedDescription
    }

    /// Why Map Strain was refused, pointing at what to do; the kit's errors carry no text of their own.
    private static func strainWords(_ failure: GeometricPhaseAnalysisError) -> String {
        switch failure {
        case .collinearReflections:
            "The two spots lie on one line through the centre: pick two reflections at an angle to each other."
        case .reflectionOutsideNyquist:
            "A spot sits at the edge of the transform (Nyquist): pick a reflection nearer the centre."
        case .nonFinitePixel:
            "The region holds a pixel that is not a number, so its strain cannot be mapped."
        case .invalidSize:
            "The region is too small to map strain: it needs at least 8 × 8 px."
        case .invalidReferenceWindow:
            "Nowhere in the reference do the fringes of both spots show together: pick two spots of one crystal, or a region inside it."
        case .nonPositiveSigma, .reflectionsNotFound:
            "Strain could not be mapped (\(failure))."
        case .fftSetup:
            "The Fourier transform for the strain maps could not be set up."
        }
    }

    /// Why Filter was refused for pixels of this size, pointing at what to do (R5: never a hidden crop).
    private static func filterRefusal(width: Int, height: Int) -> String {
        if width != height {
            return "The HRTEM filters need a square: the pixels transformed are \(width) × \(height) px. Choose Use Centred Square, then Filter."
        }
        if width % 2 != 0 {
            return "The HRTEM filters need an even side: the pixels transformed are \(width) × \(height) px. Choose Use Centred Square, then Filter."
        }
        return "The HRTEM filters need at least \(FFTRegion.minimumSide) × \(FFTRegion.minimumSide) px: the pixels transformed are \(width) × \(height) px."
    }
}
