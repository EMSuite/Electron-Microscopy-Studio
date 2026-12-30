//
//  PadEDSTests.swift
//  The EDS room of the iPad app: which files the window offers and sends to it, one test per format; an opening that ends at the spectra, or in
//  words with the last file kept; the export by the Mac's own code; and the zoom the frame's buttons and the maps share.
//

#if os(iOS)
import Foundation
import ShellControls
import ShellEDXModel
import ShellLibrary
import ShellSpectroscopy
import SpectroCore
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class PadEDSTests: XCTestCase {
    private static func fixture(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures").appendingPathComponent(name)
    }

    /// The window lists the file's extension, its content goes to the EDS room, and the room holds its spectra when the opening ends.
    @MainActor private func assertOpens(_ url: URL, width: Int, height: Int, channels: Int, line: UInt = #line) async throws {
        let rooms = PadRooms.all(), window = PadRooms(rooms)
        XCTAssertTrue(window.extensions.contains(url.pathExtension.lowercased()), "not offered", line: line)
        let chosen = try window.room(for: FileRouting.inventory(path: url.path), name: url.lastPathComponent)
        XCTAssertTrue(chosen is PadEDS, "goes to \(type(of: chosen))", line: line)
        let room = PadEDS(workStore: nil)
        try await room.open(url)
        let source = try XCTUnwrap(room.session.source, line: line)
        XCTAssertEqual([source.nx, source.ny, source.energyAxis.size], [width, height, channels], line: line)
        XCTAssertTrue(room.hasPicture, line: line)
        XCTAssertNotNil(room.fileID, line: line)
        XCTAssertNil(room.openStage, line: line)
    }

    /// Red under: .emd left out of the window's list, as it was while HDF5 could not be read on iPad.
    @MainActor func testAVeloxFileOpens() async throws {
        let url = Self.fixture("velox-single-spectrum.emd"), read = try EDXOpening.open(url: url)
        try await assertOpens(url, width: 1, height: 1, channels: read.energyAxis.size)
    }

    @MainActor func testAHyperSpyFileOpens() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("DemoData/EDS_SEM_TM002.hspy")
        try await assertOpens(url, width: 1, height: 1, channels: 1024)
    }

    @MainActor func testAnOxfordFileOpens() async throws {
        try await assertOpens(Self.fixture("h5oina-eds-spectrum.h5oina"), width: 4, height: 3, channels: 32)
    }

    /// Red under: a refusal that reaches the person twice, or one that takes the file on screen with it.
    @MainActor func testARefusedFileLeavesTheOneOnScreen() async throws {
        let room = PadEDS(workStore: nil)
        try await room.open(Self.fixture("h5oina-eds-spectrum.h5oina"))
        let before = room.fileID
        do {
            try await room.open(Self.fixture("h5oina-eds-maps.h5oina"))
            XCTFail("opened")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("holds no EDS spectra"), error.localizedDescription)
        }
        XCTAssertNil(room.notice)
        XCTAssertEqual(room.fileID, before)
        XCTAssertEqual(room.session.fileName, "h5oina-eds-spectrum.h5oina")
    }

    /// Red under: the file on screen read again when its row is touched once more, which starts its elements over.
    @MainActor func testTheFileOnScreenIsNotReadAgain() async throws {
        let room = PadEDS(workStore: nil), url = Self.fixture("h5oina-eds-spectrum.h5oina")
        try await room.open(url)
        let before = room.fileID
        try await room.open(url)
        XCTAssertEqual(room.fileID, before)
    }

    /// From the elements to the table as a file: the numbers are the session's own, and Quantify leads to the composition.
    @MainActor func testQuantifyLeadsToTheCompositionAndItsTable() async throws {
        let room = PadEDS(workStore: nil)
        room.openExample()
        await room.session.settled()
        XCTAssertEqual(room.step, .elements)
        room.quantify()
        // It waits for a number still being typed to be taken over.
        for _ in 0..<100 where room.step != .composition { try await Task.sleep(for: .milliseconds(10)) }
        await room.session.settled()
        XCTAssertEqual(room.step, .composition)
        XCTAssertNotNil(room.session.fit, room.session.fitFailure ?? "")
        let entries = PadEDSExportMenu.entries(of: room)
        XCTAssertFalse(entries.contains { $0.export == .sessionReport })
        let table = try XCTUnwrap(entries.first { $0.export == .eds(.results) })
        XCTAssertNil(table.blocker)
        let export = PadExport()
        export.write(table.export, of: room)
        for _ in 0..<500 where export.isWriting { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(export.failure)
        XCTAssertEqual(try String(contentsOf: try XCTUnwrap(export.file), encoding: .utf8), room.session.resultsCSV)
    }

    /// Red under: a button's zoom the maps do not take, or the two handing a rounding difference back and forth for ever.
    @MainActor func testTheButtonsAndTheMapsShareOneZoom() throws {
        let size = CGSize(width: 716, height: 400)
        var pane = ZoomPan()
        pane.step(by: 2, in: size, anchor: CGPoint(x: 100, y: -50))
        let maps = try XCTUnwrap(PadEDSZoom.maps(for: pane, now: MapViewTransform(), in: size))
        XCTAssertNil(PadEDSZoom.pane(for: maps, now: pane, in: size), "the maps say what the buttons said")
        XCTAssertNil(PadEDSZoom.maps(for: pane, now: maps, in: size))
        XCTAssertNotNil(PadEDSZoom.pane(for: MapViewTransform(), now: pane, in: size), "the maps shown whole reach the buttons")
        XCTAssertNil(PadEDSZoom.pane(for: maps, now: pane, in: .zero))
    }
}
#endif
