//
//  ToolbarExport.swift
//  Role: the toolbar's Export button (#1048), in the slot beside the verb that `ShellToolbar(documentMenu:)` gives each app: it opens
//        the room's one list of files (#1349, `RoomExportList`), which the File menu repeats. A click used to run a "main" export it did
//        not name (the EDS room's spectrum, when the maps were wanted), so a click now shows the names and writes nothing. Its words and
//        when it is off are this file's.
//

import Foundation

/// The toolbar's Export: its words, and when it is off.
nonisolated enum ToolbarExport {
    static let title = "Export"
    static let systemImage = "square.and.arrow.up"
    static let help = "Everything this room can export"
    /// Why the button is off: no document in the room shown, or it is still opening.
    static let nothingSentence = "Nothing to export yet: open a file in this room"

    /// Why the button is off, or nil while the room shown holds something: the button and its list need it.
    static func blocker(hasDocument: Bool) -> String? {
        hasDocument ? nil : nothingSentence
    }
}

extension ToolbarExport {
    /// The button's reason to be off in `appState`'s room shown (`AppState.processAreaHasDocument`: an image still loading is none). A
    /// room that lists the session report also has the SEM session's files, which outlive the document (#1313).
    @MainActor
    static func blocker(_ appState: AppState) -> String? {
        let hasSession = RoomExport.listed(in: appState.navigation.workspaceArea).contains(.sessionReport) && SEMSessionLedger.hasRows(appState)
        return blocker(hasDocument: appState.processAreaHasDocument || hasSession)
    }
}
