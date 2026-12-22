//
//  VeloxImageReader.swift
//  Role: open a Thermo Fisher Velox `.emd` as macTEM's `CalibratedImage` — one frame of one image stack — through
//        SpectroKit's Velox reader (`VeloxEMDReader`, SpectroCore 0.1.0, its public API only: one Velox parser for both
//        apps). The parity against RosettaSciIO 049e7d70 and h5py is the kits'.
//
//  OBJECT RULE AND AXES are FormatoKit's `VeloxImageSelection` (FormatoEMD, the first consumer's named option beside
//  `VeloxImageSignals`, pinned in the kit to this app's source) and `VeloxImageInfo.resolvedDetector` / `.detectorType`;
//  this file keeps the frame read, the refusal wording, the "frame 1 of N" note, `describe`, and the build of the
//  `CalibratedImage` (the kit has no image type for Velox). The rule, as registered (inert on every gated file): a candidate is an entry of
//  `images()` whose `BinaryResult.DetectorIndex` resolves in the file's detector table — to the entry the image's own
//  `BinaryResult.Detector` names when the indexed one is another (`resolvedDetector`) — to a detector whose type is
//  not "AnalyticalDetector" (an EDX map), and whose stored type a
//  float read can take (not Velox's compound FFT and DPC images). The first candidate whose detector is named "HAADF"
//  opens, else the first in the file's key order; with none the file is refused, naming what it holds. Measured before
//  code: this separates all 27 public image stacks and the owner's three Ceta files (a name test would open the
//  `UltraX` and `Zebra` EDX maps of `example_velox_EELS_EDS`, which carry no DetectorIndex).
//
//  EVERY DETECTOR (#1202): a file with several candidates opens each as an image of its own, named by its detector (`images(path:)`, one
//  `VeloxImagePart` each, the image above first, the others in the file's key order). What is not a candidate is named in words
//  (`VeloxImages.notRead`): an FFT is half a transform, which the FFT room computes whole; an EDS map is the EDS room's.
//
//  A DPC IMAGE is stored as complex numbers, its two components the real and the imaginary part (RosettaSciIO reads complex64). It
//  opens as two images, one a part, each the stored float32 values (`Entry`); whatever its detector, and never before a plain image.
//
//  THE FRAME: frame 0 of the stack, never a sum: an unaligned sum smears (the measured residual shift reaches (2, −5) px over 212
//  frames). A stack says "frame 1 of N" in `notes`; the app reads its other frames one at a time (`ImageStackSource.openVelox`).
//
//  CALIBRATION, as stored: x from `PixelSize.width` in `PixelUnitX`, y from `PixelSize.height` in `PixelUnitY`, the
//  unit strings unnormalised ("m"; the display shows metres as nm); origin = −Offset/PixelSize per axis (no Offset: 0);
//  an absent, non-finite or non-positive size leaves that axis uncalibrated (nil); the voltage is the stored
//  acceleration voltage. DEVIATION: the y unit comes from `PixelUnitY` only; RosettaSciIO 049e7d70 uses `PixelUnitX` for
//  both (inert on the 40 files compared, where the two agree). A y axis whose file names no y unit is uncalibrated.
//  The kit reads every stored integer and float type as Float32: int32, uint32, the 64-bit types and float64 are
//  rounded, and `notes` says so; uint8 and uint16 are kept at their stored depth (`stored(_:as:)`, #566).
//

import ImagoCore
import Foundation
import FormatoCore
import FormatoEMD
import TEMBase

/// One image of a Velox file that holds several: the entry it is read from and the name it is shown by.
package nonisolated struct VeloxImagePart: Sendable, Equatable {
    /// The entry's group under `Data/Image`; "/real" or "/imaginary" after it for one part of a DPC image.
    package let id: String
    /// The detector's name ("DF4"), each name once in a file: a second image of one detector takes the title RosettaSciIO gives it
    /// ("iDPC"), or a number ("DF4 2").
    package let name: String
    /// The image the file opens on (`VeloxImageSelection.choose`), the only one shown before the others opened too.
    package let isMain: Bool

    package init(id: String, name: String, isMain: Bool) {
        self.id = id; self.name = name; self.isMain = isMain
    }

    /// The name as part of a file name: "/" and ":" cannot stand in one.
    var fileToken: String { String(name.map { character -> Character in "/:\0".contains(character) ? "-" : character }) }

    /// The URL this image's session file is named and granted by: the file's own for the image it opens on, so a session file saved
    /// before still belongs to it ("scan.emd.mactem.h5"), and the file's with the detector's name for any other
    /// ("scan.emd.DF4.mactem.h5"). No file is read or written at the URL itself.
    package func sessionSource(of url: URL) -> URL {
        isMain ? url : url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent + "." + fileToken, isDirectory: false)
    }
}

