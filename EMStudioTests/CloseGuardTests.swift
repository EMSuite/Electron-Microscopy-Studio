//
//  CloseGuardTests.swift
//  What closing a file or quitting asks before it loses work (`CloseGuard`, `AppState.requestClose`, `AppState.quitQuestion`): a
//  file whose marks are not saved to its session file is named, and stays open until the answer; a save clears the question; a
//  file with nothing unsaved closes at once, as before; a room still working (an indexing run) is named at quit. The planted
//  fixture (Fixtures/planted-2d.dm4) is copied into a fresh temporary folder per test.
//  Red before: no `CloseGuard` and no `requestClose`; every close (`OpenItems.closeSelected`, `close`, `closeOthers`) removed a
//  file with unsaved marks without a word, and quitting asked nothing.
//

import XCTest
import DiffractoCore
import ImagoCore
@testable import EMStudio
import TEMCore
import TEMSession

nonisolated final class CloseGuardTests: XCTestCase {

    /// A copy of the planted fixture in a fresh temporary folder, removed after the test.
    private func plantedCopy(named name: String = "planted.dm4") throws -> URL {
        let source = try XCTUnwrap(Bundle(for: CloseGuardTests.self).url(forResource: "planted-2d", withExtension: "dm4"),
                                   "planted-2d.dm4 is not in the test bundle")
        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("mactem-close-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(name)
        try FileManager.default.copyItem(at: source, to: url)
        return url
    }

    /// One distance drawn on `item`, as the Image room's tool draws it: its marks are then not saved.
    @MainActor private func drawADistance(on item: OpenItem) throws {
        let image = try XCTUnwrap(item.session.image, "the file is read")
        let mark = ImageMark(kind: .distance, points: [ImagePoint(x: 1, y: 1), ImagePoint(x: 4, y: 3)])
        XCTAssertNil(item.measurements.add(mark, on: image), "the mark is recorded")
        XCTAssertTrue(item.measurements.isDirty)
    }

    /// `item`'s marks saved as File > Save to Session records a save that was written (the write itself is `SessionUITests`').
    @MainActor private func markSaved(_ item: OpenItem) throws {
        let identity = try XCTUnwrap(item.openedIdentity, "the read gave the pixels' identity")
        let request = try item.measurements.saveRequest(opened: identity)
        item.measurements.didSave(request, opened: identity)
        XCTAssertFalse(item.measurements.isDirty)
    }

    // MARK: - The words

    /// Red under: a question when nothing would be lost; the number agreement lost; every name of a long list written out; Return
    /// on Close Anyway when no save is offered.
    func testTheQuestionNamesWhatWouldBeLost() {
        XCTAssertNil(CloseGuard.question(dirtyFiles: [], busyRooms: []))
        XCTAssertEqual(CloseGuard.question(dirtyFiles: ["scan.dm4"], busyRooms: []),
                       "The marks on “scan.dm4” are not saved to its session file.")
        XCTAssertEqual(CloseGuard.question(dirtyFiles: [], busyRooms: ["Indexing"]), "Indexing is still working.")
        XCTAssertEqual(CloseGuard.question(dirtyFiles: [], busyRooms: ["Indexing"], runs: [.kept, .kept]),
                       "Indexing is still working. The rows indexed so far are kept.")
        // A demo scan's run in another window is lost, so nothing is promised. Mutation: promised when any run is kept.
        XCTAssertNil(CloseGuard.rowsSentence([.kept, .lost]))
        XCTAssertNil(CloseGuard.rowsSentence([]))
        XCTAssertEqual(CloseGuard.rowsSentence([.behindFinished]), "The rows indexed so far are lost: the finished run before them is kept with the file.")
        XCTAssertEqual(CloseGuard.rowsSentence([.kept, .behindFinished]), "Where a finished run is kept with its file, the rows indexed since are lost.")
        XCTAssertEqual(CloseGuard.question(dirtyFiles: [], unkept: ["scan.h5"], busyRooms: []), "Not all the work on “scan.h5” could be kept.")
        XCTAssertEqual(CloseGuard.question(dirtyFiles: ["a.dm4", "b.dm4"], busyRooms: ["Indexing", "Maps"]),
                       "The marks on “a.dm4” and “b.dm4” are not saved to their session files. Indexing and Maps are still working.")
        XCTAssertEqual(CloseGuard.question(dirtyFiles: ["1", "2", "3", "4", "5"], busyRooms: []),
                       "The marks on “1”, “2”, “3” and 2 more are not saved to their session files.")
        XCTAssertEqual(CloseGuard.closeButtons(canSave: true), [.save, .discard, .cancel])
        XCTAssertEqual(CloseGuard.closeButtons(canSave: false), [.cancel, .discard], "Return never closes when no save is offered")
        XCTAssertEqual(CloseGuard.title(of: .discard, canSave: true), "Don't Save")
        XCTAssertEqual(CloseGuard.title(of: .discard, canSave: false), "Close Anyway")
    }

    // MARK: - Through the window's state

    /// An AppState with one file whose marks are not saved names the file; once they are saved, nothing is asked. Red under:
    /// `quitQuestion` leaving the files out, or `isDirty` not asked (a saved file still named).
    @MainActor func testAFileWithUnsavedMarksIsNamedUntilTheyAreSaved() async throws {
        let state = AppState()
        await state.open(urls: [try plantedCopy()])?.value
        let item = try XCTUnwrap(state.openItems.selected)
        XCTAssertNil(state.quitQuestion, "a file just opened has nothing unsaved")
        try drawADistance(on: item)
        XCTAssertEqual(state.quitQuestion, "The marks on “planted.dm4” are not saved to its session file.")
        try markSaved(item)
        XCTAssertNil(state.quitQuestion, "saved: nothing to ask")
    }

    /// Close on a file with unsaved marks leaves it open until the answer: Cancel keeps it, Don't Save closes it. Red under:
    /// `requestCloseSelected` closing at once (as `closeSelected` did); Cancel closing; Don't Save keeping the file; a second
    /// close replacing the question that is up.
    @MainActor func testCloseWaitsForTheAnswerWhenMarksAreNotSaved() async throws {
        let state = AppState()
        await state.open(urls: [try plantedCopy()])?.value
        let item = try XCTUnwrap(state.openItems.selected)
        try drawADistance(on: item)

        state.requestCloseSelected()
        XCTAssertEqual(state.openItems.items.map(\.id), [item.id], "the file stays open while the question is up")
        let asked = try XCTUnwrap(state.closeRequest, "a question is up")
        XCTAssertEqual(asked.items, [item.id])
        XCTAssertNil(asked.keeping)
        XCTAssertTrue(asked.canSave, "a read file with its pixels can be saved: Save to Session is offered")
        XCTAssertEqual(asked.question, "The marks on “planted.dm4” are not saved to its session file.")
        state.requestClose([item.id])
        XCTAssertEqual(state.closeRequest, asked, "one question at a time")

        state.answerClose(.cancel, to: asked)
        XCTAssertNil(state.closeRequest)
        XCTAssertEqual(state.openItems.items.map(\.id), [item.id], "Cancel keeps the file")
        XCTAssertTrue(item.measurements.isDirty, "and its marks")

        state.requestClose([item.id])
        let again = try XCTUnwrap(state.closeRequest)
        state.answerClose(.discard, to: asked)
        XCTAssertEqual(state.closeRequest, again, "an answer to a question no longer up changes nothing")
        XCTAssertEqual(state.openItems.items.count, 1)
        state.answerClose(.discard, to: again)
        XCTAssertNil(state.closeRequest)
        XCTAssertTrue(state.openItems.items.isEmpty, "Don't Save closes it")
    }

    /// Close Others over two files with unsaved marks asks about both; after Save to Session the file that saved closes and the
    /// one whose save did not happen stays, with the kept file selected; a file with nothing unsaved closes without a question.
    /// Red under: the save's answer closing every file; Close Others not selecting the kept file first; a clean file asked about.
    @MainActor func testAfterASaveTheSavedFilesCloseAndACleanFileClosesAtOnce() async throws {
        let state = AppState()
        await state.open(urls: [try plantedCopy(named: "a.dm4"), try plantedCopy(named: "b.dm4"), try plantedCopy(named: "c.dm4")])?.value
        XCTAssertEqual(state.openItems.items.count, 3)
        let a = state.openItems.items[0], b = state.openItems.items[1], c = state.openItems.items[2]
        try drawADistance(on: a)
        try drawADistance(on: b)

        state.requestCloseOthers(keeping: c.id)
        XCTAssertEqual(state.openItems.items.count, 3, "nothing closes while the question is up")
        let asked = try XCTUnwrap(state.closeRequest)
        XCTAssertEqual(asked.items, [a.id, b.id])
        XCTAssertEqual(asked.keeping, c.id)
        XCTAssertEqual(asked.question, "The marks on “a.dm4” and “b.dm4” are not saved to their session files.")

        try markSaved(a)   // a's save was written; b's panel was cancelled
        state.answerClose(.save, to: asked)
        XCTAssertEqual(state.openItems.items.map(\.id), [b.id, c.id], "the saved file closed, the unsaved one stayed")
        XCTAssertTrue(state.openItems.selected === c, "Close Others selects the kept file")

        state.requestClose([c.id])
        XCTAssertNil(state.closeRequest, "nothing unsaved: no question")
        XCTAssertEqual(state.openItems.items.map(\.id), [b.id], "and the file closed at once")
    }

    /// A room still working is named at quit: the shipped nickel scan opened as a person opens it and Hough indexing started.
    /// Red under: `busyRooms` leaving the Indexing room out, or `quitQuestion` leaving the rooms out.
    @MainActor func testARunningIndexingRunIsNamedAtQuit() async throws {
        let url = try XCTUnwrap(DemoDocuments.Shipped.nickelEBSD.url, "DemoData/ is not in the bundle")
        let state = AppState()
        await state.open(urls: [url])?.value
        try await waitUntil("state.ebsd.hasDataset", seconds: 20) { state.ebsd.hasDataset }
        for _ in 0..<12_000 where state.ebsd.isBusy || state.maps.isBusy { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(state.ebsd.hasDataset)
        XCTAssertFalse(state.busyRooms.contains("Indexing"), "nothing runs yet")

        let run = state.indexing.index()
        XCTAssertTrue(state.indexing.isIndexing)
        XCTAssertTrue(state.busyRooms.contains("Indexing"), "\(state.busyRooms)")
        let question = try XCTUnwrap(state.quitQuestion, "quitting now would end the run")
        XCTAssertTrue(question.contains("Indexing"), question)

        state.indexing.stop()
        await run.value
        XCTAssertFalse(state.busyRooms.contains("Indexing"), "stopped: the room is no longer named")
    }

    /// Close File asks only while an indexing run is going (#1210): the rows indexed are kept with the scan, so a run that has ended is
    /// not asked for. Red before: the scan and its run were gone at ⌘W in Maps, Patterns and Indexing. Mutation: closed without asking.
    @MainActor func testClosingAScanAsksOnlyWhileIndexingRuns() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CloseGuardTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        // A copy: the demo scan itself keeps no work.
        let url = folder.appendingPathComponent("scan.h5")
        try FileManager.default.copyItem(at: try XCTUnwrap(DemoDocuments.Shipped.nickelEBSD.url, "DemoData/ is not in the bundle"), to: url)
        let state = AppState(launch: LaunchOptions(arguments: []), workStore: WorkStore(folder: folder.appendingPathComponent("Work")))
        await state.open(urls: [url])?.value
        try await waitUntil("the scan", seconds: 20) { state.ebsd.hasDataset && !state.ebsd.isBusy && !state.maps.isBusy }
        _ = state.indexing.index()
        try await waitUntil("a row", seconds: 20) { state.indexing.result?.rowsDone ?? 0 > 0 }
        state.requestCloseDocument(.ebsdDataset)
        let request = try XCTUnwrap(state.roomCloseRequest, "a run is going")
        XCTAssertEqual(request, .running(.ebsdDataset, isKept: true))
        XCTAssertTrue(request.question.contains("kept with the file"))
        XCTAssertTrue(RoomCloseRequest.running(.ebsdDataset, isKept: false).question.hasSuffix("are lost."))
        XCTAssertTrue(state.ebsd.hasDataset, "nothing closes before the answer")
        state.closeRoom(request)
        XCTAssertNil(state.roomCloseRequest)
        XCTAssertFalse(state.ebsd.hasDataset)

        await state.open(urls: [url])?.value
        try await waitUntil("the rows indexed are back", seconds: 30) { state.work.restoring.isEmpty && state.indexing.result?.rowsDone ?? 0 > 0 }
        XCTAssertTrue(state.indexing.wasStopped)
        state.requestCloseDocument(.ebsdDataset)
        XCTAssertNil(state.roomCloseRequest, "kept: nothing to ask")
        XCTAssertFalse(state.ebsd.hasDataset)
    }

    /// Work that cannot be written is asked for at Close File and named at quit. Mutation: the failure read before the last write.
    @MainActor func testWorkThatCannotBeKeptIsAskedFor() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CloseGuardTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("scan.h5"), blocked = folder.appendingPathComponent("blocked")
        try FileManager.default.copyItem(at: try XCTUnwrap(DemoDocuments.Shipped.nickelEBSD.url, "DemoData/ is not in the bundle"), to: url)
        try Data().write(to: blocked)   // a file where the store's folder should be
        let state = AppState(launch: LaunchOptions(arguments: []), workStore: WorkStore(folder: blocked))
        await state.open(urls: [url])?.value
        try await waitUntil("the scan", seconds: 20) { state.ebsd.hasDataset && !state.ebsd.isBusy && !state.maps.isBusy }
        state.ebsd.editPipeline { $0.binning = 2 }
        try await waitUntil("the failed write") { !state.work.failures.isEmpty }
        XCTAssertEqual(state.quitQuestion, "Not all the work on “scan.h5” could be kept.")
        // Red before: "You don't have permission to save the file “patterns.json” in the folder “136f9d…”": names only the app knows.
        let why = try XCTUnwrap(state.work.failures.values.first?.why)
        XCTAssertFalse(why.contains(".json"), why)
        XCTAssertTrue(why.contains(blocked.path), why)
        state.requestCloseDocument(.ebsdDataset)
        let request = try XCTUnwrap(state.roomCloseRequest)
        XCTAssertTrue(state.ebsd.hasDataset)
        state.closeRoom(request)
        XCTAssertFalse(state.ebsd.hasDataset)
        XCTAssertNil(state.quitQuestion)
    }

    /// An image whose work could not be written is asked for as its marks are. Mutation: only the marks asked for, so a full disk loses the
    /// FFT, diffraction and particle work at ⌘W without a word.
    @MainActor func testAnImageWhoseWorkCannotBeKeptIsAskedFor() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CloseGuardTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let blocked = folder.appendingPathComponent("blocked")
        try Data().write(to: blocked)
        let state = AppState(launch: LaunchOptions(arguments: []), workStore: WorkStore(folder: blocked))
        await state.open(urls: [try plantedCopy()])?.value
        let item = try XCTUnwrap(state.openItems.selected)
        try await waitUntil("the record looked for") { state.work.restoring.isEmpty }
        item.particles.setSettings { $0.sigma = 1.5 }
        state.requestCloseSelected()
        let request = try XCTUnwrap(state.closeRequest)
        XCTAssertEqual(request.title, "Close and lose the work?")
        XCTAssertEqual(request.detail, "Not all the work on “planted.dm4” could be kept. Closing loses the rest.")
        XCTAssertFalse(request.canSave)
        state.answerClose(.cancel, to: request)
        XCTAssertEqual(state.openItems.items.count, 1)
        try drawADistance(on: item)
        state.requestCloseSelected()
        let both = try XCTUnwrap(state.closeRequest)
        XCTAssertTrue(both.canSave && both.losesMarks && both.losesWork, both.detail)
        state.answerClose(.discard, to: both)
        XCTAssertTrue(state.openItems.items.isEmpty)
    }

    /// A STEM scan in flight is the Imaging room's running work: quitting asks, and the app holds its activity while it runs (#1211).
    /// Red before: `busyRooms` was empty during a scan, so a quit or a close ended minutes of work without a question.
    @MainActor func testARunningSTEMScanIsNamedAtQuit() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.newSimulation()?.value
        let simulation = try XCTUnwrap(state.openItems.selected)
        simulation.diffraction.setCrystal(.phase(PhaseCrystal(id: "mp-149", name: "Si", structure: CrystalPresets.silicon)))
        simulation.diffraction.setZoneAxis(SIMD3(1, 1, 0))
        simulation.multislice.setThickness(nm: 5)
        simulation.stem.changeSettings {
            $0.semiangleMrad = 20
            $0.scanStepAngstrom = 0.5
            $0.collectMrad = 100
            $0.defocusNM = 0
        }
        XCTAssertNil(state.stemVerbRefusal(of: simulation), "the run can go")
        XCTAssertFalse(state.busyRooms.contains(WorkspaceArea.image.title), "nothing runs yet")
        let shown = state.showSTEMImage(of: simulation)
        try await waitUntil("the scan to start", seconds: 60) { simulation.stem.isRunning }
        XCTAssertTrue(state.busyRooms.contains(WorkspaceArea.image.title), "\(state.busyRooms)")
        XCTAssertNotNil(state.quitQuestion, "quitting now would end the scan")
        simulation.stem.stop()
        await shown?.value
        try await waitUntil("the scan to stop", seconds: 60) { !simulation.stem.isRunning }
        XCTAssertFalse(state.busyRooms.contains(WorkspaceArea.image.title), "stopped: the room is no longer named")
    }
}
