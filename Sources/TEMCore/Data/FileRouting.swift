// Open reads a file by what it holds, not by the room the user happens to be in: `FileInventory` lists the datasets of a file (an image to
// draw, an EDS spectrum image, an EELS spectrum image, a single spectrum, an EBSD pattern dataset) from FormatoKit's sniff and group names, and the app opens the
// file into every room that has data in it and lands in the room of the richest one (a spectrum cube before an image). The sniff of an HDF5
// file takes the HDF5 lock, so it runs off the main actor. A multi-page TIFF keeps the stack path (`ImageStackSource`). A TIA image
// or pattern (`.ser`, `.emi`) opens in the image rooms (`TIAImageReader`), a series of its spectra in the EDS or EELS room (`TIASpectra`, #906).
import Foundation
import Formato
import FormatoCore
import FormatoDM
import FormatoEBSD
import FormatoEMD
import FormatoHDF5
import FormatoMSA
import SpectroCore
import TEMBase
import TEMImages
import TEMSEM

/// What a file holds, and so which rooms an Open fills.
package nonisolated struct FileInventory: Equatable, Sendable {
    /// An image to draw: the Image, FFT and Diffraction rooms.
    package var image = false
    /// An EDS spectrum image: the EDS room.
    package var edsSpectrumImage = false
    /// An EELS spectrum image, a line scan, or one EELS spectrum (a GMS spectrum saved alone, an `.msa` of signal type ELS): the EELS room.
    package var eelsSpectrumImage = false
    /// One spectrum (an `.msa`, a Velox file of spectra and nothing else), opened in the EDS room as a one-pixel spectrum image.
    package var singleSpectrum = false
    /// An EBSD or TKD pattern dataset (an h5ebsd file of kikuchipy, Bruker, EDAX or Oxford; EDAX `.up1`/`.up2` or Oxford `.ebsp` with the map
    /// next to it): the Patterns room.
    package var ebsdPatterns = false
    /// An orientation map on its own (an `.ang` or `.ctf` without the pattern file of its name next to it, an Oxford `.h5oina` that holds
    /// no patterns, #513, or orix's own `.h5`, #514): the Maps room. A map with its
    /// patterns is `ebsdPatterns`, and the Maps room shows it through the dataset.
    package var orientationMap = false
    /// Set instead of the above when the file is not opened here: the sentence says what it is and where it goes.
    package var refusal: String?
    /// A TIA series of spectra whose `.emi` does not say EDS or EELS (`TIASpectra.room(of:)`): the Open asks once which room, and the
    /// answer sets `edsSpectrumImage` or `eelsSpectrumImage`.
    package var asksForSpectraRoom = false
    /// A Ripple map that states no energy scale, nor a spectrum of its name beside it (`RippleOpening`): the Open asks for the scale, and the
    /// answer sets `edsSpectrumImage`.
    package var asksForEnergyScale = false
    /// The scan of a DM4 spectrum image, from its header: the size the file's Open Files row shows. The image the Image room draws from the
    /// same file is the survey (2048 x 2048 beside a 432 x 172 scan), so its size is not the scan's. Nil for any other file (a Velox
    /// spectrum image's image is the scan image itself).
    package var scan: Scan?

    /// A spectrum image's scan grid and its x sampling as the file writes it.
    package struct Scan: Equatable, Sendable {
        package var width: Int
        package var height: Int
        /// Units per scan pixel along x and the unit as written; nil when the file writes no calibration.
        package var xScale: Double?
        package var xUnit: String?

        package init(width: Int, height: Int, xScale: Double? = nil, xUnit: String? = nil) {
            self.width = width; self.height = height; self.xScale = xScale; self.xUnit = xUnit
        }
    }

    package init(image: Bool = false, edsSpectrumImage: Bool = false, eelsSpectrumImage: Bool = false, singleSpectrum: Bool = false,
                 ebsdPatterns: Bool = false, orientationMap: Bool = false, refusal: String? = nil, scan: Scan? = nil) {
        self.image = image; self.edsSpectrumImage = edsSpectrumImage; self.eelsSpectrumImage = eelsSpectrumImage
        self.singleSpectrum = singleSpectrum; self.ebsdPatterns = ebsdPatterns; self.orientationMap = orientationMap
        self.refusal = refusal; self.scan = scan
    }

    /// The room an Open lands in: the richest dataset the file holds (a spectrum cube before an image).
    package enum Landing: Equatable, Sendable {
        case patterns, maps, eds, eels, image
        /// The richer dataset wins when several files are opened together: patterns (which carry their map), then a map alone.
        package var richness: Int { switch self { case .patterns: 5; case .maps: 4; case .eds: 3; case .eels: 2; case .image: 1 } }
    }

    package var landing: Landing? {
        if ebsdPatterns { return .patterns }
        if orientationMap { return .maps }
        if edsSpectrumImage || singleSpectrum { return .eds }
        if eelsSpectrumImage { return .eels }
        return image ? .image : nil
    }

    /// Opens in the EDS room: a spectrum cube, or one spectrum as a one-pixel cube.
    package var opensInEDS: Bool { edsSpectrumImage || singleSpectrum }
}

