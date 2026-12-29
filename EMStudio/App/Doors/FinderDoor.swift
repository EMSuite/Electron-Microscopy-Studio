//
//  FinderDoor.swift
//  Role: Show in Finder. The Files app has no call that selects a file, so on iPad this does nothing yet (docs/ipad-doors.tsv).
//

import Foundation
#if os(macOS)
import AppKit
#endif

/// Finder integration stays in App/; the window and its controls stay SwiftUI.
@MainActor enum DatasetLocationActions {
    static func reveal(url: URL) {
        #if os(macOS)
        NSWorkspace.shared.activateFileViewerSelecting([url])
        #endif
    }
}
