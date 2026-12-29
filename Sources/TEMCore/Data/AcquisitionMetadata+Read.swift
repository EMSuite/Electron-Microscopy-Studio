//
//  AcquisitionMetadata+Read.swift
//  Role: the one entry point that describes a FILE: `AcquisitionMetadata.read(path:)` picks the format reader by the
//        extension, as `ImageOpening.openNow` picks the image reader, and returns what the file records. The three
//        format readers are FormatoKit's (`tiff(data:)`, `mrc(data:)`, `dm(numbers:strings:)`, `velox(_:)`); this file only
//        reaches them from a path. Checked by tools/parity/metadata-parity (C1–C5) and
//        AcquisitionMetadataReadTests.
//
//  The readers are FormatoKit's (`AcquisitionMetadata` and the DM/MRC/TIFF/Velox extensions of FormatoCore, FormatoDM,
//  FormatoMRC, FormatoTIFF, FormatoEMD), always with `convention: .app`: this app's rule set (a to g), pinned in the kit.
//  The `MetadataReading`/`AcquisitionMetadata` types and the rules are the kit's; this file is the dispatch only.
//
//  NEVER THROWS. The open has already succeeded when the app asks (`AppState.read` calls both inside one security
//  scope), so a container that cannot be read for its metadata — a corrupt tag tree, a header the metadata reader
//  refuses, a vanished file — reads as EMPTY ("not recorded"), never as an error shown over an image that opened. An
//  unknown extension reads empty too.
//
//  DM (.dm3, .dm4): `DM4Experiment.list(path:)`, then `ImageOpening.shownObject(in:)` — the open's own object
//  rule (its image, else its image stack), so the object described is the object shown and the two cannot drift —
//  then the DM rules over that object's `imageTagNumbers` and `imageTagStrings` (keys relative to
//  `ImageList.N.ImageTags.`). A file with no such object (one the open refuses) reads empty.
//  Velox (.emd): `velox(_:)` on the entry `VeloxImageReader.openedEntry(path:)` names — the open's own rule, or the image of a
//  file of several that the open was asked for.
//  TIFF (.tif, .tiff): the kit's `tiff(data:)` on the file mapped, as the image reader maps it (the Velox XML, the FEI SEM INI,
//  or a DM-saved TIFF's tag 65027), else, as for a .bmp, the text file a Hitachi or JEOL SEM writes beside it (`SEMTextFile`). MRC (.mrc): the kit's `mrc(data:)`, the FEI1/FEI2 extended header. TIA (.ser, .emi): the
//  metadata FormatoTIA gives the series the open shows, from its .emi (`tia(_:)`); a .ser opened alone records nothing.
//
//  Not a field of `CalibratedImage`: that type has about twenty construction sites, and the pixel readers must not
//  depend on the metadata readers. The result travels beside the image (`ImageSession.finishOpen`).
//

import Foundation
import FormatoCore
import FormatoDM
import FormatoEMD
import FormatoMRC
import FormatoTIFF
import TEMImages
import TEMSEM

nonisolated extension AcquisitionMetadata {
    /// What the file at `path` records about how its image was acquired; every field nil ("not recorded") when it
    /// records nothing or cannot be read. Synchronous, reads only headers and tag trees (a TIFF and an MRC file are
    /// mapped, not read whole), so the app calls it beside the open, off the main actor.
    package static func read(path: String, veloxImage: String? = nil) -> AcquisitionMetadata {
        switch (path as NSString).pathExtension.lowercased() {
        case "dm3", "dm4":
            guard let objects = try? DM4Experiment.list(path: path),
                  let shown = ImageOpening.shownObject(in: objects) else { return AcquisitionMetadata() }
            return dm(numbers: shown.imageTagNumbers, strings: shown.imageTagStrings, convention: .app)
        case "tif", "tiff":
            let own = (try? tiff(data: mapped(path), convention: .app)) ?? AcquisitionMetadata()
            // A Hitachi or JEOL SEM writes its record in the text file beside the picture, not in the TIFF.
            return own.isEmpty ? SEMTextFile.beside(path: path)?.metadata ?? own : own
        case "bmp":
            return SEMTextFile.beside(path: path)?.metadata ?? AcquisitionMetadata()
        case "mrc":
            return (try? mrc(data: mapped(path), convention: .app)) ?? AcquisitionMetadata()
        case "emd":
            // The open's own object rule, so the acquisition described is the image shown.
            guard let entry = VeloxImageReader.openedEntry(path: path, image: veloxImage) else { return AcquisitionMetadata() }
            return velox(entry)   // `.rosettaSciIO`: magnification, camera length, exposure and mode are read, not "not read from .emd files yet"
        case "img", "map":
            // A JEOL image or element map: the beam energy and magnification its own tag tree records (`JEOLEDSReader`).
            guard let image = try? JEOLEDSReader.read(url: URL(fileURLWithPath: path)).images.first else { return AcquisitionMetadata() }
            let recorded = EDSMetadata(image.metadata)
            var found = AcquisitionMetadata()
            found.highTensionKV = recorded.beamEnergy.map { MetadataReading($0) }
            found.magnification = recorded.magnification.map { MetadataReading($0) }
            return found
        case "ser", "emi":
            // The series the open shows (`TIAImageReader.series`), with what its .emi records (HyperSpy 2.5.0's mapping, the kit's);
            // a .ser opened alone records nothing.
            guard let chosen = try? TIAImageReader.series(url: URL(fileURLWithPath: path)), chosen.withEMI else { return AcquisitionMetadata() }
            return tia(chosen.signal.metadata)
        default:
            return AcquisitionMetadata()
        }
    }

    /// What a TIA series' metadata records, in the fields the panel shows: HyperSpy's `beam_energy` (kV), `magnification`,
    /// `camera_length` (mm), `microscope`, `acquisition_mode`, the camera's name and exposure (s), and the date and time.
    static func tia(_ metadata: FormatoMetadata) -> AcquisitionMetadata {
        let tem = "Acquisition_instrument.TEM."
        func number(_ key: String) -> Double? {
            guard let entry = metadata[tem + key] else { return nil }
            if let value = entry.value.number { return value.isFinite ? value : nil }
            return entry.value.text.flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }.flatMap { $0.isFinite ? $0 : nil }
        }
        func text(_ key: String) -> String? {
            metadata[key]?.value.text.flatMap { $0.isEmpty ? nil : $0 }
        }
        var found = AcquisitionMetadata()
        found.highTensionKV = number("beam_energy").map { MetadataReading($0) }
        found.magnification = number("magnification").map { MetadataReading($0) }
        found.cameraLengthMM = number("camera_length").map { MetadataReading($0) }
        found.exposureS = number("Detector.Camera.exposure").map { MetadataReading($0) }
        found.instrument = text(tem + "microscope").map { MetadataReading($0) }
        found.mode = text(tem + "acquisition_mode").map { MetadataReading($0) }
        found.detector = text(tem + "Detector.Camera.Name").map { MetadataReading($0) }
        if let date = text("General.date") {
            found.acquired = MetadataReading(text("General.time").map { date + " " + $0 } ?? date)
        }
        return found
    }

    /// The file's bytes, mapped as `TIFFImageReader.read(path:)` and `MRCImageReader.read(path:)` map them.
    private static func mapped(_ path: String) throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: path), options: .alwaysMapped)
    }
}
