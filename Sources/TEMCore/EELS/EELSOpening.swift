// Opening a low-loss EELS spectrum image: a GMS .dm4 or .dm3 with an EELS object, a spectrum image, a line scan or one spectrum (FormatoKit's
// `DM4Experiment.readEELSSpectrumImage`; a line scan opens as one row of pixels)
// or a Velox.emd with an EELS stream, or a TIA series of EELS spectra (`.ser`, `TIASpectra`) (`VeloxSpectrumImageSignals`; NOT yet verified on a real Velox EELS file). A single spectrum (a GMS EELS
// object, an EMSA/MSA file of signal type ELS) opens as a 1 x 1 spectrum image.
// The counts stay as stored. What the file states (E0, the two angles) rides along for the mean free path; nothing is assumed.
// The room holds the counts as SpectroKit's `EELSCounts`, at the file's own precision where it can (a GMS float32 cube stays four bytes a count,
// #620). A file whose cubes would take more than half of the Mac's memory once read is refused in a sentence (`memoryRefusal`): a GMS file
// before a cube is read, from its header; a Velox file once FormatoKit has read it and before a cube is converted (its reader hands the shapes
// with the data).
import Foundation
import FormatoCore
import FormatoDM
import FormatoEMD
import FormatoHSPY
import FormatoMSA
import SpectroEELS
import TEMBase
import TEMImages

/// One EELS cube of a file before its role is known: its scan and its energy window decide (`lowLoss`).
package nonisolated struct EELSCube {
    let nx: Int, ny: Int, channels: Int
    /// At the file's own precision: a GMS float32 cube stays four bytes a count (macTEM#571; SpectroKit `EELSCounts`).
    let counts: EELSCounts
    let offsetEV: Double, scaleEV: Double
    package let origin: String
    /// What its own object states of the scan's step along x and of the microscope: the numbers of the cube the room shows are its own, not
    /// those of a line scan read before it.
    fileprivate let pixel: (size: Double, unit: String)?
    fileprivate let instrument: EELSInstrument
    /// 2 for a spectrum image, 1 for a line scan, 0 for one spectrum.
    var scanDimensions: Int { (nx > 1 ? 1 : 0) + (ny > 1 ? 1 : 0) }
    var holdsZeroLoss: Bool { offsetEV <= 0 && offsetEV + scaleEV * Double(channels - 1) >= 0 }

    fileprivate init(nx: Int, ny: Int, channels: Int, counts: EELSCounts, offsetEV: Double, scaleEV: Double, origin: String,
                     pixel: (size: Double, unit: String)? = nil, instrument: EELSInstrument) {
        self.nx = nx; self.ny = ny; self.channels = channels; self.counts = counts; self.offsetEV = offsetEV; self.scaleEV = scaleEV
        self.origin = origin; self.pixel = pixel; self.instrument = instrument
    }

    /// A cube whose file states nothing of the scan or the microscope.
    package init(nx: Int, ny: Int, channels: Int, counts: EELSCounts, offsetEV: Double, scaleEV: Double, origin: String) {
        self.init(nx: nx, ny: ny, channels: channels, counts: counts, offsetEV: offsetEV, scaleEV: scaleEV, origin: origin, pixel: nil,
                  instrument: EELSInstrument())
    }

    /// A cube that starts above 0 eV and no further than this is a low loss whose axis needs calibrating; one further up is a core loss. Limit: a core
    /// loss that starts below it (Li K at 55 eV with its background) is taken for a low loss where another cube lies above it.
    package static let lowLossStartsBelowEV = 50.0

    /// The cube the room shows and takes for the low loss. A spectrum image goes before a line scan, and either before one spectrum: GMS keeps the
    /// line profiles and the spectra picked from a spectrum image beside it. Among those of the most scan dimensions: the first that holds 0 eV, else
    /// the lowest of the first one's scan that starts a few eV above it, whichever is stored first; where all are core losses the first stored. Nil
    /// without a cube.
    package static func lowLoss(of cubes: [EELSCube]) -> EELSCube? {
        let most = cubes.map(\.scanDimensions).max() ?? 0
        let shown = cubes.filter { $0.scanDimensions == most }
        guard let first = shown.first else { return nil }
        let shifted = shown.filter { $0.nx == first.nx && $0.ny == first.ny && (0...lowLossStartsBelowEV).contains($0.offsetEV) }
        return shown.first(where: \.holdsZeroLoss) ?? shifted.min { $0.offsetEV < $1.offsetEV } ?? first
    }
}

