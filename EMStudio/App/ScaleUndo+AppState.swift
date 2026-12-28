//
//  ScaleUndo+AppState.swift
//  Role: `ScaleUndo` (TEMSession) with the Mac app's status line.
//

import Foundation
import TEMCore
import TEMSession

extension ScaleUndo {
    @discardableResult
    static func set(_ scale: HandScale?, on item: OpenItem, appState: AppState, undoManager: UndoManager?) -> SessionLineage.Refusal? {
        set(scale, on: item, undoManager: undoManager) { [weak appState] in appState?.report(event: $0, in: nil) }
    }
}
