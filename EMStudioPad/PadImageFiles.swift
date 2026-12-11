//
//  PadImageFiles.swift
//  Role: the image files the iPad app reads with the Mac app's own readers (`TEMImages`, #1302): DM3/DM4, TIFF, MRC, TIA (.ser/.emi)
//        and pictures, each as the `CalibratedImage` the Mac app's Image room opens, with the scale the file states. The formats
//        that need HDF5 (Velox .emd, HyperSpy) follow when FormatoKit's HDF5 builds for iPadOS. Not on screen yet: the Image
//        room still opens pictures by itself and takes this door in its own step.
//

import Foundation
import TEMBase
import TEMImages

nonisolated enum PadImageFiles {
    /// The extensions `open` reads, lower case.
    static let extensions = ["dm3", "dm4", "tif", "tiff", "mrc"] + TIAImageReader.extensions + PictureImageReader.extensions

    /// A file whose extension is none of `extensions`.
    struct NotRead: Error, Equatable {
        let file: String
    }

    /// The image at `path`, read synchronously (call it off the main actor). A reader's refusal is thrown as it is.
    static func open(path: String) throws -> CalibratedImage {
        let ext = (path as NSString).pathExtension.lowercased()
        if ext == "tif" || ext == "tiff" { return try TIFFImageReader.read(path: path) }
        if ext == "mrc" { return try MRCImageReader.read(path: path) }
        if ext == "dm3" || ext == "dm4" { return try DMImageReader.read(path: path) }
        if TIAImageReader.extensions.contains(ext) { return try TIAImageReader.read(path: path) }
        if PictureImageReader.extensions.contains(ext) { return try PictureImageReader.read(path: path) }
        throw NotRead(file: (path as NSString).lastPathComponent)
    }
}
