//
//  ImageFile.swift
//  Role: the image files read without HDF5, opened as the Image room measures them: DM3/DM4, TIFF, MRC, TIA (.ser/.emi), NumPy arrays (.npy), BMP and pictures. The
//        microscope's own record is applied (a Zeiss or Tescan pixel size the TIFF reader left out) and the databar parted from the scan, so
//        that every number is of the scan. The iPad app's open. The Mac app's `AppState.decode` takes the same two steps after its own
//        routing, which also knows HDF5; ImageFileTests holds the two together. An image stack opens on its first frame (`ImageFrames`),
//        which says that it is one of several: the Mac app steps through them, the iPad app does not yet.
//

import Foundation
import FormatoTIFF
import TEMBase

package nonisolated enum ImageFile {
    /// The extensions `open` reads, lower case.
    package static let extensions = ["dm3", "dm4", "tif", "tiff", "mrc"] + TIAImageReader.extensions + NPYImageReader.extensions
        + PictureImageReader.extensions + BMPImageReader.extensions

    /// What the first frame of a stack says, as long as the iPad app has no way to the others.
    package static let firstFrameNote = "the other frames are not shown on iPad yet"

    /// A file whose extension is none of `extensions`.
    package struct NotRead: Error, Equatable {
        package let file: String
    }

    /// The scan, and the databar cut off it when the picture has one (`ImageDatabar.whole(with:)` puts it back). Synchronous: call it off
    /// the main actor. A reader's refusal is thrown as it is.
    package static func open(path: String) throws -> (scan: CalibratedImage, databar: ImageDatabar?) {
        let record = SEMImageMetadata.read(path: path)
        // A stack's frames keep their databar, as on the Mac.
        if let stack = try ImageFrames.open(path: path) {
            let frame = try stack.frame(0)
            let first = CalibratedImage(width: frame.width, height: frame.height, stored: frame.stored, x: frame.x, y: frame.y,
                                        fileName: frame.fileName, source: frame.source, voltage: frame.voltage,
                                        notes: frame.notes + [firstFrameNote])
            return (record?.calibrated(first) ?? first, nil)
        }
        let opened = try read(path: path)
        let whole = record?.calibrated(opened) ?? opened
        guard let cut = ImageDatabar.cut(from: whole, sem: record) else { return (whole, nil) }
        return cut
    }

    private static func read(path: String) throws -> CalibratedImage {
        let ext = (path as NSString).pathExtension.lowercased()
        if ext == "tif" || ext == "tiff" { return try TIFFImageReader.read(path: path) }
        if ext == "mrc" { return try MRCImageReader.read(path: path) }
        if ext == "dm3" || ext == "dm4" { return try DMImageReader.read(path: path) }
        if TIAImageReader.extensions.contains(ext) { return try TIAImageReader.read(path: path) }
        if NPYImageReader.extensions.contains(ext) { return try NPYImageReader.read(path: path) }
        if BMPImageReader.extensions.contains(ext) { return try BMPImageReader.read(path: path) }
        if PictureImageReader.extensions.contains(ext) { return try PictureImageReader.read(path: path) }
        throw NotRead(file: (path as NSString).lastPathComponent)
    }

    /// Why a file did not open, as one sentence: the reader's own reason where it states one.
    package static func words(_ error: any Error, file: String) -> String {
        let reason: String? = switch error {
        case let refusal as TIFFImageReader.Refusal: refusal.reason
        case let refusal as MRCImageReader.Refusal: refusal.reason
        case let refusal as TIAImageReader.Refusal: refusal.reason
        case let refusal as NPYImageReader.Refusal: refusal.reason
        case let refusal as PictureImageReader.Refusal: refusal.reason
        case let refusal as BMPImage.Refusal: refusal.reason
        case let stack as DMImageReader.StackNotRead: stack.reason
        case let none as DMImageReader.NoImage: "it holds no image, but \(none.objects)."
        case is NotRead: "this kind of file is not read on iPad yet."
        default: nil
        }
        guard let reason else { return "\(file) could not be opened. \(ErrorDetail.text(error))" }
        return "\(file) could not be opened: \(reason)"
    }
}