/// The microscope as one EELS object states it.
private nonisolated struct EELSInstrument {
    var beam: Double?, convergence: Double?, collection: Double?
    var stated: EELSOpening.Stated?
}

/// A low-loss spectrum image with what its file says about the instrument.
package struct LoadedEELS: Sendable {
    package let fileName: String
    /// The low-loss cube the room holds: the file's, until Align replaces it with the aligned one (`replaceCubes`), so the room keeps one cube,
    /// not the file's and the aligned (macTEM#571: 8.9 GB after Align on the 1.46 GB 145_STEM). The file's own axis stays in `fileAxis`.
    package private(set) var image: LowLossSpectrumImage
    package let beamEnergyKeV: Double?
    package let convergenceMrad: Double?
    package let collectionMrad: Double?
    /// "GMS DM4 object 3 (EELS)" and the like: where the cube came from.
    package let origin: String
    /// The file's core-loss cube, when it holds one next to the low loss (a Dual-EELS file): same scan, its own energy window. The room
    /// aligns it with the low loss, and the edge model fits it.
    package private(set) var coreLoss: CoreLossSpectrumImage?
    /// The file's own axes, as read (the Info rows and Align's "before"): they stay when Align replaces the cubes.
    package let fileAxis: EELSFileAxis
    /// The cubes are Align's output, not the file's (`replaceCubes`): another Align reads the file again.
    package private(set) var cubesAreAligned = false
    /// Where the core loss came from, in words, or nil.
    package let coreLossOrigin: String?
    /// The scan's pixel size along x and its unit as the file states them ("µm" in a GMS file: `ImageData.Calibrations.Dimension.1`, FormatoKit's `xAxis`,
    /// RosettaSciIO's x axis `scale` and `units`); nil where the file states none. The maps' scale bar and the "Maps…" export draw from it.
    package let scanPixelSize: Double?
    package let scanPixelUnit: String?
    /// The file's path as it was opened ("" for a document made in memory): the Results tray lists the room's numbers only under this file, so two
    /// files of one name in two folders are told apart (`SpectrumFiles.eelsResultsBelong`).
    package let filePath: String
    /// The stage tilts in degrees and the instrument as the file states them (FormatoKit's DM reading, `EELSOpening.stated`); nil where it states none.
    /// Shown in Info and written to the spectrum's MSA file; nothing computes with them.
    package let alphaTiltDegrees: Double?
    package let betaTiltDegrees: Double?
    package let instrument: String?

    package init(fileName: String, image: LowLossSpectrumImage, beamEnergyKeV: Double?, convergenceMrad: Double?, collectionMrad: Double?, origin: String,
                 coreLoss: CoreLossSpectrumImage? = nil, coreLossOrigin: String? = nil, alphaTiltDegrees: Double? = nil, betaTiltDegrees: Double? = nil,
                 instrument: String? = nil, scanPixelSize: Double? = nil, scanPixelUnit: String? = nil, filePath: String = "") {
        self.fileName = fileName; self.image = image; self.beamEnergyKeV = beamEnergyKeV
        self.convergenceMrad = convergenceMrad; self.collectionMrad = collectionMrad; self.origin = origin
        self.coreLoss = coreLoss; self.coreLossOrigin = coreLossOrigin
        self.alphaTiltDegrees = alphaTiltDegrees; self.betaTiltDegrees = betaTiltDegrees; self.instrument = instrument
        self.scanPixelSize = scanPixelSize; self.scanPixelUnit = scanPixelUnit
        self.filePath = filePath
        fileAxis = EELSFileAxis(channels: image.channels, offsetEV: image.energyOffsetEV, scaleEV: image.energyScaleEV,
                                coreChannels: coreLoss?.channels, coreOffsetEV: coreLoss?.energyOffsetEV)
    }

    /// Holds Align's cubes in place of the file's: the file's let go, so the room holds one cube. The aligned core loss replaces the file's
    /// when Align aligned one.
    package mutating func replaceCubes(with alignment: ZeroLossAlignment) {
        image = alignment.aligned
        if let core = alignment.alsoAligned.first { coreLoss = core }
        cubesAreAligned = true
    }
}

