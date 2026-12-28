//
//  ImageFile.swift
//  Role: the image files read without HDF5, opened as the Image room measures them: DM3/DM4, TIFF, MRC, TIA (.ser/.emi) and pictures. The
//        microscope's own record is applied (a Zeiss or Tescan pixel size the TIFF reader left out) and the databar parted from the scan, so
//        that every number is of the scan. The iPad app's open. The Mac app's `AppState.decode` takes the same two steps after its own
//        routing, which also knows stacks and HDF5; ImageFileTests holds the two together.
//

import Foundation
import TEMBase

package nonisolated enum ImageFile {
    /// The extensions `open` reads, lower case.
    package static let extensions = ["dm3", "dm4", "tif", "tiff", "mrc"] + TIAImageReader.extensions + PictureImageReader.extensions

    /// A file whose extension is none of `extensions`.
    package struct NotRead: Error, Equatable {
        package let file: String
    }

    /// The scan, and the databar cut off it when the picture has one (`ImageDatabar.whole(with:)` puts it back). Synchronous: call it off
    /// the main actor. A reader's refusal is thrown as it is.
    package static func open(path: String) throws -> (scan: CalibratedImage, databar: ImageDatabar?) {
        let opened = try read(path: path)
        let record = SEMImageMetadata.read(path: path)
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
        if PictureImageReader.extensions.contains(ext) { return try PictureImageReader.read(path: path) }
        throw NotRead(file: (path as NSString).lastPathComponent)
    }

    /// Why a file did not open, as one sentence: the reader's own reason where it states one.
    package static func words(_ error: any Error, file: String) -> String {
        let reason: String? = switch error {
        // The reader's sentence is the Mac's, where a stack of grey frames has opened before it is asked.
        case TIFFImageReader.Refusal.multiPage: "it holds more than one page, and image stacks are not read on iPad yet."
        case let refusal as TIFFImageReader.Refusal: refusal.reason
        case let refusal as MRCImageReader.Refusal: refusal.reason
        case let refusal as TIAImageReader.Refusal: refusal.reason
        case let refusal as PictureImageReader.Refusal: refusal.reason
        case let none as DMImageReader.NoImage: "it holds no image, but \(none.objects)."
        case is NotRead: "this kind of file is not read on iPad yet."
        default: nil
        }
        guard let reason else { return "\(file) could not be opened. \(ErrorDetail.text(error))" }
        return "\(file) could not be opened: \(reason)"
    }
}
