//
//  SEMEDSOpening.swift
//  Role: the SEM-EDS map files at the app's door. A Bruker `.bcf`, an EDAX `.spd`/`.lsd`, a JEOL `.pts` (or the `.asw` project that
//        names one) opens in the EDS room as its spectrum image, with the SE/BSE/HAADF image recorded on the same grid as the room's
//        scan image; a Bruker `.spx`, an EDAX `.spc` or a JEOL `.eds` opens there as a one-pixel spectrum image; a JEOL `.img`/`.map`
//        opens in the Image room. The readers are FormatoKit's (`FormatoEDS`, RosettaSciIO 0.15.0's Bruker, EDAX and JEOL readers, #853);
//        this file only hands their values over: energies to the room in keV and eV, the pixel size, beam energy, detector angles
//        and times as the file states them. A file whose energy axis is not calibrated (an EDAX map without its `.spc`) is refused
//        in a sentence: the room's lines and quantification need keV.
//

import FormatoCore
import FormatoEDS
import Foundation
import ImagoCore
import SpectroCore
import TEMBase

package nonisolated enum SEMEDSOpening {
    /// Files that open in the EDS room as a spectrum image.
    package static let spectrumImageExtensions = ["bcf", "spd", "lsd", "pts", "asw"]
    /// Files that open in the EDS room as one spectrum.
    package static let spectrumExtensions = ["spx", "spc", "eds"]
    /// Files that open in the Image room.
    package static let imageExtensions = ["img", "map"]
    /// Everything the EDS room's Open offers from here.
    package static let readableExtensions = spectrumImageExtensions + spectrumExtensions

    static func ext(_ path: String) -> String { (path as NSString).pathExtension.lowercased() }

    package static func opensInEDS(path: String) -> Bool { readableExtensions.contains(ext(path)) }
    /// A file of an EDS vendor's own software: these readers', or Oxford's `.h5oina` (`OxfordEDSOpening`).
    package static func isVendorFile(path: String) -> Bool { opensInEDS(path: path) || OxfordEDSOpening.isH5OINA(path: path) }
    package static func isSingleSpectrumFile(path: String) -> Bool { spectrumExtensions.contains(ext(path)) }
    package static func isImageFile(path: String) -> Bool { imageExtensions.contains(ext(path)) }

    /// The file as the EDS room's spectrum image: its first spectrum image, else its first spectrum as one pixel. Whole-file
    /// work: run it off the main actor. A JEOL `.pts` (or the `.asw` naming it) reports `progress` 0...1 after each sweep of its event
    /// stream and stops with `CancellationError` when the calling task is cancelled; the Bruker and EDAX readers report nothing.
    package static func open(url: URL, progress: (@Sendable (Double) -> Void)? = nil) throws -> LoadedSpectrumImage {
        let file = try EDSReader.read(url: url, progress: progress)
        let name = url.lastPathComponent
        if let si = file.spectrumImages.first, let cube = EDSFile.counts(of: si), let e = si.axes.last {
            guard e.units == "keV", e.scale > 0 else {
                throw EDSReadError(.missing, "\(name) has no energy calibration (an EDAX map reads it from the .spc of the same name beside it).")
            }
            var meta = SpectrumImageMetadata(fileName: name, filePath: url.path, scanWidth: cube.nx, scanHeight: cube.ny,
                                             channelCount: cube.channels, energyOffsetEV: e.offset * 1000, energyDispersionEV: e.scale * 1000)
            // The x axis: the second of a map's three, the first of a line scan's two.
            let x = si.axes.count >= 3 ? si.axes[1] : si.axes[0]
            if let unit = axisUnit(x), x.scale > 0 { meta.scanPixelSize = x.scale; meta.scanPixelUnit = unit }
            fill(&meta, EDSMetadata(si.metadata), vendor: vendor(url))
            // The image recorded on the scan grid (an SE, BSE or HAADF image; a JEOL S(T)EM image).
            let scan = try file.images.first { $0.axes.map(\.size) == [cube.ny, cube.nx] }?.load().data.floats()
            return LoadedSpectrumImage(image: cube, metadata: meta, energyAxis: EnergyAxis(offset: e.offset, scale: e.scale, size: e.size),
                                       scanImage: scan)
        }
        guard let spectrum = file.spectra.first, let a = spectrum.axes.first else {
            throw EDSReadError(.missing, "\(name) holds no spectrum or spectrum image.")
        }
        guard a.units == "keV", a.scale > 0 else { throw EDSReadError(.missing, "\(name) has no energy calibration.") }
        // Exact as Double: a count past 2^53 (a .spx holds 64-bit ones) is far past the largest the room takes, and refused.
        let counts = try spectrum.load().data.doubles()
        guard counts.allSatisfy({ $0 >= 0 && $0 <= Double(UInt32.max) }) else {
            throw EDSReadError(.number, "\(name) holds negative counts: it is not a count spectrum.")
        }
        var meta = SpectrumImageMetadata(fileName: name, filePath: url.path, scanWidth: 1, scanHeight: 1, channelCount: counts.count,
                                         energyOffsetEV: a.offset * 1000, energyDispersionEV: a.scale * 1000)
        fill(&meta, EDSMetadata(spectrum.metadata), vendor: vendor(url))
        return LoadedSpectrumImage(image: DenseSpectrumImage(ny: 1, nx: 1, channels: counts.count, counts: counts.map { UInt32($0) }),
                                   metadata: meta, energyAxis: EnergyAxis(offset: a.offset, scale: a.scale, size: a.size))
    }

    /// An axis's unit, nil where the file states none (the kit writes that as "").
    static func axisUnit(_ axis: FormatoAxis) -> String? { axis.units.isEmpty ? nil : axis.units }

    static func vendor(_ url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "bcf", "spx": "Bruker Esprit"
        case "spd", "lsd", "spc": "EDAX"
        default: "JEOL Analysis Station"
        }
    }

    /// The mode rsciio gives the file ("SEM" or "TEM": EDAX always SEM, Bruker and JEOL SEM up to 30 kV), as the room's instrument
    /// line ends with it: "Bruker Esprit (SEM)".
    static func modeSuffix(_ mode: String) -> String { " (\(mode))" }

    /// The opened file is an SEM acquisition as rsciio reads it (eXSpy then makes it an `EDSSEMSpectrum`, which gives line intensities
    /// and no composition). False for a TEM file and for any file these readers, or `RippleOpening`, did not open.
    package static func isSEM(_ meta: SpectrumImageMetadata) -> Bool {
        (isVendorFile(path: meta.filePath) || RippleOpening.isRipple(path: meta.filePath)) && meta.instrument?.hasSuffix(modeSuffix("SEM")) == true
    }

    static func fill(_ meta: inout SpectrumImageMetadata, _ md: EDSMetadata, vendor: String) {
        meta.beamEnergyKeV = md.beamEnergy.flatMap { $0 > 0 ? $0 : nil }
        meta.instrument = vendor + (md.mode.map(modeSuffix) ?? "")
        meta.alphaTiltDegrees = md.tiltAlpha
        if md.detectorType != nil || md.elevationAngle != nil || md.liveTime != nil || md.realTime != nil {
            meta.detectors = [SpectrumDetectorSegment(name: md.detectorType ?? "EDS", azimuthDegrees: md.azimuthAngle,
                                                      elevationDegrees: md.elevationAngle, liveTime: md.liveTime, realTime: md.realTime)]
        }
    }

    /// A JEOL image or element map as the Image room's image (µm per pixel as the file states it).
    package static func image(url: URL) throws -> CalibratedImage {
        guard let img = try JEOLEDSReader.read(url: url).images.first else {
            throw EDSReadError(.missing, "\(url.lastPathComponent) holds no image.")
        }
        let y = img.axes[0], x = img.axes[1], md = EDSMetadata(img.metadata)
        return CalibratedImage(width: x.size, height: y.size, pixels: try img.load().data.floats(),
                               x: axisUnit(x).map { AxisCalibration(scale: x.scale, unit: $0) },
                               y: axisUnit(y).map { AxisCalibration(scale: y.scale, unit: $0) },
                               fileName: url.lastPathComponent, source: "JEOL · " + (md.title ?? "image"),
                               voltage: md.beamEnergy.map { $0 * 1000 })
    }
}

/// The kit's sparse map as the EDS room's spectrum image (D-SEM-76): its counts, exact sums and window sums are the kit's own.
extension EDSSparseSpectrumImage: @retroactive SpectrumImage {}
