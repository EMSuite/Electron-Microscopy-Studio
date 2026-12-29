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
//  quits (`flush`). Both write also while the file's record is still being looked for, which takes long on a busy machine or a slow disk:
//  else a file closed that early lost its work. A failure is kept (`failures`): Close File and Quit ask then, as the work would be lost.
//

import Foundation
import Observation
import TEMCore

/// A document whose work is kept: an image of the window's list, or the dataset of a room that holds one at a time.
package nonisolated enum WorkSlot: Hashable, Sendable {
    case image(OpenItem.ID)
    /// The marks and the hand scale of an image, beside its rooms' work.
    case marks(OpenItem.ID)
    case eds, eels, patterns
}

@Observable
package final class WorkKeeping {
    /// Documents whose work could not be written, each with its name and why, by slot.
    package private(set) var failures: [WorkSlot: Failure] = [:]
    package nonisolated struct Failure: Equatable, Sendable {
        package var name: String
        package var why: String
    }
    /// Documents whose saved work is being looked for or brought back.
    package private(set) var restoring: Set<WorkSlot> = []
    /// Told when a document opened with its work ("Restored the work on …"), and when it could not be kept.
    @ObservationIgnored package var onEvent: ((String) -> Void)?

    /// Nil keeps nothing (a test's, or no Application Support folder).
    @ObservationIgnored package let store: WorkStore?
    @ObservationIgnored private var followers: [WorkSlot: any WorkFollowing] = [:]
    /// The time between two writes of a document whose work keeps changing.
    @ObservationIgnored private let interval: Duration
    /// Reaches the folder a file is read with while its key is made, and gives what lets go of it again.
    @ObservationIgnored package var holdFolder: ((URL) -> (() -> Void)?)?

    package init(store: WorkStore?, interval: Duration = .seconds(1)) {
        self.store = store
        self.interval = interval
    }

    /// Begins to keep `section` of the file at `url` for the document `slot`: its saved work is restored, then followed. The returned
    /// task ends when the room has its work back (or there was none). `maker` gives what makes a large array the work names; `restore`
    /// takes those it names back from `WorkBlobs`. When `restore` returns, `read` answers with the work restored, what is still on its
    /// way included; its task ends when all of it is there. The work is followed from then on, not from the task's end, so what the
    /// person does during a long restore is kept. When the person was faster than the disk theirs stays, and `complete` adds to it what
    /// it does not replace (a run); without it theirs replaces the saved work. `announces` false says nothing in Output: another follower of the
    /// same file does. `yields` true never writes over work that another document of the same contents (a second copy of the file) has put in
    /// the record: it is not kept then. `follows` tells of saved work whether the document goes on from it; if not, it is left as
    /// it is, and what is done now is not kept. `joined` gives the person's work with what it leaves of the saved work, for a document
    /// closed before `complete` could add that; without it such a document's work is not written over a record, and is named (`failures`).
    @discardableResult
    package func follow<Work: FileWork>(_ slot: WorkSlot, file url: URL, name: String, section: String, announces: Bool = true, yields: Bool = false,
                                        follows: @escaping (Work) -> Bool = { _ in true },
                                        read: @escaping () -> Work?,
                                        maker: @escaping (String) -> WorkBlobMaker? = { _ in nil },
                                        joined: @escaping (_ own: Work, _ saved: Work) -> Work? = { _, _ in nil },
                                        complete: @escaping (Work, WorkBlobs) -> Task<Void, Never>? = { _, _ in nil },
                                        restore: @escaping (Work, WorkBlobs) -> Task<Void, Never>?) -> Task<Void, Never> {
        leave(slot)
        guard let store else { return Task {} }
        let follower = WorkFollower(store: store, file: url, section: section, interval: interval, yields: yields, read: read, maker: maker, joined: joined)
        follower.onFailure = { [weak self] why in self?.failed(slot, name: name, why, announces: announces) }
        let say: (String) -> Void = { [weak self] in if announces { self?.onEvent?($0) } }
        followers[slot] = follower
        restoring.insert(slot)
        let releaseFolder = holdFolder?(url)
        return Task { [weak self] in
            defer { self?.endRestoring(slot, by: follower) }
            let (stamp, found) = await Self.load(Work.self, section: section, file: url, store: store)
            follower.stamp = stamp
            releaseFolder?()
            let isLeft = self.map { $0.followers[slot] !== follower } ?? true
            guard let self, !isLeft else {
                if case .success((let key, _)) = found { store.release(key) }
                return
            }
            follower.isLooking = false
            switch found {
            case .failure(let error):
                cannotKeep(follower, name: name, ErrorDetail.text(error), say)
            case .success((let key, let loaded)):
                var saved: Work?, coming: Task<Void, Never>?
                switch loaded {
                case .none: break
                case .found(let work) where !follows(work):
                    followers[slot] = nil
                    failures[slot] = nil
                    store.release(key)
                    return
                // Said by every follower: what is done now takes its place.
                case .unreadable: onEvent?("The work kept with \(name) could not be read")
                case .found(let work):
                    saved = work
                    let blobs = WorkBlobs(store: store, section: section, key: key)
                    if !(read()?.replacesSaved ?? false) {
                        // Said first: a room that cannot use all of it says so.
                        say("Restored the work on \(name)")
                        coming = restore(work, blobs)
                    } else {
                        coming = complete(work, blobs)
                    }
                case .newer:
                    followers[slot] = nil
                    failures[slot] = nil
                    store.release(key)
                    say("The work on \(name) was saved by a newer version of \(AppName.display): it is left as it is, and changes here are not kept")
                    return
                case .unavailable(let why):
                    store.release(key)
                    cannotKeep(follower, name: name, why, say)
                    return
                }
                follower.begin(key: key, saved: saved)
                await coming?.value
            }
        }
    }

    /// Whether the work of the document `slot` is written as it changes: not a demo's, a file opened as new, or one whose record is a newer
    /// version's.
    package func keeps(_ slot: WorkSlot) -> Bool { followers[slot] != nil }

    /// Whether what is done now on the document `slot` will be kept, as far as is known: its record is open, and the last write succeeded.
    package func isKeeping(_ slot: WorkSlot) -> Bool {
        // `restoring` and `failures` are observed, the followers are not: read whatever the answer, so that a view which asks while the
        // record is looked for hears of its end.
        _ = restoring.contains(slot)
        guard failures[slot] == nil, let follower = followers[slot] else { return false }
        return follower.isFollowing
    }

    /// Whether the last write of the document `slot` failed, its record being open: what the record holds is not known to be its work.
    package func hasFailed(_ slot: WorkSlot) -> Bool { failures[slot] != nil && followers[slot]?.isFollowing == true }

    /// Whether the record of the document `slot` still holds its work as last written, and the file is still the one the record is found by.
    /// True while the record is looked for.
    package func isOnDisk(_ slot: WorkSlot) -> Bool { followers[slot]?.isOnDisk ?? true }

    /// Whether the file of the document `slot` is still the one its record is found by, whatever its name. True while the record is looked
    /// for, and when the file cannot be read now.
    package func isSameFile(_ slot: WorkSlot) -> Bool { followers[slot]?.isSameFile ?? true }

    /// Writes what is not written yet of the document `slot`, now.
    package func flush(_ slot: WorkSlot) { followers[slot]?.flush() }

    /// The document `slot` is about to be closed or replaced: its work is written now, while the room still has it.
    package func leave(_ slot: WorkSlot) {
        defer { failures[slot] = nil }
        guard let follower = followers.removeValue(forKey: slot) else { return }
        follower.finish()
        restoring.remove(slot)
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

    /// The restore `follower` began has ended; when another document took the slot meanwhile, its own restore is still going.
    private func endRestoring(_ slot: WorkSlot, by follower: any WorkFollowing) {
        if followers[slot] == nil || followers[slot] === follower { restoring.remove(slot) }
    }

    /// Said once; the close and quit questions name the file only when there is work to lose (`WorkFollower.flush`).
    private func cannotKeep(_ follower: any WorkFollowing, name: String, _ why: String, _ say: (String) -> Void) {
        follower.whyNotYet = why
        say("Work on \(name) is not kept: \(why)")
    }

    private func failed(_ slot: WorkSlot, name: String, _ why: String?, announces: Bool) {
        guard failures[slot]?.why != why else { return }
        failures[slot] = why.map { Failure(name: name, why: $0) }
        if announces, let why { onEvent?("The work on \(name) could not be kept: \(why)") }
    }

    /// The size and date of the file at `url`; nil when the system does not say.
    fileprivate nonisolated static func fileStamp(of url: URL) -> FileStamp? {
        guard let found = try? FileManager.default.attributesOfItem(atPath: url.path),
              let bytes = found[.size] as? NSNumber, let date = found[.modificationDate] as? Date else { return nil }
        return FileStamp(bytes: bytes.int64Value, date: date)
    }

    @concurrent private nonisolated static func load<Work: FileWork>(_ type: Work.Type, section: String, file url: URL, store: WorkStore)
        async -> (FileStamp?, Result<(WorkKey, WorkStore.Loaded<Work>), any Error>) {
        let stamp = fileStamp(of: url)   // before the key: a change in between shows
        return (stamp, Result {
            let key = try WorkKey(ofFileAt: url)
            store.hold(key)
            return (key, store.load(Work.self, section: section, of: key))
        })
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

/// What changes when a file is written again.
private nonisolated struct FileStamp: Equatable, Sendable {
    var bytes: Int64
    var date: Date
}

/// A follower whatever its work's type.
private protocol WorkFollowing: AnyObject {
    var hasWork: Bool { get }
    /// The document's record is open, and its work is written there.
    var isFollowing: Bool { get }
    /// Why nothing is written yet, or at all.
    var whyNotYet: String { get set }
    var isOnDisk: Bool { get }
    var isSameFile: Bool { get }
    func flush()
    func finish()
}

/// Follows one document's work and writes it.
private final class WorkFollower<Work: FileWork>: WorkFollowing {
    private var key: WorkKey?
    /// Told why a write failed, and nil when one succeeded.
    var onFailure: ((String?) -> Void)?
    var whyNotYet = "The file is still being read."
    /// The record is being looked for; `begin` has not been called.
    var isLooking = true

    /// The file's size and date as its key was made.
    var stamp: FileStamp?

    private let store: WorkStore
    private let file: URL
    private let section: String
    private let interval: Duration
    private let yields: Bool
    private let read: () -> Work?
    private let maker: (String) -> WorkBlobMaker?
    private let joined: (_ own: Work, _ saved: Work) -> Work?
    /// The work written while the record was looked for, and what the record held before.
    private var early: (work: Work, saved: Work?)?
    /// The work as the store holds it, or as the write on its way will leave it.
    private var saved: Work?
    /// The record as this document's own writes left it.
    private var claim: WorkClaim<Work>
    /// The work as last read.
    private var latest: Work?
    private(set) var isFollowing = false
    /// The next write, waiting for its time.
    private var writing: Task<Void, Never>?
    /// Writes on their way off the main actor.
    private var onTheirWay = 0
    /// The order of the write whose end was told last, and whether it failed: an older one that ends after it has nothing to add.
    private var told: (order: UInt64, failed: Bool) = (0, false)

    init(store: WorkStore, file: URL, section: String, interval: Duration, yields: Bool, read: @escaping () -> Work?,
         maker: @escaping (String) -> WorkBlobMaker?, joined: @escaping (_ own: Work, _ saved: Work) -> Work?) {
        self.store = store
        self.file = file
        self.section = section
        self.interval = interval
        claim = WorkClaim(from: nil, yields: yields)
        self.yields = yields
        self.read = read
        self.maker = maker
        self.joined = joined
    }

    var hasWork: Bool { (isFollowing ? read() : nil) != nil || saved != nil }

    func begin(key: WorkKey, saved found: Work?) {
        let saved = early?.work ?? found   // the record may have been read before `writeEarly` wrote it
        self.key = key
        self.saved = saved
        claim = WorkClaim(from: saved, yields: yields)
        latest = saved
        isFollowing = true
        onFailure?(nil)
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
        let makers = makers(for: work), claim = claim
        saved = work
        onTheirWay += 1
        let failure = await offMainActor { Self.write(work, to: store, section: section, key: key, order: order, makers: makers, claim: claim) }
        onTheirWay -= 1
        // Not written: it is asked again with the next change, the next flush or the close.
        if failure != nil, saved == work { saved = claim.work }
        // The document may have been left meanwhile, and another be in its slot.
        if isFollowing { tell(failure, of: order) }
    }

    private func tell(_ failure: String?, of order: UInt64) {
        guard order > told.order else { return }
        told = (order, failure != nil)
        onFailure?(failure)
    }

    /// Reads the work and writes it, before returning.
    func flush() {
        guard isFollowing, let key else {
            guard let own = read(), own.replacesSaved else { onFailure?(nil); return }
            onFailure?(isLooking ? writeEarly(own) : whyNotYet)
            return
        }
        writing?.cancel()
        writing = nil
        latest = read()
        // Written again while a write of it is on its way, as the app could end before that one does; after one that failed; and where another
        // copy of the file was given this document's work and has changed or removed it, which nothing tells this one of.
        guard latest != saved || onTheirWay > 0 || told.failed || (yields && saved != nil && !store.holds(saved, section: section, of: key))
        else { return }
        let order = WorkStore.nextOrder()
        let failure = Self.write(latest, to: store, section: section, key: key, order: order, makers: makers(for: latest), claim: claim)
        if failure == nil { saved = latest }
        tell(failure, of: order)
    }

    /// Writes `own`, done while the record is looked for, before returning: the document may be left now. Work already in the record is joined
    /// with it, or left alone where it cannot be. Tells why `own` was not written.
    private func writeEarly(_ own: Work) -> String? {
        guard let key = try? WorkKey(ofFileAt: file) else { return whyNotYet }
        let held: Work?
        switch store.load(Work.self, section: section, of: key) {
        case .none, .unreadable: held = nil
        case .found(let work): held = work
        case .newer, .unavailable: return whyNotYet
        }
        if held == own { return nil }
        // Its own write of a moment ago is not joined with: what the record held before that is.
        var saved = held, work = own
        if let early, early.work == held { saved = early.saved }
        if let saved {
            guard let both = joined(own, saved) else { return whyNotYet }
            work = both
        }
        let failure = Self.write(work, to: store, section: section, key: key, order: WorkStore.nextOrder(), makers: makers(for: work),
                                 claim: WorkClaim(from: held, yields: yields))
        if failure == nil { early = (work, saved) }
        return failure
    }

    var isOnDisk: Bool {
        guard isFollowing, let key else { return true }
        return isSameFile && store.holds(saved, section: section, of: key)
    }

    var isSameFile: Bool {
        // A file that was not written since is not read. One that cannot be read now (its volume is gone) is not known to have changed.
        guard let key, let stamp, let now = WorkKeeping.fileStamp(of: file), now != stamp, let found = try? WorkKey(ofFileAt: file) else { return true }
        guard found == key else { return false }
        self.stamp = now
        return true
    }

    func finish() {
        flush()
        if isFollowing, let key { store.release(key) }
        isFollowing = false
    }

    /// What makes the arrays `work` names; the store asks only for those it has not yet.
    private func makers(for work: Work?) -> [String: WorkBlobMaker] {
        var makers: [String: WorkBlobMaker] = [:]
        for name in work?.blobs ?? [] { makers[name] = maker(name) }
        return makers
    }

    private nonisolated static func write(_ work: Work?, to store: WorkStore, section: String, key: WorkKey, order: UInt64,
                                          makers: [String: WorkBlobMaker], claim: WorkClaim<Work>) -> String? {
        do {
            if let work {
                try store.save(work, section: section, of: key, order: order, makers: makers, claim: claim)
            } else {
                try store.remove(section: section, of: key, order: order, claim: claim)
            }
            return nil
        } catch {
            return store.why(error)
        }
    }
}
