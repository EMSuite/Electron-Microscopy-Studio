//
//  WorkStore.swift
//  Role: the work done on each file, kept by the app itself (#1378): a file opened again comes back with its FFT, diffraction, EDS, EELS
//        and EBSD work, without a session file to save, a panel to answer or anything written beside the data. Each file has one folder in
//        Application Support, named by the file's fingerprint (`LinkedFile.fingerprint`: its size, its first and its last MiB), so a
//        file renamed or moved keeps its work, and another file under the same name does not take it.
//
//  THE FOLDER: `Work/<fingerprint>/<section>.json`, one file per section (a room, or an image of a file that holds several), so a
//  section that cannot be read drops only itself. Each is a `WorkEnvelope`: `kind`, `section`, `schema`, the oldest reader that can
//  read it (`minReaderSchema`) and the work. One written for a newer reader is left as it is and never overwritten: an older build
//  opens the file without that work and does not destroy it. Large arrays (an indexing run) are files of their own,
//  `<section>~<name>.bin`, written once, before the record that names them, and removed with the last record that does.
//
//  Every write carries an order, and one older than the last of its section is dropped, so a write still on its way off the main actor
//  never replaces the one made as the file closed. Two writes for one file wait for each other; those of other files do not.
//
//  An image's marks are here while they are not in its session file (`KeptMarks`); the session file (`SessionSidecarFile`) is what the person
//  saves and can send on.
//

import CryptoKit
import Foundation
import Synchronization
import TEMBase
import TEMSEM

/// Which file a record is for: its contents, not its name or place.
package nonisolated struct WorkKey: Hashable, Sendable {
    package let fingerprint: String

    package init(fingerprint: String) { self.fingerprint = fingerprint }

    /// The key of the file at `url`: two reads of at most one MiB, off the main actor. Throws when the file cannot be read.
    package init(ofFileAt url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let print = try LinkedFile.fingerprint(ofFileAt: url).fingerprint
        // Work on a Ripple map belongs to the energies it was done on: the elements found on a wrong scale do not come back on the right one.
        guard let scale = RippleOpening.scaleInUse(url) else { self.init(fingerprint: print); return }
        let beam = scale.beamEnergyKeV.map { "\($0)" } ?? "none"
        let both = SHA256.hash(data: Data("\(print)\n\(scale.firstChannelEV)\n\(scale.perChannelEV)\n\(beam)".utf8))
        self.init(fingerprint: both.map { String(format: "%02x", $0) }.joined())
    }
}

/// What one room keeps of the work done on a file: small values, never pixels. A field added later is optional, so an older record
/// still reads; a change an older reader would misread raises `minReaderSchema`.
package nonisolated protocol FileWork: Codable, Equatable, Sendable {
    /// The version of this record this build writes, and the newest minimum reader it can honour.
    static var schema: Int { get }
    /// The oldest reader that can read what this build writes without misreading it.
    static var minReaderSchema: Int { get }
    /// The large arrays the record refers to, by name. A name stands for its contents: an array that changes takes a new one.
    var blobs: [String] { get }
    /// Whether this, done before the file's record was read, takes the record's place; false for what only says what is looked at.
    var replacesSaved: Bool { get }
}

extension FileWork {
    package static var minReaderSchema: Int { 1 }
    package var blobs: [String] { [] }
    package var replacesSaved: Bool { true }
}

/// Makes a large array of a record, off the main actor where the write is.
package typealias WorkBlobMaker = @Sendable () throws -> Data

/// What could not be kept, in a sentence.
package nonisolated struct WorkStoreRefusal: LocalizedError, Equatable {
    package let errorDescription: String?
    package init(_ sentence: String) { errorDescription = sentence }
}

/// A section's file.
package nonisolated struct WorkEnvelope<Work: FileWork>: Codable, Sendable {
    package static var kindName: String { "work" }

    package var kind: String
    package var section: String
    package var schema: Int
    package var minReaderSchema: Int
    package var writer: String
    package var work: Work

    package init(section: String, work: Work) {
        kind = Self.kindName
        self.section = section
        schema = Work.schema
        minReaderSchema = Work.minReaderSchema
        writer = AppName.writer
        self.work = work
    }
}

