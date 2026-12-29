//
//  RippleOpening.swift
//  Role: a Lispix Ripple spectrum image (`.rpl` with its `.raw`) at the app's door (#1403): what Oxford's AZtec and INCA write as "Export raw
//        data". FormatoKit reads the header and the counts (`RippleReader`, RosettaSciIO's `ripple`); this file hands them to the EDS room.
//
//        THE ENERGY SCALE. A `.rpl` can state it (`ev-per-chan`, `depth-scale`), and RosettaSciIO's own files do. Those of AZtec and INCA state
//        only the size and the number type (all public ones found, Zenodo 6566768, 12165684, 21299375). HyperSpy's users then copy the scale from
//        a spectrum of the same measurement (`get_calibration_from` an `.msa`), and so does the app: from the `.msa` of the same name beside the
//        file, else from a spectrum the person chooses, else as typed (`answers`). It is never guessed: a map 100 eV off names other elements.
//
//        THE BEAM ENERGY comes with the scale, from the header, the spectrum or the person: up to 30 kV the map is an SEM's (RosettaSciIO's rule for
//        Bruker and JEOL), so the room gives line intensities and no composition (`SEMEDSOpening.isSEM`).
//

import Darwin
import FormatoCore
import FormatoMSA
import FormatoRipple
import Foundation
import SpectroCore
import Synchronization
import TEMBase