/// The energy axes of an EELS file's cubes, as read.
package nonisolated struct EELSFileAxis: Sendable, Equatable {
    package let channels: Int
    package let offsetEV: Double
    package let scaleEV: Double
    package let coreChannels: Int?
    package let coreOffsetEV: Double?
}

package enum EELSOpeningError: Error, Equatable, LocalizedError {
    case notEELS(String)
    case unsupportedShape(String)
    /// The file's EELS cubes would take more than half of the Mac's memory once read: the sentence says how much (`EELSOpening.memoryRefusal`).
    case tooLarge(String)

    package var errorDescription: String? {
        switch self {
        case .notEELS(let name): "\(name) holds no EELS spectrum or spectrum image."
        case .unsupportedShape(let why): why
        case .tooLarge(let why): why
        }
    }
}

package enum EELSOpening {
    package static let readableExtensions = ["dm4", "emd", "msa", "hspy", "zspy", "ser", "dm3"]

    /// The bytes `cubes` EELS cubes of `nx` x `ny` pixels and `channels` channels take as the room holds them: every count a Double, 8 bytes. In
    /// Double, so no file's size overflows it.
    package static func estimatedBytes(nx: Int, ny: Int, channels: Int, cubes: Int = 1, bytesPerCount: Int = 8) -> Double {
        Double(max(nx, 0)) * Double(max(ny, 0)) * Double(max(channels, 0)) * Double(max(cubes, 0)) * Double(bytesPerCount)
    }

    /// The share of the Mac's memory a file's cubes may take once read: half. The other half is the reader's own copy of the cube it is converting,
    /// what the room computes from the cubes, the app and the system (the Patterns room's rule for a processed scan, `PatternPipeline.processAdmission`).
    package static let memoryShare = 0.5

    /// The refusal of `name` when its `cubes` EELS cubes, `bytes` once read (`estimatedBytes`, summed over the cubes), take more than `memoryShare`
    /// of a Mac of `physicalMemory` bytes; nil when the file is read. One sentence: what the file holds, what it would take and what the Mac has.
    package static func memoryRefusal(name: String, cubes: Int, bytes: Double, physicalMemory: UInt64,
                                      locale: Locale = UnitDisplay.reader) -> EELSOpeningError? {
        let memory = Double(physicalMemory)
        guard bytes > memory * memoryShare else { return nil }
        let gb = 1_073_741_824.0
        let holds = cubes == 1 ? "an EELS spectrum image" : "\(cubes) EELS spectrum images"
        let size = UnitDisplay.fixed(bytes / gb, places: 1, locale: locale), mac = UnitDisplay.fixed(memory / gb, places: 0, locale: locale)
        return .tooLarge("\(name) holds \(holds) that would take about \(size) GB in memory, more than half of this Mac's \(mac) GB, so it is not opened: "
                         + "crop or bin the spectrum image where it was acquired, or open it on a Mac with more memory.")
    }

    /// Reads the EELS spectrum images of the file and gives each its role by its scan and its energy window: the room's cube is `EELSCube.lowLoss` (what the
    /// thickness map and the zero-loss alignment work on), the first other one of its scan that starts above 0 eV is the core loss (what the edge model
    /// fits). A file with one cube and no zero loss opens as the low loss, as before (its t/λ says why it has none). Off the main actor; the kit's reasons come through in its words.
    /// A file whose cubes would take more than half of `physicalMemory` once read is refused (`memoryRefusal`); a test hands a memory of its own.
    package static func open(url: URL, physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory) throws -> LoadedEELS {
        let name = url.lastPathComponent
        var cubes: [EELSCube] = []
        switch url.pathExtension.lowercased() {
        case "dm4", "dm3":
            let objects = Self.objects(in: try DM4Experiment.list(path: url.path))
            guard !objects.isEmpty else { throw EELSOpeningError.notEELS(name) }
            // Before a cube is read: what the cubes take once read, from the object list (the header only). A GMS cube is held as read,
            // float32: four bytes a count (macTEM#571).
            let bytes = objects.reduce(0.0) { total, object in total + object.dimensions.reduce(4.0) { $0 * Double(max($1, 0)) } }
            if let refusal = memoryRefusal(name: name, cubes: objects.count, bytes: bytes, physicalMemory: physicalMemory) { throw refusal }
            var firstFailure: (any Error)?
            for object in objects {
                // A cube, a line scan (one row) or a spectrum saved alone (one pixel). An EELS object without an energy axis in eV (a GMS
                // "energy in nm" stack) is skipped while another reads; if none does, its reason is raised.
                let si: DM4EELSSpectrumImage
                do { si = try DM4Experiment.readEELSSpectrumImage(path: url.path, index: object.index) } catch {
                    firstFailure = firstFailure ?? Self.named(error, file: name)
                    continue
                }
                let instrument = EELSInstrument(beam: si.beamEnergyKeV, convergence: si.convergenceSemiAngleMrad, collection: si.collectionSemiAngleMrad,
                                                stated: Self.stated(numbers: si.object.imageTagNumbers, strings: si.object.imageTagStrings))
                let kind = si.nx == 1 && si.ny == 1 ? "EELS spectrum" : object.dimensions.filter { $0 > 1 }.count == 2 ? "EELS line scan" : "EELS"
                cubes.append(EELSCube(nx: si.nx, ny: si.ny, channels: si.channels, counts: EELSCounts(si.counts),
                                      offsetEV: -si.energyAxis.origin * si.energyAxis.scale, scaleEV: si.energyAxis.scale,
                                      origin: "GMS \(url.pathExtension.uppercased()) object \(object.index) (\(kind))",
                                      pixel: si.xAxis.flatMap { Self.pixel($0.scale, $0.units) }, instrument: instrument))
            }
            if cubes.isEmpty, let firstFailure { throw firstFailure }
        case "emd":
            var signals = try VeloxSpectrumImageSignals(path: url.path).signals.filter { $0.signalType == "EELS" }
            guard !signals.isEmpty else { throw EELSOpeningError.notEELS(name) }
            // FormatoKit's reader hands a Velox file's cubes with their data, so they are sized here, before any is converted to the room's counts
            // (sized as Doubles, the most a count takes: integer counts up to 2^24 and float32 cubes are held as Floats, #620).
            let sized = signals.map(\.data.shape).filter { $0.count == 3 }
            let bytes = sized.reduce(0.0) { $0 + Self.estimatedBytes(nx: $1[1], ny: $1[0], channels: $1[2]) }
            if let refusal = memoryRefusal(name: name, cubes: sized.count, bytes: bytes, physicalMemory: physicalMemory) { throw refusal }
            // Each of the kit's cubes is let go once it is converted, before the next one is: the kit's copy and the counts are in memory together
            // for one cube at a time, not for all of them.
            let count = signals.count
            for i in 0..<count {
                let signal = signals.removeFirst()
                guard signal.data.shape.count == 3, signal.axes.count == 3 else {
                    throw EELSOpeningError.unsupportedShape("\(name): the EELS signal has \(signal.data.shape.count) dimensions, a spectrum image needs three.")
                }
                let axis = signal.axes[2]
                guard axis.units == "eV" else { throw EELSOpeningError.unsupportedShape("\(name): the energy axis is in \"\(axis.units)\", not eV.") }
                let beam = signal.metadata["Acquisition_instrument.TEM.beam_energy"]?.value.number.flatMap { $0 > 0 ? $0 : nil }
                cubes.append(EELSCube(nx: signal.data.shape[1], ny: signal.data.shape[0], channels: signal.data.shape[2], counts: EELSCounts(stored: signal.data),
                                      offsetEV: axis.offset, scaleEV: axis.scale, origin: "Velox EMD (EELS stream \(i + 1) of \(count))",
                                      pixel: Self.pixel(signal.axes[1].scale, signal.axes[1].units), instrument: EELSInstrument(beam: beam)))
            }
        case "hspy", "zspy", "h5", "hdf5":
            // A HyperSpy file (#820): its EELS experiments, each a spectrum image [y, x, energy], a line scan [x, energy] (one row of pixels, #1529)
            // or one spectrum, through FormatoKit's reader.
            guard HyperSpySpectrumFile.isHyperSpyFile(path: url.path) else { throw EELSOpeningError.notEELS(name) }
            let experiments = try HyperSpyOpening.experiments(path: url.path)
            let names = HyperSpyOpening.contents(of: experiments).eels
            guard !names.isEmpty else { throw EELSOpeningError.notEELS(name) }
            /// [y, x, energy], an axis the scan does not have taken as one pixel.
            func cube(_ shape: [Int]) -> [Int] { [Int](repeating: 1, count: 3 - shape.count) + shape }
            let shapes = experiments.filter { names.contains($0.name) }.map { cube($0.shape) }
            let bytes = shapes.reduce(0.0) { $0 + Self.estimatedBytes(nx: $1[1], ny: $1[0], channels: $1[2]) }
            if let refusal = memoryRefusal(name: name, cubes: shapes.count, bytes: bytes, physicalMemory: physicalMemory) { throw refusal }
            // One without an energy axis in eV is skipped while another has one, as of a DigitalMicrograph file.
            let readable = experiments.filter { names.contains($0.name) && $0.axes.last?.units == "eV" }.map(\.name)
            for (i, experiment) in names.enumerated() where readable.isEmpty || readable.contains(experiment) {
                let signal = try HSPYReader.readStored(url: url, experiment: experiment)
                guard let axis = signal.axes.last, axis.units == "eV" else {
                    throw EELSOpeningError.unsupportedShape("\(name): the energy axis is in \"\(signal.axes.last?.units ?? "")\", not eV.")
                }
                func number(_ key: String) -> Double? { signal.metadata[key]?.value.number }
                let instrument = EELSInstrument(beam: number("Acquisition_instrument.TEM.beam_energy").flatMap { $0 > 0 ? $0 : nil },
                                                convergence: number("Acquisition_instrument.TEM.convergence_angle"),
                                                collection: number("Acquisition_instrument.TEM.Detector.EELS.collection_angle"))
                let shape = cube(signal.data.shape), step = signal.axes.dropLast().last
                cubes.append(EELSCube(nx: shape[1], ny: shape[0], channels: shape[2], counts: EELSCounts(stored: signal.data),
                                      offsetEV: axis.offset, scaleEV: axis.scale,
                                      origin: "HyperSpy file (EELS experiment \(i + 1) of \(names.count))",
                                      pixel: step.flatMap { Self.pixel($0.scale, $0.units) },
                                      instrument: instrument))
            }
        case "msa":
            // An EMSA/MSA file holds one spectrum; FormatoKit's reader names its signal (`#SIGNALTYPE ELS` is EELS) and its axis.
            let signal = try MSAReader.read(path: url.path).signal
            guard signal.signalType == "EELS", let axis = signal.axes.first, signal.axes.count == 1 else { throw EELSOpeningError.notEELS(name) }
            guard axis.units == "eV" else {
                throw EELSOpeningError.unsupportedShape("\(name): the energy axis of the EELS spectrum is in \"\(axis.units)\", not eV.")
            }
            func number(_ key: String) -> Double? { signal.metadata[key]?.value.number }
            let instrument = EELSInstrument(beam: number("Acquisition_instrument.TEM.beam_energy").flatMap { $0 > 0 ? $0 : nil },
                                            convergence: number("Acquisition_instrument.TEM.convergence_angle"),
                                            collection: number("Acquisition_instrument.TEM.Detector.EELS.collection_angle"))
            let counts = signal.data.doubles()
            cubes.append(EELSCube(nx: 1, ny: 1, channels: counts.count, counts: EELSCounts(counts), offsetEV: axis.offset, scaleEV: axis.scale,
                                  origin: "EMSA/MSA spectrum (EELS)", instrument: instrument))
        case "ser":
            // A TIA series of spectra (`TIASpectra`): a point, a line profile or a spectrum image, E₀ from its .emi. The counts stay as
            // stored; the scan's pixel size when the file states a length.
            guard TIASpectra.isSpectra(url) else { throw EELSOpeningError.notEELS(name) }
            let series = try TIASpectra.read(url: url)
            let bytes = Self.estimatedBytes(nx: series.columns, ny: series.rows, channels: series.channels)
            if let refusal = memoryRefusal(name: name, cubes: 1, bytes: bytes, physicalMemory: physicalMemory) { throw refusal }
            cubes.append(EELSCube(nx: series.columns, ny: series.rows, channels: series.channels,
                                  counts: series.stoppedEarly ? EELSCounts(try TIASpectra.counts(series)) : EELSCounts(stored: try TIASpectra.values(series)),
                                  offsetEV: series.energy.offset, scaleEV: series.energy.scale,
                                  origin: "TIA series \(name) (EELS)" + (series.stoppedEarly ? ", " + TIASpectra.stoppedNote(series) : ""),
                                  pixel: series.pixel, instrument: EELSInstrument(beam: series.beamEnergyKeV)))
        default:
            throw EELSOpeningError.notEELS(name)
        }
        guard let low = EELSCube.lowLoss(of: cubes) else { throw EELSOpeningError.notEELS(name) }
        let core = cubes.first(where: { !$0.holdsZeroLoss && $0.offsetEV > 0 && $0.nx == low.nx && $0.ny == low.ny && $0.origin != low.origin })
        let image = try LowLossSpectrumImage(nx: low.nx, ny: low.ny, channels: low.channels, storedCounts: low.counts, energyOffsetEV: low.offsetEV, energyScaleEV: low.scaleEV)
        let coreImage = try core.map { try CoreLossSpectrumImage(nx: $0.nx, ny: $0.ny, channels: $0.channels, storedCounts: $0.counts, energyOffsetEV: $0.offsetEV, energyScaleEV: $0.scaleEV) }
        // The microscope from the cube shown; what it leaves out, from the first object of the file that states it: they are of one session.
        let instruments = ([low] + cubes).map(\.instrument), pixel = low.pixel ?? core?.pixel
        func first<Value>(_ value: (EELSInstrument) -> Value?) -> Value? {
            for instrument in instruments { if let stated = value(instrument) { return stated } }
            return nil
        }
        return LoadedEELS(fileName: name, image: image, beamEnergyKeV: first(\.beam), convergenceMrad: first(\.convergence),
                          collectionMrad: first(\.collection), origin: low.origin,
                          coreLoss: coreImage, coreLossOrigin: core?.origin, alphaTiltDegrees: first { $0.stated?.alphaTiltDegrees },
                          betaTiltDegrees: first { $0.stated?.betaTiltDegrees },
                          instrument: first { $0.stated?.instrument }, scanPixelSize: pixel?.size, scanPixelUnit: pixel?.unit, filePath: url.path)
    }

    /// A scan's step as a file states it; nil without a unit or a size.
    private static func pixel(_ scale: Double, _ units: String) -> (size: Double, unit: String)? {
        scale > 0 && !units.isEmpty ? (scale, units) : nil
    }

    /// The EELS objects of a DigitalMicrograph file: those the file names so, but for a map computed from spectra (an image). In a file with
    /// none, and no X-ray spectra, a line scan or a spectrum with an axis in eV and no signal of its own counts too: GMS writes no signal on
    /// a spectrum copied out of another (#535).
    package static func objects(in objects: [DM4ImageObject]) -> [DM4ImageObject] {
        let named = objects.filter { $0.role == .eels && !DMImageReader.isMap($0) }
        guard named.isEmpty, !objects.contains(where: { $0.role == .eds }) else { return named }
        return objects.filter { object in
            object.role == .unknown && object.dimensions.filter { $0 > 1 }.count <= 2 && object.axes.contains { $0?.units == "eV" }
                && ["", "EELS"].contains(object.imageTagStrings["Meta Data.Signal"] ?? "") && object.metaDataFormat != "Image"
        }
    }

    /// The kit's reason for a GMS object it does not read, with the file named.
    private static func named(_ error: any Error, file name: String) -> any Error {
        guard let error = error as? DM4Error else { return error }
        let reason = switch error {
        case .cannotOpen(let detail): detail
        case .truncated: "the file ends before its EELS data does."
        default: error.localizedDescription
        }
        return EELSOpeningError.unsupportedShape("\(name) is not read: \(reason)")
    }

    /// What a GMS EELS object states about the stage and the instrument.
    package struct Stated: Equatable, Sendable {
        package let alphaTiltDegrees: Double?
        package let betaTiltDegrees: Double?
        package let instrument: String?
    }

    /// The stage tilts and the instrument of one GMS image object, as FormatoKit's DM reader maps them (`AcquisitionMetadata.dm`, RosettaSciIO's
    /// `get_mapping`: `Microscope Info.Stage Position.Stage Alpha` / `Beta` in degrees as stored, the instrument the first of `Session Info.Microscope`,
    /// `Microscope Info.Name`, `Microscope Info.Microscope`; a stack-builder object from its `source.Tags at creation.` copy). A Velox EELS stream carries
    /// neither through FormatoKit's spectrum-image reader, so a Velox file shows none.
    package static func stated(numbers: [String: Double], strings: [String: String]) -> Stated {
        let m = AcquisitionMetadata.dm(numbers: numbers, strings: strings)
        return Stated(alphaTiltDegrees: m.stageTiltAlphaDeg?.value, betaTiltDegrees: m.stageTiltBetaDeg?.value, instrument: m.instrument?.value)
    }
}
