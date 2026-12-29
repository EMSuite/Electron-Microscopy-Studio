// Opening an EDX spectrum image: a Velox .emd with a spectrum stream or the EDS object of a GMS .dm4, through SpectroKit
// (which reads them with FormatoKit). A file that is neither is refused in words; the Image room opens the rest.
import Foundation
import SpectroCore
import ShellEDXModel
import TEMBase
import TEMSEM

package enum EDXOpening {
    /// File extensions the Open panel offers (a Velox EMD or a GMS DM4; a single spectrum as `.msa`; HyperSpy's `.hspy` and `.zspy`; the SEM-EDS
    /// maps and spectra of Bruker, EDAX and JEOL, `SEMEDSOpening`; Oxford's `.h5oina`, `OxfordEDSOpening`; a Ripple `.rpl` with its `.raw`,
    /// `RippleOpening`; a TIA series of EDS spectra, `TIASpectra`).
    package static let readableExtensions = ["emd", "dm4", "msa", "hspy", "zspy", "ser", "h5oina", RippleOpening.fileExtension] + SEMEDSOpening.readableExtensions

    /// Header-only for a DM4, one HDF5 open for an EMD. Run off the main actor.
    package static func isSpectrumImage(at url: URL) -> Bool {
        if HyperSpySpectrumFile.isHyperSpyFile(path: url.path) { return HyperSpyOpening.inventory(path: url.path).opensInEDS }
        return SEMEDSOpening.opensInEDS(path: url.path) || OxfordEDSOpening.holdsSpectra(url: url) || SpectrumImageOpener.kind(ofFileAt: url.path) != .other
            || FileRouting.isSingleSpectrum(path: url.path) || TIASpectra.isSpectra(url)
            || (RippleOpening.isRipple(path: url.path) && (try? RippleOpening.look(url: url)) != nil)
    }

    /// Reads the whole spectrum image (a 1.7 GB Velox file is three passes over its event stream): off the main actor, cancellable
    /// through the calling task, `progress` 0...1. Of the SEM-EDS files a JEOL `.pts` reports each sweep of its event stream and
    /// stops between sweeps when the task is cancelled; the others report once, when they are read.
    package static func open(url: URL, progress: (@Sendable (Double) -> Void)? = nil) throws -> LoadedSpectrumImage {
        if SEMEDSOpening.opensInEDS(path: url.path) {
            let loaded = try SEMEDSOpening.open(url: url, progress: progress)
            progress?(1)
            return loaded
        }
        if OxfordEDSOpening.isH5OINA(path: url.path) {
            let loaded = try OxfordEDSOpening.open(url: url)
            progress?(1)
            return loaded
        }
        if RippleOpening.isRipple(path: url.path) { return try RippleOpening.open(url: url, progress: progress) }
        // A HyperSpy file's EDS spectrum image (#820); a file of spectra only opens its first as one pixel, below.
        if HyperSpySpectrumFile.isHyperSpyFile(path: url.path), HyperSpyOpening.inventory(path: url.path).edsSpectrumImage {
            let loaded = try HyperSpyOpening.edsSpectrumImage(path: url.path)
            progress?(1)
            return loaded
        }
        // A TIA series of spectra: a point, a line profile or a spectrum image (`TIASpectra`).
        if TIASpectra.isSpectra(url) {
            let loaded = try TIASpectra.edsSpectrumImage(url: url)
            progress?(1)
            return loaded
        }
        let kind = SpectrumImageOpener.kind(ofFileAt: url.path)
        // A single spectrum (an `.msa`, a Velox spectrum) is a one-pixel spectrum image.
        if kind == .other, FileRouting.isSingleSpectrum(path: url.path) { return try FileRouting.spectrumFile(path: url.path) }
        return try SpectrumImageOpener.open(path: url.path, kind: kind, progress: progress)
    }
}

extension EDXRoomHost {
    /// macTEM in the shared EDS room: its names in the export files, its file routing for the room's Open button.
    package static let macTEM = EDXRoomHost(appName: AppName.writer, roomSource: "\(AppName.writer) EDS room", regionsTitle: "\(AppName.writer) EDS pins",
                                            readableExtensions: EDXOpening.readableExtensions) { url, progress in
        try EDXOpening.open(url: url, progress: progress)
    }
}
