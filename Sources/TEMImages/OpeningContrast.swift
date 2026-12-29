//
//  OpeningContrast.swift
//  Role: the contrast an image opens on, one rule for the Mac's rooms (`ImagePresentation` in TEMSession) and the iPad's Image room
//        (`GreyPicture.openingWindow`). Display only: no number and no readout reads it.
//

package nonisolated enum OpeningContrast {
    /// Half a percent of the pixels left out at each end. One hot pixel or one dead one took the whole contrast before, and the image
    /// looked black or flat until its window was set by hand.
    package static let quantiles = 0.005...0.995

    /// Whether a file whose reader wrote `notes` is a picture whose contrast was chosen when it was exported: a TIFF of the screen
    /// (`TIFFImageReader.Note.render`), a colour TIFF shown as grey, a PNG or a JPEG. Clipping it again loses what its author showed.
    package static func isRendered(notes: [String]) -> Bool {
        notes.contains {
            $0.hasPrefix(TIFFImageReader.Note.render) || $0.hasPrefix(TIFFImageReader.Note.colourRender) || $0 == PictureImageReader.Note.picture
        }
    }
}
