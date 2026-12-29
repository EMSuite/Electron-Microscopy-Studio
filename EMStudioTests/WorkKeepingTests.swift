//
//  WorkKeepingTests.swift
//  The work done on a file is kept by the app and comes back when the file opens again (#1378): found by the file's contents wherever it
//  is, written as it changes and at the latest when the file closes, never taken from an emptied room, and never written over when a
//  newer version of the app saved it. Red before: nothing but an image's marks and a simulation outlived its file.
//

import XCTest
import Observation
import TEMCore
import TEMSession

nonisolated private struct Notes: FileWork {
    static let schema = 1
    var text: String
    var number: Double?
    /// Says only what is looked at.
    static let looking = "looking"
    var replacesSaved: Bool { text != Self.looking }
}

/// The same record as a later version of the app writes it.
nonisolated private struct LaterNotes: FileWork {
    static let schema = 2
    static let minReaderSchema = 2
    var text: String
}

@Observable private final class Room {
    var text = ""
    var number: Double?
    var work: Notes? { text.isEmpty ? nil : Notes(text: text, number: number) }
    func close() { text = ""; number = nil }
}

nonisolated final class WorkKeepingTests: XCTestCase {
    private var folder: URL!
    private var store: WorkStore!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("WorkKeepingTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = WorkStore(folder: folder.appendingPathComponent("Work"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func file(_ name: String, _ contents: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(contents.utf8).write(to: url)
        return url
    }

    @MainActor private func follow(_ room: Room, _ url: URL, in keeping: WorkKeeping) async {
        await keeping.follow(.eels, file: url, name: url.lastPathComponent, section: "notes", read: { room.work },
                             restore: { notes, _ in room.text = notes.text; room.number = notes.number; return nil }).value
    }

    private func saved(_ url: URL) throws -> Notes? {
        guard case .found(let notes) = store.load(Notes.self, section: "notes", of: try WorkKey(ofFileAt: url)) else { return nil }
        return notes
    }

    /// A record with large arrays, as the Indexing room's.
    private struct Scan: FileWork {
        static let schema = 1
        var runs: [String]
        var blobs: [String] { runs }
    }

    private func files(of key: WorkKey, in store: WorkStore) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: store.folder.appending(path: key.fingerprint).path).sorted()
    }

    // MARK: The store

    /// Mutation: the key taken from the path or the name.
    func testAFileIsKnownByItsContents() throws {
        let one = try file("a.dm4", "one"), other = try file("b.dm4", "two")
        let key = try WorkKey(ofFileAt: one)
        try store.save(Notes(text: "mine", number: .infinity), section: "notes", of: key)
        let moved = folder.appendingPathComponent("moved.dm4")
        try FileManager.default.moveItem(at: one, to: moved)
        XCTAssertEqual(try saved(moved), Notes(text: "mine", number: .infinity))
        XCTAssertNil(try saved(other))
        XCTAssertTrue(store.hasWork(of: key))
        try store.remove(section: "notes", of: key)
        XCTAssertFalse(store.hasWork(of: key))
        XCTAssertNil(try saved(moved))
    }

    /// A failure is said in the person's terms: the disk or the app's folder, and what to do; never the name of a file in it. Red before: the
    /// system's sentence, with “notes.json” and the folder's fingerprint. Mutation: one of the causes left to the last sentence.
    func testAFailureSaysWhatThePersonCanDo() {
        func cocoa(_ code: CocoaError.Code, under posix: Int32? = nil) -> NSError {
            var info: [String: Any] = [NSFilePathErrorKey: folder.appendingPathComponent("136f9d/notes.json").path]
            if let posix { info[NSUnderlyingErrorKey] = NSError(domain: NSPOSIXErrorDomain, code: Int(posix)) }
            return NSError(domain: NSCocoaErrorDomain, code: code.rawValue, userInfo: info)
        }
        for full in [cocoa(.fileWriteOutOfSpace), cocoa(.fileWriteUnknown, under: ENOSPC)] {
            XCTAssertEqual(store.why(full), "The disk is full. Free some space, and it is kept with the next change.")
        }
        for denied in [cocoa(.fileWriteNoPermission, under: EACCES), cocoa(.fileReadNoPermission), cocoa(.fileWriteVolumeReadOnly),
                       cocoa(.fileWriteUnknown, under: EPERM)] {
            XCTAssertTrue(store.why(denied).hasPrefix("\(AppName.display) may not use its own folder for it."), store.why(denied))
            XCTAssertFalse(store.why(denied).contains("notes.json"))
        }
        XCTAssertEqual(store.why(cocoa(.fileWriteFileExists)),
                       "\(AppName.display) could not write or read it in its own folder, \(store.folder.path) (\(NSCocoaErrorDomain) 516).")
        XCTAssertEqual(store.why(WorkStoreRefusal("A part of it is missing.")), "A part of it is missing.")
    }

    /// Mutation: the order ignored, so a slow write lands over the one made as the file closed.
    func testAnOlderWriteNeverReplacesANewerOne() throws {
        let url = try file("a.dm4", "one"), key = try WorkKey(ofFileAt: url)
        let early = WorkStore.nextOrder(), late = WorkStore.nextOrder()
        try store.save(Notes(text: "late"), section: "notes", of: key, order: late)
        try store.save(Notes(text: "early"), section: "notes", of: key, order: early)
        XCTAssertEqual(try saved(url)?.text, "late")
        let beforeRemoving = WorkStore.nextOrder()
        try store.remove(section: "notes", of: key)
        try store.save(Notes(text: "on its way"), section: "notes", of: key, order: beforeRemoving)
        XCTAssertNil(try saved(url))
    }

    /// Mutation: a damaged section taken for a newer one, or the other sections dropped with it.
    func testADamagedSectionDropsOnlyItself() throws {
        let url = try file("a.dm4", "one"), key = try WorkKey(ofFileAt: url)
        try store.save(Notes(text: "good"), section: "good", of: key)
        try store.save(Notes(text: "bad"), section: "bad", of: key)
        let bad = store.folder.appending(path: key.fingerprint).appending(path: "bad.json")
        try Data("{".utf8).write(to: bad)
        guard case .unreadable = store.load(Notes.self, section: "bad", of: key) else { return XCTFail("damaged") }
        guard case .found = store.load(Notes.self, section: "good", of: key) else { return XCTFail("the other section") }
    }

    /// The runs of the files worked on longest ago go first, then their records; an open file, a kept one and the one written last stay
    /// whole. Mutation: small records removed before the runs that fill the store; an open file's removed.
    func testTheStoreStaysWithinItsCapacity() throws {
        let keys = try (0..<5).map { try WorkKey(ofFileAt: file("\($0).dm4", "\($0)")) }
        for (i, key) in keys.enumerated() {
            try store.save(Scan(runs: ["a"]), section: "scan", of: key, makers: ["a": { Data(count: 1000) }])
            for name in try files(of: key, in: store) {
                let path = store.folder.appending(path: key.fingerprint).appending(path: name).path
                try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(1000 + i))], ofItemAtPath: path)
            }
        }
        let whole = ["scan.json", "scan~a.bin"]
        let roomy = WorkStore(folder: store.folder, capacity: 4000)
        roomy.hold(keys[0])
        roomy.prune(keeping: [keys[1]])
        XCTAssertEqual(try keys.map { try files(of: $0, in: roomy) }, [whole, whole, ["scan.json"], ["scan.json"], whole])
        let tight = WorkStore(folder: store.folder, capacity: 10)
        tight.prune(keeping: [keys[0]])
        XCTAssertEqual(keys.map(tight.hasWork), [true, false, false, false, true])
        roomy.release(keys[0])
        WorkStore(folder: store.folder, capacity: 10).prune()
        XCTAssertEqual(keys.map(tight.hasWork), [false, false, false, false, true])
    }

    /// An array is written once, before the record that names it, and goes with the last record that does; another section's stays.
    /// Mutation: every array written with every change (a slider would write a whole indexing run); one no record names left behind.
    func testLargeArraysGoWithTheirRecord() throws {
        let key = try WorkKey(ofFileAt: file("a.dm4", "one"))
        try store.save(Scan(runs: ["x"]), section: "other", of: key, makers: ["x": { Data([9]) }])
        try store.save(Scan(runs: ["a"]), section: "scan", of: key, makers: ["a": { Data([1, 2, 3]) }])
        XCTAssertEqual(store.blob("a", section: "scan", of: key), Data([1, 2, 3]))
        try store.save(Scan(runs: ["a", "b"]), section: "scan", of: key,
                       makers: ["a": { throw WorkStoreRefusal("made twice") }, "b": { Data([4]) }])
        try store.save(Scan(runs: ["b"]), section: "scan", of: key)
        XCTAssertNil(store.blob("a", section: "scan", of: key))
        XCTAssertEqual(store.blob("b", section: "scan", of: key), Data([4]))
        try store.remove(section: "scan", of: key)
        XCTAssertEqual(try files(of: key, in: store), ["other.json", "other~x.bin"])
    }

    /// An array that cannot be made or is too large keeps the last record as it was, and says why. Mutation: the record written without
    /// its array, so the file reopens naming a run that is not there.
    func testARecordIsNotWrittenWithoutItsArrays() throws {
        let small = WorkStore(folder: store.folder, capacity: 100), key = try WorkKey(ofFileAt: file("a.dm4", "one"))
        try small.save(Scan(runs: []), section: "scan", of: key)
        XCTAssertThrowsError(try small.save(Scan(runs: ["a"]), section: "scan", of: key))
        XCTAssertThrowsError(try small.save(Scan(runs: ["a"]), section: "scan", of: key, makers: ["a": { Data(count: 60) }])) {
            XCTAssertEqual($0 as? WorkStoreRefusal, WorkStoreRefusal("It is too large to keep (0 MB)."))
        }
        guard case .found(let kept) = small.load(Scan.self, section: "scan", of: key) else { return XCTFail("the last record") }
        XCTAssertEqual(kept.runs, [])
    }

    // MARK: Following a room

    /// Mutation: the work not written on close, or read after the room was emptied.
    @MainActor func testWorkComesBackAfterTheFileClosed() async throws {
        let url = try file("a.dm4", "one"), room = Room(), keeping = WorkKeeping(store: store, interval: .seconds(60))
        await follow(room, url, in: keeping)
        room.text = "indexed"; room.number = 2.5
        keeping.leave(.eels)
        room.close()
        XCTAssertEqual(try saved(url), Notes(text: "indexed", number: 2.5))
        await follow(room, url, in: keeping)
        XCTAssertEqual(room.text, "indexed")
        XCTAssertEqual(room.number, 2.5)
    }

    /// Mutation: the change not followed (only close writes), so a crash loses the whole session.
    @MainActor func testWorkIsWrittenWhileItChanges() async throws {
        let url = try file("a.dm4", "one"), room = Room(), keeping = WorkKeeping(store: store, interval: .milliseconds(1))
        await follow(room, url, in: keeping)
        for text in ["first", "second"] {
            room.text = text
            for _ in 0..<500 where try saved(url)?.text != text { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertEqual(try saved(url)?.text, text)
        }
    }

    /// Mutation: nothing done writes an empty record, or work undone stays saved.
    @MainActor func testNoWorkIsNoRecord() async throws {
        let url = try file("a.dm4", "one"), key = try WorkKey(ofFileAt: url), room = Room(), keeping = WorkKeeping(store: store)
        await follow(room, url, in: keeping)
        XCTAssertFalse(keeping.hasWork(.eels))
        keeping.flush()
        XCTAssertFalse(store.hasWork(of: key))
        room.text = "something"
        XCTAssertTrue(keeping.hasWork(.eels))
        keeping.flush()
        XCTAssertNotNil(try saved(url))
        room.text = ""
        keeping.flush()
        XCTAssertNil(try saved(url))
    }

    /// What is done while a long restore is still going is written as it changes and at the close. Mutation: the work followed only from the
    /// restore's end, so an edit and a close before it lose the edit without a word.
    @MainActor func testWorkDoneDuringALongRestoreIsKept() async throws {
        let url = try file("a.dm4", "one"), room = Room(), keeping = WorkKeeping(store: store, interval: .seconds(60))
        try store.save(Notes(text: "saved"), section: "notes", of: try WorkKey(ofFileAt: url))
        let (never, end) = AsyncStream.makeStream(of: Void.self), (chosen, tell) = AsyncStream.makeStream(of: Void.self)
        let restoring = keeping.follow(.eels, file: url, name: "a.dm4", section: "notes", read: { room.work }, restore: { notes, _ in
            room.text = notes.text
            tell.yield()
            return Task { for await _ in never {} }
        })
        for await _ in chosen { break }
        XCTAssertEqual(keeping.restoring, [.eels])
        // The follower begins as `restore` returns, in the same turn.
        room.number = 7
        keeping.flush()
        XCTAssertEqual(try saved(url), Notes(text: "saved", number: 7))
        room.number = 8
        keeping.leave(.eels)
        XCTAssertEqual(try saved(url), Notes(text: "saved", number: 8))
        end.finish()
        await restoring.value
    }

    /// Of a record that comes too late, what the person's own work does not replace still comes back. Mutation: `complete` not asked.
    @MainActor func testALateRecordIsCompleted() async throws {
        let url = try file("a.dm4", "one"), room = Room(), keeping = WorkKeeping(store: store)
        try store.save(Notes(text: "saved", number: 3), section: "notes", of: try WorkKey(ofFileAt: url))
        room.text = "mine"
        await keeping.follow(.eels, file: url, name: "a.dm4", section: "notes", read: { room.work },
                             complete: { notes, _ in room.number = notes.number; return nil }, restore: { _, _ in XCTFail("replaced"); return nil }).value
        keeping.flush()
        XCTAssertEqual(try saved(url), Notes(text: "mine", number: 3))
    }

    /// A record the disk does not give is left as it is, and the file counts as not kept once there is work to lose. Mutations: taken for
    /// no record and written over; the file named at every close, with nothing done on it.
    @MainActor func testARecordThatCannotBeReadNowIsLeftAlone() async throws {
        let url = try file("a.dm4", "one"), key = try WorkKey(ofFileAt: url), room = Room(), keeping = WorkKeeping(store: store)
        // A folder in the record's place: there, and not readable as a file.
        let record = store.folder.appending(path: key.fingerprint).appending(path: "notes.json")
        try FileManager.default.createDirectory(at: record, withIntermediateDirectories: true)
        await follow(room, url, in: keeping)
        keeping.flush()
        XCTAssertNil(keeping.failures[.eels], "nothing was done")
        XCTAssertFalse(keeping.isKeeping(.eels), "and what is done now would be lost")
        room.text = "mine"
        keeping.flush()
        XCTAssertTrue(FileManager.default.fileExists(atPath: record.path))
        XCTAssertEqual(keeping.failures[.eels]?.name, "a.dm4")
    }

    /// Work done before the file's record is read cannot be written yet, and a close asks for it; once it is read nothing is asked.
    /// Mutation: the work gone without a word.
    @MainActor func testWorkBeforeTheRecordIsReadIsNamed() async throws {
        let url = try file("a.dm4", "one"), room = Room(), keeping = WorkKeeping(store: store)
        let reading = keeping.follow(.eels, file: url, name: "a.dm4", section: "notes", read: { room.work }) { _, _ in nil }
        room.text = "mine"
        keeping.flush()
        XCTAssertNotNil(keeping.failures[.eels])
        await reading.value
        XCTAssertNil(keeping.failures[.eels])
        keeping.flush()
        XCTAssertEqual(try saved(url), Notes(text: "mine"))
    }

    /// What only says what is looked at does not take the record's place. Mutation: `replacesSaved` not asked, so an image opened with its
    /// databar in it lost its kept work.
    @MainActor func testWhatIsOnlyLookedAtDoesNotReplace() async throws {
        let url = try file("a.dm4", "one"), room = Room(), keeping = WorkKeeping(store: store)
        try store.save(Notes(text: "old", number: 3), section: "notes", of: try WorkKey(ofFileAt: url))
        room.text = Notes.looking
        await follow(room, url, in: keeping)
        XCTAssertEqual(room.work, Notes(text: "old", number: 3))
    }

    /// The file's folder is reached for the read of its key alone. Mutation: held until the file closes, or let go before the read.
    @MainActor func testTheFoldersGrantIsHeldForTheRead() async throws {
        let url = try file("a.ser", "one"), keeping = WorkKeeping(store: store)
        var steps: [String] = []
        keeping.holdFolder = { steps.append($0.lastPathComponent); return { steps.append("let go") } }
        try store.save(Notes(text: "old"), section: "notes", of: try WorkKey(ofFileAt: url))
        await keeping.follow(.eels, file: url, name: "a.ser", section: "notes", read: { nil as Notes? }) { _, _ in
            steps.append("restored")
            return nil
        }.value
        XCTAssertEqual(steps, ["a.ser", "let go", "restored"])
    }

    /// While a file's work is on its way back the keeper says so, also when another document takes the slot meanwhile. Mutation: the
    /// first file's restore ending clears the second's.
    @MainActor func testTheKeeperSaysWorkIsOnItsWayBack() async throws {
        let first = try file("a.dm4", "one"), second = try file("b.dm4", "two"), keeping = WorkKeeping(store: store)
        let one = keeping.follow(.eels, file: first, name: "a.dm4", section: "notes", read: { nil as Notes? }) { _, _ in nil }
        XCTAssertEqual(keeping.restoring, [.eels])
        let two = keeping.follow(.eels, file: second, name: "b.dm4", section: "notes", read: { nil as Notes? }) { _, _ in nil }
        XCTAssertEqual(keeping.restoring, [.eels])
        await one.value
        await two.value
        XCTAssertEqual(keeping.restoring, [])
    }

    /// Mutation: the saved work set over what the person has just done.
    @MainActor func testThePersonsNewWorkIsNotReplaced() async throws {
        let url = try file("a.dm4", "one"), room = Room(), keeping = WorkKeeping(store: store)
        try store.save(Notes(text: "old"), section: "notes", of: try WorkKey(ofFileAt: url))
        room.text = "new"
        await follow(room, url, in: keeping)
        XCTAssertEqual(room.text, "new")
        keeping.leave(.eels)
        XCTAssertEqual(try saved(url)?.text, "new")
    }

    /// Mutation: the newer record read, or written over.
    @MainActor func testWorkOfANewerVersionIsLeftAlone() async throws {
        let url = try file("a.dm4", "one"), key = try WorkKey(ofFileAt: url), room = Room(), keeping = WorkKeeping(store: store)
        try store.save(LaterNotes(text: "later"), section: "notes", of: key)
        var lines: [String] = []
        keeping.onEvent = { lines.append($0) }
        await follow(room, url, in: keeping)
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(room.text, "")
        room.text = "mine"
        keeping.leave(.eels)
        guard case .found(let later) = store.load(LaterNotes.self, section: "notes", of: key) else { return XCTFail("the newer record") }
        XCTAssertEqual(later.text, "later")
    }

    /// A close asked for while the record was read names the file only until then: a newer version's record is said once, and nothing is
    /// left of the file once it is closed. Mutation: the failure not let go, so Quit asked about a closed file.
    @MainActor func testNothingIsLeftOfAFileWithANewerRecord() async throws {
        let url = try file("a.dm4", "one"), room = Room(), keeping = WorkKeeping(store: store)
        try store.save(LaterNotes(text: "later"), section: "notes", of: try WorkKey(ofFileAt: url))
        let reading = keeping.follow(.eels, file: url, name: "a.dm4", section: "notes", read: { room.work }) { _, _ in nil }
        room.text = "mine"
        keeping.flush()
        XCTAssertNotNil(keeping.failures[.eels])
        await reading.value
        XCTAssertTrue(keeping.failures.isEmpty)
        keeping.leave(.eels)
        XCTAssertTrue(keeping.failures.isEmpty)
    }

    /// Mutation: a failed write swallowed, so Close File does not ask.
    @MainActor func testAWriteThatFailsIsSaid() async throws {
        let url = try file("a.dm4", "one"), room = Room()
        // A file where the store's folder should be: nothing can be written in it.
        let blocked = WorkStore(folder: try file("blocked", ""))
        let keeping = WorkKeeping(store: blocked)
        await follow(room, url, in: keeping)
        XCTAssertTrue(keeping.failures.isEmpty)
        XCTAssertTrue(keeping.isKeeping(.eels))
        room.text = "work"
        keeping.flush()
        XCTAssertNotNil(keeping.failures[.eels])
        XCTAssertFalse(keeping.isKeeping(.eels))
        keeping.leave(.eels)
        XCTAssertTrue(keeping.failures.isEmpty)
    }

    /// A document that yields never takes away what another of the same contents has put in the record, neither with its own work nor by having
    /// none left; it says so, and writes again once the record is free. Its own writes, one after the other, are no such work. Mutation: the
    /// record not looked at; only the last write that ended counted as its own.
    @MainActor func testAYieldingDocumentLeavesTheOthersWork() async throws {
        let url = try file("a.dm4", "one"), copy = try file("copy.dm4", "one")
        let one = Room(), two = Room()
        let first = WorkKeeping(store: store, interval: .milliseconds(1)), second = WorkKeeping(store: store, interval: .milliseconds(1))
        func follow(_ room: Room, _ url: URL, _ keeping: WorkKeeping) async {
            await keeping.follow(.eels, file: url, name: url.lastPathComponent, section: "notes", yields: true, read: { room.work },
                                 restore: { notes, _ in room.text = notes.text; return nil }).value
        }
        await follow(one, url, first)
        await follow(two, copy, second)
        for n in 0..<50 {
            two.text = "theirs \(n)"
            if n % 7 == 0 { second.flush() } else { await Task.yield() }
        }
        second.leave(.eels)
        XCTAssertEqual(try saved(url)?.text, "theirs 49")

        one.text = "mine"
        first.flush()
        XCTAssertFalse(first.isKeeping(.eels))
        XCTAssertNotNil(first.failures[.eels])
        one.text = ""
        first.flush()
        XCTAssertEqual(try saved(url)?.text, "theirs 49")

        try store.remove(section: "notes", of: try WorkKey(ofFileAt: url))
        one.text = "mine"
        first.flush()
        XCTAssertTrue(first.isKeeping(.eels))
        XCTAssertEqual(try saved(url)?.text, "mine")
    }
}
