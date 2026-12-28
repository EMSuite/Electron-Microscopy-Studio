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
                             restore: { room.text = $0.text; room.number = $0.number }).value
    }

    private func saved(_ url: URL) throws -> Notes? {
        guard case .found(let notes) = store.load(Notes.self, section: "notes", of: try WorkKey(ofFileAt: url)) else { return nil }
        return notes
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
        try store.forget(key)
        XCTAssertFalse(store.hasWork(of: key))
        XCTAssertNil(try saved(moved))
    }

    /// Mutation: the order ignored, so a slow write lands over the one made as the file closed.
    func testAnOlderWriteNeverReplacesANewerOne() throws {
        let url = try file("a.dm4", "one"), key = try WorkKey(ofFileAt: url)
        let early = WorkStore.nextOrder(), late = WorkStore.nextOrder()
        try store.save(Notes(text: "late"), section: "notes", of: key, order: late)
        try store.save(Notes(text: "early"), section: "notes", of: key, order: early)
        XCTAssertEqual(try saved(url)?.text, "late")
        let beforeForgetting = WorkStore.nextOrder()
        try store.forget(key)
        try store.save(Notes(text: "on its way"), section: "notes", of: key, order: beforeForgetting)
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

    /// Mutation: the oldest file's work kept and a newer one's removed, or an open file's removed.
    func testTheStoreStaysWithinItsCapacity() throws {
        let small = WorkStore(folder: store.folder, capacity: 2500)
        let keys = try (0..<4).map { try WorkKey(ofFileAt: file("\($0).dm4", "\($0)")) }
        for (i, key) in keys.enumerated() {
            try small.saveBlob(Data(count: 1000), "run", of: key)
            let path = small.folder.appending(path: key.fingerprint).appending(path: "run.bin").path
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(1000 + i))], ofItemAtPath: path)
        }
        small.prune(keeping: [keys[0]])
        XCTAssertEqual(keys.map(small.hasWork), [true, false, false, true])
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

    /// Start Over: mutation: the follower left running, so the forgotten work is written again on close.
    @MainActor func testForgottenWorkDoesNotComeBack() async throws {
        let url = try file("a.dm4", "one"), room = Room(), keeping = WorkKeeping(store: store)
        await follow(room, url, in: keeping)
        room.text = "wrong turn"
        keeping.flush()
        try keeping.forget(.eels)
        keeping.leave(.eels)
        XCTAssertNil(try saved(url))
    }

    /// Mutation: a failed write swallowed, so Close File does not ask.
    @MainActor func testAWriteThatFailsIsSaid() async throws {
        let url = try file("a.dm4", "one"), room = Room()
        // A file where the store's folder should be: nothing can be written in it.
        let blocked = WorkStore(folder: try file("blocked", ""))
        let keeping = WorkKeeping(store: blocked)
        await follow(room, url, in: keeping)
        XCTAssertTrue(keeping.failures.isEmpty)
        room.text = "work"
        keeping.flush()
        XCTAssertNotNil(keeping.failures[.eels])
        keeping.leave(.eels)
        XCTAssertTrue(keeping.failures.isEmpty)
    }
}
