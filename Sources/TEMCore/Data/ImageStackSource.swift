// A TIFF series read on demand: a multi-page TIFF (or an ImageJ stack) opens as one frame at a time. FormatoKit's `TIFFSignals` lists the
// series; its lazy array reads the rows of ONE page with `pread`, so showing frame N touches that page and no other (a memory-peak test
// pins it). A Velox image of several frames (`openVelox`, #1202) is the same: one HDF5 hyperslab a frame. The file's sandbox scope is
// held for the source's life (`ScopeHold`), because frames are read long after the open that granted it. The kit does the reading and the calibration; this file is the seam to `CalibratedImage`.
import Foundation
import Synchronization
import FormatoCore
import FormatoEMD
import FormatoTIFF
import ImagoCore
import TEMBase

/// A security scope held until it is released (or the holder goes): `start` once at the open, `stop` once at the release. Injected so a
/// test can count both.
package final class ScopeHold: Sendable {
    package let url: URL
    private let stopAccess: @Sendable (URL) -> Void
    private let state: Mutex<Bool>   // true while held

    package init(url: URL, start: @Sendable (URL) -> Bool = { $0.startAccessingSecurityScopedResource() },
                 stop: @escaping @Sendable (URL) -> Void = { $0.stopAccessingSecurityScopedResource() }) {
        self.url = url
        self.stopAccess = stop
        self.state = Mutex(start(url))
    }

    /// Whether the scope is held now.
    package var isHeld: Bool { state.withLock { $0 } }

    /// Stops the access once; a second call does nothing.
    package func release() {
        let wasHeld = state.withLock { held -> Bool in let was = held; held = false; return was }
        if wasHeld { stopAccess(url) }
    }

    deinit { release() }
}