package nonisolated enum FileRouting {
    /// What an Open routes, by kind in words, with the extensions each comes with: `openableExtensions` is made from it, and so is the
    /// sentence a file of any other extension is refused with (`openableSentence`), so a room's files are never left out of either.
    package static let openableKinds: [(kind: String, extensions: [String])] = [
        (kind: "TEM and SEM images", extensions: ImageOpening.readableExtensions.filter { !ImageOpening.pictureExtensions.contains($0) }),
        (kind: "patterns and images saved as pictures", extensions: ImageOpening.pictureExtensions),
        (kind: "EDS and EELS spectra and spectrum images", extensions: EDXOpening.readableExtensions + EELSOpening.readableExtensions),
        (kind: "EBSD patterns and orientation maps", extensions: EBSDOpening.readableExtensions),
        // A Simulation document's session file (#908): an Open reopens the document (`AppState.openSimulationSessions`), no room reads it.
        (kind: "Simulation documents", extensions: [SimulationSessionFile.fileExtension]),
    ]

    /// Every extension an Open routes somewhere (an image, an EDS or EELS spectrum image, a single spectrum, EBSD patterns, an orientation map, a
    /// Simulation document's session file), each once:
    /// what the Open panel offers, a drop takes, and the app declares as document types for Finder's Open With.
    package static let openableExtensions: [String] = {
        var seen = Set<String>()
        return openableKinds.flatMap { $0.extensions }.filter { seen.insert($0).inserted }
    }()

    /// What macEM opens, in words, from `openableKinds`, each extension once in its kind: "macEM opens TEM and SEM images (.dm4, .dm3,
    /// …), EDS and EELS spectra and spectrum images (.emd, .dm4, …), and EBSD patterns and orientation maps (.h5, …)."
    package static let openableSentence: String = {
        let kinds = openableKinds.map { entry -> String in
            var seen = Set<String>()
            let extensions = entry.extensions.filter { seen.insert($0).inserted }.map { "." + $0 }
            return "\(entry.kind) (\(extensions.joined(separator: ", ")))"
        }
        guard let last = kinds.last else { return "" }
        let head = kinds.dropLast().joined(separator: ", ")
        return "\(AppName.display) opens " + (head.isEmpty ? last : head + ", and " + last) + "."
    }()

    /// What a drop on the window asks for: the files of an extension an Open routes (`accepted`, in the drop's order; a dragged web
    /// link ending in .tif is not a file), and the lines that refuse the others (`refusals`): each named once ("notes.txt is a .txt
    /// file."), then what macTEM opens, once (`openableSentence`). A line per file with the whole list of formats in each said it
    /// three times for three files, in the window's panel and in the one-line status bar. No lines when every file is routed.
    package static func dropped(_ urls: [URL]) -> (accepted: [URL], refusals: [String]) {
        func routes(_ url: URL) -> Bool { url.isFileURL && openableExtensions.contains(url.pathExtension.lowercased()) }
        let clauses = urls.filter { !routes($0) }.map {
            ImageOpening.Refusal.fileClause(file: $0.lastPathComponent, ext: $0.pathExtension.lowercased())
        }
        return (accepted: urls.filter(routes), refusals: clauses.isEmpty ? [] : clauses + [openableSentence])
    }

    /// Whether `url` is a file that is a folder on disk: HyperSpy writes a `.zspy` as one, many small files in it, unless told otherwise.
    package static func isFolderFile(_ url: URL) -> Bool {
        var isFolder: ObjCBool = false
        return url.pathExtension.lowercased() == "zspy" && FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) && isFolder.boolValue
    }

    package struct SpectrumReadError: Error, LocalizedError, Equatable {
        package var text: String
        package var errorDescription: String? { text }
    }

    /// What `path` holds. Reads the first bytes and, for a Velox file, its group names (one HDF5 open), for a DM4 its object list (header
    /// only): run it off the main actor.
    package static func inventory(path: String) -> FileInventory {
        let name = (path as NSString).lastPathComponent
        // A file that cannot be read at all is not judged by its format: its bytes were never seen (a sandboxed app reads the files a
        // person picks, drops or opens from the Finder, and those it holds a bookmark for; a path handed over any other way is closed).
        if let why = accessRefusal(path: path) { return FileInventory(refusal: why) }
        // Before any reader's guess: to each of them a cut-off HDF5 file looks like one of a layout it does not know.
        if let why = damagedHDF5Refusal(path: path) { return FileInventory(refusal: why) }
        // SEM-EDS map files (Bruker, EDAX, JEOL; FormatoKit's sniff knows none of them), by extension: a spectrum image or one spectrum for
        // the EDS room, a JEOL image or element map for the Image room. The readers say in words what a file lacks when it is opened.
        if SEMEDSOpening.isImageFile(path: path) { return FileInventory(image: true) }
        // A PNG or JPEG (#792): a picture, opened as an image for the Image, FFT and Diffraction rooms; its reader says in words what it
        // refuses (CMYK, an animation, too many pixels).
        if PictureImageReader.isPicture(path: path) { return FileInventory(image: true) }
        // A BMP (#1424), FormatoKit's to read: an SEM's picture with the text file beside it, or any other picture.
        if BMPImageReader.isBMP(path: path) { return FileInventory(image: true) }
        // A NumPy array: an image or a series of them; any other array (a 4D-STEM scan, a list, a colour picture) is refused from its header.
        if NPYImageReader.isNPY(path: path) {
            guard let refusal = NPYImageReader.refusal(path: path) else { return FileInventory(image: true) }
            return FileInventory(refusal: "\(name) is not read: " + refusal.reason)
        }
        if RippleOpening.isRipple(path: path) {
            do {
                let map = try RippleOpening.look(url: URL(fileURLWithPath: path))
                var found = FileInventory(edsSpectrumImage: !map.asksForScale, scan: FileInventory.Scan(width: map.width, height: map.height))
                found.asksForEnergyScale = map.asksForScale
                return found
            } catch { return FileInventory(refusal: error.localizedDescription) }
        }
        if SEMEDSOpening.isSingleSpectrumFile(path: path) { return FileInventory(singleSpectrum: true) }
        if SEMEDSOpening.opensInEDS(path: path) { return FileInventory(edsSpectrumImage: true) }
        // HyperSpy's own layout (`.hspy`, `.h5`/`.hdf5` when FormatoKit's sniff finds it, or a `.zspy` store): each experiment goes to its room (an image,
        // an EELS or EDS spectrum image, a spectrum), as a Velox file's do; a file no room takes is refused naming what it holds (#820).
        if HyperSpySpectrumFile.isHyperSpyFile(path: path) { return HyperSpyOpening.inventory(path: path) }
        // A vendor's EBSD file (EDAX `.up1`/`.up2`/`.ang`, Oxford `.ebsp`/`.ctf`): FormatoKit's sniff knows none of them; the pattern file's header
        // decides (a map file counts when its patterns are next to it), and a refusal is the door's sentence.
        let url = URL(fileURLWithPath: path)
        if EBSDOpening.isVendorFile(url) {
            if EBSDOpening.isLoneMap(url) { return FileInventory(orientationMap: true) }
            if let why = EBSDOpening.vendorRefusal(url: url) { return FileInventory(refusal: why) }
            return FileInventory(ebsdPatterns: true)
        }
        let kind = FormatoLoader.sniff(path: path)
        // An h5ebsd file (kikuchipy, Bruker, EDAX, Oxford H5OINA) or orix's own map file: FormatoKit's sniff knows `.h5` as HDF5 and
        // `.h5oina` not at all, so the EBSD reader's `content` decides for both. A `.h5` that is neither an EBSD file nor a Velox file
        // keeps its refusal. A map without patterns (AZtec's H5OINA map export, #513; orix's file; a Bruker or EDAX file saved without
        // patterns; EMsoft's dictionary indexing file, #514) opens in the Maps room, as a
        // `.ctf` alone does; a file of a known maker that holds neither (an H5OINA of EDS element maps alone) is refused in its own sentence.
        if kind == .hdf5 || (kind == .unknown && EBSDOpening.h5Extensions.contains(url.pathExtension.lowercased())),
           let found = EBSDH5Reader.content(url: url) {
            // AZtec writes EDS beside EBSD in one `.h5oina`, or alone (#521): its spectra go to the EDS room, the rest to its own.
            let eds = OxfordEDSOpening.holdsSpectra(url: url)
            switch found {
            case .patterns: return FileInventory(edsSpectrumImage: eds, ebsdPatterns: true)
            case .map: return FileInventory(edsSpectrumImage: eds, orientationMap: true)
            case .refused where eds: return FileInventory(edsSpectrumImage: true)
            case .refused(let refusal): return FileInventory(refusal: refusal.inAppWords.text)
            }
        }
        switch kind {
        case .digitalMicrograph:
            var found = FileInventory(image: true)
            if let objects = try? DM4Experiment.list(path: path) {
                found.edsSpectrumImage = path.lowercased().hasSuffix(".dm4") && SpectrumImageOpener.kind(ofFileAt: path) != .other
                // An EELS object without an axis in eV is one the EELS room refuses in words, so a file with an image to show is not sent there for it.
                let eels = EELSOpening.objects(in: objects), shown = ImageOpening.shownObject(in: objects)
                found.eelsSpectrumImage = shown == nil ? !eels.isEmpty : eels.contains { $0.axes.contains { $0?.units == "eV" } }
                // The Image room takes the file only when it holds an image or an image stack the image reader opens (`shownObject`: a
                // survey or a scan signal, not a thumbnail, a spectrum or a picked spectrum beside a cube). A spectrum image that opened in its room
                // raised "can't open this file" from the image path too, once per file (#553). A file no room takes still goes to the
                // image reader, whose refusal says in words what it holds.
                let roomTakesIt = found.edsSpectrumImage || found.eelsSpectrumImage
                found.image = objects.isEmpty || shown != nil || !roomTakesIt
                found.scan = scan(of: objects)
            }
            return found
        case .tiff, .mrc, .npy: return FileInventory(image: true)
        case .msa:
            // One spectrum: an EELS one (`#SIGNALTYPE ELS`) goes to the EELS room; any other (EDS, or a file the reader refuses, which the EDS room
            // then reports in its words) to the EDS room.
            if (try? MSAReader.read(path: path).signal.signalType) == "EELS" { return FileInventory(eelsSpectrumImage: true) }
            return FileInventory(singleSpectrum: true)
        case .veloxEMD:
            guard let held = VeloxEMDReader.contents(path: path) else { return FileInventory(image: true) }   // the reader says in words what the file lacks
            var found = FileInventory(image: held.images > 0, edsSpectrumImage: held.edsSpectrumImages > 0, eelsSpectrumImage: held.eelsSpectrumImages > 0)
            // Spectra only when there is nothing else to open (the spectra of a spectrum-image file are inside its cube).
            if held.spectra > 0, !found.image, !found.edsSpectrumImage, !found.eelsSpectrumImage { found.singleSpectrum = true }
            if !found.image, !found.edsSpectrumImage, !found.eelsSpectrumImage, !found.singleSpectrum { found.image = true }
            return found
        case .tia:
            // An .emi whose .ser files the sandbox refuses says so (the Open asks for the folder first: `FolderGrants`); an .emi that
            // reads is opened as its series, each a file of its own (`AppState.inventories`). A series of spectra goes to the room
            // its .emi says (`TIASpectra.room`), or asks which; an image or a pattern opens in the image rooms, and its reader words
            // what it refuses.
            if let why = TIAImageReader.unreadableSeriesRefusal(url) { return FileInventory(refusal: why) }
            if TIASpectra.isSpectra(url) {
                switch TIASpectra.room(of: url) {
                case .eds: return FileInventory(edsSpectrumImage: true)
                case .eels: return FileInventory(eelsSpectrumImage: true)
                case nil:
                    var asks = FileInventory()
                    asks.asksForSpectraRoom = true
                    return asks
                }
            }
            if TIAImageReader.holdsSpectraOnly(path: path) {
                return FileInventory(refusal: "\(name) is not read: " + TIAImageReader.Refusal.spectra.reason)
            }
            return FileInventory(image: true)
        case .hyperSpy:
            // Taken above (`HyperSpySpectrumFile.isHyperSpyFile` asks the same sniff); reached only if the file changed in between.
            return FileInventory(refusal: "\(name) is a HyperSpy file \(AppName.display) could not read again: open it once more.")
        case .empad, .merlinMIB:
            return FileInventory(refusal: "\(name) is a 4D dataset: \(AppName.display) opens images, spectra and EBSD patterns; open it in 4DSTEM Studio.")
        case .arina, .blockfile:
            return FileInventory(refusal: "\(name) is a 4D-STEM scan: \(AppName.display) opens images, spectra and EBSD patterns; open it in 4DSTEM Studio.")
        // 4DSTEM Studio does not open these yet (4DSTEM-Studio#581), so nobody is sent there.
        case .tvips:
            return FileInventory(refusal: "\(name) is a TVIPS camera recording: \(AppName.display) opens images, spectra and EBSD patterns.")
        case .hdf5:
            // Any other HDF5 file, 4D-STEM or not (a plain stack of images, #1386): only what is known is said.
            return FileInventory(refusal: "\(name) is an HDF5 file with a layout \(AppName.display) does not know. It opens Velox and HyperSpy files and "
                                 + "EBSD scans from HDF5. If this one holds 4D-STEM data, open it in 4DSTEM Studio.")
        case .unknown, .brukerEDS, .edaxEDS, .jeolEDS:
            // FormatoKit sniffs the SEM-EDS files since 0.24.0; the app takes those above, by extension, with its own readers until
            // they move to the kit's (#853), so one that reaches here has an extension the app does not open: the same refusal.
            // A `.dat` whose `Setting.txt` is there but may not be read (the sandbox granted the file, not its folder) says so.
            if let why = NORDIFOpening.unreadableSettingsRefusal(url) { return FileInventory(refusal: why.inAppWords.text) }
            return FileInventory(refusal: "\(name) is not a format \(AppName.display) opens (or its extension and its first bytes disagree).")
        }
    }

    /// Why an HDF5 file (Velox, HyperSpy, EBSD) does not open although it begins as one: cut off by a copy or an acquisition that stopped, or
    /// held by the program that writes it. Nil for one that opens, and for any other file.
    package static func damagedHDF5Refusal(path: String) -> String? {
        guard HyperSpySpectrumFile.beginsAsHDF5(path: path) else { return nil }
        do {
            _ = try HDF5RootAttributes.read([], from: URL(fileURLWithPath: path), refuseDenseStorage: false)
            return nil
        } catch HDF5FileError.cannotOpen(let detail) {
            return damagedHDF5Words(name: (path as NSString).lastPathComponent, detail: detail)
        } catch {
            return nil
        }
    }

    /// The sentence for what HDF5 says (`detail`, its innermost error) of a file it does not open. It has two answers for a file being written:
    /// the lock another program holds, and the mark a writer of the newer file format sets and takes back on closing, which a crash leaves behind.
    package static func damagedHDF5Words(name: String, detail: String) -> String {
        if detail.contains("already open for write") {
            return "\(name) is still being written, or the program that wrote it stopped before closing it. Open it once that program has closed "
                + "it. After a crash, HDF5's own tool frees the file: h5clear -s."
        }
        if detail.contains("unable to lock") {
            return detail.contains("temporarily unavailable")
                ? "\(name) is still being written by another program. Open it once that has closed it."
                : "\(name) cannot be locked where it lies, and HDF5 opens no file it cannot lock. Copy it to this Mac and open the copy."
        }
        return "\(name) is damaged or not complete: it begins as an HDF5 file and cannot be opened as one. A copy or an acquisition that "
            + "stopped early leaves such a file; copy it again from where it was recorded."
    }

    /// Why the file at `path` cannot be read at all, asked before its format: it is gone (moved, renamed or deleted), or macTEM was not
    /// given it (the sandbox: a path that came neither from the Open panel, a drop, the Finder nor a bookmark). Nil when it opens for
    /// reading, and for any other failure, which the format's own reader then words. One `open(2)`, closed at once.
    package static func accessRefusal(path: String) -> String? {
        let name = (path as NSString).lastPathComponent
        let descriptor = Darwin.open(path, O_RDONLY)
        if descriptor >= 0 { Darwin.close(descriptor); return nil }
        switch errno {
        case ENOENT, ENOTDIR:
            return "\(name) is no longer where it was (moved, renamed or deleted)."
        case EACCES, EPERM:
            return "\(AppName.display) was not given access to \(name): open it with File > Open…, drop it on the window or open it from the Finder."
        default:
            return nil
        }
    }

    /// The scan of a DM4 file's spectrum image (the EDS cube when there is one, as the landing room, else the first EELS cube): GMS writes a spectrum image's dimensions fastest first, [x, y, energy], as FormatoKit's spectrum-image readers take them.
    package static func scan(of objects: [DM4ImageObject]) -> FileInventory.Scan? {
        let cube = objects.first { $0.role == .eds && $0.dimensions.count == 3 } ?? objects.first { $0.role == .eels && $0.dimensions.count == 3 }
        guard let cube, cube.dimensions[0] > 0, cube.dimensions[1] > 0 else { return nil }
        let x = cube.axes.first.flatMap { $0 }
        let calibrated = x.map { $0.scale > 0 && !$0.units.isEmpty } ?? false
        return FileInventory.Scan(width: cube.dimensions[0], height: cube.dimensions[1],
                                  xScale: calibrated ? x?.scale : nil, xUnit: calibrated ? x?.units : nil)
    }

    /// Whether `path` is a single spectrum the EDX room opens (an `.msa` that is not EELS, or a Velox file of spectra).
    package static func isSingleSpectrum(path: String) -> Bool {
        if SEMEDSOpening.isSingleSpectrumFile(path: path) { return true }
        if HyperSpySpectrumFile.isHyperSpyFile(path: path) { return inventory(path: path).singleSpectrum }
        let kind = FormatoLoader.sniff(path: path)
        return (kind == .msa || kind == .veloxEMD) && inventory(path: path).singleSpectrum
    }

    /// The single spectrum in `path` as a 1 x 1 spectrum image on a keV axis. Counts are rounded to whole counts (a spectrum with negative or
    /// non-finite values is refused); the beam energy is the file's when it states one.
    package static func spectrumFile(path: String) throws -> LoadedSpectrumImage {
        let name = (path as NSString).lastPathComponent
        if SEMEDSOpening.isSingleSpectrumFile(path: path) { return try SEMEDSOpening.open(url: URL(fileURLWithPath: path)) }
        if HyperSpySpectrumFile.isHyperSpyFile(path: path) {
            let spectrum = try HyperSpySpectrumFile.read(path: path)
            return try onePixel(name: name, path: path, values: spectrum.counts, offset: spectrum.offset, scale: spectrum.scale, units: spectrum.units,
                                beamEnergyKeV: spectrum.beamEnergyKeV, instrument: spectrum.microscope)
        }
        let signal: FormatoSignal
        switch FormatoLoader.sniff(path: path) {
        case .msa: signal = try MSAReader.read(path: path).signal
        case .veloxEMD:
            guard let first = try VeloxSpectrumSignals(path: path).signals.first(where: { $0.axes.count == 1 }) else {
                throw SpectrumReadError(text: "\(name) holds no single spectrum.")
            }
            signal = first
        default: throw SpectrumReadError(text: "\(name) is not a single spectrum.")
        }
        guard let axis = signal.axes.first else { throw SpectrumReadError(text: "The spectrum has no energy axis.") }
        let beam = signal.metadata["Acquisition_instrument.TEM.beam_energy"]?.value.number
        return try onePixel(name: name, path: path, values: signal.data.doubles(), offset: axis.offset, scale: axis.scale, units: axis.units,
                            beamEnergyKeV: beam.flatMap { $0 > 0 ? $0 : nil }, instrument: nil)
    }

    /// The one spectrum as a 1 x 1 spectrum image: counts rounded to whole counts (negative or non-finite values are refused), the axis in
    /// keV (eV unless the file says keV), the beam energy and instrument when the file states them.
    private static func onePixel(name: String, path: String, values: [Double], offset: Double, scale: Double, units: String,
                                 beamEnergyKeV: Double?, instrument: String?) throws -> LoadedSpectrumImage {
        try countImage(name: name, path: path, values: values, rows: 1, columns: 1, offset: offset, scale: scale, units: units,
                       beamEnergyKeV: beamEnergyKeV, instrument: instrument)
    }

    /// Spectra laid out rows, columns, channels as a spectrum image of whole counts on a keV axis (eV unless `units` says keV): each
    /// value a whole count (a fractional one refused, #1213), a negative or non-finite one refused, the beam energy and instrument when the file states them. A single spectrum
    /// is 1 x 1; a TIA series is its scan (`TIASpectra`).
    package static func countImage(name: String, path: String, values: [Double], rows: Int, columns: Int, offset: Double, scale: Double,
                                   units: String, beamEnergyKeV: Double?, instrument: String?) throws -> LoadedSpectrumImage {
        guard rows > 0, columns > 0, !values.isEmpty, values.count % (rows * columns) == 0 else {
            throw SpectrumReadError(text: "The spectra do not fill a scan of \(columns) x \(rows) positions.")
        }
        guard values.allSatisfy({ $0.isFinite && $0 >= 0 }) else {
            throw SpectrumReadError(text: "The spectrum holds negative or non-finite values: it is not a count spectrum.")
        }
        let channels = values.count / (rows * columns)
        let toKeV = units.lowercased() == "kev" ? 1.0 : 0.001
        let energyAxis = EnergyAxis(offset: offset * toKeV, scale: scale * toKeV, size: channels)
        guard energyAxis.scale > 0 else { throw SpectrumReadError(text: "The spectrum's channel width is not positive.") }
        var meta = SpectrumImageMetadata(fileName: name, filePath: path, scanWidth: columns, scanHeight: rows, channelCount: channels,
                                         energyOffsetEV: offset * toKeV * 1000, energyDispersionEV: scale * toKeV * 1000)
        meta.beamEnergyKeV = beamEnergyKeV
        meta.instrument = instrument
        guard let counts = wholeCounts(values) else { throw SpectrumReadError(text: "The spectrum " + fractionalValues) }
        return LoadedSpectrumImage(image: DenseSpectrumImage(ny: rows, nx: columns, channels: channels, counts: counts), metadata: meta,
                                   energyAxis: energyAxis)
    }

    /// Why a spectrum of fractional values is refused (#1213): a normalised, averaged or live-time-scaled spectrum is not counts, and
    /// rounding it (0.3 to 0) would change its totals and its Poisson statistics without a word.
    package static let fractionalValues = "holds fractional values: it is not a count spectrum (normalised, averaged or scaled), and the EDS room works on whole counts."

    /// `values` as whole counts; nil when one is not a whole number (to a millionth of itself, a float's own error).
    package static func wholeCounts(_ values: [Double]) -> [UInt32]? {
        var counts = [UInt32](repeating: 0, count: values.count)
        for (i, value) in values.enumerated() {
            let whole = value.rounded()
            guard abs(value - whole) <= 1e-6 * max(1, abs(value)) else { return nil }
            counts[i] = UInt32(min(max(whole, 0), Double(UInt32.max)))
        }
        return counts
    }
}
