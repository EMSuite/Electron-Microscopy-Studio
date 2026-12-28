//
//  WorkStore.swift
//  Role: the work done on each file, kept by the app itself (#1378): a file opened again comes back with its FFT, diffraction, EELS and
//        EBSD work, without a session file to save, a panel to answer or anything written beside the data. Each file has one folder in
//        Application Support, named by the file's fingerprint (`LinkedFile.fingerprint`: its size, its first and its last MiB), so a
//        file renamed or moved keeps its work, and another file under the same name does not take it.
//
//  THE FOLDER: `Work/<fingerprint>/<section>.json`, one file per section (a room, or an image of a file that holds several), so a
//  section that cannot be read drops only itself. Each is a `WorkEnvelope`: `kind`, `section`, `schema`, the oldest reader that can
//  read it (`minReaderSchema`) and the work. One written for a newer reader is left as it is and never overwritten: an older build
//  opens the file without that work and does not destroy it. Large arrays (an indexing run) are files of their own (`saveBlob`).
//
//  Every write carries an order, and one older than the last of its section is dropped, so a write still on its way off the main actor
//  never replaces the one made as the file closed.
//
//  The image's marks are not here: they are the session file's (`SessionSidecarFile`), which the person saves and can send on.
//

import Foundation
import Synchronization
import TEMBase

/// Which file a record is for: its contents, not its name or place.
package nonisolated struct WorkKey: Hashable, Sendable {
    package let fingerprint: String

    package init(fingerprint: String) { self.fingerprint = fingerprint }

    /// The key of the file at `url`: two reads of at most one MiB, off the main actor. Throws when the file cannot be read.
    package init(ofFileAt url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        self.init(fingerprint: try LinkedFile.fingerprint(ofFileAt: url).fingerprint)
    }
}

/// What one room keeps of the work done on a file: small values, never pixels. A field added later is optional, so an older record
/// still reads; a change an older reader would misread raises `minReaderSchema`.
package nonisolated protocol FileWork: Codable, Equatable, Sendable {
    /// The version of this record this build writes, and the newest minimum reader it can honour.
    static var schema: Int { get }
    /// The oldest reader that can read what this build writes without misreading it.
    static var minReaderSchema: Int { get }
}

extension FileWork {
    package static var minReaderSchema: Int { 1 }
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

package nonisolated final class WorkStore: Sendable {
    /// What a section's file held.
    package enum Loaded<Work: FileWork>: Sendable {
        case none
        case found(Work)
        /// Written for a newer version of the app: left alone, and not written over.
        case newer
        /// Damaged: nothing to restore; the next save replaces it.
        case unreadable
    }

    /// The most the store keeps: the files worked on longest ago go first (`prune`). Settings are a few kilobytes a file; only indexing
    /// runs are large (about 100 bytes a point and kept match).
    package static let defaultCapacity = 1 << 30

    package let folder: URL
    package let capacity: Int
    /// The order of the last write of each section's file, by path. Held through a write, so two never overlap.
    private let written = Mutex<[String: UInt64]>([:])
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

    // MARK: Sections

    package func load<Work: FileWork>(_ type: Work.Type, section: String, of key: WorkKey) -> Loaded<Work> {
        guard let data = try? Data(contentsOf: file(section, "json", of: key)) else { return .none }
        let decoder = Self.decoder
        guard let header = try? decoder.decode(Header.self, from: data), header.kind == WorkEnvelope<Work>.kindName, header.section == section
        else { return .unreadable }
        guard header.minReaderSchema <= Work.schema else { return .newer }
        guard let envelope = try? decoder.decode(WorkEnvelope<Work>.self, from: data) else { return .unreadable }
        return .found(envelope.work)
    }

    /// Writes `work` as `section` of the file `key`; dropped when a newer write of the section was made.
    package func save<Work: FileWork>(_ work: Work, section: String, of key: WorkKey, order: UInt64 = WorkStore.nextOrder()) throws {
        try write(Self.encoder.encode(WorkEnvelope(section: section, work: work)), to: file(section, "json", of: key), order: order)
    }

    /// Removes `section` of the file `key`: the person undid all of it.
    package func remove(section: String, of key: WorkKey, order: UInt64 = WorkStore.nextOrder()) throws {
        try remove(file(section, "json", of: key), order: order)
    }

    // MARK: Large arrays

    /// `name` of the file `key`, mapped; nil when there is none.
    package func blob(_ name: String, of key: WorkKey) -> Data? {
        try? Data(contentsOf: file(name, "bin", of: key), options: .mappedIfSafe)
    }

    package func saveBlob(_ data: Data, _ name: String, of key: WorkKey, order: UInt64 = WorkStore.nextOrder()) throws {
        try write(data, to: file(name, "bin", of: key), order: order)
    }

    package func removeBlob(_ name: String, of key: WorkKey, order: UInt64 = WorkStore.nextOrder()) throws {
        try remove(file(name, "bin", of: key), order: order)
    }

    // MARK: Files

    /// Whether anything is kept for the file `key`.
    package func hasWork(of key: WorkKey) -> Bool {
        !((try? FileManager.default.contentsOfDirectory(atPath: folder(of: key).path)) ?? []).isEmpty
    }

    /// Forgets the file `key`: everything kept for it goes, and a write still on its way for it is dropped.
    package func forget(_ key: WorkKey, order: UInt64 = WorkStore.nextOrder()) throws {
        let directory = folder(of: key)
        try written.withLock { written in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            for path in names.map({ directory.appending(path: $0).path }) + written.keys.filter({ $0.hasPrefix(directory.path + "/") }) {
                written[path] = max(written[path] ?? 0, order)
            }
            if !names.isEmpty { try FileManager.default.removeItem(at: directory) }
        }
    }

    /// Brings the store within its capacity: the files whose work was written longest ago go first, never one of `open`.
    package func prune(keeping open: Set<WorkKey> = []) {
        let manager = FileManager.default
        written.withLock { _ in
            let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
            var total = 0
            var records: [(url: URL, bytes: Int, last: Date)] = []
            for directory in (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
                var bytes = 0, last = Date.distantPast
                for file in (try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? [] {
                    guard let values = try? file.resourceValues(forKeys: Set(keys)) else { continue }
                    bytes += values.fileSize ?? 0
                    last = max(last, values.contentModificationDate ?? .distantPast)
                }
                total += bytes
                records.append((directory, bytes, last))
            }
            let kept = Set(open.map { folder(of: $0).lastPathComponent })
            for record in records.sorted(by: { $0.last < $1.last }) where total > capacity {
                guard !kept.contains(record.url.lastPathComponent), (try? manager.removeItem(at: record.url)) != nil else { continue }
                total -= record.bytes
            }
        }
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

    private func write(_ data: Data, to url: URL, order: UInt64) throws {
        try written.withLock { written in
            guard order > written[url.path] ?? 0 else { return }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            written[url.path] = order
        }
    }

    private func remove(_ url: URL, order: UInt64) throws {
        try written.withLock { written in
            guard order > written[url.path] ?? 0 else { return }
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            written[url.path] = order
        }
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
