//
//  WorkKeeping.swift
//  Role: keeps the work done on each open file and gives it back when the file opens again (#1378), between the rooms' owners and
//        `WorkStore`. Per open document it holds one follower: it reads the file's key and its saved work off the main actor, hands the
//        work to the room unless the person has already begun, then follows the room's work by observation and writes it as it changes.
//
//  A ROOM GIVES TWO THINGS: `read`, its work now as one value, nil while the person has done nothing (what a room finds by itself as a
//  file opens is not work: a better finder should still be heard next time); and `restore`, which sets the room from that value. `read`
//  answers the value being restored until the restore has landed, so a file closed in between keeps its work.
//
//  WHEN IT WRITES: at most once a second while the work changes, off the main actor; at once, on the main actor, when the document is
//  left (`leave`: called before the room is emptied, so an emptied room is never taken for the work) and when a window closes or the app
//  quits (`flush`). A failure is kept (`failures`): Close File and Quit ask then, as the work would be lost.
//

import Foundation
import Observation
import TEMCore

/// A document whose work is kept: an image of the window's list, or the dataset of a room that holds one at a time.
package nonisolated enum WorkSlot: Hashable, Sendable {
    case image(OpenItem.ID)
    case eds, eels, patterns
}

@Observable
package final class WorkKeeping {
    /// Documents whose work could not be written, each with why, by slot.
    package private(set) var failures: [WorkSlot: String] = [:]
    /// Told when a document opened with its work ("Restored the work on …"), and when it could not be kept.
    @ObservationIgnored package var onEvent: ((String) -> Void)?

    /// Nil keeps nothing (a test's, or no Application Support folder).
    @ObservationIgnored package let store: WorkStore?
    @ObservationIgnored private var followers: [WorkSlot: any WorkFollowing] = [:]
    /// The time between two writes of a document whose work keeps changing.
    @ObservationIgnored private let interval: Duration

    package init(store: WorkStore?, interval: Duration = .seconds(1)) {
        self.store = store
        self.interval = interval
    }

    /// Begins to keep `section` of the file at `url` for the document `slot`: its saved work is restored, then followed. The returned
    /// task ends when the room has its work back (or there was none). `maker` gives what makes a large array the work names; `restore`
    /// takes those it names back from `WorkBlobs`.
    @discardableResult
    package func follow<Work: FileWork>(_ slot: WorkSlot, file url: URL, name: String, section: String, read: @escaping () -> Work?,
                                        maker: @escaping (String) -> WorkBlobMaker? = { _ in nil },
                                        restore: @escaping (Work, WorkBlobs) async -> Void) -> Task<Void, Never> {
        leave(slot)
        guard let store else { return Task {} }
        let follower = WorkFollower(store: store, section: section, interval: interval, read: read, maker: maker)
        follower.onFailure = { [weak self] why in self?.failed(slot, name: name, why) }
        followers[slot] = follower
        return Task { [weak self] in
            let found = await Self.load(Work.self, section: section, file: url, store: store)
            guard let self, followers[slot] === follower else { return }
            switch found {
            case .failure(let error):
                failed(slot, name: name, ErrorDetail.text(error))
            case .success((let key, let loaded)):
                var saved: Work?
                if case .found(let work) = loaded {
                    saved = work
                    // The person was faster than the disk: theirs stays, and replaces the saved one.
                    if read() == nil {
                        await restore(work, WorkBlobs(store: store, section: section, key: key))
                        guard followers[slot] === follower else { return }
                        onEvent?("Restored the work on \(name)")
                    }
                }
                if case .newer = loaded {
                    followers[slot] = nil
                    onEvent?("The work on \(name) was saved by a newer version of \(AppName.display): it is left as it is, and changes here are not kept")
                    return
                }
                follower.begin(key: key, saved: saved)
            }
        }
    }

    /// The document `slot` is about to be closed or replaced: its work is written now, while the room still has it.
    package func leave(_ slot: WorkSlot) {
        guard let follower = followers.removeValue(forKey: slot) else { return }
        follower.finish()
        failures[slot] = nil
    }

    /// Writes what is not written yet, now: a window closes, the app quits, or a question asks what would be lost.
    package func flush() {
        for follower in followers.values { follower.flush() }
    }

    /// Whether anything is kept, or would be, for the document `slot`.
    package func hasWork(_ slot: WorkSlot) -> Bool {
        guard let follower = followers[slot] else { return false }
        return follower.hasWork
    }

    private func failed(_ slot: WorkSlot, name: String, _ why: String?) {
        guard failures[slot] != why else { return }
        failures[slot] = why
        if let why { onEvent?("The work on \(name) could not be kept: \(why)") }
    }

    @concurrent private nonisolated static func load<Work: FileWork>(_ type: Work.Type, section: String, file url: URL, store: WorkStore)
        async -> Result<(WorkKey, WorkStore.Loaded<Work>), any Error> {
        Result {
            let key = try WorkKey(ofFileAt: url)
            return (key, store.load(Work.self, section: section, of: key))
        }
    }
}

