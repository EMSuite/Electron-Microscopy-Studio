//
//  PadRoomsTests.swift
//  The rooms of the iPad's window: a file goes to its room by its content, the room on screen is the one that opened or undid something last,
//  and the library marks the row of the file on screen. With rooms made up for the test; the app's own list is checked against the routing.
//

#if os(iOS)
import Foundation
import Observation
import ShellLibrary
import SwiftUI
import TEMCore
import XCTest
@testable import EMStudio

@Observable
private final class MadeUpRoom: PadRoom {
    let landings: Set<FileInventory.Landing>
    let extensions: [String]
    var fileKinds: String { extensions.joined() }
    var openStage: String?
    var file: UUID?
    var hasPicture: Bool { file != nil }
    var fileID: UUID? { file }
    @ObservationIgnored weak var undoManager: UndoManager?
    @ObservationIgnored var comeForward: () -> Void = {}
    @ObservationIgnored var timesKept = 0

    init(_ landings: Set<FileInventory.Landing>, _ extensions: [String]) {
        self.landings = landings
        self.extensions = extensions
    }

    var examples: [LibraryExample] { [LibraryExample(name: fileKinds, kind: "", picture: nil) { [weak self] in self?.file = UUID() }] }
    func open(_ access: LibraryAccess) async throws -> LibraryOpened { file = UUID(); return LibraryOpened(kind: fileKinds) }
    func keepWork() { timesKept += 1 }
    func screen(in window: PadWindowParts) -> some View { EmptyView() }
}

nonisolated final class PadRoomsTests: XCTestCase {
    @MainActor private func madeUp() -> (images: MadeUpRoom, spectra: MadeUpRoom, rooms: PadRooms) {
        let images = MadeUpRoom([.image], ["tif", "dm4"]), spectra = MadeUpRoom([.eds, .eels], ["msa", "dm4"])
        return (images, spectra, PadRooms([images, spectra]))
    }

    /// Red under: a file routed by its extension or by the order of the list, or the survey image opened in place of the spectra beside it.
    @MainActor func testAFileGoesToTheRoomOfItsRichestData() throws {
        let (images, spectra, rooms) = madeUp()
        XCTAssertTrue(try rooms.room(for: FileInventory(image: true), name: "a.dm4") === images)
        XCTAssertTrue(try rooms.room(for: FileInventory(image: true, edsSpectrumImage: true), name: "a.dm4") === spectra)
        XCTAssertEqual(rooms.extensions, ["tif", "dm4", "msa"])
        XCTAssertEqual(rooms.fileKinds, "tifdm4 and msadm4")
    }

    /// Red under: a file refused because its richest data has no room on iPad, though it holds an image too; or a refusal that does not say why.
    @MainActor func testDataWithoutARoomOnIPadGivesWayToTheNextOrSaysSo() throws {
        let (images, _, rooms) = madeUp()
        XCTAssertTrue(try rooms.room(for: FileInventory(image: true, ebsdPatterns: true), name: "a.h5") === images)
        XCTAssertThrowsError(try rooms.room(for: FileInventory(orientationMap: true), name: "a.ang")) {
            XCTAssertEqual($0.localizedDescription, "a.ang holds an orientation map. Electron Microscopy Studio opens it on the Mac, not on iPad yet.")
        }
        XCTAssertThrowsError(try rooms.room(for: FileInventory(refusal: "a.bin is not read."), name: "a.bin")) {
            XCTAssertEqual($0.localizedDescription, "a.bin is not read.")
        }
    }

    /// Red under: a window that stays with a room whose last file was closed, or shows the first of the list instead of the last used.
    @MainActor func testTheRoomUsedLastIsOnScreenAndLeavesWithItsFile() async throws {
        let (images, spectra, rooms) = madeUp()
        XCTAssertNil(rooms.front)
        let examples = rooms.examples
        try await examples[1].open()
        XCTAssertTrue(rooms.front === spectra)
        XCTAssertNil(rooms.opening)
        try await examples[0].open()
        XCTAssertTrue(rooms.front === images)
        spectra.comeForward()
        XCTAssertTrue(rooms.front === spectra, "an undo in the other room is seen")
        spectra.file = nil
        XCTAssertTrue(rooms.front === images)
        images.file = nil
        XCTAssertNil(rooms.front)
    }

    /// Red under: a row that stays marked for another file, or a file that loses its row when it comes back.
    @MainActor func testTheLibraryMarksTheRowOfTheFileOnScreen() {
        let (_, _, rooms) = madeUp()
        let first = UUID(), second = UUID(), row = UUID(), other = UUID()
        func step(_ before: PadRooms.Shown, _ now: PadRooms.Shown) -> UUID? { rooms.row(after: now, before: before) }
        // The file and its mark come in one update, or the file first.
        XCTAssertEqual(step(.init(), .init(file: first, row: row)), row)
        XCTAssertNil(step(.init(file: first, row: row), .init(row: row)), "the next file is on its way")
        XCTAssertNil(step(.init(), .init(file: second)))
        XCTAssertEqual(step(.init(file: second), .init(file: second, row: other)), other)
        // An undo brings the first back while the library still marks the second.
        XCTAssertEqual(step(.init(file: second, row: other), .init(file: first, row: other)), row)
        XCTAssertNil(step(.init(file: first, row: row), .init(row: row)), "closed")
    }

    /// Red under: a room that never gets the window's undo manager, or work that is not written when the app goes to the background.
    @MainActor func testEveryRoomHasTheWindowsUndoAndKeepsItsWork() {
        let (images, spectra, rooms) = madeUp()
        let manager = UndoManager()
        rooms.undoManager = manager
        rooms.keepWork()
        for room in [images, spectra] {
            XCTAssertTrue(room.undoManager === manager)
            XCTAssertEqual(room.timesKept, 1)
        }
    }

    /// Red under: two rooms of the app that take the same data, or an extension offered that the Mac app does not open.
    @MainActor func testTheAppsRoomsShareNoData() {
        let all = PadRooms.all(), taken = all.flatMap(\.landings)
        XCTAssertEqual(taken.count, Set(taken).count)
        XCTAssertTrue(Set(all.flatMap(\.extensions)).isSubset(of: FileRouting.openableExtensions))
        XCTAssertTrue(PadRooms().extensions.contains("dm4"))
    }
}
#endif
