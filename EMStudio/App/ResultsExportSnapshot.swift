//
//  ResultsExportSnapshot.swift
//  Role: what the Mac's Export Results… adds to the shared snapshot of a file's results (`ExportSnapshot.resultsSnapshot(of:)`, TEMSession): the
//        window's selected file, with the EDS and EELS rooms' results of it.
//

import TEMCore
import TEMSession

extension ExportSnapshot {
    /// The window's selected item's, with the EDS room's composition and the EELS room's results when the rooms hold that file.
    static func resultsSnapshot(in appState: AppState, software: String = softwareName()) -> ExportResultsSnapshot? {
        appState.openItems.selected.flatMap {
            resultsSnapshot(of: $0, eds: appState.edsResults(for: $0), eels: appState.eelsResults(for: $0), software: software)
        }
    }
}