/// What one document has put in the record of its file, or began from: how a write tells the document's own work from that of another copy of
/// the file. The store alone changes it, while it holds the record.
package nonisolated final class WorkClaim<Work: FileWork>: Sendable {
    private struct State {
        var work: Work?
        var order: UInt64 = 0
    }
    private let state: Mutex<State>
    /// Work another document put in the record is never written over.
    fileprivate let yields: Bool

    package init(from work: Work?, yields: Bool) {
        state = Mutex(State(work: work))
        self.yields = yields
    }

    /// The record as this document last left it; nil for none.
    package var work: Work? { state.withLock { $0.work } }
    /// The order of this document's last write that landed.
    package var order: UInt64 { state.withLock { $0.order } }

    fileprivate func landed(_ work: Work?, order: UInt64) { state.withLock { $0 = State(work: work, order: order) } }
}

package nonisolated final class WorkStore: Sendable {
    /// What a section's file held.
    package enum Loaded<Work: FileWork>: Sendable {
        case none
        case found(Work)
        /// Written for a newer version of the app: left alone, and not written over.
        case newer
        /// Damaged: nothing to restore; the next save replaces it.
        case unreadable
        /// There, and the disk would not give it now: left alone.
        case unavailable(String)
    }

    /// The most the store keeps: the runs of the files worked on longest ago go first (`prune`). Settings are a few kilobytes a file; only
    /// indexing runs are large (about 100 bytes a point and kept match).
    package static let defaultCapacity = 1 << 30
    /// The largest array kept: more would push every other file's out of the store.
    package static let largestBlob = defaultCapacity / 2

    package let folder: URL
    package let capacity: Int
    /// One file's writes: the order of the last one of each section, by path. Held through a write, so two for the same file never overlap
    /// and a long one for another file holds nobody up.
    private final class Writes: Sendable { let last = Mutex<[String: UInt64]>([:]) }
    private let writes = Mutex<[WorkKey: Writes]>([:])
    /// The files open now, and by how many windows: `prune` leaves theirs.
    private let open = Mutex<[WorkKey: Int]>([:])
    private static let clock = Atomic<UInt64>(1)

    package init(folder: URL, capacity: Int = WorkStore.defaultCapacity) {
        self.folder = folder
        self.capacity = capacity
    }

    /// Application Support/<bundle id>/Work (inside the container in the store build).
    package static func standard(bundle: Bundle = .main) -> WorkStore? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return WorkStore(folder: support.appending(path: bundle.bundleIdentifier ?? "EMSuite", directoryHint: .isDirectory)
            .appending(path: "Work", directoryHint: .isDirectory))
    }

    /// The next write's order: taken when the value is taken, not when it is written.
    package static func nextOrder() -> UInt64 { clock.wrappingAdd(1, ordering: .relaxed).newValue }

    private func writes(of key: WorkKey) -> Writes {
        writes.withLock { writes in
            if let known = writes[key] { return known }
            let new = Writes()
            writes[key] = new
            return new
        }
    }

    /// The file `key` is open until `release`, called once for each `hold`.
    package func hold(_ key: WorkKey) { open.withLock { $0[key, default: 0] += 1 } }

    package func release(_ key: WorkKey) {
        open.withLock { open in
            guard let count = open[key] else { return }
            open[key] = count > 1 ? count - 1 : nil
        }
    }

    /// Why work was not written or read, and what the person can do: the folder, never the names of the files in it, which are the app's.
    package func why(_ error: any Error) -> String {
        if let refusal = error as? WorkStoreRefusal { return refusal.errorDescription ?? "" }
        let system = error as NSError
        let cause = (system.userInfo[NSUnderlyingErrorKey] as? NSError).flatMap { $0.domain == NSPOSIXErrorDomain ? Int32($0.code) : nil }
        let cocoa = system.domain == NSCocoaErrorDomain ? CocoaError.Code(rawValue: system.code) : nil
        if cocoa == .fileWriteOutOfSpace || cause == ENOSPC || cause == EDQUOT {
            return "The disk is full. Free some space, and it is kept with the next change."
        }
        if cocoa == .fileWriteNoPermission || cocoa == .fileReadNoPermission || cocoa == .fileWriteVolumeReadOnly
            || [EACCES, EPERM, EROFS].contains(cause) {
            #if os(macOS)
            var place = folder   // the first that is there: before the first work is kept, one around it
            while place.path != "/", !FileManager.default.fileExists(atPath: place.path) { place.deleteLastPathComponent() }
            return "\(AppName.display) may not use its own folder for it. Allow that in Finder with Get Info on \(place.path)."
            #else
            return "\(AppName.display) may not use its own folder for it."
            #endif
        }
        return "\(AppName.display) could not write or read it in its own folder, \(folder.path) (\(system.domain) \(system.code))."
    }

    // MARK: Sections

    package func load<Work: FileWork>(_ type: Work.Type, section: String, of key: WorkKey) -> Loaded<Work> {
        let record = file(section, "json", of: key)
        guard FileManager.default.fileExists(atPath: record.path) else { return .none }
        let data: Data
        do { data = try Data(contentsOf: record) } catch { return .unavailable(why(error)) }
        let decoder = Self.decoder
        guard let header = try? decoder.decode(Header.self, from: data), header.kind == WorkEnvelope<Work>.kindName, header.section == section
        else { return .unreadable }
        guard header.minReaderSchema <= Work.schema else { return .newer }
        guard let envelope = try? decoder.decode(WorkEnvelope<Work>.self, from: data) else { return .unreadable }
        return .found(envelope.work)
    }

    /// Writes `work` as `section` of the file `key`, and the arrays it names that are not there yet, made by `makers`; dropped when a
    /// newer write of the section was made. A second write of the section waits for this one, so one made as the app quits returns with
    /// everything on the disk. With a `claim` that yields it is refused when another document has put work in the record.
    package func save<Work: FileWork>(_ work: Work, section: String, of key: WorkKey, order: UInt64 = WorkStore.nextOrder(),
                                      makers: [String: WorkBlobMaker] = [:], claim: WorkClaim<Work>? = nil) throws {
        let record = file(section, "json", of: key)
        let data = try Self.encoder.encode(WorkEnvelope(section: section, work: work))
        var addedArrays = false
        try writes(of: key).last.withLock { written in
            guard try isNext(order, after: written[record.path], work, section: section, of: key, claim: claim) else { return }
            try FileManager.default.createDirectory(at: folder(of: key), withIntermediateDirectories: true)
            for name in work.blobs {
                let url = blobFile(name, section: section, of: key)
                guard !FileManager.default.fileExists(atPath: url.path) else { continue }
                guard let make = makers[name] else { throw WorkStoreRefusal("A part of it is missing.") }
                let blob = try make()
                guard blob.count <= capacity / 2 else {
                    throw WorkStoreRefusal("It is too large to keep (\(blob.count / 1_000_000) MB).")
                }
                try blob.write(to: url, options: .atomic)
                addedArrays = true
            }
            try data.write(to: record, options: .atomic)
            written[record.path] = max(order, written[record.path] ?? 0)
            claim?.landed(work, order: order)
            removeBlobs(of: section, of: key, except: work.blobs)
        }
        if addedArrays { prune(keeping: [key]) }
    }

    /// Whether `section` of the file `key` holds `work`: nil for no record.
    package func holds<Work: FileWork>(_ work: Work?, section: String, of key: WorkKey) -> Bool {
        switch load(Work.self, section: section, of: key) {
        case .found(let held): return held == work
        case .none: return work == nil
        case .newer, .unreadable, .unavailable: return false
        }
    }

    /// Removes `section` of the file `key` with its arrays: the person undid all of it.
    package func remove(section: String, of key: WorkKey, order: UInt64 = WorkStore.nextOrder()) throws {
        try remove(section: section, of: key, order: order) { $0.map { order > $0 } ?? true } done: {}
    }

    /// The same for the document that holds `claim`, by the rules of `save`.
    package func remove<Work: FileWork>(section: String, of key: WorkKey, order: UInt64, claim: WorkClaim<Work>) throws {
        try remove(section: section, of: key, order: order) {
            try isNext(order, after: $0, nil, section: section, of: key, claim: claim)
        } done: {
            claim.landed(nil, order: order)
        }
    }

    private func remove(section: String, of key: WorkKey, order: UInt64, if isNext: (UInt64?) throws -> Bool, done: () -> Void) throws {
        let record = file(section, "json", of: key)
        try writes(of: key).last.withLock { written in
            guard try isNext(written[record.path]) else { return }
            if FileManager.default.fileExists(atPath: record.path) { try FileManager.default.removeItem(at: record) }
            written[record.path] = max(order, written[record.path] ?? 0)
            removeBlobs(of: section, of: key, except: [])
            done()
        }
    }

    /// Whether a write of the order `order` is still wanted, asked while the record is held. A document that yields drops only what a newer
    /// write of its own replaced, whatever others wrote since: it throws when the record holds work that is neither its own nor `work`.
    private func isNext<Work: FileWork>(_ order: UInt64, after last: UInt64?, _ work: Work?, section: String, of key: WorkKey,
                                        claim: WorkClaim<Work>?) throws -> Bool {
        guard let claim, claim.yields else { return last.map { order > $0 } ?? true }
        guard order > claim.order else { return false }
        switch load(Work.self, section: section, of: key) {
        case .none, .unreadable: return true
        case .found(let held):
            guard held == claim.work || held == work else { throw WorkStoreRefusal("Another copy of this file has work of its own in the record.") }
            return true
        case .newer: throw WorkStoreRefusal("A newer version of \(AppName.display) has kept work for this file.")
        case .unavailable(let why): throw WorkStoreRefusal(why)
        }
    }

    /// The array `name` of `section` of the file `key`, mapped; nil when there is none.
    package func blob(_ name: String, section: String, of key: WorkKey) -> Data? {
        try? Data(contentsOf: blobFile(name, section: section, of: key), options: .mappedIfSafe)
    }

    private func blobFile(_ name: String, section: String, of key: WorkKey) -> URL {
        folder(of: key).appending(path: "\(Self.safe(section))~\(Self.safe(name)).bin", directoryHint: .notDirectory)
    }

    /// Those a record named before, and one left by a write that was cut off.
    private func removeBlobs(of section: String, of key: WorkKey, except kept: [String]) {
        let keep = Set(kept.map { blobFile($0, section: section, of: key).lastPathComponent })
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder(of: key).path)) ?? []
        where name.hasPrefix("\(Self.safe(section))~") && name.hasSuffix(".bin") && !keep.contains(name) {
            try? FileManager.default.removeItem(at: folder(of: key).appending(path: name, directoryHint: .notDirectory))
        }
    }

    // MARK: Files

    /// Whether anything is kept for the file `key`.
    package func hasWork(of key: WorkKey) -> Bool {
        !((try? FileManager.default.contentsOfDirectory(atPath: folder(of: key).path)) ?? []).isEmpty
    }

    /// Brings the store within its capacity, the files whose work was written longest ago first: their runs, which are what is large, then
    /// their records. Never those of a file open now, of `kept`, or of the file written last.
    package func prune(keeping kept: Set<WorkKey> = []) {
        let manager = FileManager.default, sizes: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        var records: [(folder: URL, runs: [(url: URL, bytes: Int)], bytes: Int, last: Date)] = []
        for folder in (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            var runs: [(url: URL, bytes: Int)] = [], bytes = 0, last = Date.distantPast
            for file in (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(sizes))) ?? [] {
                guard let values = try? file.resourceValues(forKeys: sizes) else { continue }
                bytes += values.fileSize ?? 0
                last = max(last, values.contentModificationDate ?? .distantPast)
                if file.pathExtension == "bin" { runs.append((file, values.fileSize ?? 0)) }
            }
            records.append((folder, runs, bytes, last))
        }
        var total = records.reduce(0) { $0 + $1.bytes }
        guard total > capacity else { return }
        records.sort { $0.last < $1.last }
        records.removeLast()
        for record in records where total > capacity {
            for run in record.runs where total > capacity && removeUnused(run.url, in: record.folder, keeping: kept) { total -= run.bytes }
        }
        for record in records where total > capacity {
            let left = record.bytes - record.runs.reduce(0) { $0 + $1.bytes }
            if removeUnused(record.folder, in: record.folder, keeping: kept) { total -= left }
        }
    }

    /// Removes `url`, the folder of a file's work or an array in it, unless the file is open or kept. Not while it is written.
    private func removeUnused(_ url: URL, in folder: URL, keeping kept: Set<WorkKey>) -> Bool {
        let name = folder.lastPathComponent
        let isInUse = open.withLock { open in kept.union(open.keys).contains { self.folder(of: $0).lastPathComponent == name } }
        guard !isInUse else { return false }
        return (try? FileManager.default.removeItem(at: url)) != nil
    }

    // MARK: Writing

    private struct Header: Decodable {
        var kind: String
        var section: String
        var minReaderSchema: Int
    }

    private func folder(of key: WorkKey) -> URL { folder.appending(path: Self.safe(key.fingerprint), directoryHint: .isDirectory) }

    private func file(_ name: String, _ ending: String, of key: WorkKey) -> URL {
        folder(of: key).appending(path: "\(Self.safe(name)).\(ending)", directoryHint: .notDirectory)
    }

    /// A name as a file name: ASCII letters, digits, "-" and "_" kept, anything else "_".
    private static func safe(_ name: String) -> String {
        String(name.unicodeScalars.map { $0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0) || $0 == "-" || $0 == "_") ? Character($0) : "_" })
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return decoder
    }
}
