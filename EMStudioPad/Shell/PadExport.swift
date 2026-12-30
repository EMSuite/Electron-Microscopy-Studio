//
//  PadExport.swift
//  Role: an export on its way: written into a temporary folder, then handed to Files, where the person says where it goes. One for the window; the
//        bottom line of the room on screen says what it is doing. Each room adds its own files as an extension beside its views.
//

import Foundation
import ShellPad
import SwiftUI
import TEMBase
import TEMCore

@Observable
final class PadExport {
    /// A written file on its way to Files.
    private(set) var file: URL?
    var isMoving = false
    private(set) var isWriting = false
    var failure: String?
    /// What to say once the file is in its place.
    private(set) var outcome: PadSentence?
    @ObservationIgnored private var leftOut: String?

    /// What the bottom line says of it, before anything of the room's own; nil while there is nothing to say.
    var sentence: PadSentence? {
        if let failure { return PadSentence(.check, failure) }
        return isWriting ? PadSentence(.working(nil), "Writing the export\u{2026}") : outcome
    }

    /// What Files did with the file. A cancelled move says nothing.
    func moved(_ result: Result<URL, any Error>) {
        switch result {
        case .success(let url):
            let said = PadSentence(leftOut == nil ? .result : .check, "Exported \(url.lastPathComponent)", detail: leftOut)
            outcome = said
            // The bottom line announces a doubt itself, but not one result after another.
            if leftOut == nil { AccessibilityNotification.Announcement(said.spoken).post() }
        case .failure(let error): failure = "The export failed. \(ErrorDetail.text(error))"
        }
    }

    /// The person goes on.
    func forget() {
        failure = nil
        outcome = nil
    }

    /// Whether the exports without a sheet leave the source's name out: the choice made for the last picture.
    static var leavesOutFileNames: Bool { UserDefaults.standard.bool(forKey: ExportMethods.leaveOutFileNamesKey) }

    /// `body` answers what the file had to go without.
    func write(_ name: String, _ type: String, _ body: @escaping @Sendable (URL) async throws -> String?) {
        guard !isWriting else { return }
        forget()
        isWriting = true
        Task {
            defer { isWriting = false }
            do {
                // A folder of its own, so the file keeps its name; iPadOS empties the place.
                let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let url = folder.appending(path: name).appendingPathExtension(type)
                leftOut = try await body(url)
                file = url
                isMoving = true
            } catch {
                failure = "The export failed. \(ErrorDetail.text(error))"
            }
        }
    }
}
