//
//  ImageOpening.swift
//  Role: open a file as macTEM's `CalibratedImage`. The one entry point the app calls; it picks the reader by
//        extension and, in a file that holds several objects, the object to show by the rule below.
//
//  OBJECT RULE (pre-registered): the first object in the file's own order that
//  is not the thumbnail nor an EELS object (the EELS room's), has no axis in eV or keV, has exactly two dimensions larger than one, whose two axes do not carry two different
//  units, and whose `Meta Data.Format` is not "Spectrum image". A GMS file stores its RGBA thumbnail first; a
//  [170, 1] line scan or a [w, h, n] stack is not an image; a 2D object whose axes are in different units
//  (wavelength nm × position µm, energy × position) or that GMS itself tags "Spectrum image" is a spectrum
//  image, whose "scale bar" would measure a spectrum — all of these are skipped. Only that exact Format is
//  skipped ("Image", "Diffraction image" and an absent tag open). The object chosen is named in
//  `CalibratedImage.source`, so the Info tab says which one is on screen.
//

import ImagoCore
import Foundation
import FormatoCore
import FormatoDM
import FormatoEDS
import TEMBase
import TEMImages
import TEMSEM

package nonisolated enum ImageOpening {
    /// File extensions macTEM reads today, lower case.
    package static let readableExtensions = ["dm4", "dm3", "tif", "tiff", "mrc", "emd"] + TIAImageReader.extensions
        + SEMEDSOpening.imageExtensions + PictureImageReader.extensions

    package enum Refusal: LocalizedError, Equatable {
        case unreadableFormat(file: String, ext: String)
        case noImage(file: String, objects: String)
        case tiff(file: String, TIFFImageReader.Refusal)
        case mrc(file: String, MRCImageReader.Refusal)
        case velox(file: String, VeloxImageReader.Refusal)
        case jeol(file: String, reason: String)
        case picture(file: String, PictureImageReader.Refusal)
        case tia(file: String, TIAImageReader.Refusal)

        /// "notes.txt is a .txt file.", "README is a file without an extension.": what names a file of an extension macTEM does not
        /// open, without the formats it does. A drop of several such files names each with it and the formats once after them
        /// (`FileRouting.dropped`).
        package static func fileClause(file: String, ext: String) -> String {
            let what = ext.isEmpty ? "a file without an extension" : "a .\(ext) file"
            return "\(file) is \(what)."
        }

        /// A file of another extension names what macTEM opens from the table every Open routes by
        /// (`FileRouting.openableSentence`), so the sentence keeps up with the rooms.
        package var errorDescription: String? {
            switch self {
            case .unreadableFormat(let file, let ext):
                return Self.fileClause(file: file, ext: ext) + " " + FileRouting.openableSentence
            case .noImage(let file, let objects):
                return "\(file) holds no 2D image: it holds \(objects). Image stacks and line scans in DM files, and spectrum images in .dm3 files, are not read yet."
            case .tiff(let file, let refusal):
                return "\(file) is not read: " + refusal.reason
            case .mrc(let file, let refusal):
                return "\(file) is not read: " + refusal.reason
            case .velox(let file, let refusal):
                return "\(file) is not read: " + refusal.reason
            case .jeol(let file, let reason):
                return "\(file) is not read: " + reason
            case .picture(let file, let refusal):
                return "\(file) is not read: " + refusal.reason
            case .tia(let file, let refusal):
                return "\(file) is not read: " + refusal.reason
            }
        }
    }

    /// Reads the image at `path`, synchronously; `veloxImage` names one image of a Velox file that holds several
    /// (`VeloxImagePart.id`). The app calls it inside `AppState.read`, off the main actor.
    package static func openNow(path: String, veloxImage: String? = nil) throws -> CalibratedImage {
        let ext = (path as NSString).pathExtension.lowercased()
        // A HyperSpy file's first image (#820): FormatoKit's reader, at the stored type.
        if HyperSpySpectrumFile.isHyperSpyFile(path: path) { return try HyperSpyOpening.image(path: path) }
        guard readableExtensions.contains(ext) else {
            throw Refusal.unreadableFormat(file: formatoDisplayFileName(path), ext: ext)
        }
        if ext == "tif" || ext == "tiff" {
            do { return try TIFFImageReader.read(path: path) } catch let refusal as TIFFImageReader.Refusal {
                throw Refusal.tiff(file: formatoDisplayFileName(path), refusal)
            }
        }
        if PictureImageReader.extensions.contains(ext) {
            do { return try PictureImageReader.read(path: path) } catch let refusal as PictureImageReader.Refusal {
                throw Refusal.picture(file: formatoDisplayFileName(path), refusal)
            }
        }
        if SEMEDSOpening.imageExtensions.contains(ext) {
            do { return try SEMEDSOpening.image(url: URL(fileURLWithPath: path)) } catch let refusal as EDSReadError {
                throw Refusal.jeol(file: formatoDisplayFileName(path), reason: refusal.text)
            }
        }
        if ext == "mrc" {
            do { return try MRCImageReader.read(path: path) } catch let refusal as MRCImageReader.Refusal {
                throw Refusal.mrc(file: formatoDisplayFileName(path), refusal)
            }
        }
        if TIAImageReader.extensions.contains(ext) {
            do { return try TIAImageReader.read(path: path) } catch let refusal as TIAImageReader.Refusal {
                throw Refusal.tia(file: formatoDisplayFileName(path), refusal)
            }
        }
        if ext == "emd" {
            do { return try VeloxImageReader.read(path: path, image: veloxImage) } catch let refusal as VeloxImageReader.Refusal {
                throw Refusal.velox(file: formatoDisplayFileName(path), refusal)
            }
        }
        let objects = try DM4Experiment.list(path: path)
        guard let object = primaryImageObject(in: objects) else {
            throw Refusal.noImage(file: formatoDisplayFileName(path), objects: describe(objects))
        }
        return calibratedImage(try DM4Experiment.readStoredImage(path: path, index: object.index),
                               fileName: formatoDisplayFileName(path))
    }

    /// The object rule above (`DMImageReader`, which the iPad app shares, #1302).
    package static func primaryImageObject(in objects: [DM4ImageObject]) -> DM4ImageObject? {
        DMImageReader.primaryImageObject(in: objects)
    }

    /// A `DM4Image` as macTEM's image; the axes are carried over unchanged.
    package static func calibratedImage(_ image: DM4Image, fileName: String) -> CalibratedImage {
        DMImageReader.calibratedImage(image, fileName: fileName)
    }

    /// A DM image at its stored bit depth (#566).
    package static func calibratedImage(_ image: DM4StoredImage, fileName: String) -> CalibratedImage {
        DMImageReader.calibratedImage(image, fileName: fileName)
    }

    /// What a refused file holds, in words for the message (#532).
    package static func describe(_ objects: [DM4ImageObject]) -> String { DMImageReader.describe(objects) }
}
