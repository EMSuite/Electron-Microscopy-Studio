//
//  ExportSnapshot.swift
//  Role: what the Mac app adds to `ExportSnapshot` (TEMSession: the image's and the profile's export, the same on iPad): the methods
//        records of the other rooms' files, and when the export commands are enabled.
//

import ShellMetal
import ImagoCore
import Foundation
import ShellExport
import SpectroEELS
import TEMCore
import TEMSession

// MARK: - Values

/// Which of the commands is enabled: Export Image… and Export Profile… (the Image room), Export Results… (the Results room).
nonisolated struct ExportAvailability: Sendable, Equatable {
    let image: Bool
    let profile: Bool
    /// The Results room's Export Results…: a file with at least one finished measurement, no read running.
    var results: Bool = false
}

// MARK: - The rules

extension ExportSnapshot {

    /// "macEM 2.1.0 (42) with FormatoKit 0.15.0, ImagoKit 0.9.2, ...": the app and the kits it is built with, so a written file can be
    /// traced to the build that made it (macEM#616).
    nonisolated static func provenance(info: [String: Any]? = Bundle.main.infoDictionary) -> String {
        "\(softwareName(info: info)) with \(CrystalMapAcquisition.kitVersions)"
    }

    /// `text` (a CSV of the selected file's image) with its methods record inside (#817), the record made from the file's source by
    /// `record`; the text as it was when the image is not the selected file's or the file was read from nothing (a demo in memory).
    static func embeddingMethods(in text: String, of image: CalibratedImage, openItems: OpenItems, software: String = softwareName(),
                                 record: (MethodsRecord.Software, MethodsRecord.Source) -> MethodsRecord) -> String {
        guard let item = openItems.selected, item.session.image?.fileName == image.fileName,
              let source = imageSource(of: item, image: image, software: software) else {
            return text
        }
        return (try? ExportMethods.embedding(record(methodsApp(), source), inText: text)) ?? text
    }

    /// The Particles section's CSV with its methods record inside (#817).
    static func particlesCSV(_ report: ParticleReport, image: CalibratedImage, openItems: OpenItems) -> String {
        let text = ParticleFormat.csv(report, scale: ParticleCompute.scale(of: image), fileName: image.fileName)
        return embeddingMethods(in: text, of: image, openItems: openItems) {
            ExportMethods.particleRecord(app: $0, source: $1, settings: report.settings, thresholdValue: report.thresholdValue,
                                         summary: report.summary, databarRows: report.databarRows)
        }
    }

    /// The Diffraction room's readout CSV with its methods record inside (#817).
    static func diffractionCSV(_ analysis: DiffractionAnalysis, image: CalibratedImage, openItems: OpenItems) -> String {
        let header = analysis.exportHeader(image: image), rows = analysis.readout(image: image)
        return embeddingMethods(in: DiffractionExport.text(rows: rows, header: header), of: image, openItems: openItems) {
            ExportMethods.diffractionRecord(app: $0, source: $1, header: header, rows: rows)
        }
    }

    /// The Diffraction room's Spots CSV (#785) with the same methods record inside as its readout CSV.
    static func diffractionSpotsCSV(_ analysis: DiffractionAnalysis, image: CalibratedImage, openItems: OpenItems,
                                    simulation: Bool = false) -> String {
        let header = analysis.exportHeader(image: image), rows = analysis.readout(image: image)
        let text = simulation ? analysis.simulatedSpotsExportText(image: image) : analysis.spotsExportText(image: image)
        return embeddingMethods(in: text, of: image, openItems: openItems) {
            ExportMethods.diffractionRecord(app: $0, source: $1, header: header, rows: rows,
                                            exportKind: simulation ? "diffraction-simulated-spots-csv" : "diffraction-spots-csv")
        }
    }

    /// Whether an EELS export carries a methods record: a CSV or the maps PNG (an MSA's header and the method JSON stay as they are).
    nonisolated static func eelsExportCarriesRecord(fileExtension: String) -> Bool { ["png", "csv"].contains(fileExtension.lowercased()) }

    /// The EELS spectrum image as its methods record names it (#817): the file's SHA-256, streamed in 8 MiB blocks as the SEM rooms'
    /// is, when the file can be read (the same before and after Align, which replaces the cube, not the file); else the cube's stored
    /// counts hashed in place, never widened (#571), at the precision the kind names. Off the main actor: a cube is gigabytes.
    @concurrent nonisolated static func eelsSource(_ loaded: LoadedEELS) async -> MethodsRecord.Source {
        let image = loaded.image, shape = [image.nx, image.ny, image.channels]
        if !loaded.filePath.isEmpty, let print = try? ExportMethods.fingerprint(ofFileAt: URL(fileURLWithPath: loaded.filePath)) {
            return MethodsRecord.Source(fileName: loaded.fileName, byteCount: print.byteCount, fingerprint: print.sha256,
                                        kind: "EELS spectrum image", shape: shape)
        }
        let stored = image.storedCounts
        let held: (sha256: String, bytes: Int, precision: String)
        if let singles = stored.singles {
            held = singles.withUnsafeBytes { (ExportMethods.fingerprint(ofBytes: $0), $0.count, "float32") }
        } else {
            held = stored.withDoubles { buffer in
                let bytes = UnsafeRawBufferPointer(buffer)
                return (ExportMethods.fingerprint(ofBytes: bytes), bytes.count, "float64")
            }
        }
        return MethodsRecord.Source(fileName: loaded.fileName, byteCount: held.bytes, fingerprint: held.sha256,
                                    kind: "EELS spectrum image, counts as held (\(held.precision))", shape: shape)
    }

