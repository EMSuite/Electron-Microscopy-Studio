//
//  MarkKeepingTests.swift
//  Marks and a scale set by hand that are not in the session file come back when the file opens again (#1378), and neither they nor the
//  session file are lost where both exist. Every test closes a window's file and opens it in another, on one store, as a person does.
//

import XCTest
import ImagoCore
import Observation
import TEMCore
import TEMSession
@testable import EMStudio

/// The record of an image's marks as a later version of the app writes it.
nonisolated private struct LaterMarks: FileWork {
    static let schema = KeptMarks.schema + 1
    static let minReaderSchema = KeptMarks.schema + 1
    var text: String
}

nonisolated final class MarkKeepingTests: XCTestCase {

    /// The planted image in a folder of its own, and a store beside it.
    private func planted() throws -> (url: URL, store: WorkStore) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MarkKeepingTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let source = try XCTUnwrap(Bundle(for: MarkKeepingTests.self).url(forResource: "planted-2d", withExtension: "dm4"))
        let url = folder.appendingPathComponent("planted.dm4")
        try FileManager.default.copyItem(at: source, to: url)
        return (url, WorkStore(folder: folder.appendingPathComponent("Work")))
    }

    @MainActor private func open(_ url: URL, _ store: WorkStore?, fresh: Bool = false) async throws -> (state: AppState, item: OpenItem) {
        let state = AppState(launch: LaunchOptions(arguments: []), workStore: store)
        if fresh { state.freshOpens.insert(url) }
        await state.open(urls: [url])?.value
        try await waitUntil("the records looked for") { state.work.restoring.isEmpty }
        return (state, try XCTUnwrap(state.openItems.selected))
    }

    @MainActor private func draw(_ item: OpenItem, to x: Double) throws {
        let mark = ImageMark(kind: .distance, points: [ImagePoint(x: 1, y: 1), ImagePoint(x: x, y: 3)])
        XCTAssertNil(item.measurements.add(mark, on: try XCTUnwrap(item.session.image)))
    }

    /// The ends of the marks drawn, which tell them apart.
    @MainActor private func ends(_ item: OpenItem) -> [Double?] { item.measurements.marks.map { $0.points.last?.x } }

    @MainActor private func close(_ state: AppState, line: UInt = #line) {
        state.requestCloseSelected()
        XCTAssertNil(state.closeRequest, "nothing is lost: no question", line: line)
        XCTAssertTrue(state.openItems.items.isEmpty, line: line)
    }

    @MainActor private func save(_ item: OpenItem) async throws {
        _ = try await SessionSaving.save(item, to: .url(try SessionSidecarFile.sidecarURL(forSource: item.sessionSource)))
    }

    private func isKept(_ url: URL, _ store: WorkStore) throws -> Bool {
        if case .none = store.load(KeptMarks.self, section: "marks", of: try WorkKey(ofFileAt: url)) { false } else { true }
    }

    /// Marks that came back and were drawn on are written also when their file closes while its record is looked for once more: nothing here lets
    /// that end before the close. Mutation: `joined` not given, and the last mark was gone.
    @MainActor func testMarksGoOnFromThoseThatCameBackAtAnEarlyClose() async throws {
        let (url, store) = try planted()
        let (first, drawn) = try await open(url, store)
        try draw(drawn, to: 4)
        close(first)

        let (second, item) = try await open(url, store)
        XCTAssertEqual(ends(item), [4])
        second.work.followMarks(of: item)
        try draw(item, to: 6)
        second.work.leaveMarks(of: item)

        let (_, again) = try await open(url, store)
        XCTAssertEqual(ends(again), [4, 6])
    }

    /// Red before: Close File asked, and a file closed with Don't Save had lost both. Mutation: the scale left out; the file taken for saved.
    @MainActor func testMarksAndTheScaleComeBackWithoutAQuestion() async throws {
        let (url, store) = try planted()
        let (state, item) = try await open(url, store)
        XCTAssertFalse(item.measurements.cameBack)
        let scale = try XCTUnwrap(HandScale(pixels: 4, length: 10, unit: "nm"))
        XCTAssertNil(item.setScale(scale))
        try draw(item, to: 4)
        state.work.flush()
        XCTAssertNil(state.quitQuestion)
        close(state)

        // The same file under another name: its contents find the record.
        let renamed = url.deletingLastPathComponent().appendingPathComponent("renamed.dm4")
        try FileManager.default.moveItem(at: url, to: renamed)
        let (second, again) = try await open(renamed, store)
        XCTAssertEqual(ends(again), [4])
        XCTAssertEqual(again.measurements.handScale, scale)
        XCTAssertEqual(again.session.image?.x?.scale, scale.axis.scale)
        XCTAssertTrue(again.measurements.isDirty)
        XCTAssertTrue(again.canSave)
        XCTAssertEqual(again.measurements.notes, [])
        XCTAssertEqual(AppState.sessionSuffix(of: again), " · restored 1 mark")
        close(second)
    }

    /// A scale set by hand that comes back answers the sentence about a text file the app may not read (#1460). Mutation: the sentence taken
    /// from the file's own calibration.
    @MainActor func testAScaleThatCameBackLeavesNoWordAboutTheTextFile() async throws {
        XCTAssertNotEqual(geteuid(), 0, "root reads a mode-000 file; run this as a user")
        let (planted, store) = try planted()
        let url = planted.deletingLastPathComponent().appendingPathComponent("steel.tif")
        try DatabarPicture.tiff([Float](repeating: 7, count: DatabarPicture.width * DatabarPicture.scanRows)).write(to: url)
        let text = url.deletingPathExtension().appendingPathExtension("txt")
        try Data("PixelSize=9.9".utf8).write(to: text)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: text.path)
        let (state, item) = try await open(url, store)
        XCTAssertNotNil(ImageInfoFormat.closedScaleFile(item.closedScaleFile, image: try XCTUnwrap(item.session.image)), "setup: it has no scale")
        XCTAssertNil(item.setScale(try XCTUnwrap(HandScale(pixels: 4, length: 10, unit: "nm"))))
        state.work.flush()
        close(state)

        let (second, again) = try await open(url, store)
        XCTAssertEqual(again.closedScaleFile, "steel.txt", "setup: still closed")
        XCTAssertNil(ImageInfoFormat.closedScaleFile(again.closedScaleFile, image: try XCTUnwrap(again.session.image)))
        close(second)
    }

    /// Mutation: the record left behind after Save to Session; the changes made since not going on from the file, so the next save asks.
    @MainActor func testASavedFileAndTheChangesSince() async throws {
        let (url, store) = try planted()
        let (state, item) = try await open(url, store)
        try draw(item, to: 4)
        try await save(item)
        close(state)
        XCTAssertFalse(try isKept(url, store))

        let (second, saved) = try await open(url, store)
        XCTAssertFalse(saved.measurements.isDirty)
        try draw(saved, to: 3)
        close(second)

        let (third, changed) = try await open(url, store)
        XCTAssertEqual(ends(changed), [4, 3])
        XCTAssertEqual(changed.measurements.sidecar, .restored)
        XCTAssertTrue(changed.measurements.isDirty)
        XCTAssertEqual(changed.measurements.notes, [])
        try await save(changed)
        close(third)
        XCTAssertFalse(try isKept(url, store))
    }

    /// Someone else saves a session file while marks of one's own are kept: one's own are shown, the file is not written over without a
    /// yes, and Go Back shows its marks. Mutation: the session file first, so the kept marks go; the save not asking; a spacing measured in the
    /// FFT that stays in the scale that went.
    @MainActor func testASessionFileOfSomeoneElseAndKeptMarksBothStay() async throws {
        let (url, store) = try planted()
        let (state, item) = try await open(url, store)
        XCTAssertNil(item.setScale(try XCTUnwrap(HandScale(pixels: 4, length: 10, unit: "nm"))))
        try draw(item, to: 4)
        close(state)
        let (_, theirs) = try await open(url, nil)
        try draw(theirs, to: 2)
        try await save(theirs)

        let (second, again) = try await open(url, store)
        XCTAssertEqual(ends(again), [4])
        XCTAssertEqual(again.measurements.notes, [.sessionFileDiffers])
        do {
            try await save(again)
            XCTFail("a session file with other marks was written over")
        } catch let failure as SessionSaving.Failure {
            XCTAssertTrue(failure.offersReplace)
        }
        close(second)

        let (third, back) = try await open(url, store)
        let mine = try XCTUnwrap(back.session.image), plant = FFTAnalysisTests.plant()
        back.fft.show(CalibratedImage(width: plant.width, height: plant.height, pixels: plant.pixels, x: mine.x, y: mine.y, fileName: "", source: "", voltage: nil),
                      contentVersion: 1)
        try await waitUntil("the transform", seconds: 60) { back.fft.isSpectrumCurrent }
        back.fft.measureSpot(row: 37, col: 60)
        try await waitUntil("the spot", seconds: 60) { back.fft.spots.last?.measured != nil }
        back.fft.release()
        let wentBack = await SessionPanels.goBack(back, name: "planted.dm4.mactem.h5", appState: third)
        XCTAssertTrue(wentBack)
        XCTAssertTrue(back.fft.spots.allSatisfy { $0.measured == nil })
        XCTAssertEqual(ends(back), [2])
        XCTAssertNil(back.measurements.handScale)
        XCTAssertEqual(back.session.image?.x, back.session.fileImage?.x)
        XCTAssertFalse(back.measurements.isDirty)
        XCTAssertEqual(back.measurements.notes, [])
        close(third)
        XCTAssertFalse(try isKept(url, store))
    }

    /// Every mark removed again is nothing to keep. Mutation: an empty record that puts "restored 0 marks" on the next opening.
    @MainActor func testRemovingEveryMarkLeavesNothing() async throws {
        let (url, store) = try planted()
        let (state, item) = try await open(url, store)
        try draw(item, to: 4)
        state.work.flush()
        XCTAssertTrue(try isKept(url, store))
        item.measurements.removeAll()
        close(state)
        XCTAssertFalse(try isKept(url, store))
    }

    /// A file opened as new has neither the marks kept nor a record of those drawn now, and says so at the close; the record stays.
    /// Mutation: the marks of a fresh opening written over the kept ones.
    @MainActor func testAFileOpenedAsNewLeavesTheKeptMarks() async throws {
        let (url, store) = try planted()
        let (state, item) = try await open(url, store)
        try draw(item, to: 4)
        close(state)
        let (second, fresh) = try await open(url, store, fresh: true)
        XCTAssertEqual(ends(fresh), [])
        try draw(fresh, to: 2)
        second.requestCloseSelected()
        second.answerClose(.discard, to: try XCTUnwrap(second.closeRequest))
        let (_, again) = try await open(url, store)
        XCTAssertEqual(ends(again), [4])
    }

    /// Marks the store cannot write are asked for as marks, once. Mutation: a failed write taken for kept; the file named a second time for
    /// "work".
    @MainActor func testMarksThatCannotBeKeptAreAskedFor() async throws {
        let (url, _) = try planted()
        let blocked = url.deletingLastPathComponent().appendingPathComponent("blocked")
        try Data().write(to: blocked)   // a file where the store's folder should be
        let (state, item) = try await open(url, WorkStore(folder: blocked))
        try draw(item, to: 4)
        state.requestCloseSelected()
        let request = try XCTUnwrap(state.closeRequest)
        XCTAssertEqual(request.question, "The marks on “planted.dm4” are not saved to its session file.")
        XCTAssertFalse(request.losesWork)
        XCTAssertEqual(state.unkeptFileNames, [])
        state.answerClose(.discard, to: request)
        XCTAssertTrue(state.openItems.items.isEmpty)
    }

    /// The room asks before the record is read: it is told when that is done. Red before: "Not saved" stayed until something else drew the
    /// room again. Mutation: `isKeeping` reading what is observed only when there is an answer.
    @MainActor func testTheRoomHearsWhenItsMarksAreKept() async throws {
        let (url, store) = try planted()
        let work = WorkKeeping(store: store)
        let marks = ImageMeasurements(), slot = WorkSlot.eds
        let task = work.follow(slot, file: url, name: "planted.dm4", section: "marks", read: { marks.kept }, restore: { _, _ in nil })
        let told = expectation(description: "told")
        let before = withObservationTracking { work.isKeeping(slot) } onChange: { told.fulfill() }
        XCTAssertFalse(before)
        await task.value
        await fulfillment(of: [told], timeout: 5)
        XCTAssertTrue(work.isKeeping(slot))
    }

    /// The file is written anew while its image is open: the marks are found by the old file's contents, so the close asks.
    /// Mutation: the record alone looked at, not the file.
    @MainActor func testAFileWrittenAnewIsAskedFor() async throws {
        let (url, store) = try planted()
        let (state, item) = try await open(url, store)
        try draw(item, to: 4)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000)], ofItemAtPath: url.path)
        XCTAssertNil(state.quitQuestion, "another date is no other file")
        try writeAnew(url)
        state.requestCloseSelected()
        XCTAssertNotNil(state.closeRequest)
    }

    /// The same, and the image was read again since: the marks are kept for the file as it is now. A record it has already stays, and the
    /// close asks. Mutation: the old record followed on; the record of the new contents written over.
    @MainActor func testAFileReadAgainKeepsItsMarksForWhatItIsNow() async throws {
        for hasRecord in [false, true] {
            let (url, store) = try planted()
            if hasRecord {
                let old = try Data(contentsOf: url)
                try writeAnew(url)
                let (first, item) = try await open(url, store)
                try draw(item, to: 2)
                close(first)
                try old.write(to: url)
            }
            let (state, item) = try await open(url, store)
            XCTAssertEqual(ends(item), [])
            let other = url.deletingLastPathComponent().appendingPathComponent("other.dm4")
            try FileManager.default.copyItem(at: url, to: other)
            await state.open(urls: [other])?.value
            state.openItems.budgetBytes = 1
            XCTAssertEqual(item.residency, .cold, "setup: it went cold")
            try writeAnew(url)
            state.openItems.select(item.id)
            state.openItems.restoreSelected()
            await state.openItems.settled()
            try await waitUntil("the records looked for") { state.work.restoring.isEmpty }
            try draw(item, to: 4)
            state.requestCloseSelected()
            if hasRecord {
                state.answerClose(.discard, to: try XCTUnwrap(state.closeRequest))
            } else {
                XCTAssertNil(state.closeRequest)
            }
            let (_, again) = try await open(url, store)
            XCTAssertEqual(ends(again), hasRecord ? [2] : [4])
        }
    }

    /// Marks that came back and were not touched, and the file is another one now that has marks of its own: the room does not say that these
    /// are kept, and both records stay. Mutation: untouched marks taken for kept whatever became of the record.
    @MainActor func testMarksThatCameBackAreNotTheNewFiles() async throws {
        let (url, store) = try planted()
        let old = try Data(contentsOf: url)
        let (first, item) = try await open(url, store)
        try draw(item, to: 4)
        close(first)
        try writeAnew(url)
        let (second, new) = try await open(url, store)
        try draw(new, to: 2)
        close(second)

        try old.write(to: url)
        let (state, back) = try await open(url, store)
        XCTAssertEqual(ends(back), [4])
        let other = url.deletingLastPathComponent().appendingPathComponent("other.dm4")
        try old.write(to: other)
        await state.open(urls: [other])?.value
        state.openItems.budgetBytes = 1
        XCTAssertEqual(back.residency, .cold, "setup: it went cold")
        try writeAnew(url)
        state.openItems.select(back.id)
        state.openItems.restoreSelected()
        await state.openItems.settled()
        try await waitUntil("the records looked for") { state.work.restoring.isEmpty }
        XCTAssertFalse(state.work.keepsMarks(of: back))
        state.requestCloseSelected()
        state.answerClose(.discard, to: try XCTUnwrap(state.closeRequest))
        let (_, again) = try await open(url, store)
        XCTAssertEqual(ends(again), [2])
        try old.write(to: url)
        let (_, first4) = try await open(url, store)
        XCTAssertEqual(ends(first4), [4])
    }

    /// The read did not see the record (its folder's grant was gone, or another window wrote it since): it stays, and what is drawn now is
    /// asked for. Red before: the record was removed a second later, without a word.
    @MainActor func testARecordTheReadDidNotSeeStays() async throws {
        let (url, store) = try planted()
        let (state, item) = try await open(url, store)
        try draw(item, to: 4)
        close(state)
        let blind = AppState(launch: LaunchOptions(arguments: []), workStore: store)
        blind.openItems.marksStore = nil
        await blind.open(urls: [url])?.value
        try await waitUntil("the records looked for") { blind.work.restoring.isEmpty }
        let unseen = try XCTUnwrap(blind.openItems.selected)
        XCTAssertEqual(ends(unseen), [])
        blind.work.flush()
        XCTAssertTrue(try isKept(url, store))
        try draw(unseen, to: 2)
        blind.requestCloseSelected()
        blind.answerClose(.discard, to: try XCTUnwrap(blind.closeRequest))
        let (_, again) = try await open(url, store)
        XCTAssertEqual(ends(again), [4])
    }

    /// The same bytes under two names share one record: when the other window's save took it away, this one writes its marks again and its close
    /// asks nothing; while the record holds the other's marks, the close asks. Red before: the room said the marks were kept, and iPadOS could end
    /// the app without them. Mutation: what was written last taken for what the store holds.
    @MainActor func testMarksACopyTookAreWrittenAgain() async throws {
        let (url, store) = try planted()
        let copy = url.deletingLastPathComponent().appendingPathComponent("copy.dm4")
        try FileManager.default.copyItem(at: url, to: copy)
        let (state, item) = try await open(url, store)
        try draw(item, to: 4)
        state.work.flush()
        XCTAssertNil(state.quitQuestion)
        let (second, twin) = try await open(copy, store)
        XCTAssertEqual(ends(twin), [4])
        try draw(twin, to: 2)
        second.work.flush()
        state.work.flush()
        XCTAssertFalse(state.work.keepsMarks(of: item))
        state.requestCloseSelected()
        state.answerClose(.cancel, to: try XCTUnwrap(state.closeRequest))
        try await save(twin)
        close(second)
        XCTAssertFalse(try isKept(url, store))
        state.work.flush()
        XCTAssertTrue(state.work.keepsMarks(of: item))
        close(state)
        let (_, again) = try await open(url, store)
        XCTAssertEqual(ends(again), [4])
    }

    /// The same for marks that came back and were not touched in this window since. Red before: the room went on saying that they are kept while
    /// the record held the other copy's. Mutation: marks as they came back taken for kept whatever the last write said.
    @MainActor func testMarksThatCameBackAndWereTakenByACopyAreNotCalledKept() async throws {
        let (url, store) = try planted()
        let copy = url.deletingLastPathComponent().appendingPathComponent("copy.dm4")
        try FileManager.default.copyItem(at: url, to: copy)
        let (earlier, drawn) = try await open(url, store)
        try draw(drawn, to: 4)
        close(earlier)
        let (state, item) = try await open(url, store)
        XCTAssertTrue(item.measurements.isAsItCameBack)
        let (second, twin) = try await open(copy, store)
        try draw(twin, to: 2)
        second.work.flush()
        state.work.flush()
        XCTAssertFalse(state.work.keepsMarks(of: item))
        XCTAssertNotNil(state.quitQuestion)
    }

    /// `kept` as drawn on a picture one pixel wider.
    private func ofAnotherSize(_ kept: KeptMarks) -> KeptMarks {
        let drawnOn = kept.identity
        return KeptMarks(identity: SessionSourceIdentity(fileName: drawnOn.fileName, byteSize: drawnOn.byteSize, object: drawnOn.object,
                                                         width: drawnOn.width + 1, height: drawnOn.height, pixelSHA256: drawnOn.pixelSHA256),
                         lineage: kept.lineage, base: kept.base)
    }

    /// Marks kept for the file that do not fit its picture (its contents were read at another size then) are not shown, and marks drawn now are
    /// not kept: the room says so, and Start Over deletes them. The new marks stay and are kept from then on. Red before: nothing took them
    /// away, so no mark on the file was kept again. Mutations: the record deleted without the follower that comes after it; the
    /// question not saying what goes.
    @MainActor func testKeptMarksThatDoNotFitCanBeDeleted() async throws {
        let (url, store) = try planted()
        let (first, item) = try await open(url, store)
        try draw(item, to: 4)
        let other = ofAnotherSize(try XCTUnwrap(item.measurements.kept))
        close(first)
        try store.save(other, section: "marks", of: try WorkKey(ofFileAt: url))

        let (state, plain) = try await open(url, store)
        XCTAssertEqual(ends(plain), [])
        XCTAssertEqual(plain.keptMarksLeft, .otherPicture(other))
        try draw(plain, to: 2)
        XCTAssertFalse(state.work.keepsMarks(of: plain))
        let said = SessionFormat.tail(SessionTailInput(item: plain)).lines.map(\.text)
        XCTAssertTrue(said.contains { $0.contains("do not fit this picture") && $0.contains("Start Over") }, "\(said)")

        state.navigation.workspaceArea = .image
        XCTAssertTrue(state.canStartOver)
        state.requestStartOver()
        let request = try XCTUnwrap(state.startOverRequest)
        XCTAssertTrue(request.detail.contains("are deleted"), request.detail)
        state.startOver(request)
        try await waitUntil("the record looked for") { state.work.restoring.isEmpty }
        XCTAssertNil(plain.keptMarksLeft)
        XCTAssertFalse(state.canStartOver)
        XCTAssertEqual(ends(plain), [2])
        XCTAssertFalse(state.work.losesMarks(of: plain))
        close(state)
        let (_, again) = try await open(url, store)
        XCTAssertEqual(ends(again), [2])
    }

    /// Those another window has put in the record meanwhile are not the ones the person was asked about. Mutation: the record removed unread.
    @MainActor func testOnlyTheKeptMarksAskedAboutAreDeleted() async throws {
        let (url, store) = try planted(), key = try WorkKey(ofFileAt: url)
        let (first, item) = try await open(url, store)
        try draw(item, to: 4)
        let fitting = try XCTUnwrap(item.measurements.kept)
        close(first)
        let other = ofAnotherSize(fitting)
        try store.save(other, section: "marks", of: key)
        let (state, plain) = try await open(url, store)
        try store.save(fitting, section: "marks", of: key)
        XCTAssertNotNil(state.work.deleteKeptMarks(of: plain))
        XCTAssertNotNil(plain.keptMarksLeft)
        XCTAssertTrue(store.holds(fitting, section: "marks", of: key))
    }

    /// Marks a newer version of the app kept are left alone, Start Over does not offer to delete them, and the room says why those drawn now are
    /// not kept. Red before: it said nothing. Mutation: a newer record read as none.
    @MainActor func testMarksOfANewerVersionAreNamed() async throws {
        let (url, store) = try planted(), key = try WorkKey(ofFileAt: url)
        try store.save(LaterMarks(text: "later"), section: "marks", of: key)
        let (state, item) = try await open(url, store)
        XCTAssertEqual(item.keptMarksLeft, .newerVersion)
        state.navigation.workspaceArea = .image
        XCTAssertFalse(state.canStartOver)
        let said = SessionFormat.tail(SessionTailInput(item: item)).lines.map(\.text)
        XCTAssertTrue(said.contains { $0.contains("newer version") }, "\(said)")
        // Also where the tail has something else to say first.
        var behind = SessionTailInput(item: item)
        behind.needsAccess = true
        XCTAssertTrue(SessionFormat.tail(behind).lines.contains { $0.text.contains("by a newer version") })
        try draw(item, to: 4)
        XCTAssertTrue(state.work.losesMarks(of: item))
        XCTAssertTrue(store.holds(LaterMarks(text: "later"), section: "marks", of: key))
    }

    /// Of two copies open at once, one is closed with a mark, which the record then holds: a mark drawn on the other afterwards, or its save,
    /// leaves the record alone. Red before: the last one to write took the other's mark away without a question.
    @MainActor func testMarksOfACopyAreNotWrittenOver() async throws {
        for saves in [false, true] {
            let (url, store) = try planted()
            let copy = url.deletingLastPathComponent().appendingPathComponent("copy.dm4")
            try FileManager.default.copyItem(at: url, to: copy)
            let (state, item) = try await open(url, store)
            let (second, twin) = try await open(copy, store)
            try draw(twin, to: 2)
            close(second)
            try draw(item, to: 4)
            state.work.flush()
            XCTAssertFalse(state.work.keepsMarks(of: item), "the room does not say that they are kept")
            if saves {
                try await save(item)
                close(state)
            } else {
                state.requestCloseSelected()
                state.answerClose(.discard, to: try XCTUnwrap(state.closeRequest, "the mark drawn last would be lost"))
            }
            let (_, again) = try await open(copy, store)
            XCTAssertEqual(ends(again), [2])
        }
    }

    /// A copy adds a mark and closes while this one is still being opened: the record has marks that this one was not given, and stays. Red
    /// before: this one's older marks were written over it. Mutation: any marks that came back taken for the record's.
    @MainActor func testMarksChangedWhileACopyOpensAreNotWrittenOver() async throws {
        let (url, store) = try planted()
        let copy = url.deletingLastPathComponent().appendingPathComponent("copy.dm4")
        try FileManager.default.copyItem(at: url, to: copy)
        let (first, item) = try await open(url, store)
        try draw(item, to: 4)
        close(first)

        let (second, twin) = try await open(copy, store)
        let state = AppState(launch: LaunchOptions(arguments: []), workStore: store)
        let begin = try XCTUnwrap(state.openItems.onFirstRead)
        var closing: Result<Void, any Error>?
        state.openItems.onFirstRead = { [self] opened in   // its read has answered, its record is not followed yet
            closing = Result { try draw(twin, to: 2) }
            close(second)
            begin(opened)
        }
        await state.open(urls: [url])?.value
        try await waitUntil("the records looked for") { state.work.restoring.isEmpty }
        try XCTUnwrap(closing).get()
        let late = try XCTUnwrap(state.openItems.selected)
        XCTAssertEqual(ends(late), [4])
        try draw(late, to: 3)
        state.work.flush()
        XCTAssertFalse(state.work.keepsMarks(of: late), "the room does not say that they are kept")
        state.requestCloseSelected()
        state.answerClose(.discard, to: try XCTUnwrap(state.closeRequest, "the mark drawn last would be lost"))
        let (_, again) = try await open(copy, store)
        XCTAssertEqual(ends(again), [4, 2])
    }

    /// The session file is out of reach for one opening: the marks still go on from it afterwards, and the save does not ask.
    /// Mutation: what they go on from forgotten with the file.
    @MainActor func testTheSessionFileAwayForOneOpening() async throws {
        let (url, store) = try planted()
        let (state, item) = try await open(url, store)
        try draw(item, to: 4)
        try await save(item)
        try draw(item, to: 3)
        close(state)
        let session = try SessionSidecarFile.sidecarURL(forSource: url), away = session.appendingPathExtension("away")
        try FileManager.default.moveItem(at: session, to: away)
        let (second, without) = try await open(url, store)
        XCTAssertEqual(without.measurements.sidecar, .none)
        try draw(without, to: 2)
        close(second)
        try FileManager.default.moveItem(at: away, to: session)
        let (_, again) = try await open(url, store)
        XCTAssertEqual(ends(again), [4, 3, 2])
        XCTAssertEqual(again.measurements.sidecar, .restored)
        try await save(again)
    }

    /// A session file of a newer version is neither written over nor gone back to, whose marks could not be shown.
    /// Mutation: taken for one with other marks.
    @MainActor func testANewerSessionFileIsLeftAlone() async throws {
        let (url, _) = try planted()
        let (_, item) = try await open(url, nil)
        try draw(item, to: 4)
        let kept = try XCTUnwrap(item.measurements.kept), image = try XCTUnwrap(item.session.image)
        let opened = try XCTUnwrap(item.openedIdentity)
        let newer = SessionSidecarFile.Contents(schema: SessionSidecarFile.schema, minReader: SessionSidecarFile.schema, source: try opened.jsonString(),
                                                lineage: #"{"version":2,"next_id":9,"graph":{}}"#)
        let file = try SessionRestore.restore(newer, opened: opened, x: image.x, y: image.y)
        XCTAssertTrue(file.lineage.isReadOnly, "setup")
        guard case .kept(let restore) = SidecarOutcome.restored(file).with(kept, opened: opened, image: image, file: { nil }),
              case .refused = restore.beside else { return XCTFail("the kept marks, and the file refused") }
        XCTAssertFalse(item.goBack(to: .restored(file)))
        XCTAssertEqual(ends(item), [4])
    }

    /// macOS keeps the session file from the app, and marks of one's own came back: choosing the file leaves them and makes Save and Go Back
    /// know it. Red before: Choose Session File… was off for as long as marks were kept, so neither could be used.
    @MainActor func testChoosingTheSessionFileUnderKeptMarks() async throws {
        for goesOn in [true, false] {
            let (url, store) = try planted()
            let session = try SessionSidecarFile.sidecarURL(forSource: url)
            if goesOn {
                let (state, item) = try await open(url, store)
                try draw(item, to: 4)
                try await save(item)
                try draw(item, to: 3)
                close(state)
            } else {
                let (state, item) = try await open(url, store)
                try draw(item, to: 3)
                close(state)
                let (_, theirs) = try await open(url, nil)
                try draw(theirs, to: 2)
                try await save(theirs)
            }
            // Out of the open's sight, as a file the app may not read is.
            let away = session.appendingPathExtension("away")
            try FileManager.default.moveItem(at: session, to: away)
            let (state, item) = try await open(url, store)
            try FileManager.default.moveItem(at: away, to: session)
            let image = try XCTUnwrap(item.session.image)
            item.adopt(.needsAccess, identity: try XCTUnwrap(item.openedIdentity), on: image)
            let mine = ends(item)
            XCTAssertEqual(mine, goesOn ? [4, 3] : [3])
            XCTAssertEqual(SessionFormat.tail(SessionTailInput(item: item, isKept: state.work.keepsMarks(of: item))).chooseFile, "")

            await SessionPanels.restoreChosen(session, into: item, appState: state)
            addTeardownBlock { @MainActor in SessionGrants.drop(for: item) }
            XCTAssertEqual(ends(item), mine, "the marks shown stay")
            XCTAssertEqual(state.statusText, SessionFormat.metLine(name: "planted.dm4.mactem.h5"))
            XCTAssertFalse(item.sidecarNeedsAccess)
            XCTAssertEqual(item.measurements.sidecar, goesOn ? .restored : .none)
            XCTAssertEqual(item.measurements.notes, goesOn ? [] : [.sessionFileDiffers])
            let tail = SessionFormat.tail(SessionTailInput(item: item, isKept: state.work.keepsMarks(of: item)))
            XCTAssertTrue(tail.showsSave && tail.goesBack)
            if goesOn {
                try await save(item)
            } else {
                do {
                    try await save(item)
                    XCTFail("marks of someone else were written over without a question")
                } catch let failure as SessionSaving.Failure {
                    XCTAssertTrue(failure.offersReplace)
                }
                let wentBack = await SessionPanels.goBack(item, name: "planted.dm4.mactem.h5", appState: state)
                XCTAssertTrue(wentBack)
                XCTAssertEqual(ends(item), [2])
            }
        }
    }

    /// The session file chosen over a scale alone leaves the scale; chosen when every mark drawn here is gone again, it is shown at once.
    /// Mutation: the file's marks not shown at once, though nothing is left here.
    @MainActor func testChoosingTheSessionFileWithoutMarks() async throws {
        for hasScale in [true, false] {
            let (url, store) = try planted()
            let (_, theirs) = try await open(url, nil)
            try draw(theirs, to: 2)
            let session = try SessionSidecarFile.sidecarURL(forSource: url), away = session.appendingPathExtension("away")
            try await save(theirs)
            try FileManager.default.moveItem(at: session, to: away)
            let (state, item) = try await open(url, store)
            try FileManager.default.moveItem(at: away, to: session)
            item.sidecarNeedsAccess = true
            let scale = try XCTUnwrap(HandScale(pixels: 4, length: 10, unit: "nm"))
            if hasScale {
                XCTAssertNil(item.setScale(scale))
            } else {
                try draw(item, to: 4)
                item.measurements.removeAll()
            }
            await SessionPanels.restoreChosen(session, into: item, appState: state)
            addTeardownBlock { @MainActor in SessionGrants.drop(for: item) }
            XCTAssertEqual(ends(item), hasScale ? [] : [2])
            XCTAssertEqual(item.measurements.handScale, hasScale ? scale : nil)
            XCTAssertEqual(item.measurements.notes, hasScale ? [.sessionFileDiffers] : [])
            XCTAssertEqual(item.measurements.isDirty, hasScale)
        }
    }

    /// The image is written anew at another size while it is out of memory, with a session file of its own, and that file is chosen over the
    /// scale set before: a save still asks before it replaces its marks. Mutation: a file whose picture the kept scale does not fit taken for
    /// the one it was set on, and written over once the new pixels are accepted.
    @MainActor func testChoosingTheSessionFileOfAnImageOfAnotherSize() async throws {
        func picture(_ dims: [Int32]) -> Data {
            let axis = DM4TestFile.Axis(origin: 0, scale: 0.5, units: "nm")
            return DM4TestFile.file([DM4TestFile.object(name: "Image", dims: dims, axes: [axis, axis])])
        }
        let (url, store) = try planted()
        try picture([16, 12]).write(to: url)
        let (state, item) = try await open(url, store)
        let scale = try XCTUnwrap(HandScale(pixels: 4, length: 10, unit: "nm"))
        XCTAssertNil(item.setScale(scale))
        let other = url.deletingLastPathComponent().appendingPathComponent("other.dm4")
        try picture([16, 12]).write(to: other)
        await state.open(urls: [other])?.value
        state.openItems.budgetBytes = 1
        XCTAssertEqual(item.residency, .cold, "setup: it went cold")

        try picture([20, 14]).write(to: url)
        let (_, theirs) = try await open(url, nil)
        try draw(theirs, to: 2)
        try await save(theirs)
        state.openItems.select(item.id)
        state.openItems.restoreSelected()
        await state.openItems.settled()
        XCTAssertEqual(item.session.image?.width, 20, "setup: read again")
        item.sidecarNeedsAccess = true
        await SessionPanels.restoreChosen(try SessionSidecarFile.sidecarURL(forSource: url), into: item, appState: state)
        addTeardownBlock { @MainActor in SessionGrants.drop(for: item) }
        XCTAssertEqual(item.measurements.handScale, scale)
        XCTAssertEqual(item.measurements.sidecar, .none)
        XCTAssertTrue(item.measurements.notes.contains(.sessionFileDiffers))

        item.measurements.acceptNewPixels(try XCTUnwrap(item.openedIdentity))
        do {
            try await save(item)
            XCTFail("marks of someone else were written over without a question")
        } catch let failure as SessionSaving.Failure {
            XCTAssertTrue(failure.offersReplace)
        }
    }

    /// Save to Session in a folder that takes no file: nothing is written, the person is told what to do and that the marks are not lost,
    /// and they come back. Red before: "Save again and choose the file in the panel", which fails the same way, and no word on the marks.
    @MainActor func testSavingInAFolderThatIsReadOnly() async throws {
        let (url, _) = try planted()
        let folder = url.deletingLastPathComponent()
        let store = WorkStore(folder: folder.appendingPathExtension("work"))   // outside the folder that is closed
        addTeardownBlock {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: folder.appendingPathExtension("work"))
        }
        let (state, item) = try await open(url, store)
        try draw(item, to: 4)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        let target = SessionSaving.Target.url(try SessionSidecarFile.sidecarURL(forSource: url))
        do {
            _ = try await SessionSaving.save(item, to: target)
            XCTFail("written into a folder that takes no file")
        } catch {
            SessionPanels.tell(error, item: item, target: target, appState: state)
        }
        #if os(macOS)
        let remedy = "Change that in Finder with Get Info, then save again."
        #else
        let remedy = "Save it in another folder."   // iPadOS has no Get Info that changes a folder's permissions
        #endif
        XCTAssertEqual(state.errorMessage, "Could not save planted.dm4.mactem.h5. The folder of the image does not allow writing. "
            + remedy + " The marks are kept in \(AppName.display) and come back when the image "
            + "opens again.")
        XCTAssertTrue(item.measurements.isDirty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["planted.dm4"])
        close(state)
        let (_, again) = try await open(url, store)
        XCTAssertEqual(ends(again), [4])
    }

    /// Writes other contents to `url` that open as the same picture: a byte after the end, which the reader does not look at.
    private func writeAnew(_ url: URL) throws {
        try (Data(contentsOf: url) + [0]).write(to: url)
    }
}
