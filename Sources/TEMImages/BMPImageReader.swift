//
//  BMPImageReader.swift
//  Role: open a Windows bitmap (`.bmp`) as the app's `CalibratedImage` (#1424), the picture format of Hitachi and JEOL SEMs beside TIFF.
//        The pixels are FormatoKit's `BMPImage`; colour becomes grey by the app's rule for colour renders (#541). A bitmap states a print
//        size and no scale: the scale is in the text file the SEM writes beside it (`SEMTextFile`). A bitmap without one is a picture
//        like a PNG, and says so.
//
//        THE TEXT FILE BESIDE A PICTURE (`SEMTextFile`): the same name with `.txt`. A TIFF from these SEMs has one too, so the TIFF
//        reader asks for it as well; a scale the picture's own file states is never replaced (FormatoKit's `SEMSidecar.calibrated`).
//        On the Mac the sandbox grants it as a related item (`RelatedFileAccess`). iPadOS gives the app the picked file alone, so there
//        the scale is read only where the app may read the folder.
//

import Foundation
import FormatoCore
import FormatoTIFF
import TEMBase

package nonisolated enum BMPImageReader {
    /// The extension read here, lower case.
    package static let extensions = ["bmp"]

    package static func isBMP(path: String) -> Bool {
        extensions.contains((path as NSString).pathExtension.lowercased())
    }

    /// The picture at `path`, with the scale of the text file beside it. Throws `BMPImage.Refusal`.
    package static func read(path: String) throws -> CalibratedImage {
        let image = CalibratedImage(SEMTextFile.calibrated(try BMPImage.readStored(path: path, colour: .brightestChannel), path: path))
        guard image.x == nil else { return image }
        return CalibratedImage(width: image.width, height: image.height, stored: image.stored, x: nil, y: nil, fileName: image.fileName,
                               source: image.source, voltage: nil, notes: [PictureImageReader.Note.picture] + image.notes)
    }
}

/// The text file a Hitachi or JEOL SEM writes beside its picture.
package nonisolated enum SEMTextFile {
    /// What the text file beside the picture at `path` records; nil where there is none, it may not be read, or it is another text.
    package static func beside(path: String) -> SEMSidecar? {
        SEMSidecar.url(beside: URL(fileURLWithPath: path)).flatMap { try? SEMSidecar.read(url: $0) }
    }

    /// `image` with the scale of that file, or as it is where it has its own or the file states none for a picture of this width.
    static func calibrated(_ image: TIFFAppImage.StoredImage, path: String) -> TIFFAppImage.StoredImage {
        guard image.x == nil, image.y == nil, let file = beside(path: path) else { return image }
        return file.calibrated(image)
    }
}
