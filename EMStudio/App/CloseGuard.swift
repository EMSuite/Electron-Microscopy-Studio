//
//  CloseGuard.swift
//  Role: what closing a file or quitting would lose, asked before it is lost: the files whose marks are neither saved to their
//        session file nor kept by the app (`WorkKeeping.losesMarks`), those whose work the app could not keep (`WorkKeeping.failures`, #1378), a run
//        going on the scan closed, and, at quit, the rooms still working (an indexing run, a fit, a map being drawn). The sentences are pure (`CloseGuard`); the window's close requests are `AppState`'s, below. Close File (⌘W and
//        File > Close File), ⌫ in Open Files and a row's Close and Close Others go through `requestClose`: a file with
//        nothing unsaved closes at once, as before; otherwise the files stay open until the answer (`closeRequest`, asked as a
//        sheet by `SessionPanels.askToClose`). Quitting asks in `AppDelegate`.
//

import Foundation
import TEMCore
import ShellEDXModel
import TEMSession

/// The rule and its words, pure so a test pins them.
nonisolated enum CloseGuard {

    /// What the user answers a close question with.
    nonisolated enum Answer: Sendable, Equatable {
        /// Save to Session: each file's marks are saved first, and the files with nothing left unsaved close.
        case save
        /// Don't Save (Close Anyway when no save is offered): the files close and their unsaved marks are lost.
        case discard
        /// Cancel: nothing closes.
        case cancel
    }

    /// What a close or a quit would lose, or nil when nothing would (the file or the app then closes without asking): the files
    /// whose marks are not saved to their session file, by name, those whose work the app could not keep (#1378), then the rooms
    /// still working, with what becomes of the rows of the indexing runs among them (`rowsSentence`).
    static func question(dirtyFiles: [String], unkept: [String] = [], busyRooms: [String], runs: [RunAtQuit] = []) -> String? {
        var sentences: [String] = []
        if !dirtyFiles.isEmpty {
            let files = list(dirtyFiles.map { "“\($0)”" })
            let sidecars = dirtyFiles.count == 1 ? "its session file" : "their session files"
            sentences.append("The marks on \(files) are not saved to \(sidecars).")
        }
        if !unkept.isEmpty {
            sentences.append("Not all the work on \(list(unkept.map { "“\($0)”" })) could be kept.")
        }
        if !busyRooms.isEmpty {
            sentences.append("\(list(busyRooms)) \(busyRooms.count == 1 ? "is" : "are") still working."
                + (rowsSentence(runs).map { " " + $0 } ?? ""))
        }
        return sentences.isEmpty ? nil : sentences.joined(separator: " ")
    }

    /// What quitting does to an indexing run going.
    nonisolated enum RunAtQuit: Sendable, Equatable {
        /// Its rows so far are kept with the scan.
        case kept
        /// Its rows go: the finished run before it is kept.
        case behindFinished
        /// Its rows go: nothing on the scan is kept (a demo's), or the app could not write it.
        case lost
    }

    /// What becomes of the rows of the runs going, one a window: said only as far as it is true of every one.
    static func rowsSentence(_ runs: [RunAtQuit]) -> String? {
        if runs.isEmpty { return nil }
        if runs.allSatisfy({ $0 == .kept }) { return "The rows indexed so far are kept." }
        if runs.allSatisfy({ $0 == .behindFinished }) { return "The rows indexed so far are lost: the finished run before them is kept with the file." }
        return runs.contains(.behindFinished) ? "Where a finished run is kept with its file, the rows indexed since are lost." : nil
    }

    /// “a”; “a” and “b”; “a”, “b” and “c”; past three, the first three and how many more.
    static func list(_ names: [String]) -> String {
        switch names.count {
        case 0: ""
        case 1: names[0]
        case 2, 3: names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        default: names.prefix(3).joined(separator: ", ") + " and \(names.count - 3) more"
        }
    }

    /// The close question's title: a save is offered when every file in question can be saved now (`OpenItem.canSave`).
    static func closeTitle(canSave: Bool) -> String {
        canSave ? "Save the marks before closing?" : "Close without saving the marks?"
    }

    /// The close question's text: what would be lost, and what closing without a save does to it.
    static func closeDetail(_ question: String, canSave: Bool) -> String {
        question + (canSave ? " They are lost if you don't save them." : " They cannot be saved now; closing loses them.")
    }

    /// The quit question's title; its text is `question`'s.
    static let quitTitle = "Quit \(AppName.display)?"

    /// The close question's buttons, first (Return) to last: Save to Session, Don't Save, Cancel; with no save offered, Cancel
    /// first, so Return never closes, then Close Anyway.
    static func closeButtons(canSave: Bool) -> [Answer] {
        canSave ? [.save, .discard, .cancel] : [.cancel, .discard]
    }

    /// A close question's button title.
    static func title(of answer: Answer, canSave: Bool) -> String {
        switch answer {
        case .save: "Save to Session"
        case .discard: canSave ? "Don't Save" : "Close Anyway"
        case .cancel: "Cancel"
        }
    }

    /// The question for files whose marks are saved and whose work the app could not keep.
    static let unkeptTitle = "Close and lose the work?"

    /// Not all the work on the file about to close is kept, and why.
    static func unkeptSentence(_ why: String) -> String { "Not all the work on this file could be kept. " + sentence(why) }

    /// `text` as a sentence: a system error's words may come without the full stop.
    static func sentence(_ text: String) -> String {
        guard let last = text.last, !".?!".contains(last) else { return text }
        return text + "."
    }
}

