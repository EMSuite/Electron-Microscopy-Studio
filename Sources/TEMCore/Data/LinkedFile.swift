//
//  LinkedFile.swift
//  Role: how a document names a file outside it (#824, plan row X8; the suite's files-exports design, "The sandbox rule for
//        documents that point at other files", rule 1): by its name, its size and a fingerprint, never by a path. A path does not
//        travel to another Mac, tells a reader the user's folders, and is not what decides whether a file is the same one: its
//        contents are. The permission to read the file is the app's own bookmark, kept outside the document under the link's id
//        (`LinkedFileGrants` in the app); this type holds nothing the sandbox needs.
//
//        The fingerprint is the SHA-256 of the size (8 bytes, little-endian), the first MiB and the last MiB of the file (the whole
//        file once when it is no larger than one MiB): a gigabyte scan is told apart from another in two reads, not a pass over the
//        file. Two files that share their size, their first and their last MiB are taken for the same file; the design accepts that.
//        A file that is a folder on disk (HyperSpy's `.zspy`, `FileRouting.isFolderFile`) is taken as its files one after another, by path,
//        and the fingerprint covers their names and sizes too. A Ripple `.rpl` is a header of a few lines, the same bytes for every map of one
//        size, so its fingerprint is that of the header and its `.raw` together.
//

import CryptoKit
import Foundation

