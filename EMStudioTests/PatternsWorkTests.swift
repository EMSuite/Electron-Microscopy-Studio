//
//  PatternsWorkTests.swift
//  An EBSD scan opens again with the work done on it (#1378): the processing and the map of Patterns, the phases, settings, master
//  patterns and runs of Indexing. The shipped nickel scan is copied first, as the demo itself keeps no work.
//  Red before: every one of them was gone once the scan closed.
//

import XCTest
import TEMCore
import TEMSession
@testable import EMStudio

nonisolated final class PatternsWorkTests: XCTestCase {

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PatternsWorkTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    /// A copy of the shipped scan (and its master pattern) in `folder`.
    private func scan(in folder: URL) throws -> (scan: URL, master: URL) {
        let scan = folder.appendingPathComponent("scan.h5"), master = folder.appendingPathComponent("ni-master.h5")
        try FileManager.default.copyItem(at: try XCTUnwrap(DemoDocuments.Shipped.nickelEBSD.url, "DemoData/ is not in the bundle"), to: scan)
        try FileManager.default.copyItem(at: try XCTUnwrap(DemoDocuments.Shipped.nickelMasterPattern.url, "DemoData/ holds no master pattern"),
                                         to: master)
        return (scan, master)
    }

    /// A window with `url` open, its work back and its passes ended.
    @MainActor private func window(_ url: URL, _ store: WorkStore) async throws -> AppState {
        let state = AppState(launch: LaunchOptions(arguments: []), workStore: store)
        await state.ebsd.open(url: url).value
        try await waitUntil("the scan's passes", seconds: 90) { state.work.restoring.isEmpty && !state.ebsd.isBusy && state.ebsd.returning == nil }
        return state
    }

    /// Looking through a scan is no work: a point picked, a quality map made. Mutation: the picked point taken for work.
    @MainActor func testAScanOnlyLookedAtIsNoWork() async throws {
        let folder = try temporaryFolder(), store = WorkStore(folder: folder.appendingPathComponent("Work"))
        let state = try await window(try scan(in: folder).scan, store)
        state.ebsd.pin(EBSDPosition(row: 3, column: 4))
        state.ebsd.showMap(.imageQuality)
        try await waitUntil("the quality maps", seconds: 60) { !state.ebsd.isBusy }
        XCTAssertNil(PatternsWork(state.ebsd, state.indexing))
    }

    /// The processing, the map and a Hough run come back: the run's points bit for bit, its bands and exports with its libraries built
    /// again, current as it was. Mutation: the processing set after the runs land, which stales them for good when it is the file's.
    @MainActor func testAnIndexedScanReopensWithItsWork() async throws {
        let folder = try temporaryFolder(), store = WorkStore(folder: folder.appendingPathComponent("Work")), url = try scan(in: folder).scan
        let first = try await window(url, store)
        first.ebsd.editPipeline { $0.binning = 2 }
        first.ebsd.showMap(.tile(VirtualBSETile(row: 1, column: 2)))
        first.ebsd.pin(EBSDPosition(row: 5, column: 7))
        await first.ebsd.process().value
        XCTAssertNotNil(first.ebsd.processed)
        first.indexing.editSettings { $0.bands = 8 }
        await first.indexing.index().value
        first.indexing.setLayer(.fit)
        let run = try XCTUnwrap(first.indexing.runs[.hough])
        XCTAssertTrue(run.result.isComplete)
        XCTAssertEqual(run.source, .processedScan)
        let record = try XCTUnwrap(first.indexing.methodJSON()), pipeline = first.ebsd.pipeline
        first.ebsd.close()
        XCTAssertNil(PatternsWork(first.ebsd, first.indexing))

        let second = try await window(url, store)
        try await waitUntil("the run is back", seconds: 20) { second.indexing.runs[.hough] != nil }
        XCTAssertEqual(second.ebsd.pipeline, pipeline)
        XCTAssertEqual(second.ebsd.mapChoice, .tile(VirtualBSETile(row: 1, column: 2)))
        XCTAssertEqual(second.ebsd.pinned, EBSDPosition(row: 5, column: 7))
        XCTAssertEqual(second.ebsd.processedWith, pipeline, "processed again by itself")
        let back = try XCTUnwrap(second.indexing.runs[.hough])
        XCTAssertEqual(back.result.solutions, run.result.solutions)
        XCTAssertEqual(back.seconds, run.seconds)
        XCTAssertEqual(back.key, run.key, "the same run, not written again")
        XCTAssertEqual(second.indexing.layer, .fit)
        XCTAssertFalse(second.indexing.isStale)
        XCTAssertEqual(try second.indexing.methodJSON(), record)
        XCTAssertNotNil(try second.indexing.crystalMap())

        // Start Over leaves the scan as the file holds it, and nothing of the work.
        await second.ebsd.startOver().value
        XCTAssertNil(PatternsWork(second.ebsd, second.indexing))
        XCTAssertTrue(second.indexing.runs.isEmpty)
        second.ebsd.close()
        let third = try await window(url, store)
        XCTAssertNil(PatternsWork(third.ebsd, third.indexing))
    }

    /// A Dictionary run and its refinement come back with the master pattern opened again, from where it was or under another name: the best match, the
    /// refined scores and the method record are the run's. Without it the run is still on screen, and the link waits.
    /// Mutation: the run's inputs left naming the old path, so it reads as stale.
    @MainActor func testADictionaryRunReopensWithItsMasterPattern() async throws {
        let folder = try temporaryFolder(), store = WorkStore(folder: folder.appendingPathComponent("Work")), files = try scan(in: folder)
        let first = try await window(files.scan, store)
        await first.indexing.openMasterPattern(url: files.master).value
        first.indexing.setMethod(.dictionary)
        first.indexing.editDictionarySettings { $0.resolution = 10; $0.keep = 3 }
        first.indexing.setRefinesAfterIndexing(true)
        await first.indexing.index().value
        let run = try XCTUnwrap(first.indexing.runs[.dictionary]), refined = try XCTUnwrap(first.indexing.heldRefinement)
        XCTAssertTrue(refined.result.isComplete)
        let record = try XCTUnwrap(first.indexing.methodJSON()), scores = try XCTUnwrap(first.indexing.refinementScores)
        first.ebsd.close()

        // Gone: the run is on screen without its dictionary, and the link waits.
        let bytes = try Data(contentsOf: files.master)
        try FileManager.default.removeItem(at: files.master)
        let without = try await window(files.scan, store)
        // As text: a refined point has no fit and no pattern quality, and NaN equals nothing.
        let solutions = refined.result.solutions.map { String(describing: $0) }
        XCTAssertEqual(without.indexing.shownRun?.result.solutions.map { String(describing: $0) }, solutions)
        XCTAssertTrue(without.indexing.dictionaryPlans.isEmpty)
        XCTAssertEqual(without.indexing.work?.masters.count, 1)
        without.ebsd.close()

        try bytes.write(to: files.master)
        let second = try await window(files.scan, store)
        try await waitUntil("the dictionary is back", seconds: 60) { !second.indexing.dictionaryPlans.isEmpty }
        XCTAssertEqual(second.indexing.runs[.dictionary]?.result.dictionary, run.result.dictionary)
        XCTAssertEqual(second.indexing.heldRefinement?.result.solutions.map { String(describing: $0) }, solutions)
        XCTAssertEqual(second.indexing.refinementScores?.before, scores.before)
        XCTAssertEqual(second.indexing.refinementScores?.after, scores.after)
        XCTAssertFalse(second.indexing.isStale)
        XCTAssertFalse(second.indexing.verbHelp.hasPrefix("Refine the"), second.indexing.verbHelp)
        XCTAssertEqual(try second.indexing.methodJSON(), record)
        await second.indexing.showPattern().value
        try await waitUntil("the best match") { second.indexing.bestMatchPosition != nil }
        second.ebsd.close()

        // Moved: its bookmark finds it, and the run is still made of what the room holds.
        try FileManager.default.moveItem(at: files.master, to: folder.appendingPathComponent("moved.h5"))
        let third = try await window(files.scan, store)
        try await waitUntil("the dictionary of the moved file", seconds: 60) { !third.indexing.dictionaryPlans.isEmpty }
        XCTAssertFalse(third.indexing.isStale)
        XCTAssertEqual(third.indexing.work?.masters.first?.path.hasSuffix("moved.h5"), true)

        // Refined again on a run too large to keep: the finished refinement goes with its run, so neither question promises it.
        // Red before: "the finished run before them is kept with the file".
        third.indexing.largestKeptRun = (third.indexing.runs[.dictionary]?.keptBytes ?? 0) - 1
        third.indexing.editRefineSettings { $0.trustAngle += 1 }
        _ = third.indexing.index()
        XCTAssertTrue(third.indexing.isRefining)
        XCTAssertEqual(third.runAtQuit, .lost)
        XCTAssertEqual(third.unkeptNamedAtQuit, [files.scan.lastPathComponent])
        third.requestCloseDocument(.ebsdDataset)
        let question = try XCTUnwrap(third.roomCloseRequest).question
        XCTAssertTrue(question.contains("are lost. ") && question.contains("too large to keep"), question)
        third.indexing.stop()
    }

    /// A run whose bytes are gone is said and left out; the settings come back. Mutation: one lost run dropping the record.
    @MainActor func testALostRunLeavesTheRest() async throws {
        let folder = try temporaryFolder(), store = WorkStore(folder: folder.appendingPathComponent("Work")), url = try scan(in: folder).scan
        let first = try await window(url, store)
        first.indexing.editSettings { $0.bands = 7 }
        await first.indexing.index().value
        let work = try XCTUnwrap(first.indexing.work)
        first.ebsd.close()
        let second = try await window(url, WorkStore(folder: folder.appendingPathComponent("Other")))
        var said: [String] = []
        second.indexing.onEvent = { said.append($0) }
        await second.indexing.restore(work, from: { _ in nil }).value
        XCTAssertTrue(second.indexing.runs.isEmpty)
        XCTAssertEqual(second.indexing.settings.bands, 7)
        XCTAssertEqual(said, ["The Hough indexing kept with this scan could not be read: Index again"])
    }

    /// A method that runs again leaves its last run in the record until the new one has ended with a row. Mutation: the run replaced as the
    /// new one starts, so a quit or a crash a minute into it loses an hour's run and the new one.
    @MainActor func testTheLastRunIsKeptUntilTheNextHasEnded() async throws {
        let folder = try temporaryFolder(), store = WorkStore(folder: folder.appendingPathComponent("Work")), url = try scan(in: folder).scan
        let first = try await window(url, store)
        await first.indexing.index().value
        let kept = try XCTUnwrap(first.indexing.work?.runs.first?.key)
        let again = first.indexing.index()
        XCTAssertTrue(first.indexing.isIndexing)
        XCTAssertEqual(first.indexing.work?.runs.map(\.key), [kept], "no row yet")
        XCTAssertNotNil(first.indexing.archive(kept))
        first.indexing.stop()
        await again.value
        XCTAssertEqual(first.indexing.work?.runs.map(\.key), [kept], "stopped before a row")
        await first.indexing.index().value
        let newer = try XCTUnwrap(first.indexing.runs[.hough]?.key)
        XCTAssertNotEqual(newer, kept)
        XCTAssertEqual(first.indexing.work?.runs.map(\.key), [newer])
    }

    /// A run stopped on the way never takes the place of a finished one: the close says that its rows go, and the finished run comes back;
    /// stopped and then closed, it asks. One that reaches the end takes the place. Mutation: the last run with a row kept, whatever it was.
    @MainActor func testAStoppedRunNeverReplacesAFinishedOne() async throws {
        let folder = try temporaryFolder(), store = WorkStore(folder: folder.appendingPathComponent("Work")), url = try scan(in: folder).scan
        let first = try await window(url, store)
        await first.indexing.index().value
        let finished = try XCTUnwrap(first.indexing.runs[.hough])
        XCTAssertTrue(finished.result.isComplete)
        _ = first.indexing.index()
        XCTAssertNil(first.indexing.unkeptRun, "no row yet, so nothing goes")
        try await waitUntil("a row", seconds: 20) { first.indexing.result?.rowsDone ?? 0 > 0 }
        // Quit says the same as Close File. Red before: "Not all the work on “scan.h5” could be kept."
        let windows = AppWindows()
        windows.enroll(first)
        XCTAssertEqual(windows.quitQuestion, "Indexing is still working. The rows indexed so far are lost: the finished run before them is kept "
            + "with the file.")
        XCTAssertEqual(first.quitQuestion, windows.quitQuestion)
        XCTAssertEqual(windows.toldAtQuit, ["scan.h5"], "so that Quit does not ask a second time")
        first.requestCloseDocument(.ebsdDataset)
        let request = try XCTUnwrap(first.roomCloseRequest)
        XCTAssertEqual(request, .running(.ebsdDataset, isKept: true, keepsFinished: true))
        XCTAssertTrue(request.question.contains("the finished run before it is kept"), request.question)
        first.closeRoom(request)
        XCTAssertFalse(first.ebsd.hasDataset, "asked once")

        let second = try await window(url, store)
        XCTAssertEqual(second.indexing.runs[.hough]?.key, finished.key)
        XCTAssertEqual(second.indexing.runs[.hough]?.result.isComplete, true)
        // Stopped twice in a row: the second is no more a reason to let the finished run go than the first.
        for _ in 0..<2 {
            let again = second.indexing.index()
            try await waitUntil("a row again", seconds: 20) { second.indexing.result?.rowsDone ?? 0 > 0 }
            second.indexing.stop()
            await again.value
            XCTAssertEqual(second.indexing.runs[.hough]?.result.isComplete, false, "the rows so far are on screen")
            XCTAssertEqual(second.indexing.work?.runs.map(\.key), [finished.key])
        }
        second.requestCloseDocument(.ebsdDataset)
        let left = try XCTUnwrap(second.roomCloseRequest, "the rows on screen would be lost")
        XCTAssertTrue(left.losesWork)
        XCTAssertTrue(left.question.contains("did not reach the end"), left.question)
        second.roomCloseRequest = nil

        await second.indexing.index().value
        let newer = try XCTUnwrap(second.indexing.runs[.hough]?.key)
        XCTAssertEqual(second.indexing.work?.runs.map(\.key), [newer])
        XCTAssertNil(second.indexing.unkeptRun)
    }

    /// Quit ends a run as Stop does: its rows are on the disk. Mutation: the app left with the last write from before the question.
    @MainActor func testQuitKeepsTheRowsOfARunGoing() async throws {
        let folder = try temporaryFolder(), store = WorkStore(folder: folder.appendingPathComponent("Work")), url = try scan(in: folder).scan
        let windows = AppWindows(), first = try await window(url, store)
        windows.enroll(first)
        _ = first.indexing.index()
        try await waitUntil("a row", seconds: 20) { first.indexing.result?.rowsDone ?? 0 > 0 }
        XCTAssertFalse(first.indexing.isBehindFinishedRun)
        // Stopped and begun again: the run before it was no finished one, so nothing is lost. Mutation: the scan named as not kept.
        first.indexing.stop()
        _ = first.indexing.index()
        try await waitUntil("a row again", seconds: 20) { first.indexing.result?.rowsDone ?? 0 > 0 }
        let question = try XCTUnwrap(windows.quitQuestion)
        XCTAssertTrue(question.contains("The rows indexed so far are kept."), question)
        XCTAssertFalse(question.contains("could be kept"), question)
        windows.endRunsAndKeepWork()
        let rows = try XCTUnwrap(first.indexing.result?.rowsDone)
        let second = try await window(url, store)
        XCTAssertEqual(second.indexing.runs[.hough]?.result.rowsDone, rows)
    }

    /// Two windows index at the quit, the demo scan in one of them: its rows are lost, so the question promises nothing; the person's own rows
    /// are kept all the same. Mutation: the promise made as soon as one run is kept.
    @MainActor func testQuitPromisesNothingWhileADemoRunGoesToo() async throws {
        let folder = try temporaryFolder(), store = WorkStore(folder: folder.appendingPathComponent("Work")), url = try scan(in: folder).scan
        let windows = AppWindows(), own = try await window(url, store)
        let demo = try await window(try XCTUnwrap(DemoDocuments.Shipped.nickelEBSD.url, "DemoData/ is not in the bundle"), store)
        windows.enroll(own); windows.enroll(demo)
        _ = own.indexing.index()
        try await waitUntil("a row", seconds: 20) { own.indexing.result?.rowsDone ?? 0 > 0 }
        XCTAssertTrue(try XCTUnwrap(windows.quitQuestion).contains("The rows indexed so far are kept."))
        _ = demo.indexing.index()
        let question = try XCTUnwrap(windows.quitQuestion)
        XCTAssertTrue(question.contains("still working"), question)
        XCTAssertFalse(question.contains("kept"), question)
        windows.endRunsAndKeepWork()
        XCTAssertFalse(own.indexing.isBusy || demo.indexing.isBusy)
        let rows = try XCTUnwrap(own.indexing.result?.rowsDone)
        let again = try await window(url, store)
        XCTAssertEqual(again.indexing.runs[.hough]?.result.rowsDone, rows)
        XCTAssertFalse(demo.work.keeps(.patterns))
    }

    /// A run made on another projection centre than the scan's now (it was corrected in the file, whose fingerprint may not tell) is stale,
    /// and states the centre it was made on. Mutation: the scan's centre taken for the run's.
    @MainActor func testARunOfAnotherDetectorIsStale() async throws {
        let folder = try temporaryFolder(), url = try scan(in: folder).scan
        let first = try await window(url, WorkStore(folder: folder.appendingPathComponent("Work")))
        await first.indexing.index().value
        var work = try XCTUnwrap(first.indexing.work)
        let archive = try XCTUnwrap(first.indexing.archive(work.runs[0].key))()
        XCTAssertEqual(work.runs[0].detector, first.ebsd.dataset?.detector.fingerprint)
        work.runs[0].detector = "another"; work.runs[0].projectionCenter = [0.25, 0.5, 0.75]
        let second = try await window(url, WorkStore(folder: folder.appendingPathComponent("Other")))
        await second.indexing.restore(work, from: { _ in archive }).value
        XCTAssertTrue(second.indexing.isStale)
        XCTAssertEqual(second.indexing.resultProjectionCenter, SIMD3(0.25, 0.5, 0.75))
        XCTAssertNil(second.indexing.runs[.hough]?.houghPlan)
        XCTAssertEqual(second.indexing.work?.runs.first?.detector, "another", "written again as it was")
    }

    /// The person was faster than the disk: the settings stay theirs, and the kept runs come back all the same, behind a newer run without
    /// a row. Mutation: a click before the record is read deletes the runs it names.
    @MainActor func testRunsComeBackBesideThePersonsOwnWork() async throws {
        let folder = try temporaryFolder(), url = try scan(in: folder).scan
        let first = try await window(url, WorkStore(folder: folder.appendingPathComponent("Work")))
        await first.indexing.index().value
        let saved = try XCTUnwrap(PatternsWork(first.ebsd, first.indexing)), key = try XCTUnwrap(saved.blobs.first)
        let archive = try XCTUnwrap(first.indexing.archive(key))()
        let second = try await window(url, WorkStore(folder: folder.appendingPathComponent("Other")))
        second.indexing.editSettings { $0.bands = 5 }
        let own = second.indexing.index()
        second.indexing.stop()
        await own.value
        let back = saved.restoreRuns(to: second.indexing, from: { _ in archive })
        XCTAssertEqual(second.indexing.work?.runs.map(\.key), [key], "named while it is read")
        // Another run begun meanwhile would not take its place unless it finished. Mutation: a close that promised its rows.
        let another = second.indexing.index()
        XCTAssertTrue(second.indexing.isBehindFinishedRun)
        second.indexing.stop()
        await another.value
        await back?.value
        XCTAssertEqual(second.indexing.settings.bands, 5)
        XCTAssertEqual(second.indexing.work?.runs.map(\.key), [key])
    }

    /// A run larger than the app keeps is said, asked for at the close, and costs nothing else of the record. Mutation: the whole record
    /// refused with it.
    @MainActor func testARunTooLargeToKeepIsAskedFor() async throws {
        let folder = try temporaryFolder(), store = WorkStore(folder: folder.appendingPathComponent("Work")), url = try scan(in: folder).scan
        let state = try await window(url, store)
        var said: [String] = []
        let report = state.indexing.onEvent
        state.indexing.onEvent = { said.append($0); report?($0) }
        state.indexing.largestKeptRun = 1000
        state.indexing.editSettings { $0.bands = 7 }
        await state.indexing.index().value
        XCTAssertTrue(said.contains { $0.contains("too large to keep") }, "\(said)")
        XCTAssertEqual(state.indexing.work?.runs, [])
        state.requestCloseDocument(.ebsdDataset)
        let request = try XCTUnwrap(state.roomCloseRequest)
        XCTAssertTrue(request.losesWork)
        XCTAssertTrue(request.question.contains("The Hough run is too large to keep with the file"), request.question)
        state.closeRoom(request)
        XCTAssertFalse(state.ebsd.hasDataset)
        let second = try await window(url, store)
        XCTAssertEqual(second.indexing.settings.bands, 7)
        XCTAssertTrue(second.indexing.runs.isEmpty)
    }

    /// A run too large to keep is not held beside the one that takes its place. Mutation: twice the memory on the largest scans.
    @MainActor func testARunTooLargeToKeepIsNotSetAside() async throws {
        let folder = try temporaryFolder(), store = WorkStore(folder: folder.appendingPathComponent("Work")), url = try scan(in: folder).scan
        let state = try await window(url, store)
        state.indexing.largestKeptRun = 1000
        await state.indexing.index().value
        XCTAssertNotNil(state.indexing.unkeptRun)
        let next = state.indexing.index()
        XCTAssertNil(state.indexing.unkeptRun)
        state.indexing.stop()
        await next.value
    }

    /// A run going whose rows turn out too many to keep: the question said they would be kept, so the close asks again; so does Quit.
    /// Mutation: closed on the first answer.
    @MainActor func testARunThatCannotBeKeptAfterAllIsAskedForAgain() async throws {
        let folder = try temporaryFolder(), store = WorkStore(folder: folder.appendingPathComponent("Work")), url = try scan(in: folder).scan
        let state = try await window(url, store), windows = AppWindows()
        windows.enroll(state)
        state.indexing.largestKeptRun = 1000
        _ = state.indexing.index()
        try await waitUntil("a row", seconds: 20) { state.indexing.result?.rowsDone ?? 0 > 0 }
        state.requestCloseDocument(.ebsdDataset)
        let first = try XCTUnwrap(state.roomCloseRequest)
        XCTAssertEqual(first, .running(.ebsdDataset, isKept: true))
        state.closeRoom(first)
        let second = try XCTUnwrap(state.roomCloseRequest, "asked again")
        XCTAssertTrue(second.losesWork)
        XCTAssertTrue(state.ebsd.hasDataset)
        XCTAssertFalse(state.indexing.isBusy)
        state.closeRoom(first)
        XCTAssertTrue(state.ebsd.hasDataset, "an answer to a question no longer asked")
        XCTAssertEqual(windows.unkeptFileNames, ["scan.h5"])
        state.closeRoom(second)
        XCTAssertFalse(state.ebsd.hasDataset)
        XCTAssertTrue(windows.unkeptFileNames.isEmpty)
    }

    /// Opening a scan that is open already leaves it as it is, with work the app does not keep too. Mutations: read again; closed without
    /// asking for a run made on a scan opened as new.
    @MainActor func testOpeningAnOpenScanLeavesItsWork() async throws {
        let folder = try temporaryFolder(), store = WorkStore(folder: folder.appendingPathComponent("Work")), url = try scan(in: folder).scan
        let first = try await window(url, store)
        first.ebsd.editPipeline { $0.binning = 2 }
        first.ebsd.close()

        let windows = AppWindows(), state = AppState(launch: LaunchOptions(arguments: []), workStore: store)
        windows.enroll(state)
        windows.freshOpens.insert(url)
        await state.open(urls: [url])?.value
        try await waitUntil("the scan", seconds: 90) { state.ebsd.hasDataset && !state.ebsd.isBusy }
        state.ebsd.editPipeline { $0.binning = 4 }
        await state.open(urls: [url])?.value
        XCTAssertEqual(state.ebsd.pipeline.binning, 4)
        XCTAssertFalse(state.work.keeps(.patterns))

        state.ebsd.editPipeline { $0.binning = 1 }
        await state.indexing.index().value
        XCTAssertEqual(state.indexing.runs[.hough]?.result.isComplete, true, state.indexing.refusal ?? "")
        state.requestCloseDocument(.ebsdDataset)
        XCTAssertTrue(try XCTUnwrap(state.roomCloseRequest).losesWork)
        XCTAssertEqual(windows.unkeptFileNames, ["scan.h5"])

        // Index again: the finished run goes as well, and the question about the run going says so.
        state.roomCloseRequest = nil
        _ = state.indexing.index()
        state.requestCloseDocument(.ebsdDataset)
        let request = try XCTUnwrap(state.roomCloseRequest)
        XCTAssertTrue(request.losesWork)
        XCTAssertTrue(request.question.contains("Its indexing is not kept this time"), request.question)
        state.closeRoom(request)
        XCTAssertFalse(state.ebsd.hasDataset)
    }

    /// The scan's record cannot be read, so nothing done now is kept: the question about a run going says that the finished run goes too.
    /// Mutation: it promised the finished run, or named only the rows.
    @MainActor func testClosingARunWhereNothingIsKeptSaysSo() async throws {
        let folder = try temporaryFolder(), store = WorkStore(folder: folder.appendingPathComponent("Work")), url = try scan(in: folder).scan
        // A folder in the record's place: there, and not readable as a file.
        let record = store.folder.appending(path: try WorkKey(ofFileAt: url).fingerprint).appending(path: "patterns.json")
        try FileManager.default.createDirectory(at: record, withIntermediateDirectories: true)
        let state = try await window(url, store)
        await state.indexing.index().value
        XCTAssertEqual(state.indexing.runs[.hough]?.result.isComplete, true)
        _ = state.indexing.index()
        state.requestCloseDocument(.ebsdDataset)
        let request = try XCTUnwrap(state.roomCloseRequest)
        XCTAssertTrue(request.losesWork)
        XCTAssertTrue(request.question.contains("are lost. Not all the work on this file could be kept."), request.question)
        XCTAssertFalse(request.question.contains("kept with the file"), request.question)
        state.closeRoom(request)
        XCTAssertFalse(state.ebsd.hasDataset)
    }

    // MARK: Start Over and a fresh open

    /// File > Start Over… is on once something was done, asks, and leaves the file as it opened. Mutation: cleared without the answer;
    /// offered on a file nothing was done on.
    @MainActor func testStartOverAsksFirst() async throws {
        let folder = try temporaryFolder(), store = WorkStore(folder: folder.appendingPathComponent("Work"))
        let state = try await window(try scan(in: folder).scan, store)
        state.navigation.workspaceArea = .patterns
        XCTAssertFalse(state.canStartOver)
        state.requestStartOver()
        XCTAssertNil(state.startOverRequest)
        state.ebsd.editPipeline { $0.binning = 2 }
        XCTAssertTrue(state.canStartOver)
        state.requestStartOver()
        let request = try XCTUnwrap(state.startOverRequest)
        XCTAssertEqual(request.title, "Start over on “scan.h5”?")
        XCTAssertEqual(state.ebsd.pipeline.binning, 2, "nothing goes before the answer")
        state.startOver(request)
        XCTAssertEqual(state.ebsd.pipeline.binning, 1)
        XCTAssertFalse(state.canStartOver)
    }

    /// The door's fresh open neither brings the kept work back nor changes it; the next ordinary open has it. Mutation: the fresh open
    /// followed, so its empty room replaces the record.
    @MainActor func testAFreshOpenLeavesTheKeptWorkAlone() async throws {
        let folder = try temporaryFolder(), store = WorkStore(folder: folder.appendingPathComponent("Work")), url = try scan(in: folder).scan
        let first = try await window(url, store)
        first.ebsd.editPipeline { $0.binning = 2 }
        first.ebsd.close()

        let windows = AppWindows()
        let fresh = AppState(launch: LaunchOptions(arguments: []), workStore: store)
        windows.enroll(fresh)
        windows.freshOpens.insert(url)
        await fresh.ebsd.open(url: url).value
        XCTAssertTrue(fresh.work.restoring.isEmpty)
        XCTAssertFalse(fresh.work.keeps(.patterns))
        XCTAssertEqual(fresh.ebsd.pipeline.binning, 1)
        fresh.ebsd.editPipeline { $0.binning = 3 }
        fresh.ebsd.close()
        XCTAssertTrue(windows.freshOpens.isEmpty)

        await fresh.ebsd.open(url: url).value
        try await waitUntil("the work is back") { fresh.ebsd.pipeline.binning == 2 }
    }
}