    /// An EELS room export with its methods record inside (#817), read from the room's method JSON; the bytes come back as they were
    /// when the record cannot be written.
    @concurrent nonisolated static func eelsExport(_ data: Data, exportKind: String, fileExtension: String, source: MethodsRecord.Source,
                                                   methodJSON: String?) async -> Data {
        let record = ExportMethods.eelsRecord(app: methodsApp(), exportKind: exportKind, source: source, methodJSON: methodJSON)
        return (try? ExportMethods.embedding(record, inFileWithExtension: fileExtension, data: data)) ?? data
    }

    /// An SEM room's export with its methods record inside (#817), from the record the session keeps of it: the source file's
    /// fingerprint is read off the main actor (a pattern file is gigabytes). The bytes come back as they were when the source cannot be
    /// read again or the kind holds no record (a method JSON, a `.ctf`): an export never fails for its record.
    @concurrent nonisolated static func semExport(_ data: Data, file: SEMExportedFile, fileExtension: String, sourceURL: URL?,
                                                  sourceKind: String, shape: [Int]) async -> Data {
        guard ["png", "csv", "ang"].contains(fileExtension.lowercased()),
              let record = await semRecord(file, sourceURL: sourceURL, sourceKind: sourceKind, shape: shape) else { return data }
        return (try? ExportMethods.embedding(record, inFileWithExtension: fileExtension, data: data)) ?? data
    }

    /// The methods record of an SEM room's export, its source fingerprinted off the main actor; nil when the source cannot be read
    /// again. A vector figure takes it into its metadata as it is drawn (#902); `semExport` embeds it in a PNG, CSV or `.ang`.
    @concurrent nonisolated static func semRecord(_ file: SEMExportedFile, sourceURL: URL?, sourceKind: String, shape: [Int]) async
        -> MethodsRecord? {
        guard let sourceURL, let print = try? ExportMethods.fingerprint(ofFileAt: sourceURL) else { return nil }
        let source = MethodsRecord.Source(fileName: file.source, byteCount: print.byteCount, fingerprint: print.sha256, kind: sourceKind,
                                          shape: shape)
        let exportKind = "\(file.room) \(file.what)".lowercased().replacingOccurrences(of: " ", with: "-")
        return ExportMethods.semRecord(file, app: methodsApp(), exportKind: exportKind, source: source)
    }

    /// A method record with the app's version under "software" and the kits under "builtWith" (name: version).
    nonisolated static func stampingProvenance(_ json: Data, info: [String: Any]? = Bundle.main.infoDictionary) throws -> Data {
        guard var object = try JSONSerialization.jsonObject(with: json) as? [String: Any] else { return json }
        object["software"] = softwareName(info: info)
        object["builtWith"] = Dictionary(SEMReferenceVersions.builtWith.map { ($0.name, $0.value) }, uniquingKeysWith: { a, _ in a })
        return try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    }

    // MARK: Enabled

    /// The first two commands need an image with its pixels in the Image room, no read running; the second also a profile with
    /// samples selected. Export Results… needs the Results room, an image, no read running and `resultRows` of them.
    /// Exhaustive over the rooms on purpose: a room that is built later decides here whether it exports.
    static func availability(hasImage: Bool, area: WorkspaceArea, isLoading: Bool, profileHasSamples: Bool,
                             resultRows: Int = 0) -> ExportAvailability {
        let inExportingRoom: Bool
        switch area {
        case .image: inExportingRoom = true
        case .fft, .diffraction, .results, .edx, .eels, .patterns, .indexing, .maps: inExportingRoom = false
        }
        let inResultsRoom: Bool
        switch area {
        case .results: inResultsRoom = true
        case .image, .fft, .diffraction, .edx, .eels, .patterns, .indexing, .maps: inResultsRoom = false
        }
        let ready = hasImage && inExportingRoom && !isLoading
        return ExportAvailability(image: ready, profile: ready && profileHasSamples,
                                  results: hasImage && inResultsRoom && !isLoading && resultRows > 0)
    }

    static func availability(of appState: AppState) -> ExportAvailability {
        // The ledger is read only where its count decides something: the Results room.
        let rows = appState.navigation.workspaceArea == .results
            ? appState.openItems.selected.map { appState.resultRows(of: $0).count } ?? 0 : 0
        return availability(hasImage: appState.hasImage, area: appState.navigation.workspaceArea,
                            isLoading: appState.imageSession.isLoading,
                            profileHasSamples: selectedProfile(in: appState.measurements) != nil, resultRows: rows)
    }
}
