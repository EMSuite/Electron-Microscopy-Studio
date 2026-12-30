//
//  PadLibrary.swift
//  Role: the shared library (EMSuiteUI's ShellLibrary) as this app uses it: the files it lists, the example a first launch shows and how a file
//        is opened are the rooms' (`PadRooms`).
//

import Foundation
import ShellLibrary
import TEMSession

@MainActor
enum PadLibrary {
    static func model(rooms: PadRooms) -> LibraryModel {
        LibraryModel(recents: LibraryStore.standard().map { LibraryRecents(store: $0) } ?? LibraryRecents(),
                     pictures: .standard(),
                     extensions: rooms.extensions,
                     sets: LibraryFileSet.electronMicroscopyStudio,
                     system: .live,
                     ownFolder: URL.documentsDirectory,
                     examples: rooms.examples,
                     host: LibraryHost(picture: { await LibraryPicture.firstFrame(of: $0) }, open: rooms.open))
    }
}
