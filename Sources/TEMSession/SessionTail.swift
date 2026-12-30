//
//  SessionTail.swift
//  Role: where an image's marks are kept, said in words: "Not saved", "Restored from …", "Saved at …", why a session file was not used. The tail of
//        the Mac's Measure section (`ImageRoomSession.swift`) draws them; the results CSV's `session:` line quotes the first one
//        (`ExportSnapshot.sessionHeader`), on the Mac and on iPad. Pure, so a test pins every sentence.
//

import Foundation
import TEMBase
import TEMCore

/// What the tail needs to decide its words: values, so a test can build every state.
package struct SessionTailInput: Equatable {
    /// The session file's name (`scan.dm4.mactem.h5`), nil when none can be named.
    package var fileName: String?
    package var sidecar: ImageMeasurements.Sidecar
    package var notes: [ImageMeasurements.Note]
    package var needsAccess: Bool
    /// The lineage version of a file written by a newer macTEM, else nil.
    package var newerVersion: Int?
    package var hasMarks: Bool
    /// A pixel size set by hand.
    package var hasScale = false
    package var isDirty: Bool
    package var canSave: Bool
    package var isSaving: Bool
    package var savedAt: Date?
    /// Why the next mark would not be recorded (`ImageMeasurements.recordingRefusal`: the record is full, or at the
    /// session file's byte budget), else nil.
    package var recording: SessionLineage.Refusal? = nil
    /// Whether the file can ever be saved to a session file: false for a demo image made in memory, which has no file beside
    /// which one could be kept. The tail then says so instead of promising Save to Session.
    package var canEverSave = true
    /// What is not in the session file comes back when the file opens again (`WorkKeeping.keepsMarks`).
    package var isKept = false
    /// Marks kept for the file earlier that are not shown (`OpenItem.keptMarksLeft`).
    package var keptMarksLeft: KeptMarksLeft?
    /// The app made the image from another one: a sum, an edited copy.
    package var isMade = false

    package nonisolated init(fileName: String?, sidecar: ImageMeasurements.Sidecar, notes: [ImageMeasurements.Note], needsAccess: Bool, newerVersion: Int?,
                             hasMarks: Bool, hasScale: Bool = false, isDirty: Bool, canSave: Bool, isSaving: Bool, savedAt: Date?,
                             recording: SessionLineage.Refusal? = nil, canEverSave: Bool = true, isKept: Bool = false,
                             keptMarksLeft: KeptMarksLeft? = nil,
                             isMade: Bool = false) {
        self.fileName = fileName
        self.sidecar = sidecar
        self.notes = notes
        self.needsAccess = needsAccess
        self.newerVersion = newerVersion
        self.hasMarks = hasMarks
        self.hasScale = hasScale
        self.isDirty = isDirty
        self.canSave = canSave
        self.isSaving = isSaving
        self.savedAt = savedAt
        self.recording = recording
        self.canEverSave = canEverSave
        self.isKept = isKept
        self.keptMarksLeft = keptMarksLeft
        self.isMade = isMade
    }
}

/// One line of the tail.
package nonisolated struct SessionTailLine: Equatable, Identifiable {
    package enum Kind: Equatable { case warning(symbol: String), note }
    package let kind: Kind
    package let text: String
    /// The words themselves: a line keeps its identity when another appears or goes (a position would hand its state to
    /// the wrong line), and no two lines of a tail say the same thing.
    package var id: String { text }
}

/// What the tail draws.
package nonisolated struct SessionTail: Equatable {
    package var lines: [SessionTailLine] = []
    package var showsSave = false
    package var showsFinder = false
    /// Go Back to Session File…: marks were changed, and the session file beside the image has its own.
    package var goesBack = false
    /// Choose Session File…: nil = not offered; otherwise the reason it is off, or "" when it is on.
    package var chooseFile: String?

    package init() {}
}

package enum SessionFormat {
    /// The tail's words. A saved time as `savedTime` writes it (an export's header passes ISO 8601), else the reader's clock in `locale`.
    package static func tail(_ input: SessionTailInput, locale: Locale = UnitDisplay.reader, savedTime: ((Date) -> String)? = nil) -> SessionTail {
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
    package static let notKept = "Marks on demo images are not kept in a session file."
    package static let madeNotKept = madeNotKeptInFile + " Export Results… writes them down."
    /// The same in an export itself.
    package static let madeNotKeptInFile = "Marks on a sum or a copy are not kept in a session file."

    /// The Replace alert's two sentences, for a session file another app changed since this window read it.
    package static func replaceTitle(name: String) -> String { "\(name) has changed since this window read it." }
    package static let replaceDetail = "Another app wrote it. Replace it with the marks in this window, or cancel and keep it as it is. "
        + "Replacing loses what the other file holds."

    /// The Go Back alert's two sentences.
    package static func goBackTitle(name: String) -> String { "Go back to the marks in \(name)?" }
    package static let goBackDetail = "The marks and the scale in this window are replaced by those of the session file. This cannot be undone."

    /// The Save Anyway alert's two sentences, for an image read again with other pixels than the marks were drawn on.
    package static func pixelsChangedTitle(image: String) -> String { "\(image) has changed since the marks were drawn." }
    package static func pixelsChangedDetail(name: String) -> String {
        "The image was read again and its pixels differ. Save Anyway writes the marks to \(name) against the image as it is "
            + "now; they may no longer sit on what they measured. Cancel keeps \(name) as it is."
    }

    /// The infobar's line after Choose Session File…, by what became of the file (never "chosen" for a file that did nothing).
    package static func chosenLine(_ outcome: SidecarOutcome, adopted: Bool, name: String) -> String {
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
    package static func metLine(name: String) -> String {
        "Read \(name). Your marks and scale stay as they are; Go Back to Session File shows those in the file."
    }

    /// The same line when the picture changed meanwhile, and nothing was done with the file.
    package static func changedLine(name: String) -> String { "The picture changed while \(name) was read. Choose it again." }

    private static func savingOff(_ name: String, refused: Bool, isKept: Bool = false) -> String {
        refused
            ? "Saving to \(name) is off, so the file is never overwritten. Marks drawn here "
                + (isKept ? "are kept in \(AppName.display)." : "stay in this window.")
            : "Saving to \(name) is off, so the file is never rewritten."
    }

    package static func capitalised(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }
}
