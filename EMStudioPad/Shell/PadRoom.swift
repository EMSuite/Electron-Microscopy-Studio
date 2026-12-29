//
//  PadRoom.swift
//  Role: what the iPad's window asks of a room: which files are its own, how one is opened, and the screen that shows it. A room keeps all
//        of its code in its own folder and is named once, in `PadRooms.all`.
//

import Foundation
import Observation
import ShellLibrary
import ShellPad
import SwiftUI
import TEMCore

/// One kind of files with the screen for them: images, spectra, EBSD scans.
protocol PadRoom: AnyObject, Observable {
    associatedtype Screen: View

    /// What it opens, by what the Mac app's routing finds in a file. A file with several kinds of data goes to the room of the richest.
    var landings: Set<FileInventory.Landing> { get }
    /// The extensions of its files, lower case: what the library lists and the file picker offers.
    var extensions: [String] { get }
    /// "TEM and SEM images": its files in the start page's words.
    var fileKinds: String { get }
    /// Data the library offers on a first launch.
    var examples: [LibraryExample] { get }

    /// Opens a file and returns once it is on screen; the access is kept as long as the file is open. After a refusal or Stop the room shows
    /// what it showed before.
    func open(_ access: LibraryAccess) async throws -> LibraryOpened
    /// How far a file on its way in is, in words; nil where there is nothing to say yet.
    var openStage: String? { get }

    /// Whether it has something to show. The window leaves a room without.
    var hasPicture: Bool { get }
    /// The file on screen; nil while the next one is read.
    var fileID: UUID? { get }
    /// The window's undo manager, handed in by the window.
    var undoManager: UndoManager? { get set }
    /// Set by the window. The room calls it when an undo changed one of its files: unseen, an undo looks like none.
    var comeForward: () -> Void { get set }
    /// iPadOS may end the app without another word: what is kept with the files is written now.
    func keepWork()

    @ViewBuilder func screen(in window: PadWindowParts) -> Screen
}

/// What the window shares with the room on screen.
struct PadWindowParts {
    let frame: PadFrameState
    let export: PadExport
}