package nonisolated final class ImageStackSource: Sendable {
    package let path: String
    package let fileName: String
    package let frameCount: Int
    package let width: Int
    package let height: Int
    package let x: AxisCalibration?
    package let y: AxisCalibration?
    /// What the file records about the acquisition of a Velox stack, shown with every frame; empty for a TIFF series.
    package let acquisition: AcquisitionMetadata
    /// Whether the frames' `source` names the stack in the file (a Velox image's group), so the marks belong to that object.
    private let namesObject: Bool
    private let readFrame: @Sendable (Int) throws -> CalibratedImage
    private let hold: ScopeHold?
    private let reads = Atomic<Int>(0)

    private init(path: String, frameCount: Int, width: Int, height: Int, x: AxisCalibration?, y: AxisCalibration?,
                 acquisition: AcquisitionMetadata = AcquisitionMetadata(), namesObject: Bool = false, hold: ScopeHold?,
                 readFrame: @escaping @Sendable (Int) throws -> CalibratedImage) {
        self.path = path; self.fileName = formatoDisplayFileName(path)
        self.acquisition = acquisition; self.namesObject = namesObject; self.readFrame = readFrame
        self.frameCount = frameCount; self.width = width; self.height = height; self.x = x; self.y = y; self.hold = hold
    }

    package var url: URL { URL(fileURLWithPath: path) }
    /// How many frames have been read since the open: a test asserts one frame shown is one frame read.
    package var framesRead: Int { reads.load(ordering: .relaxed) }
    package var holdsScope: Bool { hold?.isHeld ?? false }

    /// Lets go of the file's sandbox scope (the item closed). Frames read after this may be refused by the sandbox.
    package func release() { hold?.release() }

    /// The stack in the file at `path`: the first series when it is grey frames of one size (axes of three dimensions, more than one
    /// frame); nil for a single image, a colour series or anything else the single-image reader should answer for, a page layout or
    /// series the kit refuses among them (a compression it does not read): the single-image reader then refuses the file in a sentence
    /// that names it (#531), where the kit's own error would carry neither the name nor plain words.
    ///
    /// A file with the tags of a maker whose own reading FormatoKit does not port (Zeiss SEM, TVIPS, Olympus SIS, JEOL, Hamamatsu) is read as any
    /// TIFF; the kit's default refuses it. (An Olympus SIS file that begins with a JPEG thumbnail stays refused, for its layout.) The SEM record gives
    /// a Zeiss file its pixel size, stack or single image (`SEMImageMetadata.calibrated`).
    package static func open(path: String, hold: ScopeHold? = nil) throws -> ImageStackSource? {
        let signals: TIFFSignals
        do { signals = try TIFFSignals(path: path, options: TIFFReadOptions(vendorBranches: .readAsGeneric)) } catch is TIFFError { return nil }
        guard let series = signals.series.first, series.shape.count == 3, series.shape[0] > 1, series.dataType.components == 1 else { return nil }
        let signal = try signals.signal(series: 0)
        guard signal.axes.count == 3 else { return nil }
        func calibration(_ a: FormatoAxis) -> AxisCalibration? {
            guard a.scale.isFinite, a.scale > 0, !a.units.isEmpty else { return nil }
            return AxisCalibration(offset: a.offset, scale: a.scale, unit: a.units)
        }
        let frameCount = series.shape[0], width = series.shape[2], height = series.shape[1]
        let x = calibration(signal.axes[2]), y = calibration(signal.axes[1])
        let fileName = formatoDisplayFileName(path)
        return ImageStackSource(path: path, frameCount: frameCount, width: width, height: height, x: x, y: y, hold: hold) { index in
            let slab = try signal.array.read(start: [index, 0, 0], count: [1, height, width])
            return CalibratedImage(width: width, height: height, stored: StoredPixels(slab), x: x, y: y, fileName: fileName,
                                   source: "frame \(index + 1) of \(frameCount)", voltage: nil, notes: ["frame \(index + 1) of \(frameCount)"])
        }
    }

    /// The frames of a Velox file's image `image` (`VeloxImagePart.id`; nil for the one the file opens on): nil when it is one frame, or
    /// for a file or an image the single-image reader answers for or refuses in words.
    package static func openVelox(path: String, image: String? = nil, hold: ScopeHold? = nil) -> ImageStackSource? {
        guard let opened = VeloxImageReader.opened(path: path, image: image), opened.info.frameCount > 1 else { return nil }
        let entry = opened.info
        let axes = VeloxImageSelection.axes(of: entry)
        let fileName = formatoDisplayFileName(path)
        return ImageStackSource(path: path, frameCount: entry.frameCount, width: entry.width, height: entry.height,
                                x: axes.x.map { AxisCalibration($0) }, y: axes.y.map { AxisCalibration($0) },
                                acquisition: AcquisitionMetadata.velox(entry), namesObject: true, hold: hold) { index in
            do { return try VeloxImageReader.read(opened, frame: index, path: path) } catch let refusal as VeloxImageReader.Refusal {
                throw ImageOpening.Refusal.velox(file: fileName, refusal)
            }
        }
    }

    /// The identity of the stack whose first frame is `image`: the stack as the object (`SessionSourceIdentity.ofStack`), or for a
    /// Velox stack the object its frames name, the one a session file saved when only frame 1 opened already records.
    package func identity(firstFrame image: CalibratedImage, fileByteSize: Int64) -> SessionSourceIdentity {
        namesObject ? SessionSourceIdentity.of(image, fileByteSize: fileByteSize)
            : SessionSourceIdentity.ofStack(firstFrame: image, frameCount: frameCount, fileByteSize: fileByteSize)
    }

    /// Frame `index` as macTEM's image: that page's rows only, at the bit depth the file stores them (#566, #620): a 16-bit
    /// frame holds two bytes a pixel, with no Float64 or Float32 copy on the way.
    package func frame(_ index: Int) throws -> CalibratedImage {
        guard index >= 0, index < frameCount else { throw FormatoReadError.unsupported("The stack has \(frameCount) frames; there is no frame \(index + 1).") }
        let image = try readFrame(index)
        reads.add(1, ordering: .relaxed)
        return image
    }
}
