//
//  OxfordEDSOpening.swift
//  Role: the EDS part of an Oxford `.h5oina` (AZtec) at the app's door (#521): its spectrum image opens in the EDS room, beside the
//        EBSD patterns or map of the same file in theirs. FormatoKit reads it (`H5OINAEDSReader`, the H5OINA specification); this file only hands
//        its values over: energies in eV and keV, the step in µm, the beam voltage, the detector's angles and times as the file states
//        them. A file with several detectors or acquisitions opens the first that holds spectra; one with element maps alone has
//        nothing the room can fit and is not sent there.
//

import FormatoCore
import FormatoEBSD
import FormatoHDF5
import Foundation
import SpectroCore
import TEMBase

package nonisolated enum OxfordEDSOpening {
    static let fileExtension = "h5oina"
    /// What the room's instrument line starts with.
    static let vendor = "Oxford AZtec"

    package static func isH5OINA(path: String) -> Bool { (path as NSString).pathExtension.lowercased() == fileExtension }

    /// Whether the file holds EDS spectra: its group names only, no spectrum is read.
    package static func holdsSpectra(url: URL) -> Bool { spectra(url: url) != nil }

    /// The first acquisition and detector that hold spectra; nil when none does or the file is no H5OINA.
    static func spectra(url: URL) -> (slice: String, group: String)? {
        guard isH5OINA(path: url.path), let slices = try? H5OINAEDSReader.slices(url: url), let file = try? HDF5Reader(url: url) else { return nil }
        for slice in slices {
            for group in slice.edsGroups where (try? file.exists("/\(slice.name)/\(group)/Data/Spectrum")) == true { return (slice.name, group) }
        }
        return nil
    }

    /// The file's spectrum image for the EDS room; a line scan is one row, a point one pixel. Whole-file work: run it off the main actor.
    /// A spectrum image that would not fit `physicalMemory` is refused before a spectrum is read; a test hands a small one.
    package static func open(url: URL, physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory) throws -> LoadedSpectrumImage {
        let name = url.lastPathComponent
        guard let held = spectra(url: url) else {
            throw EBSDReadError(text: "\(name) holds no EDS spectra: the EDS room fits spectra, and element maps alone have none.")
        }
        if let stored = try? HDF5Reader(url: url).datasetInfo("/\(held.slice)/\(held.group)/Data/Spectrum"),
           let why = sizeRefusal(name: name, counts: stored.shape.reduce(1.0) { $0 * Double($1) }, physicalMemory: physicalMemory) {
            throw EBSDReadError(text: why)
        }
        let eds: H5OINAEDSData
        do { eds = try H5OINAEDSReader.read(url: url, slice: held.slice, group: held.group) } catch { throw EBSDReadError.appWorded(error) }
        // Left out by the reader with a note: more bytes than are read in one piece.
        guard let stored = eds.spectrumImage, let channels = eds.channels else {
            throw EBSDReadError(text: "\(name) holds EDS spectra that could not be read, so its EDS part is not opened.")
        }
        guard let width = eds.header.channelWidth, width > 0, let start = eds.header.startChannel else {
            throw EBSDReadError(text: "\(name) has no energy calibration.")
        }
        let ny = eds.scanShape.count == 2 ? eds.scanShape[0] : 1, nx = eds.scanShape.last ?? 1
        var meta = SpectrumImageMetadata(fileName: name, filePath: url.path, scanWidth: nx, scanHeight: ny, channelCount: channels,
                                         energyOffsetEV: start, energyDispersionEV: width)
        if let step = eds.header.xStep, step > 0 { meta.scanPixelSize = step; meta.scanPixelUnit = "µm" }
        let beam = eds.header.beamVoltage.flatMap { $0 > 0 ? $0 : nil }
        meta.beamEnergyKeV = beam
        // RosettaSciIO's rule for Bruker and JEOL files: SEM up to 30 kV. AZtec is SEM software, so a file without a voltage is SEM.
        meta.instrument = vendor + SEMEDSOpening.modeSuffix((beam ?? 0) > 30 ? "TEM" : "SEM")
        func degrees(_ radians: Double?) -> Double? { radians.map { $0 * 180 / .pi } }
        func total(_ times: FormatoArray?) -> Double? {
            let sum = times?.doubles().filter(\.isFinite).reduce(0, +) ?? 0
            return sum > 0 ? sum : nil
        }
        meta.alphaTiltDegrees = degrees(eds.header.tiltAngle)
        meta.detectors = [SpectrumDetectorSegment(name: eds.header.processorType ?? held.group, azimuthDegrees: degrees(eds.header.detectorAzimuth),
                                                  elevationDegrees: degrees(eds.header.detectorElevation), liveTime: total(eds.liveTime),
                                                  realTime: total(eds.realTime))]
        return LoadedSpectrumImage(image: DenseSpectrumImage(ny: ny, nx: nx, channels: channels, counts: try counts(stored, name: name)),
                                   metadata: meta, energyAxis: EnergyAxis(offset: start / 1000, scale: width / 1000, size: channels),
                                   scanImage: nil)
    }

    /// Why a spectrum image of `counts` numbers is not opened: more bytes than the reader takes in one piece, or, at 4 bytes a number and
    /// with the reader's copy beside the room's, more than half of the Mac's memory (the EELS room's share). Nil when it is read.
    static func sizeRefusal(name: String, counts: Double, physicalMemory: UInt64) -> String? {
        let bytes = 4 * counts, gb = 1_073_741_824.0
        guard bytes > Double(HDF5Reader.defaultMaximumBytes) || 2 * bytes > Double(physicalMemory) / 2 else { return nil }
        let size = UnitDisplay.fixed(bytes / gb, places: 1, locale: .autoupdatingCurrent)
        return "\(name) holds an EDS spectrum image of about \(size) GB, too large for this Mac or this app, so its EDS part is not opened: "
            + "crop or bin it in AZtec. Any EBSD map or patterns of the file open without it."
    }

    /// The stored whole numbers as counts. AZtec's 32-bit ones are taken as they lie, without a Double copy of a cube of gigabytes.
    static func counts(_ array: FormatoArray, name: String) throws -> [UInt32] {
        let negative = EBSDReadError(text: "\(name) holds negative or too large counts: it is not a count spectrum.")
        if array.dataType == .int32 {
            return try array.bytes.withUnsafeBytes { raw in
                try (0..<array.count).map { index in
                    let value = Int32(littleEndian: raw.loadUnaligned(fromByteOffset: 4 * index, as: Int32.self))
                    guard value >= 0 else { throw negative }
                    return UInt32(value)
                }
            }
        }
        let values = array.doubles()
        guard values.allSatisfy({ $0 >= 0 && $0 <= Double(UInt32.max) }) else { throw negative }
        return values.map { UInt32($0) }
    }
}
