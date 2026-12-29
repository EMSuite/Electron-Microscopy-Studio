//
//  ResultsExportSnapshot.swift
//  Role: what Export Results… takes from the selected file when its panel opens: every finished measurement as `ResultRow`s (`ResultsLedger`, ALL groups), the file's source as the file states it, the session sentence, the name and the
//        words. As `ExportSnapshot` does for the other rooms: a Sendable value taken once; the write that follows runs off the
//        main actor on it, through the one hand-over `write(to:)` that the panel only calls.
//

import Foundation
import ShellExport
import TEMCore
import TEMSession

/// Everything Export Results… needs.
nonisolated struct ExportResultsSnapshot: Sendable {
    let rows: [ResultRow]
    let source: ExportSource
    /// The Image room's state line for the file's marks, its time in ISO 8601 (`ExportSnapshot.sessionHeader`: "Not saved…",
    /// "Saved at 2026-11-10T14:03:00+01:00…").
    let session: String
    /// The same line with "the session file" in place of its name, which is the image's own ("Leave out file names", #1216).
    let sessionWithoutName: String
    let defaultName: String
    let directory: URL?
    let message: String
    /// The methods record the CSV carries (#817); nil for an image read from no file.
    var methods: MethodsRecord?

    /// `leaveOutFileNames` names the source "source 1" in the header and in the record, and leaves its name out of the session line.
    nonisolated func write(to url: URL, leaveOutFileNames: Bool = false) async throws {
        let named = ExportSnapshot.named(source: source, methods: methods, leaveOutFileNames: leaveOutFileNames)
        try await ResultsCSV.export(rows, source: named.source, session: leaveOutFileNames ? sessionWithoutName : session, methods: named.methods, to: url)
    }
}

extension SessionTailInput {
    /// The tail's input from the file's own owners: one place, for the Image room's tail and for the results CSV's header.
    /// A demo is never saved: one made in memory has no folder to keep a session file in, and the others lie in the app or in the temporary
    /// folder. Every file of the person's, an image stack's too, can be.
    init(item: OpenItem, isKept: Bool = false) {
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
    /// wrote "2:03 PM" in one and "14:03" in another.
    static func sessionHeader(_ input: SessionTailInput, timeZone: TimeZone = .current) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = timeZone
        // What an undo left out is for the person at the screen; it says nothing about where the marks are kept.
        var input = input
        input.notes.removeAll(where: \.isAboutAnUndo)
        input.keptMarksLeft = nil
        return ResultsFormat.session(firstLine: SessionFormat.tail(input, savedTime: { formatter.string(from: $0) }).lines.first?.text)
    }

    /// Export Results… for a file's owners; nil when it has no finished measurement or no pixels.
    static func resultsSnapshot(of item: OpenItem, eds: ResultsLedger.EDSResults? = nil, eels: ResultsLedger.EELSResults? = nil,
                                isKept: Bool = false, software: String = softwareName()) -> ExportResultsSnapshot? {
        guard let image = item.session.image else { return nil }
        let rows = ResultsLedger.rows(of: item, eds: eds, eels: eels)
        guard !rows.isEmpty else { return nil }
        let groups = ResultRow.Group.allCases.filter { group in rows.contains { $0.group == group } }
        var methods = imageMethods(of: item, image: image, exportKind: "results-csv",
                                   drawn: ["every finished measurement of the file"], software: software)
        methods?.room = "results"
        let tail = SessionTailInput(item: item, isKept: isKept)
        var unnamed = tail
        unnamed.fileName = nil
        return ExportResultsSnapshot(
            rows: rows, source: ExportSource(image: image, software: software), session: sessionHeader(tail),
            sessionWithoutName: sessionHeader(unnamed),
            defaultName: ResultsFormat.exportName(fileName: image.fileName),
            directory: ExportPanels.defaultFolder(for: item.fileURL),
            message: ResultsFormat.exportMessage(rows: rows.count, groups: groups), methods: methods)
    }

    /// The window's selected item's: an export is of the file on screen, never of another open one.
    static func resultsSnapshot(in openItems: OpenItems, software: String = softwareName()) -> ExportResultsSnapshot? {
        openItems.selected.flatMap { resultsSnapshot(of: $0, software: software) }
    }

    /// The window's selected item's, with the EDS room's composition and the EELS room's results when the rooms hold that file.
    static func resultsSnapshot(in appState: AppState, software: String = softwareName()) -> ExportResultsSnapshot? {
        appState.openItems.selected.flatMap {
            resultsSnapshot(of: $0, eds: appState.edsResults(for: $0), eels: appState.eelsResults(for: $0),
                            isKept: appState.work.keepsMarks(of: $0), software: software)
        }
    }
}
