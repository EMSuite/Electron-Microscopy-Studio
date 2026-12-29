// An image stack read on demand: a multi-page TIFF (or an ImageJ stack), a DigitalMicrograph image stack (#536) and a NumPy array of images open as one frame at a
// time (`ImageFrames`, TEMImages, which the iPad app shares). The kit reads the bytes of ONE frame, so showing frame N touches that frame
// and no other (a memory-peak test pins it); only of a NumPy array whose frames are not in one piece it passes over the whole file. A Velox image of several frames (`openVelox`, #1202) and a HyperSpy image series (`openHyperSpy`, #1529) are the same: one HDF5 hyperslab a frame. The file's sandbox scope is
// held for the source's life (`ScopeHold`), because frames are read long after the open that granted it. The kit does the reading and the calibration; this file is the seam to `CalibratedImage`.
import Foundation
import Synchronization
import FormatoCore
import FormatoEMD
import ImagoCore
import TEMBase
import TEMImages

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
    /// What the file records about the acquisition of a Velox or DigitalMicrograph stack, shown with every frame; empty for a TIFF series.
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

    /// The stack the file at `path` opens on, a TIFF series, a DigitalMicrograph image stack or a NumPy array of images (`ImageFrames`); nil for a single image and for
    /// anything else the single-image reader answers for or refuses in words.
    package static func open(path: String, hold: ScopeHold? = nil) throws -> ImageStackSource? {
        let opened: ImageFrames?
        do { opened = try ImageFrames.open(path: path) } catch let refusal as DMImageReader.StackNotRead {
            throw ImageOpening.Refusal.dmStack(file: formatoDisplayFileName(path), refusal)
        }
        return opened.map { frames in
            ImageStackSource(path: path, frameCount: frames.frameCount, width: frames.width, height: frames.height, x: frames.x, y: frames.y,
                             acquisition: frames.acquisition, hold: hold) { index in
                do { return try frames.frame(index) } catch let refusal as NPYImageReader.Refusal {   // the file changed since the open
                    throw ImageOpening.Refusal.npy(file: formatoDisplayFileName(path), refusal)
                }
            }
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

    /// The images of the series the HyperSpy file at `path` opens on; nil when that is one image, for a file of another kind and for one the
    /// single-image reader refuses in words.
    package static func openHyperSpy(path: String, hold: ScopeHold? = nil) -> ImageStackSource? {
        guard HyperSpySpectrumFile.isHyperSpyFile(path: path), let images = try? HyperSpyOpening.images(path: path), images.count > 1 else { return nil }
        return ImageStackSource(path: path, frameCount: images.count, width: images.width, height: images.height, x: images.x, y: images.y, hold: hold,
                                readFrame: images.image)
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