/// The large arrays kept with a document's work, to read off the main actor.
package nonisolated struct WorkBlobs: Sendable {
    let store: WorkStore
    let section: String
    let key: WorkKey

    package init(store: WorkStore, section: String, key: WorkKey) { self.store = store; self.section = section; self.key = key }

    package subscript(name: String) -> Data? { store.blob(name, section: section, of: key) }
}

/// A follower whatever its work's type.
private protocol WorkFollowing: AnyObject {
    var hasWork: Bool { get }
    func flush()
    func finish()
}

/// Follows one document's work and writes it.
private final class WorkFollower<Work: FileWork>: WorkFollowing {
    private var key: WorkKey?
    /// Told why a write failed, and nil when one succeeded.
    var onFailure: ((String?) -> Void)?

    private let store: WorkStore
    private let section: String
    private let interval: Duration
    private let read: () -> Work?
    private let maker: (String) -> WorkBlobMaker?
    /// The work as the store holds it, or as the write on its way will leave it.
    private var saved: Work?
    /// The work as last read.
    private var latest: Work?
    private var isFollowing = false
    /// The next write, waiting for its time.
    private var writing: Task<Void, Never>?
    /// Writes on their way off the main actor.
    private var onTheirWay = 0

    init(store: WorkStore, section: String, interval: Duration, read: @escaping () -> Work?,
         maker: @escaping (String) -> WorkBlobMaker?) {
        self.store = store
        self.section = section
        self.interval = interval
        self.read = read
        self.maker = maker
    }

    var hasWork: Bool { (isFollowing ? read() : nil) != nil || saved != nil }

    func begin(key: WorkKey, saved: Work?) {
        self.key = key
        self.saved = saved
        latest = saved
        isFollowing = true
        look()
    }

    /// Reads the work and asks to be told of its next change.
    private func look() {
        guard isFollowing else { return }
        latest = withObservationTracking { read() } onChange: { [weak self] in
            // Told before the value changes: read it in the next turn.
            Task { @MainActor [weak self] in self?.look() }
        }
        guard latest != saved, writing == nil else { return }
        let interval = interval
        writing = Task { [weak self] in
            try? await Task.sleep(for: interval)
            guard !Task.isCancelled else { return }
            await self?.writeOffMain()
        }
    }

    private func writeOffMain() async {
        writing = nil
        guard isFollowing, let key, latest != saved else { return }
        let work = latest, store = store, section = section, order = WorkStore.nextOrder()
        let before = saved, makers = makers(for: work)
        saved = work
        onTheirWay += 1
        let failure = await offMainActor { Self.write(work, to: store, section: section, key: key, order: order, makers: makers) }
        onTheirWay -= 1
        // Not written: it is asked again with the next change, the next flush or the close.
        if failure != nil, saved == work { saved = before }
        onFailure?(failure)
    }

    /// Reads the work and writes it, before returning.
    func flush() {
        guard isFollowing, let key else { return }
        writing?.cancel()
        writing = nil
        latest = read()
        // Written again while a write of it is on its way: the app could end before that one does.
        guard latest != saved || onTheirWay > 0 else { return }
        let failure = Self.write(latest, to: store, section: section, key: key, order: WorkStore.nextOrder(), makers: makers(for: latest))
        if failure == nil { saved = latest }
        onFailure?(failure)
    }

    func finish() {
        flush()
        isFollowing = false
    }

    /// What makes the arrays `work` names; the store asks only for those it has not yet.
    private func makers(for work: Work?) -> [String: WorkBlobMaker] {
        var makers: [String: WorkBlobMaker] = [:]
        for name in work?.blobs ?? [] { makers[name] = maker(name) }
        return makers
    }

    private nonisolated static func write(_ work: Work?, to store: WorkStore, section: String, key: WorkKey, order: UInt64,
                                          makers: [String: WorkBlobMaker]) -> String? {
        do {
            if let work {
                try store.save(work, section: section, of: key, order: order, makers: makers)
            } else {
                try store.remove(section: section, of: key, order: order)
            }
            return nil
        } catch {
            return ErrorDetail.text(error)
        }
    }
}
