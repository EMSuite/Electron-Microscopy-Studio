//
//  ImageRoomSession.swift
//  Role: the tail of the Image room's Measure section: where the marks are kept, said in words — "Not saved", "Restored from …", "Saved at …", why a
//        session file was not used — with Save to Session when something changed, Show in Finder and Choose Session File…
//        where the design puts them. It replaces the note "Marks stay while the file is open; they are not saved yet." The
//        reason a Save is off is drawn here, never only in the menu (mac4DSTEM's drive 14 shipped a dimmed Save with none).
//
//        Presentation only: the state is the item's (`OpenItem`, `ImageMeasurements`, TEMSession); what the tail SAYS is
//        `SessionFormat`, pure so a test pins every sentence; the actions are `SessionPanels` (App/, which holds the
//        AppKit panels). The Save row is omitted when clean, never dimmed (export's rule), and is its own row, not beside
//        Remove All.
//

import ShellInspector
import SwiftUI
import UniformTypeIdentifiers
import TEMCore
import TEMSession

// MARK: - The words

/// What the tail needs to decide its words: values, so a test can build every state.
struct SessionTailInput: Equatable {
    /// The session file's name (`scan.dm4.mactem.h5`), nil when none can be named.
    var fileName: String?
    var sidecar: ImageMeasurements.Sidecar
    var notes: [ImageMeasurements.Note]
    var needsAccess: Bool
    /// The lineage version of a file written by a newer macTEM, else nil.
    var newerVersion: Int?
    var hasMarks: Bool
    /// A pixel size set by hand.
    var hasScale = false
    var isDirty: Bool
    var canSave: Bool
    var isSaving: Bool
    var savedAt: Date?
    /// Why the next mark would not be recorded (`ImageMeasurements.recordingRefusal`: the record is full, or at the
    /// session file's byte budget), else nil.
    var recording: SessionLineage.Refusal? = nil
    /// Whether the file can ever be saved to a session file: false for a demo image made in memory, which has no file beside
    /// which one could be kept. The tail then says so instead of promising Save to Session.
    var canEverSave = true
    /// What is not in the session file comes back when the file opens again (`WorkKeeping.keepsMarks`).
    var isKept = false
    /// Marks kept for the file earlier that are not shown (`OpenItem.keptMarksLeft`).
    var keptMarksLeft: KeptMarksLeft?
    /// The app made the image from another one: a sum, an edited copy.
    var isMade = false
}

/// One line of the tail.
nonisolated struct SessionTailLine: Equatable, Identifiable {
    enum Kind: Equatable { case warning(symbol: String), note }
    let kind: Kind
    let text: String
    /// The words themselves: a line keeps its identity when another appears or goes (a position would hand its state to
    /// the wrong line), and no two lines of a tail say the same thing.
    var id: String { text }
}

/// What the tail draws.
nonisolated struct SessionTail: Equatable {
    var lines: [SessionTailLine] = []
    var showsSave = false
    var showsFinder = false
    /// Go Back to Session File…: marks were changed, and the session file beside the image has its own.
    var goesBack = false
    /// Choose Session File…: nil = not offered; otherwise the reason it is off, or "" when it is on.
    var chooseFile: String?
}