/// A close that waits for the user's answer: the files the gesture closes, the one Close Others keeps, and the question.
nonisolated struct CloseRequest: Equatable, Sendable {
    /// Tells two requests for the same files apart: an answer is taken only by the request it was asked for.
    let id = UUID()
    /// Every file the gesture closes, those with nothing unsaved included, in the order given.
    let items: [OpenItem.ID]
    /// Close Others' kept file, selected before the others close (`OpenItems.closeOthers`); nil for a plain close.
    let keeping: OpenItem.ID?
    /// What would be lost (`CloseGuard.question`).
    let question: String
    /// Whether every file with unsaved marks could be saved now, so Save to Session is offered.
    let canSave: Bool
    /// Whether marks are not saved, and whether work could not be kept.
    var losesMarks = true
    var losesWork = false

    var title: String { losesMarks ? CloseGuard.closeTitle(canSave: canSave) : CloseGuard.unkeptTitle }

    var detail: String {
        guard losesWork else { return CloseGuard.closeDetail(question, canSave: canSave) }
        return question + (losesMarks ? " Closing loses what is not saved." : " Closing loses the rest.")
    }
}

/// A close of a room's file that waits for the user's answer: it would end an indexing run, or lose work the app could not keep.
nonisolated struct RoomCloseRequest: Equatable, Sendable {
    let target: DocumentTarget
    let title: String
    let question: String
    /// The person was told that work goes with the file.
    let losesWork: Bool

    /// `isKept`: the scan's work is kept with it, which a demo's and a file opened as new are not. `keepsFinished`: an earlier run that
    /// reached the end is kept instead of this one. `also`: what else goes, in sentences.
    static func running(_ target: DocumentTarget, isKept: Bool, keepsFinished: Bool = false, also: String? = nil) -> RoomCloseRequest {
        RoomCloseRequest(target: target, title: "Stop indexing and close the file?",
                         question: "Indexing is still running on this scan. Closing the file ends it, and the rows indexed so far are "
                             + (!isKept ? "lost." : keepsFinished ? "lost: the finished run before it is kept with the file." : "kept with the file.")
                             + (also.map { " " + $0 } ?? ""),
                         losesWork: !isKept || keepsFinished)
    }

    static func unkept(_ target: DocumentTarget, why: String) -> RoomCloseRequest {
        RoomCloseRequest(target: target, title: "Close the file and lose work?",
                         question: "\(CloseGuard.unkeptSentence(why)) To save it, cancel and export it first.",
                         losesWork: true)
    }
}

extension AppState {
    /// File > Close File: `closeDocument`. The work done on the file is kept with it (AppState+Work.swift), so it asks only while an
    /// indexing run is going (#1210), or when the work could not be kept.
    func requestCloseDocument(_ target: DocumentTarget) {
        guard roomCloseRequest == nil else { return }
        if closesTheScan(target), indexing.isBusy {
            work.flush()   // a write that fails now is one the question must know of
            let isKept = work.isKeeping(.patterns) && !indexing.isRefiningUnkeptRun, keepsFinished = indexing.isBehindFinishedRun
            // Where the rows are kept, what else goes is asked for once the run has ended (`closeRoom`).
            let also = isKept ? (keepsFinished ? indexing.unkeptBesideRunning : nil)
                : work.failures[.patterns].map { CloseGuard.unkeptSentence($0.why) } ?? (work.keeps(.patterns) ? indexing.unkeptBesideRunning : unkeptRun)
            roomCloseRequest = .running(target, isKept: isKept, keepsFinished: keepsFinished, also: also)
            return
        }
        if let why = whyWorkIsLost(closing: target) {
            roomCloseRequest = .unkept(target, why: why)
            return
        }
        closeDocument(target)
    }

