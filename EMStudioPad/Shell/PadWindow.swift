//
//  PadWindow.swift
//  Role: the window's content: the room of the file on screen, or the library before there is one, and what all rooms share around them: the
//        library's panel, a dropped file, the undo manager and an export on its way to Files.
//

import ShellLibrary
import ShellPad
import SwiftUI

struct PadWindow: View {
    let rooms: PadRooms
    let library: LibraryModel
    @State private var frame = PadFrameState()
    @State private var export = PadExport()
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        content
            // The panel belongs to the picture: over the start page, which is the library itself, it would show the same list twice.
            .accessibilityHidden(rooms.front != nil && frame.isLibraryOpen)
            .overlay {
                if rooms.front != nil {
                    Color.clear
                        .allowsHitTesting(false)
                        .libraryPanel(isPresented: $frame.isLibraryOpen, model: library) {
                            LibraryView(model: library, contentTypes: rooms.contentTypes) { frame.isLibraryOpen = false }
                        }
                }
            }
            .onChange(of: PadRooms.Shown(file: rooms.front?.fileID, row: library.openFile)) { before, now in
                let row = rooms.row(after: now, before: before)
                if library.openFile != row { library.openFile = row }
                // "Exported" makes room as soon as the person looks at something else.
                if now.file != before.file { export.forget() }
            }
            .onChange(of: frame.isLibraryOpen) { if rooms.front == nil { frame.isLibraryOpen = false } }
            .dropDestination(for: URL.self) { urls, _ in library.open(urls) }
            .onOpenURL { library.open([$0]) }
            .libraryWindow()
            .fileMover(isPresented: $export.isMoving, file: export.file) { export.moved($0) }
            .onChange(of: undoManager.map(ObjectIdentifier.init), initial: true) { rooms.undoManager = undoManager }
    }

    @ViewBuilder private var content: some View {
        if let room = rooms.front {
            Self.screen(of: room, in: PadWindowParts(frame: frame, export: export))
        } else {
            PadStartPage(rooms: rooms, library: library, frame: frame, export: export)
        }
    }

    /// Rooms are of different types. Each keeps its state in its model, so what its view forgets when another comes is only where it was scrolled.
    private static func screen<Room: PadRoom>(of room: Room, in window: PadWindowParts) -> AnyView {
        AnyView(room.screen(in: window).id(ObjectIdentifier(room)))
    }
}

/// The empty window: the library as its page, in the frame the rooms have.
private struct PadStartPage: View {
    let rooms: PadRooms
    let library: LibraryModel
    let frame: PadFrameState
    let export: PadExport

    var body: some View {
        PadFrame(state: frame, document: document, steps: [PadStep<Int>](), step: .constant(0), stage: stage, sentence: sentence,
                 undo: PadUndo(canUndo: false, canRedo: false, undo: {}, redo: {})) { _ in
            EmptyView()
        } notice: {
            LibraryView(model: library, contentTypes: rooms.contentTypes)
        } settings: {
            EmptyView()
        } export: {
            EmptyView()
        }
    }

    /// Nothing to set before a file is open, and none while the first one is read: no empty panel stands beside the library.
    private var stage: PadStage<Never> {
        var stage = PadStage<Never>(panes: [])
        stage.hasSettings = false
        return stage
    }

    private var openStage: String { rooms.opening?.room?.openStage ?? "Opening\u{2026}" }
    private var document: PadDocument? { rooms.opening.map { PadDocument(name: $0.name, detail: openStage) } }

    private var sentence: PadSentence {
        // An export may end after the last file was closed.
        if let said = export.sentence { return said }
        return rooms.opening == nil ? PadSentence(.empty, "Open a file", detail: "\(rooms.fileKinds) from Files.") : PadSentence(.working(nil), openStage)
    }
}
