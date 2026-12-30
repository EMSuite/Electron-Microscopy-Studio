//
//  ExportSnapshot+Results.swift
//  Role: every measurement of one image as one CSV, what the Mac's Export Results… writes, in code the iPad can call: distances, angles and profile lengths
//        in the file's unit and in pixels with their points, and on the Mac the other rooms' results of the file. The header states the pixel
//        size, where it comes from when it was set by hand, and where the marks are kept.
//
//        Taken once on the main actor from the file's own owners (`ResultsLedger`), a Sendable value; `write(to:)` runs off the main actor
//        (`ResultsCSV.export`). A caller adds the menu item and the place, nothing else:
//        `ExportSnapshot.resultsSnapshot(of: item)`, nil when there is no measurement, then `snapshot.write(to: url)`.
//

import Foundation
import ShellExport
import TEMCore

/// Everything Export Results… needs.
package nonisolated struct ExportResultsSnapshot: Sendable {
    package let rows: [ResultRow]
    package let source: ExportSource
    /// The Image room's state line for the file's marks, its time in ISO 8601 (`ExportSnapshot.sessionHeader`: "Not saved in a session file.",
    /// "Saved at 2026-11-10T14:03:00+01:00…").
    package let session: String
    /// The same line with "the session file" in place of its name, which is the image's own ("Leave out file names", #1216).
    package let sessionWithoutName: String
    package let defaultName: String
    package let directory: URL?
    /// The methods record the CSV carries (#817); nil for an image read from no file.
    package var methods: MethodsRecord?

    /// `leaveOutFileNames` names the source "source 1" in the header and in the record, and leaves its name out of the session line.
    package nonisolated func write(to url: URL, leaveOutFileNames: Bool = false) async throws {
        let named = ExportSnapshot.named(source: source, methods: methods, leaveOutFileNames: leaveOutFileNames)
        try await ResultsCSV.export(rows, source: named.source, session: leaveOutFileNames ? sessionWithoutName : session, methods: named.methods, to: url)
    }
}

extension SessionTailInput {
    /// The tail's input from the file's own owners: one place, for the Image room's tail and for the results CSV's header.
    /// A demo is never saved: one made in memory has no folder to keep a session file in, and the others lie in the app or in the temporary
    /// folder. Every file of the person's, an image stack's too, can be.
    package init(item: OpenItem, isKept: Bool = false) {
        let measurements = item.measurements
        self.init(fileName: item.sessionFileName, sidecar: measurements.sidecar, notes: measurements.notes,
                  needsAccess: item.sidecarNeedsAccess,
                  newerVersion: measurements.lineage.isReadOnly ? measurements.lineage.fileVersion : nil,
                  hasMarks: !measurements.marks.isEmpty, hasScale: measurements.handScale != nil, isDirty: measurements.isDirty, canSave: item.canSave,
                  isSaving: item.isSaving, savedAt: item.lastSavedAt, recording: measurements.recordingRefusal,
                  canEverSave: !DemoDocuments.isAnyDemo(item.url), isKept: isKept, keptMarksLeft: item.keptMarksLeft,
                  isMade: item.made != nil)
    }
}

extension ExportSnapshot {
    /// Where the file's marks are kept, for the results CSV's `session:` header: the first line of the Image room's tail, else its own words
    /// for a file with no mark; a saved time in ISO 8601 in `timeZone` with its offset ("Saved at
    /// 2026-11-10T14:03:00+01:00 to …"), so the header names the day and reads the same in every locale, where the reader's clock
    /// wrote "2:03 PM" in one and "14:03" in another. Three states have a line of their own, because the tail's tells the person at the Mac what
    /// to press or allow, which says nothing in a file and is wrong on iPad.
    package static func sessionHeader(_ input: SessionTailInput, timeZone: TimeZone = .current) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = timeZone
        if input.needsAccess { return "A session file beside the image was not read." }
        if input.newerVersion == nil, input.sidecar == .none, input.hasMarks, input.canEverSave { return "Not saved in a session file." }
        if input.isMade, input.sidecar == .none, input.hasMarks { return SessionFormat.madeNotKeptInFile }
        // The notes, a full record and what the app itself keeps are for the person at the screen: with no mark to keep, one of them would be the
        // first line, and tell what to press.
        var input = input
        // A save under way has kept nothing yet: the line says what was so before it.
        input.isSaving = false
        input.isKept = false
        input.keptMarksLeft = nil
        input.notes = []
        input.recording = nil
        return SessionFormat.tail(input, savedTime: { formatter.string(from: $0) }).lines.first?.text ?? "No marks in this file's session record."
    }

    /// The name an export starts as: "scan.results" (the file type adds ".csv"). Never an extension.
    package nonisolated static func resultsName(fileName: String) -> String { "\(stem(of: fileName)).results" }

    /// Export Results… for a file's owners; nil when it has no finished measurement or no pixels.
    package static func resultsSnapshot(of item: OpenItem, eds: ResultsLedger.EDSResults? = nil, eels: ResultsLedger.EELSResults? = nil,
                                        software: String = softwareName()) -> ExportResultsSnapshot? {
        guard let image = item.session.image else { return nil }
        let rows = ResultsLedger.rows(of: item, eds: eds, eels: eels)
        guard !rows.isEmpty else { return nil }
        var methods = imageMethods(of: item, image: image, exportKind: "results-csv",
                                   drawn: ["every finished measurement of the file"], software: software)
        methods?.room = "results"
        let tail = SessionTailInput(item: item)
        var unnamed = tail
        unnamed.fileName = nil
        return ExportResultsSnapshot(
            rows: rows, source: ExportSource(image: image, software: software), session: sessionHeader(tail),
            sessionWithoutName: sessionHeader(unnamed),
            defaultName: resultsName(fileName: image.fileName),
            directory: defaultFolder(for: item.fileURL), methods: methods)
    }

    /// The window's selected item's: an export is of the file on screen, never of another open one.
    package static func resultsSnapshot(in openItems: OpenItems, software: String = softwareName()) -> ExportResultsSnapshot? {
        openItems.selected.flatMap { resultsSnapshot(of: $0, software: software) }
    }
}