    /// Close File in the question: the file closes, if it is still what the question was about. A run going is stopped first, so the
    /// rows it indexed are kept; when they cannot be, after the question said they would, it asks again.
    func closeRoom(_ request: RoomCloseRequest) {
        guard roomCloseRequest == request else { return }
        roomCloseRequest = nil
        guard closesTheScan(request.target) || request.target == documentTarget else { return }
        if closesTheScan(request.target) { indexing.stop() }
        if !request.losesWork, let why = whyWorkIsLost(closing: request.target) {
            roomCloseRequest = .unkept(request.target, why: why)
            return
        }
        closeDocument(request.target)
    }

    /// Writes the work on `target` and tells why not all of it is kept; nil when it is, or when the file's work is not kept at all.
    private func whyWorkIsLost(closing target: DocumentTarget) -> String? {
        work.flush()
        guard let slot = workSlot(of: target) else { return nil }
        return work.failures[slot]?.why ?? (slot == .patterns ? unkeptRun : nil)
    }

    /// Why an indexing run goes with its scan: it is too large for the app to keep, or no work on the scan is kept. A demo scan starts the
    /// same way each time, so its runs are not asked for.
    private var unkeptRun: String? {
        if work.keeps(.patterns) { return indexing.unkeptRun }
        guard work.store != nil, let document = ebsd.document, !IndexingSession.isDemoScan(document),
              indexing.runs.values.contains(where: { $0.result.rowsDone > 0 }) || indexing.work?.runs.isEmpty == false else { return nil }
        return "Its indexing is not kept this time: the scan was opened as new, or its kept work is from a newer version of \(AppName.display)."
    }

    /// Whether opening the scan at `url` leaves the room as it is, and says so: it holds that scan, and reading it again would end a run or
    /// lose work the app does not keep. A demo scan is read again: that is how it starts over.
    func staysOpen(_ url: URL) -> Bool {
        guard let document = ebsd.document, document.url?.standardizedFileURL == url.standardizedFileURL else { return false }
        let isUnkept = !work.keeps(.patterns) && !IndexingSession.isDemoScan(document)
            && (ebsd.work != nil || indexing.work != nil)
        guard indexing.isBusy || isUnkept || whyWorkIsLost(closing: .ebsdDataset) != nil else { return false }
        report(event: "\(document.fileName) is open already and was not read again: "
            + (indexing.isBusy ? "it is being indexed" : "the work on it is not kept"), in: nil)
        return true
    }

    /// Whose work closing `target` puts away; nil for an image, which `requestClose` asks for, and a map opened on its own.
    private func workSlot(of target: DocumentTarget) -> WorkSlot? {
        switch target {
        case .ebsdDataset, .orientationMap: closesTheScan(target) ? .patterns : nil
        case .eds: .eds
        case .eels: .eels
        case .image: nil
        }
    }

    /// What quitting would lose (`AppDelegate`): every open file with unsaved marks, those whose work could not be kept, and every
    /// room still working; nil when nothing.
    var quitQuestion: String? {
        CloseGuard.question(dirtyFiles: unsavedFiles(openItems.items), unkept: unkeptNamedAtQuit, busyRooms: busyRooms,
                            runs: [runAtQuit].compactMap(\.self))
    }

    /// What quitting does to the indexing run going; nil when none is.
    var runAtQuit: CloseGuard.RunAtQuit? {
        guard indexing.isBusy else { return nil }
        return !work.isKeeping(.patterns) || indexing.isRefiningUnkeptRun ? .lost : indexing.isBehindFinishedRun ? .behindFinished : .kept
    }

    /// The names of the open files whose work could not be kept, or not all of it.
    var unkeptFileNames: [String] { unkeptFileNames(scan: unkeptRun) }

    /// Those the quit question names: not a scan of which only the rows of the run going are lost, which the question says in words.
    var unkeptNamedAtQuit: [String] { unkeptFileNames(scan: runAtQuit == .behindFinished ? indexing.unkeptBesideRunning : unkeptRun) }

    private func unkeptFileNames(scan why: String?) -> [String] {
        // Marks that could not be kept are named as marks.
        let failures = work.failures.filter { if case .marks = $0.key { false } else { true } }
        return Set(failures.values.map(\.name) + [why == nil ? nil : ebsd.document?.fileName].compactMap(\.self)).sorted()
    }