package nonisolated enum RippleOpening {
    package static let fileExtension = "rpl"

    package static func isRipple(path: String) -> Bool { (path as NSString).pathExtension.lowercased() == fileExtension }

    package struct Refusal: Error, LocalizedError, Equatable {
        package let text: String
        package var errorDescription: String? { text }
    }

    // MARK: The energy scale

    /// What turns the channels of a map into energies, and the beam it was recorded with.
    package struct EnergyScale: Equatable, Sendable, Codable {
        /// The energy of the first channel, which can lie below 0.
        package var firstChannelEV: Double
        package var perChannelEV: Double
        package var beamEnergyKeV: Double?
        /// Where it comes from, for the room's Instrument line: "Ni_map.msa", "typed"; nil for the file's own.
        package var source: String?

        package static let typedSource = "typed"

        package init(firstChannelEV: Double, perChannelEV: Double, beamEnergyKeV: Double?, source: String? = nil) {
            self.firstChannelEV = firstChannelEV; self.perChannelEV = perChannelEV; self.beamEnergyKeV = beamEnergyKeV; self.source = source
        }

        /// The scale a person typed, or the sentence that says what is wrong with it.
        package static func typed(perChannelEV: Double?, firstChannelEV: Double?, beamEnergyKeV: Double?) -> Result<EnergyScale, Refusal> {
            guard let perChannelEV, perChannelEV.isFinite, (0.1...1000).contains(perChannelEV) else {
                return .failure(Refusal(text: "Energy per channel is a number of eV above 0, often 5, 10 or 20."))
            }
            guard let firstChannelEV, firstChannelEV.isFinite, abs(firstChannelEV) <= 100_000 else {
                return .failure(Refusal(text: "Energy of the first channel is a number of eV; it can be 0 or below."))
            }
            guard let beamEnergyKeV, beamEnergyKeV.isFinite, (0.1...3000).contains(beamEnergyKeV) else {
                return .failure(Refusal(text: "Beam energy is a number of kV above 0."))
            }
            return .success(EnergyScale(firstChannelEV: firstChannelEV, perChannelEV: perChannelEV, beamEnergyKeV: beamEnergyKeV, source: typedSource))
        }
    }

    /// The scale the person gave for a file, by its standardised path, for the app's life: a room that reads the file again asks nothing.
    /// `isFresh` until the Open it was given for has taken it (`takeFresh`).
    private static let answers = Mutex<[String: (scale: EnergyScale, isFresh: Bool)]>([:])

    /// Keeps the answer for `url`. `fresh` when an Open of the file is still to come, which then does not ask: a tab of its own, the agent door.
    package static func remember(_ scale: EnergyScale, for url: URL, fresh: Bool = false) {
        answers.withLock { $0[url.standardizedFileURL.path] = (scale, fresh) }
    }

    package static func answer(for url: URL) -> EnergyScale? {
        answers.withLock { $0[url.standardizedFileURL.path]?.scale }
    }

    /// Whether the answer for `url` was given for the Open that asks here; it counts once, so the next Open asks again.
    package static func takeFresh(_ url: URL) -> Bool {
        answers.withLock { answers in
            let path = url.standardizedFileURL.path, isFresh = answers[path]?.isFresh == true
            if isFresh { answers[path]?.isFresh = false }
            return isFresh
        }
    }

    /// The scale the header states; nil where it states none that is an energy.
    static func scale(of header: RippleHeader) -> EnergyScale? {
        func number(_ key: String) -> Double? { header[key]?.number.flatMap { $0.isFinite ? $0 : nil } }
        let unit = header["depth-units"]?.text?.lowercased()
        let toEV: Double? = switch unit { case "kev": 1000; case "ev": 1; default: nil }
        // `depth-scale` counts in `depth-units`, `ev-per-chan` in eV whatever they are; RosettaSciIO writes a scale of 1 without a unit for none.
        let perChannel: Double
        if let toEV, let stated = number("depth-scale"), stated > 0 {
            perChannel = stated * toEV
        } else if let stated = number("ev-per-chan"), stated > 0 {
            perChannel = stated
        } else {
            return nil
        }
        return EnergyScale(firstChannelEV: (number("depth-origin") ?? 0) * (toEV ?? 1), perChannelEV: perChannel, beamEnergyKeV: beam(number("beam-energy")))
    }

    private static func beam(_ value: Double?) -> Double? { value.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } }

    /// The scale of the spectrum at `url` (an `.msa`) for a map of `channels` channels. A map can be cut at its upper end (AZtec leaves out the empty
    /// channels), so the spectrum can have more; one with fewer, or with a whole multiple (the map was binned), counts in other channels.
    package static func scale(ofSpectrum url: URL, channels: Int) throws -> EnergyScale {
        let name = url.lastPathComponent
        let signal: FormatoSignal
        do { signal = try MSAReader.read(path: url.path).signal } catch {
            throw Refusal(text: "\(name) could not be read as a spectrum (.msa): \(error.localizedDescription)")
        }
        guard let axis = signal.axes.first, axis.scale.isFinite, axis.scale > 0, axis.offset.isFinite else {
            throw Refusal(text: "\(name) states no energy scale.")
        }
        let toEV: Double
        switch axis.units.lowercased() {
        case "kev": toEV = 1000
        case "ev": toEV = 1
        default: throw Refusal(text: "\(name) does not say whether its energy scale is in eV or keV.")
        }
        guard axis.size >= channels, axis.size == channels || !axis.size.isMultiple(of: channels) else {
            throw Refusal(text: "\(name) has \(axis.size) channels and the map \(channels), so its energy scale is not the map’s.")
        }
        return EnergyScale(firstChannelEV: axis.offset * toEV, perChannelEV: axis.scale * toEV,
                           beamEnergyKeV: beam(signal.metadata["Acquisition_instrument.TEM.beam_energy"]?.value.number
                               ?? signal.metadata["Acquisition_instrument.SEM.beam_energy"]?.value.number), source: name)
    }

    /// The scale found without asking: the header's, else that of the `.msa` of the same name beside the file where it is one of this map.
    static func foundScale(_ file: RippleFile) -> EnergyScale? {
        if let own = scale(of: file.header) { return own }
        let stem = file.url.deletingPathExtension()
        for ext in ["msa", "MSA"] {
            let beside = stem.appendingPathExtension(ext)
            guard access(beside.path, R_OK) == 0, let scale = try? scale(ofSpectrum: beside, channels: file.header.depth) else { continue }
            return scale
        }
        return nil
    }

    // MARK: The file

    /// What an Open needs to know of a `.rpl` before it is read.
    package struct Look: Equatable, Sendable {
        package let width: Int, height: Int, channels: Int
        /// The bytes of the counts in the `.raw`.
        package let bytes: Int
        /// No scale in the file or beside it: the person is asked.
        package let asksForScale: Bool
    }

    /// The header and the `.raw`'s size only. Throws the sentence that refuses the file.
    package static func look(url: URL) throws -> Look {
        let file = try read(url: url), header = file.header
        return Look(width: header.width, height: header.height, channels: header.depth,
                    bytes: header.width * header.height * header.depth * header.dataType.byteSize, asksForScale: foundScale(file) == nil)
    }

    /// The bytes of the counts of the map at `path`; nil for any other file and for one that is refused.
    package static func countBytes(path: String) -> UInt64? {
        guard isRipple(path: path), let look = try? look(url: URL(fileURLWithPath: path)) else { return nil }
        return UInt64(look.bytes)
    }

    /// The file with the counts of the `.rpl` at `url`: the `.raw` of its name.
    package static func rawFile(of url: URL) -> URL {
        let stem = url.deletingPathExtension(), lower = stem.appendingPathExtension("raw"), upper = stem.appendingPathExtension("RAW")
        return FileManager.default.fileExists(atPath: lower.path) || !FileManager.default.fileExists(atPath: upper.path) ? lower : upper
    }

    /// The header read and its `.raw` found and long enough. A spectrum image or a refusal in words.
    private static func read(url: URL) throws -> RippleFile {
        let name = url.lastPathComponent, raw = rawFile(of: url)
        let descriptor = Darwin.open(raw.path, O_RDONLY | O_NONBLOCK), why = errno
        if descriptor >= 0 {
            close(descriptor)
        } else {
            let holds = "\(name) is only the header of a map; its counts are in \(raw.lastPathComponent)"
            throw Refusal(text: why == EPERM || why == EACCES
                ? "\(holds), which \(AppName.display) was not given access to."
                : "\(holds), which is not beside it. Keep the two files together in one folder.")
        }
        let file: RippleFile
        do { file = try RippleReader.read(url: url) } catch let error as FormatoReadError {
            // The kit names the reference's rule for a developer; the person reads what is wrong with the file.
            throw Refusal(text: error.localizedDescription.replacingOccurrences(of: " (RosettaSciIO raises)", with: ""))
        }
        guard file.header.depth > 1 else { throw Refusal(text: "\(name) holds a single image, not spectra: the EDS room opens spectrum images.") }
        guard file.header["signal"]?.text?.uppercased().hasPrefix("EELS") != true else {
            throw Refusal(text: "\(name) holds EELS spectra. Only EDS maps are read from a Ripple file; HyperSpy can save it as .hspy, which opens in the EELS room.")
        }
        let unit = file.header["depth-units"]?.text ?? ""
        guard ["", "<undefined>", "ev", "kev"].contains(unit.lowercased()) else {
            throw Refusal(text: "\(name) states its spectra in \(unit), not in energies: the EDS room opens maps of X-ray counts.")
        }
        return file
    }

    /// The spectrum image for the EDS room, its counts at 16 bits where the file stores no wider ones. Whole-file work: run it off the main actor;
    /// it stops with `CancellationError` when its task is cancelled. Throws where no scale is known (`answer`).
    package static func open(url: URL, progress: (@Sendable (Double) -> Void)? = nil) throws -> LoadedSpectrumImage {
        let name = url.lastPathComponent, file = try read(url: url), header = file.header
        guard let scale = foundScale(file) ?? answer(for: url) else {
            throw Refusal(text: "\(name) does not state its energy scale. Open it with File > Open, which asks for it.")
        }
        var meta = SpectrumImageMetadata(fileName: name, filePath: url.path, scanWidth: header.width, scanHeight: header.height, channelCount: header.depth,
                                         energyOffsetEV: scale.firstChannelEV, energyDispersionEV: scale.perChannelEV)
        if let step = header["width-scale"]?.number, step.isFinite, step > 0, let unit = header["width-units"]?.text, !unit.isEmpty, unit != "<undefined>" {
            meta.scanPixelSize = step
            meta.scanPixelUnit = unit
        }
        meta.beamEnergyKeV = scale.beamEnergyKeV
        meta.instrument = instrument(scale, signal: header["signal"]?.text)
        func angle(_ key: String) -> Double? { header[key]?.number.flatMap { $0.isFinite ? $0 : nil } }
        meta.alphaTiltDegrees = angle("tilt-stage")
        if angle("elevation-angle") != nil || angle("azimuth-angle") != nil || angle("live-time") != nil {
            meta.detectors = [SpectrumDetectorSegment(name: "EDS", azimuthDegrees: angle("azimuth-angle"), elevationDegrees: angle("elevation-angle"),
                                                      liveTime: angle("live-time"), realTime: nil)]
        }
        return LoadedSpectrumImage(image: try counts(file, progress: progress), metadata: meta,
                                   energyAxis: EnergyAxis(offset: scale.firstChannelEV / 1000, scale: scale.perChannelEV / 1000, size: header.depth),
                                   scanImage: nil)
    }

    /// "Ripple file, energy scale from Ni_map.msa (SEM)": the room's Instrument line says whose scale it is, and `isSEM` reads its end. A header that names the
    /// mode itself (HyperSpy's `EDS_SEM`, `EDS_TEM`) is taken at its word, else the beam energy tells it.
    static func instrument(_ scale: EnergyScale, signal: String?) -> String {
        let whose = switch scale.source {
        case nil: ""
        case EnergyScale.typedSource: ", energy scale typed"
        case let source?: ", energy scale from \(source)"
        }
        let mode: String? = switch signal?.uppercased() {
        case "EDS_SEM": "SEM"
        case "EDS_TEM": "TEM"
        default: scale.beamEnergyKeV.map { $0 > 30 ? "TEM" : "SEM" }
        }
        return "Ripple file" + whose + (mode.map(SEMEDSOpening.modeSuffix) ?? "")
    }

    // MARK: The counts

    /// The most bytes read in one piece.
    private static let pieceBytes = 64 << 20

    /// The counts as pixels of spectra, whichever way the file lies (spectrum after spectrum, or an image for each channel).
    private static func counts(_ file: RippleFile, progress: (@Sendable (Double) -> Void)?) throws -> DenseSpectrumImage {
        let header = file.header, ny = header.height, nx = header.width, channels = header.depth, total = ny * nx * channels
        switch header.dataType {
        case .uint8, .int8, .uint16, .int16:
            let values = try [UInt16](unsafeUninitializedCapacity: total) { out, count in
                out.initialize(repeating: 0)
                count = total
                try fill(out, file, progress: progress)
            }
            return DenseSpectrumImage(ny: ny, nx: nx, channels: channels, counts16: values)
        default:
            let values = try [UInt32](unsafeUninitializedCapacity: total) { out, count in
                out.initialize(repeating: 0)
                count = total
                try fill(out, file, progress: progress)
            }
            return DenseSpectrumImage(ny: ny, nx: nx, channels: channels, counts: values)
        }
    }

    private static func fill<Count: FixedWidthInteger & UnsignedInteger>(_ out: UnsafeMutableBufferPointer<Count>, _ file: RippleFile,
                                                                         progress: (@Sendable (Double) -> Void)?) throws {
        let header = file.header, pixels = header.width * header.height, channels = header.depth, name = file.url.lastPathComponent
        let isBySpectrum = header.recordBy == .vector
        // The file's slowest dimension is read in pieces; the kit's array leaves out the dimensions of 1.
        let shape = isBySpectrum ? [header.height, header.width, channels] : [channels, header.height, header.width]
        let slow = shape[0], rest = shape[1] * shape[2]
        let step = max(1, pieceBytes / max(1, rest * header.dataType.byteSize))
        for first in stride(from: 0, to: slow, by: step) {
            try Task.checkCancellation()
            let count = min(step, slow - first)
            let kept = shape.indices.filter { shape[$0] > 1 }
            let piece: FormatoArray
            do {
                piece = try file.signal.array.read(start: kept.map { $0 == 0 ? first : 0 }, count: kept.map { $0 == 0 ? count : shape[$0] })
            } catch let error as FormatoReadError { throw Refusal(text: error.localizedDescription) }
            // Where value `i` of the piece belongs: one after another, or value `i` of channel `first + i / pixels` at its pixel's spectrum.
            func place(_ i: Int) -> Int { isBySpectrum ? first * rest + i : (i % pixels) * channels + first + i / pixels }
            try store(piece, in: out, name: name, at: place)
            progress?(Double(first + count) / Double(slow))
        }
    }

    /// The values of `piece` as whole counts, each at its place.
    private static func store<Count: FixedWidthInteger & UnsignedInteger>(_ piece: FormatoArray, in out: UnsafeMutableBufferPointer<Count>, name: String,
                                                                          at place: (Int) -> Int) throws {
        func take<Stored: FixedWidthInteger>(_: Stored.Type) throws {
            var isNegative = false
            piece.bytes.withUnsafeBytes { raw in
                for i in 0..<piece.count {
                    let value = Stored(littleEndian: raw.loadUnaligned(fromByteOffset: i * MemoryLayout<Stored>.size, as: Stored.self))
                    if value < 0 { isNegative = true }
                    out[place(i)] = Count(truncatingIfNeeded: value)
                }
            }
            if isNegative { throw negative(name) }
        }
        switch piece.dataType {
        case .uint8: try take(UInt8.self)
        case .int8: try take(Int8.self)
        case .uint16: try take(UInt16.self)
        case .int16: try take(Int16.self)
        default:
            for (i, value) in piece.doubles().enumerated() {
                guard value.isFinite, value >= 0, value <= Double(UInt32.max) else { throw negative(name) }
                let whole = value.rounded()
                guard abs(value - whole) <= 1e-6 * max(1, value) else {
                    throw Refusal(text: "\(name) holds fractional values: it is not a map of counts (normalised, averaged or scaled), and the EDS room "
                                      + "works on whole counts.")
                }
                out[place(i)] = Count(whole)
            }
        }
    }

    private static func negative(_ name: String) -> Refusal {
        Refusal(text: "\(name) holds values that are no counts: negative, not finite or above \(UInt32.max).")
    }

    // MARK: The question

    package static func askTitle(names: [String]) -> String {
        names.count == 1 ? "What is the energy scale of \(names[0])?" : "What is the energy scale of these \(names.count) maps?"
    }

    package static let askDetail = "The export states no energies. A spectrum of the same measurement saved as .msa has the scale: AZtec and INCA write one. "
        + "Saved under the map’s name in the same folder, it is found without asking."
}
