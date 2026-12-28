//
//  PadImageFiles.swift
//  Role: the image files the iPad app reads with the Mac app's own readers (`TEMImages`, #1302): DM3/DM4, TIFF, MRC, TIA (.ser/.emi)
//        and pictures, each as the `CalibratedImage` the Mac app's Image room opens, with the scale the file states. The formats
//        that need HDF5 (Velox .emd, HyperSpy) follow when FormatoKit's HDF5 builds for iPadOS.
//

import Foundation
import TEMBase
import TEMImages
import UniformTypeIdentifiers

nonisolated enum PadImageFiles {
    /// The extensions `open` reads, lower case.
    static let extensions = ["dm3", "dm4", "tif", "tiff", "mrc"] + TIAImageReader.extensions + PictureImageReader.extensions

    /// What the Files picker offers: every type `extensions` names, declared or not.
    static let contentTypes = extensions.compactMap { UTType(filenameExtension: $0) }

    /// A file whose extension is none of `extensions`.
    struct NotRead: Error, Equatable {
        let file: String
    }

    /// The image at `path` as the Mac app's Image room measures it (`ScanOnly`), read synchronously: call it off the main actor. A
    /// reader's refusal is thrown as it is.
    static func open(path: String) throws -> CalibratedImage {
        ScanOnly.of(try read(path: path), path: path)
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
    static func words(_ error: any Error, file: String) -> String {
        let reason: String? = switch error {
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