    /// Ends the runs whose rows are kept as far as they came, and writes everything: the app is about to quit.
    func endRunsAndKeepWork() {
        indexing.stop()
        work.flush()
    }

    /// The rooms with work in flight that quitting would end, by title, in the Workspace menu's order.
    var busyRooms: [String] {
        WorkspaceArea.allCases.filter { isWorking($0) }.map(\.title)
    }

    /// ⌘W, File > Close File and ⌫ in Open Files: the selected file, every image it holds (a Velox file's detectors), through
    /// `requestClose`.
    func requestCloseSelected() {
        guard let item = openItems.selected else { return }
        requestClose(openItems.images(ofFileOf: item).map(\.id))
    }

    /// A row's Close Others: every file but `id`, which is selected first; nothing when `id` is not open.
    func requestCloseOthers(keeping id: OpenItem.ID) {
        guard openItems.item(id) != nil else { return }
        requestClose(openItems.items.map(\.id).filter { $0 != id }, keeping: id)
    }

    /// Closes `ids` now when none of them has marks that would be lost (`losesMarks`) or work that could not be kept; otherwise asks first (`closeRequest`) and the
    /// files stay open until the answer (`answerClose`). Nothing while a question is already up.
    func requestClose(_ ids: [OpenItem.ID], keeping: OpenItem.ID? = nil) {
        guard closeRequest == nil else { return }
        let items = ids.compactMap { openItems.item($0) }
        work.flush()
        let unsaved = items.filter(work.losesMarks)
        let unkept = Set(items.compactMap { work.failures[.image($0.id)]?.name }).sorted()
        guard let question = CloseGuard.question(dirtyFiles: unsavedFiles(unsaved), unkept: unkept, busyRooms: []) else {
            closeNow(items.map(\.id), keeping: keeping)
            return
        }
        closeRequest = CloseRequest(items: items.map(\.id), keeping: keeping, question: question,
                                    canSave: !unsaved.isEmpty && unsaved.allSatisfy { $0.canSave },
                                    losesMarks: !unsaved.isEmpty, losesWork: !unkept.isEmpty)
    }

    /// The answer to `request`, the question up: Don't Save closes its files as they are; after Save to Session the files with
    /// nothing left unsaved close, and a file whose save was cancelled or refused stays open; Cancel keeps them all. An answer to
    /// a question no longer up changes nothing.
    func answerClose(_ answer: CloseGuard.Answer, to request: CloseRequest) {
        guard closeRequest == request else { return }
        closeRequest = nil
        switch answer {
        case .discard:
            closeNow(request.items, keeping: request.keeping)
        case .save:
            closeNow(request.items.filter { openItems.item($0).map { !work.losesMarks(of: $0) } ?? false }, keeping: request.keeping)
        case .cancel:
            break
        }
    }

    /// Closes `ids`; Close Others' kept file is selected first, so no other file is selected on the way.
    private func closeNow(_ ids: [OpenItem.ID], keeping: OpenItem.ID?) {
        guard !ids.isEmpty else { return }
        if let keeping { openItems.select(keeping) }
        for id in ids { openItems.close(id) }
    }

    /// The names of the files among `items` whose marks would be lost, as the sidebar titles them (two files of one name are told
    /// apart by their folder).
    private func unsavedFiles(_ items: [OpenItem]) -> [String] {
        let titles = openItems.displayTitles
        return items.filter(work.losesMarks).map { titles[$0.id] ?? $0.url.lastPathComponent }
    }

    /// Whether `area` has a run in flight that quitting would end.
    private func isWorking(_ area: WorkspaceArea) -> Bool {
        switch area {
        // A restored file's own steps on their way back are kept already (#1378).
        case .edx: edx.isBusy && !work.restoring.contains(.eds)
        case .eels: isEELSRoomBusy && !eels.isReturning
        // A CBED run and a STEM scan take minutes and belong to their Simulation document, selected or not (#1211).
        case .diffraction: openItems.items.contains(where: { $0.diffraction.isFitting || $0.diffraction.isIndexing || $0.cbed.isComputing })
        case .patterns: ebsd.isBusy && ebsd.returning == nil
        case .indexing: indexing.isBusy
        case .maps: maps.isBusy
        case .image: simulatingDocument != nil || summingItem != nil || openItems.items.contains(where: { $0.stem.isRunning })
        case .fft: false
        }
    }
}
