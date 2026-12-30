//
//  PadEELSTests.swift
//  The EELS room of the iPad app: a file opens in it or is refused in words, the edge's windows follow a finger as the Mac's rules have it and
//  come back by undo, a tapped pixel reaches the spectrum, and Run ends in the Mac's own numbers and table.
//

#if os(iOS)
import CoreGraphics
import Foundation
import ShellSpectroscopy
import ShellUndo
import SpectroEELS
import SwiftUI
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class PadEELSTests: XCTestCase {
    private static func fixture(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures").appendingPathComponent(name)
    }

    @MainActor private func example() async throws -> PadEELS {
        let room = PadEELS(workStore: nil)
        try room.openExample()
        await room.session.settled()
        return room
    }

    /// Red under: the room missing from the window's list.
    @MainActor func testAnEELSFileOpensInItsRoom() async throws {
        let url = Self.fixture("eels-planted.dm4"), window = PadRooms(PadRooms.all())
        XCTAssertTrue(try window.room(for: FileInventory(image: true, eelsSpectrumImage: true), name: "a.dm4") is PadEELS)
        // The planted file holds an EDS cube too, which is the richer one, as on the Mac.
        XCTAssertEqual(FileRouting.inventory(path: url.path).landings.prefix(2), [.eds, .eels])
        let room = PadEELS(workStore: nil)
        try await room.open(url)
        XCTAssertTrue(room.hasPicture)
        XCTAssertNotNil(room.fileID)
        let before = room.fileID
        do {
            try await room.open(Self.fixture("h5oina-eds-spectrum.h5oina"))
            XCTFail("opened")
        } catch { XCTAssertFalse(error is CancellationError) }
        XCTAssertNil(room.notice, "said twice")
        XCTAssertEqual(room.fileID, before, "the file on screen stays")
    }

    @MainActor func testAFingerMovesAWindowAndUndoBringsItBack() async throws {
        let room = try await example(), session = room.session, undo = UndoManager()
        room.undoManager = undo
        let edge = try XCTUnwrap(session.offeredEdges.first)
        session.toggleEdge(edge)
        room.look(at: edge)
        let plot = try XCTUnwrap(session.plot), windows = session.windows(for: edge)
        let frame = PadEELSSpectrumFrame(plot: plot, window: room.state.spectrumWindow, yZoom: 1, isLog: false, layers: [], size: CGSize(width: 900, height: 420))
        for grip in frame.grips(windows) { XCTAssertEqual(frame.handle(at: grip.at, windows: windows), grip.handle) }
        let span = try XCTUnwrap(frame.span(windows.signal))
        XCTAssertEqual(frame.handle(at: CGPoint(x: (span.lowerBound + span.upperBound) / 2, y: frame.area.maxY - 10), windows: windows), .signalBody)
        // Red under: a window end off screen taken hold of at the plot's border.
        let inside = PadEELSSpectrumFrame(plot: plot, window: windows.signal.lowerBound + 5...windows.signal.lowerBound + 15, yZoom: 1, isLog: false, layers: [], size: CGSize(width: 900, height: 420))
        XCTAssertTrue(inside.grips(windows).isEmpty)
        XCTAssertNil(inside.handle(at: CGPoint(x: inside.area.minX + 2, y: inside.area.midY), windows: windows))
        XCTAssertNil(frame.handle(at: CGPoint(x: frame.area.midX, y: frame.area.maxY + 20), windows: windows), "the axis below is not a window")

        let core = try XCTUnwrap(plot.core), moved = windows.moved(.backgroundLower, by: 2, within: core.range)
        XCTAssertNotEqual(moved, windows)
        room.changeWindows(.change(.windows)) { session.setWindows(moved, for: edge) }
        XCTAssertEqual(session.windows(for: edge), moved)
        undo.undo()
        XCTAssertEqual(session.windows(for: edge), windows)
        XCTAssertFalse(session.hasEditedWindows, "the default again, not an edit equal to it")
        undo.redo()
        XCTAssertEqual(session.windows(for: edge), moved)
        // Red under: a step that brings windows back after Start Over.
        session.resetAllWindows()
        undo.undo()
        XCTAssertFalse(session.hasEditedWindows)
    }

    /// Red under: the tapped pixel left out, as while only a held key showed it.
    @MainActor func testATappedPixelJoinsTheSpectrum() async throws {
        let room = try await example()
        room.state.probePixel = EELSHoverPixel(x: 3, y: 2)
        XCTAssertEqual(room.state.spectrumPixel, EELSHoverPixel(x: 3, y: 2))
        XCTAssertTrue(EELSLowerPane.layers(room.session, pixel: room.state.spectrumPixel, scheme: .dark).contains { $0.isTemporary })
        room.state.reset()
        XCTAssertNil(room.state.probePixel)
    }

    @MainActor func testRunLeadsToTheTableAsAFile() async throws {
        let room = try await example(), session = room.session
        XCTAssertEqual(room.step, session.workingCoreLoss == nil ? .thickness : .edges)
        for edge in Truth.edges(session) { session.toggleEdge(edge) }
        session.setBeamEnergy(200); session.setConvergence(10); session.setCollection(20)
        XCTAssertNil(session.fitBlocker)
        room.run()
        for _ in 0..<200 where room.step != .fit { try await Task.sleep(for: .milliseconds(10)) }
        await session.settled()
        XCTAssertEqual(room.step, .fit)
        XCTAssertNotNil(session.model, session.failure ?? session.fitRefusal ?? "")
        let export = PadExport()
        for kind in [EELSExportKind.results, .spectrum, .mapsPNG, .mapsPDF, .spectrumMSA, .diagnostics, .method] {
            export.write(.eels(kind), of: room)
            for _ in 0..<1000 where export.isWriting { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertNil(export.failure, "\(kind)")
            XCTAssertGreaterThan(try Data(contentsOf: try XCTUnwrap(export.file)).count, 100, "\(kind)")
        }
        export.write(.hyperSpyCoreLoss, of: room)
        for _ in 0..<1000 where export.isWriting { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(export.failure)
        XCTAssertEqual(export.file?.pathExtension, "hspy")
    }

    private enum Truth {
        /// One edge of each planted element.
        @MainActor static func edges(_ session: EELSSession) -> [CoreLossEdge] {
            Set(session.offeredEdges.map(\.element)).sorted().compactMap { EELSEdgeChoices.defaultEdge(symbol: $0, offered: session.offeredEdges) }.prefix(3).map(\.self)
        }
    }
}
#endif