enum SessionFormat {
    /// The tail's words. A saved time as `savedTime` writes it (an export's header passes ISO 8601), else the reader's clock in `locale`.
    static func tail(_ input: SessionTailInput, locale: Locale = UnitDisplay.reader, savedTime: ((Date) -> String)? = nil) -> SessionTail {
        let name = input.fileName ?? "the session file"
        var tail = SessionTail()
        let left: [SessionTailLine] = input.keptMarksLeft.map { left in
            let wayOut = if case .otherPicture = left { " File > Start Over… deletes them." } else { "" }
            return [SessionTailLine(kind: .note, text: left.sentence + wayOut)]
        } ?? []
        if input.needsAccess {
            tail.lines = [
                .init(kind: .warning(symbol: "lock.fill"),
                      text: "A session file for this image is beside it, but macOS has not given \(AppName.display) access to read it."),
                .init(kind: .note, text: "Saving is off until you choose it, so its marks are not overwritten."),
            ]
            if input.isKept, input.isDirty, input.hasMarks || input.hasScale { tail.lines.append(.init(kind: .note, text: "What you set here is kept in \(AppName.display).")) }
            tail.lines += left
            tail.chooseFile = input.hasMarks && !input.isKept ? "Remove the marks drawn here to restore the session file's marks." : ""
            return tail
        }
        if let version = input.newerVersion {
            tail.lines = [
                .init(kind: .warning(symbol: "exclamationmark.triangle.fill"),
                      text: "\(name) was written by a newer \(AppName.display) (lineage version \(version)); its marks are not shown."),
                .init(kind: .note, text: savingOff(name, refused: false)),
            ]
            tail.lines += left
            tail.showsFinder = true
            return tail
        }
        if case .refused(let reason) = input.sidecar {
            tail.lines = [
                .init(kind: .warning(symbol: "exclamationmark.triangle.fill"), text: "\(name) was not used."),
                .init(kind: .note, text: capitalised(reason)),
                .init(kind: .note, text: savingOff(name, refused: true, isKept: input.isKept)),
            ]
            tail.lines += left
            tail.showsFinder = true
            return tail
        }

        // The state line: where the marks are kept.
        let kept = input.isKept ? " The changes are kept in \(AppName.display)." : ""
        if input.isSaving {
            tail.lines.append(.init(kind: .note, text: "Saving…"))
        } else {
            switch input.sidecar {
            case .none:
                if input.hasMarks || (input.hasScale && input.isKept && input.isDirty) {
                    tail.lines.append(.init(kind: .note, text: input.isKept && input.isDirty
                        ? "Kept in \(AppName.display). Save to Session (⌘S) also writes the \(input.hasMarks ? "marks" : "scale") to \(name), beside the image."
                        : input.canEverSave ? "Not saved. Save to Session (⌘S) keeps the marks in \(name), beside the image." : input.isMade ? madeNotKept : notKept))
                }
            case .restored:
                tail.lines.append(.init(kind: .note, text: input.isDirty
                    ? "Changed since restored from \(name)." + kept : "Restored from \(name)."))
            case .saved:
                let clock: (Date) -> String = savedTime ?? { $0.formatted(.dateTime.hour().minute().locale(locale)) }
                let at = input.savedAt.map { " at " + clock($0) } ?? ""
                tail.lines.append(.init(kind: .note, text: input.isDirty
                    ? "Changed since saved\(at)." + kept : "Saved\(at) to \(name)."))
            case .refused:
                break
            }
        }
        for note in input.notes {
            switch note {
            case .pixelsDiffer:
                tail.lines.append(.init(kind: .warning(symbol: "exclamationmark.triangle.fill"), text:
                    "The image differs from when the marks were drawn. The values shown are measured on this image."))
            case .renamed(let old):
                tail.lines.append(.init(kind: .note, text:
                    "This session file was saved for “\(old)”; the image is the same."))
            case .sessionFileDiffers:
                tail.lines.append(.init(kind: .warning(symbol: "exclamationmark.triangle.fill"), text:
                    "\(name) holds other marks than these. Save to Session asks before it replaces them."))
            case .calibrationDiffers:
                tail.lines.append(.init(kind: .warning(symbol: "exclamationmark.triangle.fill"), text:
                    "The image's calibration differs from when the marks were measured."))
            case .notBroughtBack:
                tail.lines.append(.init(kind: .warning(symbol: "exclamationmark.triangle.fill"), text: note.sentence))
            }
        }
        tail.lines += left
        if let refusal = input.recording {
            tail.lines.append(.init(kind: .warning(symbol: "exclamationmark.triangle.fill"),
                                    text: MarkRefusalText.standing(refusal)))
        }
        tail.showsSave = input.canSave && !input.isSaving
        tail.goesBack = tail.showsSave && ImageMeasurements.canGoBack(sidecar: input.sidecar, notes: input.notes, isDirty: input.isDirty)
        return tail
    }

    /// The state line for marks on a file that can never be saved to a session file (a demo).
    static let notKept = "Marks on demo images are not kept in a session file."
    static let madeNotKept = "Marks on a sum or a copy are not kept in a session file. Export Results… writes them down."

    /// The Replace alert's two sentences, for a session file another app changed since this window read it.
    static func replaceTitle(name: String) -> String { "\(name) has changed since this window read it." }
    static let replaceDetail = "Another app wrote it. Replace it with the marks in this window, or cancel and keep it as it is. "
        + "Replacing loses what the other file holds."

    /// The Go Back alert's two sentences.
    static func goBackTitle(name: String) -> String { "Go back to the marks in \(name)?" }
    static let goBackDetail = "The marks and the scale in this window are replaced by those of the session file. This cannot be undone."

    /// The Save Anyway alert's two sentences, for an image read again with other pixels than the marks were drawn on.
    static func pixelsChangedTitle(image: String) -> String { "\(image) has changed since the marks were drawn." }
    static func pixelsChangedDetail(name: String) -> String {
        "The image was read again and its pixels differ. Save Anyway writes the marks to \(name) against the image as it is "
            + "now; they may no longer sit on what they measured. Cancel keeps \(name) as it is."
    }

    /// The infobar's line after Choose Session File…, by what became of the file (never "chosen" for a file that did nothing).
    static func chosenLine(_ outcome: SidecarOutcome, adopted: Bool, name: String) -> String {
        switch outcome {
        case .none: "No session file was found at that place."
        case .needsAccess: "macOS has not given \(AppName.display) access to \(name)."
        case .refused, .kept: "\(name) was not used."
        case .restored(let file) where !adopted && file.lineage.isReadOnly: "\(name) was not used."
        case .restored: adopted ? "Restored the marks from \(name)"
            : "The marks in \(name) were not restored: marks are already drawn in this window. Remove them first."
        }
    }

    /// The same line when the file was read and the marks shown stay.
    static func metLine(name: String) -> String {
        "Read \(name). Your marks and scale stay as they are; Go Back to Session File shows those in the file."
    }

    /// The same line when the picture changed meanwhile, and nothing was done with the file.
    static func changedLine(name: String) -> String { "The picture changed while \(name) was read. Choose it again." }

    private static func savingOff(_ name: String, refused: Bool, isKept: Bool = false) -> String {
        refused
            ? "Saving to \(name) is off, so the file is never overwritten. Marks drawn here "
                + (isKept ? "are kept in \(AppName.display)." : "stay in this window.")
            : "Saving to \(name) is off, so the file is never rewritten."
    }

    static func capitalised(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }
}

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