/// What a Velox file opens in the Image room beyond one image.
package nonisolated struct VeloxImages: Sendable, Equatable {
    /// The images, the one the file opens on first; empty when the file holds fewer than two.
    package var parts: [VeloxImagePart]
    /// The images left out, by name and why, as a sentence; nil when every image opens.
    package var notRead: String?

    package init(parts: [VeloxImagePart] = [], notRead: String? = nil) {
        self.parts = parts; self.notRead = notRead
    }

    /// One entry an Open Files row: each part, or nil once for a file of one image.
    package var rows: [VeloxImagePart?] {
        if parts.isEmpty { return [nil] }
        return parts
    }
}

package nonisolated enum VeloxImageReader {
    package enum Refusal: Error, Equatable {
        /// The file is HDF5 but not Velox (`.emd` is also Berkeley EMD), or not HDF5 at all.
        case notVelox(String)
        /// The bundled HDF5 library could not be loaded.
        case library(String)
        /// No entry the object rule opens; what the file holds instead.
        case noImage(String)
        /// SpectroKit refused the read (a damaged file, more pixels than it accepts).
        case unreadable(String)

        package var reason: String {
            switch self {
            case .notVelox(let what): what.isEmpty ? "it is not a Velox EMD file." : "it is not a Velox EMD file (\(what))."
            case .library(let detail): "the bundled HDF5 library could not be loaded (\(detail))."
            case .noImage(let holds): "it holds no image \(AppName.display) opens (\(holds))."
            case .unreadable(let detail): "it could not be read (\(detail))."
            }
        }
    }

    /// One image to open: an entry of the file, or one part of an entry that is a DPC image.
    struct Entry {
        let info: VeloxImageInfo
        let part: VeloxComplexPart?

        /// `VeloxImagePart.id`. A group's name holds no "/", so the two parts cannot be another entry's name.
        var id: String { partName.map { "\(info.id)/\($0)" } ?? info.id }

        var partName: String? {
            switch part {
            case .real?: "real"
            case .imaginary?: "imaginary"
            case nil: nil
            }
        }
    }

    /// Reads frame `frame` of the entry `image` names (`VeloxImagePart.id`), or of the one the object rule picks, synchronously (one
    /// HDF5 hyperslab: a frame, never the stack). The app calls it through `ImageOpening.openNow`, off the main actor.
    package static func read(path: String, image: String? = nil, frame: Int = 0) throws -> CalibratedImage {
        let entries = try listing(VeloxEMDReader(path: path))
        guard let entry = pick(image, in: entries) else { throw Refusal.noImage(describe(entries)) }
        return try read(entry, frame: frame, path: path)
    }

    /// Reads frame `frame` of `entry`, an image the file at `path` lists.
    static func read(_ entry: Entry, frame: Int, path: String) throws -> CalibratedImage {
        let pixels: [Float]
        do {
            let reader = VeloxEMDReader(path: path)
            if let part = entry.part {
                guard let values = try reader.readStoredImageFrame(id: entry.info.id, frame: frame).part(part) else {
                    throw Refusal.unreadable("the image is no longer stored as complex numbers")
                }
                pixels = values.floats()
            } else {
                pixels = try reader.readImageFrame(id: entry.info.id, frame: frame)
            }
        } catch let refusal as Refusal {
            throw refusal
        } catch let error as VeloxEMDError {
            throw refusal(error)
        } catch let cancelled as FormatoCancelled {
            throw cancelled
        } catch {
            throw Refusal.unreadable(error.localizedDescription)
        }
        return image(entry, pixels: pixels, frame: frame, fileName: formatoDisplayFileName(path))
    }

    /// The entry `read` opens, or nil (the open refuses the file). The metadata read calls it too, so the
    /// acquisition described is the image shown (`AcquisitionMetadata.read(path:)`).
    package static func openedEntry(path: String, image: String? = nil) -> VeloxImageInfo? { opened(path: path, image: image)?.info }

    /// As `openedEntry`, with the part of a DPC image that `image` names.
    static func opened(path: String, image: String?) -> Entry? {
        guard let entries = try? listing(VeloxEMDReader(path: path)) else { return nil }
        return pick(image, in: entries)
    }

    /// The candidate named `image`, or the object rule's choice without a name.
    private static func pick(_ image: String?, in entries: [VeloxImageInfo]) -> Entry? {
        let opening = candidates(in: entries)
        if let image { return opening.first { $0.id == image } }
        // A file of nothing but a DPC image opens on its first part.
        return VeloxImageSelection.choose(entries).map { Entry(info: $0, part: nil) } ?? opening.first
    }

    /// Every image of the file the Image room opens, in the file's key order: the kit's candidates, and a DPC image as its two parts.
    private static func candidates(in entries: [VeloxImageInfo]) -> [Entry] {
        entries.flatMap { info -> [Entry] in
            if info.complexKind == .dpc { return [Entry(info: info, part: .real), Entry(info: info, part: .imaginary)] }
            return VeloxImageSelection.isCandidate(info) ? [Entry(info: info, part: nil)] : []
        }
    }

    /// The images the file at `path` opens and the ones it leaves out, from its metadata; no pixel is read. Empty for a file the
    /// reader refuses (the open then words why).
    package static func images(path: String) -> VeloxImages {
        guard let entries = try? listing(VeloxEMDReader(path: path)), let main = pick(nil, in: entries) else { return VeloxImages() }
        let opened = [main] + candidates(in: entries).filter { $0.id != main.id }
        let left = entries.filter { info in !opened.contains { $0.info.id == info.id } }
        let plain = opened.filter { $0.part == nil }.map(\.info)
        // RosettaSciIO's titles tell two images of one detector apart (an iDPC and a DPC image, two segments); a file its title rule
        // refuses goes without.
        var titles: VeloxImageSignals?
        if !left.isEmpty || plain.count < opened.count || Set(plain.map(\.detectorName)).count < plain.count {
            titles = try? VeloxImageSignals(path: path)
        }
        func title(_ entry: VeloxImageInfo) -> String? {
            guard let text = titles?.title(of: entry), !text.isEmpty, text != unrecognisedTitle else { return nil }
            return text
        }
        // Only a computed image (DPC, FFT) needs its title: a map without an operation takes the title of the image before it there.
        func leftOutName(_ entry: VeloxImageInfo) -> String {
            entry.elementType == nil ? title(entry) ?? entry.detectorName : entry.detectorName
        }
        var parts: [VeloxImagePart] = []
        if opened.count > 1 {
            var used = Set<String>()   // lower case, as the file system compares the session files' names
            for entry in opened {
                let detector = entry.info.detectorName
                let shared = entry.id != main.id && plain.contains { $0.id != entry.info.id && $0.detectorName == detector }
                var base = detector.isEmpty || shared || entry.part != nil ? title(entry.info) ?? detector : detector
                if base.isEmpty { base = "Image" }
                if let part = entry.partName { base += " \(part) part" }
                var part = VeloxImagePart(id: entry.id, name: base, isMain: entry.id == main.id)
                var number = 2
                while !used.insert(part.fileToken.lowercased()).inserted {
                    part = VeloxImagePart(id: entry.id, name: "\(base) \(number)", isMain: false)
                    number += 1
                }
                parts.append(part)
            }
        }
        return VeloxImages(parts: parts, notRead: notRead(left.map { (name: leftOutName($0), why: whyLeftOut($0)) }))
    }

    /// RosettaSciIO's title for an image no operation of the file names: no name to show.
    private static let unrecognisedTitle = "Unrecognized_image_signal"

    /// Why an entry the object rule skips is not opened as an image.
    private static func whyLeftOut(_ entry: VeloxImageInfo) -> String {
        if entry.complexKind != nil { return "stored as complex numbers, half an FFT; the FFT room computes it from the image" }
        if entry.elementType == nil { return "stored as a compound of numbers no reader names" }
        let table = entry.metadata.detectors
        let detector = entry.resolvedDetector ?? table.first { $0.name == entry.detectorName }
        return detector?.type == VeloxImageSelection.analyticalDetectorType ? "EDS map" : "its detector is not in the file's table"
    }

    /// "Not opened as images: DPC (stored as complex numbers, …); SuperXG1, SuperXG2 (EDS map)." Names of one reason together, each
    /// once, in the file's order; nil for none.
    static func notRead(_ left: [(name: String, why: String)]) -> String? {
        var reasons: [String] = []
        var names: [String: [String]] = [:]
        for entry in left {
            if names[entry.why] == nil { reasons.append(entry.why) }
            let name = entry.name.isEmpty ? "an unnamed image" : entry.name
            if names[entry.why]?.contains(name) != true { names[entry.why, default: []].append(name) }
        }
        guard !reasons.isEmpty else { return nil }
        return "Not opened as images: " + reasons.map { "\((names[$0] ?? []).joined(separator: ", ")) (\($0))" }.joined(separator: "; ") + "."
    }

    /// `pixels`, read as Float32, at the bit depth the file stores them where the app holds that depth (#566): every uint8 and uint16
    /// value is exact in Float32, so nothing is rounded on the way. Float32 for every other type, and for a value outside the
    /// type (the file changed since it was listed).
    static func stored(_ pixels: [Float], as type: VeloxImageElementType?) -> StoredPixels {
        func narrowed<T: FixedWidthInteger>(_: T.Type) -> [T]? {
            var values = [T](repeating: 0, count: pixels.count)
            for i in pixels.indices {
                guard let value = T(exactly: pixels[i]) else { return nil }
                values[i] = value
            }
            return values
        }
        switch type {
        case .uint8?: return narrowed(UInt8.self).map { StoredPixels.uint8($0) } ?? .float32(pixels)
        case .uint16?: return narrowed(UInt16.self).map { StoredPixels.uint16($0) } ?? .float32(pixels)
        default: return .float32(pixels)
        }
    }

    /// The image of frame `frame` of `entry`, with its calibration, as stored.
    static func image(_ opened: Entry, pixels: [Float], frame: Int, fileName: String) -> CalibratedImage {
        let entry = opened.info
        let m = entry.metadata
        let axes = VeloxImageSelection.axes(of: entry)
        let x = axes.x.map(AxisCalibration.init), y = axes.y.map(AxisCalibration.init)
        var notes: [String] = []
        if entry.frameCount > 1 { notes.append("frame \(frame + 1) of \(entry.frameCount)") }
        if let type = entry.elementType, roundedToFloat32.contains(type) {
            notes.append("stored as \(type.rawValue), rounded to Float32")
        }
        if let part = opened.partName { notes.append("the \(part) part of the complex DPC image: one of its two components") }
        let name = entry.detectorName.isEmpty ? "" : " · \(entry.detectorName)"
        return CalibratedImage(width: entry.width, height: entry.height, stored: stored(pixels, as: entry.elementType), x: x, y: y,
                               fileName: fileName, source: "Data/Image/\(opened.id)\(name)",
                               voltage: m.accelerationVoltageVolts, notes: notes)
    }

    /// The stored types SpectroKit cannot hold exactly in a Float32.
    static let roundedToFloat32: Set<VeloxImageElementType> = [.int32, .uint32, .int64, .uint64, .float64]

    /// "2 × EDX map (SuperXG21, SuperXG22); compound FFT 128 × 128" — what a refused file holds, for the message.
    static func describe(_ entries: [VeloxImageInfo]) -> String {
        guard !entries.isEmpty else { return "no image stacks" }
        return entries.map { e in
            let name = e.detectorName.isEmpty ? "unnamed" : e.detectorName
            let dims = "\(e.width) × \(e.height)" + (e.frameCount > 1 ? " × \(e.frameCount)" : "")
            if e.elementType == nil { return "\(name) \(dims), a compound type" }
            if let index = e.metadata.binaryResultDetectorIndex,
               e.metadata.detectors.first(where: { $0.index == index })?.type == VeloxImageSelection.analyticalDetectorType {
                return "\(name) \(dims), an EDS map"
            }
            if e.metadata.binaryResultDetectorIndex == nil { return "\(name) \(dims), no detector index" }
            return "\(name) \(dims), detector not in the file's table"
        }.joined(separator: "; ")
    }

    private static func listing(_ reader: VeloxEMDReader) throws -> [VeloxImageInfo] {
        do {
            return try reader.images()
        } catch let error as VeloxEMDError {
            throw refusal(error)
        } catch let cancelled as FormatoCancelled {
            throw cancelled
        } catch {
            // A damaged `Metadata` column: FormatoKit's JSON parse throws a Foundation error (the test fixture
            // velox-bad-metadata.emd), which must reach the user as a named refusal, not a raw Cocoa error.
            throw Refusal.unreadable(error.localizedDescription)
        }
    }

    private static func refusal(_ error: VeloxEMDError) -> Refusal {
        let detail = error.errorDescription ?? "\(error)"
        switch error {
        case .libraryUnavailable: return .library(detail)
        // SpectroKit's own sentence already says "… is not a Velox EMD file": no detail to repeat.
        case .notVeloxFile, .notVelox: return .notVelox("")
        case .cannotOpen: return .notVelox(detail)
        default: return .unreadable(detail)
        }
    }
}