package nonisolated struct LinkedFile: Codable, Equatable, Hashable, Sendable {
    /// The link's own id: the key of the app's bookmark for it. A new id for each file linked.
    package var id: String
    /// The file's name, never its folders, under Unicode NFC.
    package var name: String
    /// The file's size in bytes.
    package var byteCount: Int
    /// 64 lowercase hexadecimal digits (`fingerprint(ofFileAt:)`).
    package var fingerprint: String

    package init(id: String = UUID().uuidString, name: String, byteCount: Int, fingerprint: String) {
        self.id = id
        self.name = name.precomposedStringWithCanonicalMapping
        self.byteCount = byteCount
        self.fingerprint = fingerprint
    }

    /// The link to the file at `url`, read for its fingerprint (two reads of at most one MiB). Throws when the file cannot be read.
    package init(describing url: URL, id: String = UUID().uuidString) throws {
        let print = try Self.fingerprint(ofFileAt: url)
        self.init(id: id, name: url.lastPathComponent, byteCount: print.byteCount, fingerprint: print.fingerprint)
    }

    /// The bytes read from each end of the file.
    package static let edgeBytes = 1 << 20

    /// The fingerprint of the file at `url` and its size: the SHA-256 of the size, the first MiB and the last MiB.
    package static func fingerprint(ofFileAt url: URL) throws -> (fingerprint: String, byteCount: Int) {
        if FileRouting.isFolderFile(url) { return try fingerprint(ofFolderAt: url) }
        if RippleOpening.isRipple(path: url.path) {
            let header = try Data(contentsOf: url), counts = try fingerprint(ofFileAt: RippleOpening.rawFile(of: url))
            let both = SHA256.hash(data: header + Data(counts.fingerprint.utf8))
            return (both.map { String(format: "%02x", $0) }.joined(), header.count + counts.byteCount)
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let size = Int(try handle.seekToEnd())
        var hasher = SHA256()
        withUnsafeBytes(of: UInt64(size).littleEndian) { hasher.update(bufferPointer: $0) }
        try handle.seek(toOffset: 0)
        if let head = try handle.read(upToCount: edgeBytes) { hasher.update(data: head) }
        if size > edgeBytes {
            try handle.seek(toOffset: UInt64(size - edgeBytes))
            if let tail = try handle.read(upToCount: edgeBytes) { hasher.update(data: tail) }
        }
        return (hasher.finalize().map { String(format: "%02x", $0) }.joined(), size)
    }

    /// The same of a file that is a folder: the size of all its files, each one's path and size, and the first and the last MiB of them
    /// one after another.
    private static func fingerprint(ofFolderAt folder: URL) throws -> (fingerprint: String, byteCount: Int) {
        let files = try files(inFolder: folder), size = files.reduce(0) { $0 + $1.size }
        var hasher = SHA256()
        withUnsafeBytes(of: UInt64(size).littleEndian) { hasher.update(bufferPointer: $0) }
        for file in files { hasher.update(data: Data("\(file.path)\n\(file.size)\n".utf8)) }
        // At most one MiB from the front, then from the back.
        for (order, fromTheEnd) in [(files, false), (files.reversed(), true)] where !fromTheEnd || size > edgeBytes {
            var left = edgeBytes
            for file in order where left > 0 && file.size > 0 {
                let handle = try FileHandle(forReadingFrom: folder.appendingPathComponent(file.path))
                defer { try? handle.close() }
                let count = min(left, file.size)
                if fromTheEnd { try handle.seek(toOffset: UInt64(file.size - count)) }
                if let bytes = try handle.read(upToCount: count) { hasher.update(data: bytes) }
                left -= count
            }
        }
        return (hasher.finalize().map { String(format: "%02x", $0) }.joined(), size)
    }

    /// The files of a folder and its subfolders by path, each with its size, a link to a file as that file. What the Finder leaves in a
    /// folder (`.DS_Store`) does not count.
    private static func files(inFolder folder: URL) throws -> [(path: String, size: Int)] {
        let manager = FileManager.default
        return try manager.subpathsOfDirectory(atPath: folder.resolvingSymlinksInPath().path).sorted().compactMap { path in
            let name = (path as NSString).lastPathComponent
            let item = folder.appendingPathComponent(path)
            var attributes = try manager.attributesOfItem(atPath: item.path)
            if attributes[.type] as? FileAttributeType == .typeSymbolicLink {
                attributes = (try? manager.attributesOfItem(atPath: item.resolvingSymlinksInPath().path)) ?? attributes
            }
            guard attributes[.type] as? FileAttributeType == .typeRegular, name != ".DS_Store", !name.hasPrefix("._") else { return nil }
            return (path, (attributes[.size] as? NSNumber)?.intValue ?? 0)
        }
    }

    /// The size of the file at `url` in bytes, of a file that is a folder all its files together; nil when it cannot be looked at.
    package static func byteCount(ofFileAt url: URL) -> Int? {
        if FileRouting.isFolderFile(url) { return (try? files(inFolder: url))?.reduce(0) { $0 + $1.size } }
        if RippleOpening.isRipple(path: url.path) {
            let sizes = [url, RippleOpening.rawFile(of: url)].map { (try? FileManager.default.attributesOfItem(atPath: $0.path))?[.size] as? Int }
            return sizes.contains(nil) ? nil : sizes.compactMap { $0 }.reduce(0, +)
        }
        return (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int
    }

    /// The most entries of a `.zspy` folder a stamp looks at, so that a store of very many blocks does not hold an open for long.
    private static let stampLimit = 20_000

    /// The size and the date of the file at `url` in one string, another once the file was changed; nil when it cannot be looked at. Of a
    /// `.zspy` folder the newest date of what is in it (a block written anew does not date the store), of the first `stampLimit` entries;
    /// of a Ripple `.rpl` its `.raw` as well, and the energy scale it opens on (`RippleOpening.scaleInUse`), or a room would keep the map on the old one.
    package static func stamp(ofFileAt url: URL) -> String? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path), let size = attributes[.size] as? Int,
              var modified = attributes[.modificationDate] as? Date else { return nil }
        if FileRouting.isFolderFile(url), let walk = FileManager.default.enumerator(at: url.resolvingSymlinksInPath(),
                                                                                    includingPropertiesForKeys: [.contentModificationDateKey]) {
            var visited = 0
            for case let item as URL in walk {
                visited += 1
                guard visited <= stampLimit else { break }
                modified = max(modified, (try? item.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? modified)
            }
        }
        if RippleOpening.isRipple(path: url.path), let counts = stamp(ofFileAt: RippleOpening.rawFile(of: url)) {
            return "\(size):\(modified.timeIntervalSinceReferenceDate)+\(counts)" + (RippleOpening.scaleInUse(url).map { "+\($0)" } ?? "")
        }
        return "\(size):\(modified.timeIntervalSinceReferenceDate)"
    }

    /// Whether a file read as `print` is this one: the same size and fingerprint.
    package func matches(_ print: (fingerprint: String, byteCount: Int)) -> Bool {
        print.byteCount == byteCount && print.fingerprint == fingerprint
    }

    /// "frame_012.dm4 is not connected." The design's header line (F4) for a link whose file is not there.
    package var notConnectedLine: String { "\(name) is not connected." }
    /// The line for a file on a volume that is not mounted (a server).
    package var serverLine: String { "\(name) is on a server that is not connected." }
    /// The line for a file picked or found that is not this one.
    package func differentLine(found: String) -> String {
        "\(found) is not \(name): its contents differ. Link it anyway only if it is the same data."
    }
}
