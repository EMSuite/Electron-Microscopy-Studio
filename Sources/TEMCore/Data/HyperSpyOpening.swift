//
//  HyperSpyOpening.swift
//  Role: what a HyperSpy file (`.hspy`, layouts 1.2 to 3.3, or `.zspy`, the same tree as a Zarr store: a folder or a zip) opens as,
//        through FormatoKit's reader (`HSPYReader`, pinned exact to RosettaSciIO 0.14.0; #820, plan row X4). Each experiment of the file goes to its room, as a Velox file's images and streams do:
//        a two-dimensional signal (Signal2D, pyxem's ElectronDiffraction2D) or a series of them (a time, focal or tilt series, read an
//        image at a time) to the Image room, an EELS spectrum, line scan or spectrum image to the EELS room, an EDS line scan or
//        spectrum image (EDS_SEM, EDS_TEM) or a single spectrum to the EDS room (#1529). Which axes are the scan's the file states
//        (`navigate`). The files the app's own Export as HyperSpy File… writes (#819) open again with their counts, type and axes as written.
//        A file none of whose experiments a room takes is refused naming what it holds (a 4D-STEM file: 4DSTEM Studio).
//

import Foundation
import FormatoCore
import FormatoHSPY
import ImagoCore
import SpectroCore
import TEMBase

