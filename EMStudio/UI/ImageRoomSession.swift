//
//  ImageRoomSession.swift
//  Role: the tail of the Image room's Measure section: where the marks are kept, said in words — "Not saved", "Restored from …", "Saved at …", why a
//        session file was not used — with Save to Session when something changed, Show in Finder and Choose Session File…
//        where the design puts them. It replaces the note "Marks stay while the file is open; they are not saved yet." The
//        reason a Save is off is drawn here, never only in the menu (mac4DSTEM's drive 14 shipped a dimmed Save with none).
//
//        Presentation only: the state is the item's (`OpenItem`, `ImageMeasurements`, TEMSession); what the tail SAYS is
//        `SessionFormat` (TEMSession, shared with the results CSV), pure so a test pins every sentence; the actions are `SessionPanels` (App/, which holds the
//        AppKit panels). The Save row is omitted when clean, never dimmed (export's rule), and is its own row, not beside
//        Remove All.
//

import ShellInspector
import SwiftUI
import UniformTypeIdentifiers
import TEMCore
import TEMSession

// MARK: - The view

/// The tail: reads the item's state once and draws `SessionFormat`'s lines, then the buttons.
struct ImageRoomSessionTail: View {
    let item: OpenItem
    @Environment(AppState.self) private var appState
    @Environment(\.undoManager) private var undoManager
    @State private var choosing = false

    var body: some View {
        // One read of each, here.
        let tail = SessionFormat.tail(SessionTailInput(item: item, isKept: appState.work.keepsMarks(of: item)))
        ForEach(tail.lines) { line in
            switch line.kind {
            case .warning(let symbol): InspectorWarning(line.text, systemImage: symbol)
            case .note: InspectorNote(line.text)
            }
        }
        if tail.showsSave || tail.showsFinder || tail.goesBack || tail.chooseFile != nil {
            InspectorActionRow {
                if tail.showsSave {
                    Button(SessionGrants.saveTitle(for: item)) { SessionPanels.save(appState: appState) }
                        .help("Keep the marks in the session file beside the image (⌘S)")
                }
                if tail.showsFinder {
                    Button("Show in Finder") { SessionPanels.showInFinder(item) }
                }
                if tail.goesBack {
                    Button("Go Back to Session File…") { SessionPanels.goBack(item, undoManager: undoManager, appState: appState) }
                        .help("Replace the marks in this window by those of the session file")
                        .accessibilityIdentifier("image.session.goBack")
                }
                if let reason = tail.chooseFile {
                    Button("Choose Session File…") { choosing = true }
                        .disabled(!reason.isEmpty)
                }
            }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
                guard case .success(let urls) = result, let url = urls.first else { return }
                Task { await SessionPanels.restoreChosen(url, into: item, undoManager: undoManager, appState: appState) }
            }
            .fileDialogDefaultDirectory(item.url.deletingLastPathComponent())
            .fileDialogMessage("Choose \(item.sessionFileName ?? "the session file") to restore the marks drawn on "
                               + "\(item.url.lastPathComponent).")
            .fileDialogConfirmationLabel("Restore")
            if let reason = tail.chooseFile, !reason.isEmpty { InspectorNote(reason) }
        }
    }
}
