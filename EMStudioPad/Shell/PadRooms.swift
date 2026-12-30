//
//  PadRooms.swift
//  Role: the rooms of the iPad app and which of them the window shows: the one whose file was opened last, or changed last by an undo. A file
//        goes to its room by its content, as on the Mac.
//

import Foundation
import Observation
import ShellLibrary
import TEMBase
import TEMCore
import UniformTypeIdentifiers

@Observable
final class PadRooms {
    /// Every room of the app. A new room has its line here; the rest of it is in its own folder.
    static func all() -> [any PadRoom] {
        [PadImages(), PadEDS(), PadEELS(), PadMaps(), PadSimulations()]
    }

    /// The room that came to the front last stands first.
    private(set) var rooms: [any PadRoom]
    /// A file on its way in, and the room it goes to once its content is known.
    private(set) var opening: Opening?
    let extensions: Set<String>
    let contentTypes: [UTType]
    /// "TEM and SEM images", for the start page.
    let fileKinds: String
    /// The library's row of each file opened from it.
    @ObservationIgnored private var rows: [UUID: UUID] = [:]

    struct Opening {
        let name: String
        fileprivate(set) var room: (any PadRoom)?
    }

    /// The file on screen and the row the library marks.
    struct Shown: Equatable { var file: UUID?, row: UUID? }

    struct Refusal: LocalizedError, Equatable {
        let sentence: String
        var errorDescription: String? { sentence }
    }

    init(_ rooms: [any PadRoom] = PadRooms.all()) {
        self.rooms = rooms
        let names = rooms.flatMap(\.extensions)
        extensions = Set(names)
        contentTypes = extensions.sorted().compactMap { UTType(filenameExtension: $0) }
        fileKinds = rooms.map(\.fileKinds).filter { !$0.isEmpty }.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
        for room in rooms {
            room.comeForward = { [weak self, weak room] in if let room { self?.bringForward(room) } }
        }
    }

    /// The room on screen; nil while nothing is open.
    var front: (any PadRoom)? { rooms.first { $0.hasPicture } }

    var undoManager: UndoManager? {
        get { rooms.first?.undoManager }
        set { for room in rooms { room.undoManager = newValue } }
    }

    func keepWork() { for room in rooms { room.keepWork() } }

    // MARK: Opening

    /// Opens a file in its room. The room on screen stays until the file is there.
    func open(_ access: LibraryAccess) async throws -> LibraryOpened {
        let name = access.url.lastPathComponent
        opening = Opening(name: name)
        defer { opening = nil }
        let inventory = await Self.look(at: access.url)
        try Task.checkCancellation()
        let room = try room(for: inventory, name: name)
        opening?.room = room
        let opened = try await room.open(access)
        bringForward(room)
        return opened
    }

    /// The rooms' examples, each bringing its room to the front.
    var examples: [LibraryExample] {
        rooms.flatMap { room in
            room.examples.map { example in
                var example = example
                let name = example.name, open = example.open
                example.open = { [weak self] in
                    self?.opening = Opening(name: name, room: room)
                    defer { self?.opening = nil }
                    try await open()
                    self?.bringForward(room)
                }
                return example
            }
        }
    }

    /// The room of the richest data in the file that has a room on iPad.
    func room(for inventory: FileInventory, name: String) throws -> any PadRoom {
        if let sentence = inventory.refusal { throw Refusal(sentence: sentence) }
        for landing in inventory.landings {
            if let room = rooms.first(where: { $0.landings.contains(landing) }) { return room }
        }
        throw Refusal(sentence: "\(name) holds \(Self.words(for: inventory.landings.first)). \(AppName.display) opens it on the Mac, not on iPad yet.")
    }

    /// Reads the file's first bytes and names, not its data. An HDF5 file waits for the lock of the others.
    @concurrent private nonisolated static func look(at url: URL) async -> FileInventory { FileRouting.inventory(path: url.path) }

    private static func words(for landing: FileInventory.Landing?) -> String {
        switch landing {
        case .patterns: "EBSD patterns"
        case .maps: "an orientation map"
        case .eds: "EDS spectra"
        case .eels: "EELS spectra"
        case .image: "an image"
        case nil: "spectra"
        }
    }

    private func bringForward(_ room: any PadRoom) {
        guard let place = rooms.firstIndex(where: { $0 === room }), place > 0 else { return }
        rooms.insert(rooms.remove(at: place), at: 0)
    }

    // MARK: The library's mark

    /// The row the library is to mark after the file on screen or its own mark changed. A mark that is new belongs to the file on screen; else
    /// the file has the row it was opened from, also after another one was closed or an undo brought it back.
    func row(after now: Shown, before: Shown) -> UUID? {
        guard let file = now.file else { return nil }
        if let row = now.row, row != before.row { rows[file] = row }
        return rows[file]
    }
}
