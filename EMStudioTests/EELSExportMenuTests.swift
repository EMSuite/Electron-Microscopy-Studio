//
//  EELSExportMenuTests.swift
//  The EELS room's exports (#259): `ExportSnapshot.eelsAvailability` answers only in the EELS room with a spectrum image and enables
//  each file by its own fact, and an export writes through the room's own (`RoomExports.eels`). The list is RoomExportListTests'.
//

import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class EELSExportMenuTests: XCTestCase {

    /// The items are listed only in the EELS room with a spectrum image, and each follows its own fact. Red under: the items
    /// listed in another room or with nothing open; an item enabled by another's fact.
    @MainActor func testTheRuleListsTheItemsOnlyInTheEELSRoomAndEnablesEachByItsOwnFact() {
        func rule(area: WorkspaceArea = .eels, image: Bool = true, spectrum: Bool = true, map: Bool = true, edges: Int = 2,
                  method: Bool = true, regions: Int = 1) -> EELSExportAvailability? {
            ExportSnapshot.eelsAvailability(area: area, hasSpectrumImage: image, hasSpectrum: spectrum, hasThicknessMap: map,
                                            fittedEdges: edges, hasMethodRecord: method, regionRows: regions)
        }
        XCTAssertEqual(rule(), EELSExportAvailability(spectrum: true, maps: true, perPixel: true, results: true, method: true, regions: true))
        for area in WorkspaceArea.allCases where area != .eels {
            XCTAssertNil(rule(area: area), "\(area.title) lists no EELS export")
        }
        XCTAssertNil(rule(image: false), "the EELS room with nothing open lists none")
        XCTAssertEqual(rule(spectrum: false),
                       EELSExportAvailability(spectrum: false, maps: true, perPixel: true, results: true, method: true, regions: true))
        XCTAssertEqual(rule(map: false),
                       EELSExportAvailability(spectrum: true, maps: false, perPixel: false, results: true, method: true, regions: true))
        XCTAssertEqual(rule(edges: 0),
                       EELSExportAvailability(spectrum: true, maps: true, perPixel: true, results: false, method: true, regions: true))
        XCTAssertEqual(rule(method: false),
                       EELSExportAvailability(spectrum: true, maps: true, perPixel: true, results: true, method: false, regions: true))
        // A file with only a core loss has its maps and no t/λ to write pixel by pixel (#1385), and the list says why.
        let coreOnly = ExportSnapshot.eelsAvailability(area: .eels, hasSpectrumImage: true, hasSpectrum: true, hasThicknessMap: true, fittedEdges: 0,
                                                       hasMethodRecord: true, regionRows: 0, onlyCoreLoss: true)
        XCTAssertEqual(coreOnly?.maps, true)
        XCTAssertEqual(RoomExportList.eelsBlocker(.diagnostics, coreOnly), "This file holds no low loss")
        XCTAssertNil(RoomExportList.eelsBlocker(.mapsPNG, coreOnly))
        XCTAssertEqual(RoomExportList.eelsBlocker(.diagnostics, rule(map: false)), "Run first")
        XCTAssertEqual(rule(regions: 0),
                       EELSExportAvailability(spectrum: true, maps: true, perPixel: true, results: true, method: true, regions: false))
    }

    /// Each kind reads its own flag: the spectrum files the spectrum's, the maps and the per-pixel table the thickness map's. Red under:
    /// a kind on another's flag.
    func testEveryKindReadsItsOwnFlag() {
        let flags: [(EELSExportAvailability, Set<EELSExportKind>)] = [
            (EELSExportAvailability(spectrum: true, maps: false, perPixel: false, results: false, method: false, regions: false),
             [.spectrum, .spectrumMSA, .spectrumPDF, .spectrumSVG]),
            (EELSExportAvailability(spectrum: false, maps: true, perPixel: true, results: false, method: false, regions: false),
             [.mapsPNG, .mapsPDF, .mapsSVG, .diagnostics]),
            (EELSExportAvailability(spectrum: false, maps: false, perPixel: false, results: true, method: false, regions: false), [.results]),
            (EELSExportAvailability(spectrum: false, maps: false, perPixel: false, results: false, method: true, regions: false), [.method]),
            (EELSExportAvailability(spectrum: false, maps: false, perPixel: false, results: false, method: false, regions: true), [.regions]),
        ]
        for (availability, enabled) in flags {
            XCTAssertEqual(Set(EELSExportKind.allCases.filter { availability.isEnabled($0) }), enabled)
        }
    }

    /// The window's rule on the demo spectrum image: nothing outside the EELS room; in it the spectrum, the thickness map the open
    /// makes and its method are on, and the results and the regions stay off until an edge is fitted and a region kept.
    /// Red under: the rule reading another session's facts.
    @MainActor func testTheWindowsRuleFollowsTheRoomAndTheSession() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        state.navigation.workspaceArea = .eels
        XCTAssertNil(ExportSnapshot.eelsAvailability(of: state), "no spectrum image yet")
        await state.eels.bind(try DemoDocuments.eels()).value
        await state.eels.settled()
        state.navigation.workspaceArea = .image
        XCTAssertNil(ExportSnapshot.eelsAvailability(of: state), "another room lists none")
        state.navigation.workspaceArea = .eels
        let opened = try XCTUnwrap(ExportSnapshot.eelsAvailability(of: state))
        XCTAssertTrue(opened.spectrum)
        XCTAssertTrue(opened.maps, state.eels.failure ?? "no thickness map")
        XCTAssertTrue(opened.method)
        XCTAssertFalse(opened.results, "no edge is fitted")
        XCTAssertFalse(opened.regions)
    }

    /// A menu export is the room's own: with a journey's export folder, Export Spectrum CSV… writes the room's file there and the
    /// status line says so. Red under: the call not reaching the room's export, or not passing the export folder.
    @MainActor func testAMenuExportWritesThroughTheRoomsOwnExport() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("EELSExportMenuTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let state = AppState(launch: LaunchOptions(arguments: ["--export-dir", folder.path]))
        await state.eels.bind(try DemoDocuments.eels()).value
        await state.eels.settled()
        await RoomExports.eels(.spectrum, appState: state).value
        XCTAssertEqual(state.statusText, "Exported Demo EELS spectrum.csv")
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Demo EELS spectrum.csv").path))
    }

    /// The figures (#902): Spectrum SVG… writes the spectrum as one path with live text, Maps PDF… the maps as a PDF, both under the
    /// room's names. Red under: a figure kind falling through to no bytes, or written under the PNG's type.
    @MainActor func testTheFiguresAreVectors() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("EELSFigures-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let state = AppState(launch: LaunchOptions(arguments: ["--export-dir", folder.path]))
        await state.eels.bind(try DemoDocuments.eels()).value
        await state.eels.settled()
        await RoomExports.eels(.spectrumSVG, appState: state).value
        XCTAssertEqual(state.statusText, "Exported Demo EELS spectrum.svg")
        let svg = try String(contentsOf: folder.appendingPathComponent("Demo EELS spectrum.svg"), encoding: .utf8)
        XCTAssertTrue(svg.contains("<path"), "the spectrum is a path")
        XCTAssertTrue(svg.contains("Energy loss (eV)"), "its titles are text")
        XCTAssertFalse(svg.contains("<image"), "no picture of the plot")
        await RoomExports.eels(.mapsPDF, appState: state).value
        XCTAssertEqual(state.statusText, "Exported Demo EELS maps.pdf")
        let pdf = try Data(contentsOf: folder.appendingPathComponent("Demo EELS maps.pdf"))
        XCTAssertEqual(Array(pdf.prefix(4)), Array("%PDF".utf8))
    }
}