package nonisolated enum HyperSpyOpening {
    /// The experiments of the file at `path`, each with what it holds or why the kit's reader refuses it; no data read.
    package static func experiments(path: String) throws -> [HSPYExperiment] {
        let name = (path as NSString).lastPathComponent
        do {
            return try HSPYReader.experiments(url: URL(fileURLWithPath: path))
        } catch {
            throw HyperSpySpectrumFile.Refusal(text: "\(name) could not be opened as a HyperSpy file: \(error.localizedDescription)")
        }
    }

    /// The experiments a room takes, by room, in the file's order (group names). `images` holds image series too, after the images, and
    /// `edsSpectrumImages` line scans, after the spectrum images: these rooms open the first, as of a DigitalMicrograph file.
    package struct Contents: Equatable, Sendable {
        package var images: [String] = []
        package var eels: [String] = []
        package var edsSpectrumImages: [String] = []
        package var spectra: [String] = []

        package var isEmpty: Bool { images.isEmpty && eels.isEmpty && edsSpectrumImages.isEmpty && spectra.isEmpty }
    }

    /// Sorts `experiments` into the rooms: an image has two signal axes over no navigation axis or, a series, over one; an EELS or an EDS
    /// signal one signal axis over none, one (a line scan) or two navigation axes; a spectrum is one axis. The navigation axes come first, as
    /// HyperSpy writes them.
    package static func contents(of experiments: [HSPYExperiment]) -> Contents {
        var found = Contents(), series: [String] = [], edsLines: [String] = []
        for experiment in experiments where experiment.refusal == nil {
            let isScan = experiment.axes.map(\.navigate), isScanOfSpectra = isScan == [true, false] || isScan == [true, true, false]
            if experiment.signalType == "EELS" {
                if isScan.count == 1 || isScanOfSpectra { found.eels.append(experiment.name) }
            } else if isScan == [false, false] {
                found.images.append(experiment.name)
            } else if isScan == [true, false, false] {
                series.append(experiment.name)
            } else if isScanOfSpectra, experiment.signalType.hasPrefix("EDS") {
                if isScan.count == 2 { edsLines.append(experiment.name) } else { found.edsSpectrumImages.append(experiment.name) }
            } else if isScan.count == 1 {
                found.spectra.append(experiment.name)
            }
        }
        found.images += series
        found.edsSpectrumImages += edsLines
        return found
    }

    /// What the file holds, for the Open route; one HDF5 open, run off the main actor. A file whose experiments no room takes is refused
    /// naming what its first one holds.
    package static func inventory(path: String) -> FileInventory {
        let name = (path as NSString).lastPathComponent
        let experiments: [HSPYExperiment]
        do { experiments = try self.experiments(path: path) } catch {
            return FileInventory(refusal: (error as? LocalizedError)?.errorDescription ?? "\(name) is not a HyperSpy file \(AppName.display) opens.")
        }
        let found = contents(of: experiments)
        if found.isEmpty {
            let first = experiments.first
            if let refusal = first?.refusal { return FileInventory(refusal: "\(name) is not read: \(refusal.localizedDescription)") }
            let isScan = first?.axes.map(\.navigate) ?? []
            let elsewhere = isScan.count == 4 ? " Open a 4D-STEM file in 4DSTEM Studio."
                : isScan == [true, true] ? " In HyperSpy, as_signal2D((0, 1)) makes it an image." : ""
            return FileInventory(refusal: "\(name) holds \(first.map(words) ?? HyperSpySpectrumFile.dimensionWords(0)), which no room of \(AppName.display) "
                                 + "opens: it opens images, image series, and EELS and EDS spectra, line scans and spectrum images from HyperSpy files."
                                 + elsewhere)
        }
        var inventory = FileInventory(image: !found.images.isEmpty, edsSpectrumImage: !found.edsSpectrumImages.isEmpty,
                                      eelsSpectrumImage: !found.eels.isEmpty)
        // Spectra only when there is nothing else to open, as for a Velox file.
        if !found.spectra.isEmpty, inventory.landing == nil { inventory.singleSpectrum = true }
        return inventory
    }

    /// What an experiment that no room takes holds, in words. What a room would take by its axes is named with its signal type, which HyperSpy's
    /// `set_signal_type` changes.
    private static func words(_ experiment: HSPYExperiment) -> String {
        let isScan = experiment.axes.map(\.navigate), rank = isScan.count, scan = isScan.prefix { $0 }.count
        guard rank == 2 || rank == 3 else { return HyperSpySpectrumFile.dimensionWords(rank) }
        if isScan.dropFirst(scan).contains(true) { return "a \(rank)-dimensional signal whose scan axes do not come first" }
        let kind: String
        switch (scan, rank - scan) {
        case (_, 0): return "one value for each point of a scan"
        case (0, 3): return "a 3-dimensional signal without a scan axis"
        case (0, _): kind = "an image"
        case (1, 1): kind = "a line scan"
        case (1, _): kind = "an image series"
        default: kind = "a spectrum image"
        }
        return kind + (experiment.signalType.isEmpty ? " without a signal type" : " of the signal type \(experiment.signalType)")
    }

    /// The experiment's title as the app shows it: the stated one, else the group's name; HyperSpy's "__unnamed__" is the file's stem.
    static func title(of experiment: HSPYExperiment, path: String) -> String {
        if !experiment.title.isEmpty, experiment.title != "__unnamed__" { return experiment.title }
        return experiment.name == "__unnamed__" ? ((path as NSString).lastPathComponent as NSString).deletingPathExtension : experiment.name
    }

    /// The bytes the rooms read from the `.zspy` store at `path`, its blocks unpacked (the first image, one of a series; the EELS signals; the
    /// first EDS cube); nil for any other file. A store is mostly a folder, whose own size says nothing, and HyperSpy packs its blocks unless told
    /// otherwise; a block that is missing counts too, since it is read as zeros.
    package static func storeBytes(path: String) -> UInt64? {
        guard (path as NSString).pathExtension.lowercased() == "zspy", let experiments = try? experiments(path: path) else { return nil }
        let found = contents(of: experiments), read = Set(Array(found.images.prefix(1)) + found.eels + Array(found.edsSpectrumImages.prefix(1)))
        let bytes = experiments.filter { read.contains($0.name) }.reduce(0.0) { sum, experiment in
            let shape = found.images.contains(experiment.name) ? experiment.shape.suffix(2) : experiment.shape[...]
            return sum + shape.reduce(Double(experiment.dataType?.byteSize ?? 0)) { $0 * Double($1) }
        }
        return UInt64(min(bytes, 1e18))
    }

    // MARK: - An image

    /// The file's first image, or the first image of its first series ("frame 1 of N"). Off the main actor.
    package static func image(path: String) throws -> CalibratedImage { try images(path: path).image(0) }

    /// The file's first image or image series: its axes, and `image(_:)`, which reads one of its images.
    struct Images: Sendable {
        let count: Int, width: Int, height: Int
        /// Each axis's calibration from the file (zero at `-offset / scale`); an axis of scale 1 without a unit is uncalibrated.
        let x: AxisCalibration?, y: AxisCalibration?
        /// Image `index`, from 0, at its stored type where the app holds that type (uint8, uint16, float32) and as Float32 otherwise.
        let image: @Sendable (_ index: Int) throws -> CalibratedImage
    }

    static func images(path: String) throws -> Images {
        let name = (path as NSString).lastPathComponent
        guard let first = contents(of: try experiments(path: path)).images.first else {
            throw HyperSpySpectrumFile.Refusal(text: "\(name) holds no image: its experiments open in the EELS or EDS room.")
        }
        let signal = try HSPYReader.read(url: URL(fileURLWithPath: path), experiment: first)
        let array = signal.array, shape = array.shape, isSeries = shape.count == 3
        let count = isSeries ? shape[0] : 1, height = shape[shape.count - 2], width = shape[shape.count - 1]
        let x = calibration(signal.axes[shape.count - 1]), y = calibration(signal.axes[shape.count - 2])
        let beam = signal.metadata["Acquisition_instrument.TEM.beam_energy"]?.value.number
            ?? signal.metadata["Acquisition_instrument.SEM.beam_energy"]?.value.number
        let voltage = beam.flatMap { $0 > 0 ? $0 * 1000 : nil }
        let source = "HyperSpy experiment \(signal.title.isEmpty ? first : signal.title)"
        return Images(count: count, width: width, height: height, x: x, y: y) { index in
            let pixels = try array.read(start: isSeries ? [index, 0, 0] : [0, 0], count: isSeries ? [1, height, width] : [height, width])
            return CalibratedImage(width: width, height: height, stored: StoredPixels(pixels), x: x, y: y, fileName: name, source: source, voltage: voltage,
                                   notes: count > 1 ? [note(index, of: count, along: signal.axes[0])] : [])
        }
    }

    /// "frame 3 of 41, tilt -20 deg": which image of a series this is, and where it stands on the axis the series runs along when that axis has a
    /// unit. One note, since a drift sum leaves its first frame's behind.
    private static func note(_ index: Int, of count: Int, along axis: FormatoAxis) -> String {
        guard !axis.units.isEmpty else { return ImageFrames.note(index, of: count) }
        let value = "\(UnitDisplay.number(axis.offset + Double(index) * axis.scale, locale: UnitDisplay.point)) \(axis.units)"
        return ImageFrames.note(index, of: count) + ", " + (axis.name.map { "\($0) \(value)" } ?? value)
    }

    /// An axis's calibration: nil for HyperSpy's default (scale 1, offset 0, no unit).
    static func calibration(_ axis: FormatoAxis) -> AxisCalibration? {
        guard axis.scale.isFinite, axis.scale != 0, axis.offset.isFinite else { return nil }
        if axis.units.isEmpty, axis.scale == 1, axis.offset == 0 { return nil }
        return AxisCalibration(scale: axis.scale, unit: axis.units, origin: -axis.offset / axis.scale)
    }

    // MARK: - An EDS spectrum image

    /// The file's first EDS spectrum image or line scan (one row of pixels) as the EDS room holds it: whole counts (a float cube of whole values; fractional, negative or non-finite
    /// values refused), the energy axis in keV, the scan step and the beam energy where the file states them. Off the main actor.
    package static func edsSpectrumImage(path: String) throws -> LoadedSpectrumImage {
        let name = (path as NSString).lastPathComponent
        guard let first = contents(of: try experiments(path: path)).edsSpectrumImages.first else {
            throw HyperSpySpectrumFile.Refusal(text: "\(name) holds no EDS spectrum image.")
        }
        let signal = try HSPYReader.readStored(url: URL(fileURLWithPath: path), experiment: first)
        let shape = signal.data.shape.count == 2 ? [1] + signal.data.shape : signal.data.shape
        let ny = shape[0], nx = shape[1], channels = shape[2]
        let axis = signal.axes[signal.axes.count - 1], step = signal.axes[signal.axes.count - 2]
        let toKeV = axis.units.lowercased() == "kev" ? 1.0 : 0.001
        guard axis.scale > 0 else { throw HyperSpySpectrumFile.Refusal(text: "\(name): the energy axis's channel width is not positive.") }
        let image: DenseSpectrumImage
        if signal.data.dataType == .uint16 {
            let counts = signal.data.bytes.withUnsafeBytes { p in
                (0..<signal.data.count).map { UInt16(littleEndian: p.loadUnaligned(fromByteOffset: $0 * 2, as: UInt16.self)) }
            }
            image = DenseSpectrumImage(ny: ny, nx: nx, channels: channels, counts16: counts)
        } else {
            let values = signal.data.doubles()
            guard values.allSatisfy({ $0.isFinite && $0 >= 0 }) else {
                throw HyperSpySpectrumFile.Refusal(text: "\(name): the EDS spectrum image holds negative or non-finite values: it is not counts.")
            }
            guard let counts = FileRouting.wholeCounts(values) else {
                throw HyperSpySpectrumFile.Refusal(text: "\(name): the EDS spectrum image " + FileRouting.fractionalValues)
            }
            image = DenseSpectrumImage(ny: ny, nx: nx, channels: channels, counts: counts)
        }
        let calibrated = step.scale > 0 && !step.units.isEmpty
        var meta = SpectrumImageMetadata(fileName: name, filePath: path, scanWidth: nx, scanHeight: ny, channelCount: channels,
                                         energyOffsetEV: axis.offset * toKeV * 1000, energyDispersionEV: axis.scale * toKeV * 1000,
                                         scanPixelSize: calibrated ? step.scale : nil, scanPixelUnit: calibrated ? step.units : nil)
        let beam = signal.metadata["Acquisition_instrument.TEM.beam_energy"]?.value.number
            ?? signal.metadata["Acquisition_instrument.SEM.beam_energy"]?.value.number
        meta.beamEnergyKeV = beam.flatMap { $0 > 0 ? $0 : nil }
        return LoadedSpectrumImage(image: image, metadata: meta,
                                   energyAxis: EnergyAxis(offset: axis.offset * toKeV, scale: axis.scale * toKeV, size: channels))
    }
}
