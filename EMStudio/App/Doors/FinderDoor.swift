//
//  FinderDoor.swift
//  Role: Show in Finder. The Files app has no call that selects a file, so the iPad says which folder it is in.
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
        #else
        PanelDoor.refuse(sentence(for: url))
        #endif
    }

    /// Where `url` is, by the names the Files app shows.
    static func sentence(for url: URL) -> String {
        "\(url.lastPathComponent) is in the folder \(FileManager.default.displayName(atPath: url.deletingLastPathComponent().path)), in the Files app."
    }
}
