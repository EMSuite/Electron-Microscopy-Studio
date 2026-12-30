//
//  PadEELSFiles.swift
//  Role: the EELS spectra as a room of the iPad's window: every file the Mac's EELS room opens.
//

import Foundation
import ShellLibrary
import SwiftUI
import TEMCore
import TEMSession

extension PadEELS: PadRoom {
    var landings: Set<FileInventory.Landing> { [.eels] }
    var extensions: [String] { EELSOpening.readableExtensions }
    var fileKinds: String { "EELS maps and spectra" }

    var examples: [LibraryExample] {
        [LibraryExample(name: "Interface with two thicknesses", kind: "Computed EELS map", picture: nil) { [weak self] in try self?.openExample() }]
    }

    func open(_ access: LibraryAccess) async throws -> LibraryOpened {
        try await open(access.url, access: access)
        return LibraryOpened(kind: session.isSingleSpectrum ? "EELS spectrum" : "EELS map")
    }

    var openStage: String? { session.isOpening ? "Reading the spectra\u{2026}" : nil }
    var hasPicture: Bool { session.hasImage }
    func keepWork() { appState.work.flush() }

    func screen(in window: PadWindowParts) -> some View { PadEELSRoom(room: self, frame: window.frame, export: window.export) }
}
