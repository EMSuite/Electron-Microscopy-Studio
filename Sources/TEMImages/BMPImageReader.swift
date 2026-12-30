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
//        the scale is read only where the app may read the folder, and else the room says where it may be (`closed(beside:)`, #1460).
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

    /// The name of the text file beside `picture` when the system does not let the app read it; nil when it opens, when there is none, and for a
    /// picture of another kind. The refusal does not tell whether the file is there: an iPad hides what lies beside a picked file.
    /// `openError` is a test's stand-in for the system's answer.
    package static func closed(beside picture: URL, openError: (String) -> Int32 = SEMTextFile.openError) -> String? {
        let ext = picture.pathExtension
        guard (BMPImageReader.extensions + ["tif", "tiff"]).contains(ext.lowercased()) else { return nil }
        let stem = picture.deletingPathExtension()
        let names = ext == ext.uppercased() ? ["TXT", "txt"] : ["txt", "TXT"]
        let answers = names.map { stem.appendingPathExtension($0) }.map { (file: $0, error: openError($0.path)) }
        guard !answers.contains(where: { $0.error == 0 }) else { return nil }
        return answers.first { $0.error == EPERM || $0.error == EACCES }.map { formatoDisplayFileName($0.file.path) }
    }

    /// 0 when the file opens for reading, else `errno`.
    package static func openError(_ path: String) -> Int32 {
        let file = open(path, O_RDONLY | O_NONBLOCK)
        guard file >= 0 else { return errno }
        close(file)
        return 0
    }
}
