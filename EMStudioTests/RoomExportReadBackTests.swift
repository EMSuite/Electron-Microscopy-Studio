//
//  RoomExportReadBackTests.swift
//  What the EDS, EELS, Patterns, Indexing and Maps rooms put on disk for the person, each written through the call its Export item
//  makes (`RoomExports`) into a temporary folder and read back as another program reads it (`WrittenFile`). Only the kinds no other
//  test read back are here: the EDS room's ten, the EELS room's results, regions, per-pixel, method, maps (PNG, SVG) and spectrum PDF,
//  the Maps room's PDF, histogram and texture, the Patterns room's metadata and the Indexing room's results.
//

import DiffractoOrientation
import FormatoCore
import FormatoMSA
import Foundation
import ShellEDXModel
import ShellExport
import ShellSpectroscopy
import SpectroEDX
import SpectroEELS
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class RoomExportReadBackTests: XCTestCase {

    private static let steel = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures/ebsd-sdss-ferrite-austenite.ang")

    /// A window whose exports go into a folder of its own, made by the first write and removed when the test ends.
    @MainActor private func window() -> (state: AppState, folder: URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("RoomExportReadBackTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return (AppState(launch: LaunchOptions(arguments: ["--export-dir", folder.path])), folder)
    }

    /// The file the status line says the last export wrote, its name ending as asked.
    @MainActor private func exported(_ ending: String, by state: AppState, into folder: URL, line: UInt = #line) throws -> URL {
        let said = state.statusText
        XCTAssertTrue(said.hasPrefix("Exported ") && said.hasSuffix(ending), "\(said), not a file ending in \(ending)", line: line)
        let url = folder.appendingPathComponent(String(said.dropFirst("Exported ".count)))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "\(said), but no such file", line: line)
        return url
    }

    // MARK: EDS

    /// The demo spectrum image, quantified, with one region pinned: its four texts are the session's, its spectrum's channels are the
    /// spectrum's, and its figures are pictures and vectors with their titles as text. Red under: a kind falling through to no bytes,
    /// one kind's bytes under another's name, or a text cut on the way to the file.
    @MainActor func testTheEDSFilesReadBack() async throws {
        let (state, folder) = window()
        let session = state.edx
        await session.bind(DemoDocuments.edx()).value
        await session.settled()
        await session.quantify()?.value
        await session.settled()
        XCTAssertNotNil(session.fit, session.fitFailure ?? "setup: no fit")
        session.pinRegion()
        await session.settled()

        func write(_ kind: EDXExportKind, _ ending: String) async throws -> URL {
            await RoomExports.eds(kind, appState: state).value
            return try exported(ending, by: state, into: folder)
        }
        let results = try WrittenFile.table(try await write(.results, " quantification.csv"))
        XCTAssertEqual(results.textWithoutRecord, session.resultsCSV)
        XCTAssertFalse(results.rows.isEmpty)
        let spectrum = try WrittenFile.table(try await write(.spectrum, " spectrum.csv"))
        XCTAssertEqual(spectrum.textWithoutRecord, session.spectrumCSV)
        XCTAssertEqual(spectrum.rows.count, session.spectrumCounts.count, "one row a channel")
        let pins = try WrittenFile.table(try await write(.pins, " pins.csv"))
        let pinned = await session.pinsCSV()
        XCTAssertEqual(pins.textWithoutRecord, pinned)
        XCTAssertEqual(pins.rows.count, 1, "the one region pinned")
        let method = try await write(.method, " method.json")
        XCTAssertFalse(try WrittenFile.object(method).isEmpty)
        XCTAssertEqual(try String(contentsOf: method, encoding: .utf8), session.methodJSON)

        let msa = try await write(.spectrumMSA, " spectrum.msa")
        let signal = try MSAReader.parse(bytes: Data(contentsOf: msa), fileName: msa.lastPathComponent).signal
        XCTAssertEqual(signal.data.doubles(), session.spectrumCounts.map { Double($0) })

        let maps = try WrittenFile.picture(try await write(.mapsPNG, " maps.png"))
        XCTAssertGreaterThan(min(maps.width, maps.height), 100, "\(maps)")
        let mapsPage = try WrittenFile.page(try await write(.mapsPDF, " maps.pdf"))
        XCTAssertFalse(mapsPage.text.isEmpty, "the maps' titles are text")
        let mapsVector = try WrittenFile.vector(try await write(.mapsSVG, " maps.svg"))
        XCTAssertGreaterThanOrEqual(mapsVector.pictures, session.shownTiles.count, "one picture a map")
        XCTAssertFalse(mapsVector.text.isEmpty)
        let spectrumPage = try WrittenFile.page(try await write(.spectrumPDF, " spectrum.pdf"))
        XCTAssertEqual(spectrumPage.widthMM, 90, accuracy: 0.1)
        XCTAssertFalse(spectrumPage.text.isEmpty, "the axes' titles are text")
        let spectrumVector = try WrittenFile.vector(try await write(.spectrumSVG, " spectrum.svg"))
        XCTAssertEqual(spectrumVector.width, "90mm")
        XCTAssertEqual(spectrumVector.pictures, 0, "the spectrum is a path, not a picture of the plot")
        XCTAssertFalse(spectrumVector.text.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 10)
    }

    // MARK: EELS

    /// The demo spectrum image with carbon fitted: the results, the per-pixel thickness, the method and the figures, then one region's
    /// row. Red under: a kind falling through to no bytes, one kind's bytes under another's name, or the record left out.
    @MainActor func testTheEELSFilesReadBack() async throws {
        let (state, folder) = window()
        let session = state.eels
        await session.bind(try DemoDocuments.eels()).value
        await session.settled()
        session.toggleEdge(.carbonK)
        await session.run().value
        await session.settled()
        XCTAssertNotNil(session.model, session.failure ?? session.fitRefusal ?? "setup: no fit")

        func write(_ kind: EELSExportKind, _ ending: String) async throws -> URL {
            await RoomExports.eels(kind, appState: state).value
            return try exported(ending, by: state, into: folder)
        }
        let results = try WrittenFile.table(try await write(.results, " results.csv"))
        XCTAssertEqual(results.textWithoutRecord, session.resultsCSV)
        XCTAssertEqual(results.rows.count, 1, "the one edge fitted")
        XCTAssertEqual(results.record?.exportKind, "eels-results")
        let pixels = try WrittenFile.table(try await write(.diagnostics, " thickness.csv"))
        XCTAssertEqual(pixels.textWithoutRecord, session.diagnosticsCSV)
        XCTAssertEqual(pixels.rows.count, DemoDocuments.Truth.eelsSide * DemoDocuments.Truth.eelsSide, "one row a pixel")
        XCTAssertEqual(pixels.record?.exportKind, "eels-diagnostics")
        let method = try await write(.method, " thickness method.json")
        XCTAssertFalse(try WrittenFile.object(method).isEmpty)
        XCTAssertEqual(try String(contentsOf: method, encoding: .utf8), session.methodJSON)

        let mapsURL = try await write(.mapsPNG, " maps.png")
        let maps = try WrittenFile.picture(mapsURL)
        XCTAssertGreaterThan(min(maps.width, maps.height), 100, "\(maps)")
        XCTAssertEqual(ExportMethods.record(inPNG: try Data(contentsOf: mapsURL))?.exportKind, "eels-mapsPNG")
        let mapsVector = try WrittenFile.vector(try await write(.mapsSVG, " maps.svg"))
        XCTAssertGreaterThanOrEqual(mapsVector.pictures, 1)
        XCTAssertEqual(mapsVector.record?.exportKind, "eels-mapsSVG")
        let page = try WrittenFile.page(try await write(.spectrumPDF, " spectrum.pdf"))
        XCTAssertEqual(page.widthMM, 90, accuracy: 0.1)
        XCTAssertTrue(page.text.contains("Energy loss (eV)"), page.text)
        XCTAssertEqual(page.record?.exportKind, "eels-spectrumPDF")

        session.drawRegion(.rectangle(PixelRect(x0: 0, y0: 0, x1: 4, y1: 4)))
        await session.settled()
        let regions = try WrittenFile.table(try await write(.regions, " regions.csv"))
        XCTAssertEqual(regions.textWithoutRecord, session.regionsCSV)
        XCTAssertEqual(regions.columns.prefix(4), ["region", "pixels", "i_total", "t_over_lambda"])
        XCTAssertEqual(regions.rows.count, 1)
        XCTAssertEqual(regions.rows.first?.components(separatedBy: ",").prefix(2), ["\"Region 1\"", "16"])
        XCTAssertEqual(regions.record?.exportKind, "eels-regions")
    }

    // MARK: Maps

    /// The two-phase steel's map as a PDF, its histogram and its texture (the map's PNG and SVG and the grain table are read back in
    /// `MapsRoomTests` and `MapsAnalysisTests`). Red under: the PDF item writing the PNG, a histogram's bins lost, or a record left out.
    @MainActor func testTheMapPDFTheHistogramAndTheTextureReadBack() async throws {
        let (state, folder) = window()
        let session = state.maps
        await session.open(url: Self.steel).value
        await session.segment().value
        let analysis = try XCTUnwrap(session.analysis)
        await session.showTexture().value
        XCTAssertNotNil(session.texture, "setup: no texture")
        try await waitUntil("the map's picture and colour keys", seconds: 20) { session.raster != nil && !session.keys.isEmpty }

        await RoomExports.maps(.mapPDF, appState: state).value
        let page = try WrittenFile.page(try exported(".pdf", by: state, into: folder))
        XCTAssertEqual(page.widthMM, 90, accuracy: 0.1)
        XCTAssertFalse(page.text.isEmpty, "the scale bar and the keys' labels are text")
        XCTAssertEqual(page.record?.exportKind, "maps-map-pdf")
        XCTAssertEqual(page.record?.sources.map(\.fileName), [Self.steel.lastPathComponent])

        state.mapsRoom.histogramKind = .gos
        await RoomExports.maps(.histogram, appState: state).value
        let bins = try WrittenFile.table(try exported(" histogram GOS.csv", by: state, into: folder))
        XCTAssertEqual(bins.columns, ["gos_low_deg", "gos_high_deg", "count"])
        let counts = (session.histogram(.gos) ?? analysis.histogram(.gos)).counts
        XCTAssertEqual(bins.rows.map { $0.components(separatedBy: ",").last }, counts.map { "\($0)" })
        XCTAssertEqual(bins.record?.room, "maps")

        await RoomExports.maps(.texture, appState: state).value
        let texture = try exported(".png", by: state, into: folder)
        XCTAssertTrue(texture.lastPathComponent.contains(" texture "), texture.lastPathComponent)
        let size = try WrittenFile.picture(texture)
        XCTAssertGreaterThan(min(size.width, size.height), 100, "\(size)")
        XCTAssertEqual(ExportMethods.record(inPNG: try Data(contentsOf: texture))?.exportKind, "maps-texture-png")
    }

    // MARK: Patterns and Indexing

    /// The demo scan's metadata as JSON and, once Index has run, its results as CSV, one row for each point of the scan. Red under: the
    /// metadata of another dataset, or points lost from the results.
    @MainActor func testTheScansMetadataAndTheIndexingResultsReadBack() async throws {
        let (state, folder) = window()
        let ebsd = state.ebsd
        await ebsd.bind(try DemoDocuments.ebsd()).value
        try await waitUntil("the demo scan's passes to end", seconds: 30) { !ebsd.isMapping && !ebsd.isComputingMean && !ebsd.isProcessing }
        let dataset = try XCTUnwrap(ebsd.dataset)
        await RoomExports.patterns(.metadataJSON, appState: state).value
        let metadata = try WrittenFile.object(try exported(" metadata.json", by: state, into: folder))
        XCTAssertEqual(metadata["file"] as? String, ebsd.document?.fileName)
        XCTAssertEqual(metadata["scan_shape"] as? [Int], [dataset.scanRows, dataset.scanColumns])
        XCTAssertEqual(metadata["pattern_shape"] as? [Int], [dataset.patternRows, dataset.patternColumns])

        state.navigation.workspaceArea = .indexing
        await state.indexing.index().value
        let run = try XCTUnwrap(state.indexing.result)
        await RoomExports.indexing(.resultsCSV, appState: state).value
        let results = try WrittenFile.table(try exported(" indexing results.csv", by: state, into: folder))
        XCTAssertEqual(results.columns.prefix(8), ["row", "column", "x", "y", "phase", "phi1_deg", "Phi_deg", "phi2_deg"])
        XCTAssertEqual(results.rows.count, dataset.scanRows * dataset.scanColumns, "Index reached \(run.reachedCount) points")
        XCTAssertEqual(results.rows.map { $0.components(separatedBy: ",").prefix(2).joined(separator: " ") },
                       (0..<results.rows.count).map { "\($0 / dataset.scanColumns) \($0 % dataset.scanColumns)" })
    }
}
