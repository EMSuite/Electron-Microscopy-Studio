//
//  PadWindow.swift
//  Role: the window's content: the room the file on screen belongs to, and what both rooms share around it: the library, the window's undo,
//        a dropped file and the exports on their way to Files.
//

import ShellLibrary
import ShellPad
import ShellUndo
import SwiftUI
import TEMSession

struct PadWindow: View {
    let room: PadImages
    let library: LibraryModel
    @State private var frame = PadFrameState()
    @State private var export = PadImageExport()
    /// The library's row of each file opened from it.
    @State private var rows: [OpenItem.ID: UUID] = [:]
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        content
            // The panel belongs to the picture: over the start page, which is the library itself, it would show the same list twice.
            .accessibilityHidden(room.hasPicture && frame.isLibraryOpen)
            .overlay {
                if room.hasPicture {
                    Color.clear
                        .allowsHitTesting(false)
                        .libraryPanel(isPresented: $frame.isLibraryOpen, model: library) {
                            LibraryView(model: library, contentTypes: PadImageFiles.contentTypes) { frame.isLibraryOpen = false }
                        }
                }
            }
            // The library marks the file on screen, also after one was closed or an undo brought another one back.
            .onChange(of: library.openFile) { if let id = room.items.selectedID, let row = library.openFile { rows[id] = row } }
            .onChange(of: room.page?.id) { _, id in
                library.openFile = id.flatMap { rows[$0] }
                export.forget()
            }
            .onChange(of: frame.isLibraryOpen) { if !room.hasPicture { frame.isLibraryOpen = false } }
            .dropDestination(for: URL.self) { urls, _ in library.open(urls) }
            .onOpenURL { library.open([$0]) }
            .libraryWindow()
            .sheet(isPresented: $export.isChoosing, onDismiss: export.sheetIsGone) {
                if let choices = Binding($export.choices) { PadPictureSheet(choices: choices, export: export.want) }
            }
            .fileMover(isPresented: $export.isMoving, file: export.file) { export.moved($0) }
            .followsWindowUndo(room.undo)
            .onChange(of: undoManager.map(ObjectIdentifier.init), initial: true) { room.undoManager = undoManager }
    }

    @ViewBuilder private var content: some View {
        if let page = room.pattern {
            PadPatternRoom(room: room, page: page, frame: frame, export: export)
        } else {
            PadImageRoom(room: room, library: library, frame: frame, export: export)
        }
    }
}
