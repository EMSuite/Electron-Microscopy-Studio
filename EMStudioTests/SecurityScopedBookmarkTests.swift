//
//  SecurityScopedBookmarkTests.swift
//  Pins `SecurityScopedBookmark.make`, the one bookmark maker behind the open-files list, the session save and the
//  session restore: read-write first, read-only when the sandbox refuses read-write, the error when it refuses both.
//  Each test names the change to the production code that turns it red.
//

import XCTest
import Foundation
import TEMSession

nonisolated final class SecurityScopedBookmarkTests: XCTestCase {
    #if os(macOS)
    /// A file the sandbox lets the app read but not write (a pick on a read-only volume, a read-only grant) refuses a
    /// read-write security-scoped bookmark with NSCocoaErrorDomain 256; the maker then keeps a read-only one, so the file
    /// can be reopened. Red under: dropping the read-only fallback (the refusal is thrown).
    func testBookmarkFallsBackToReadOnlyScopeWhenReadWriteIsRefused() throws {
        let url = URL(fileURLWithPath: "/Volumes/ReadOnly/scan.dm4")
        var asked: [URL.BookmarkCreationOptions] = []
        let data = try SecurityScopedBookmark.make(for: url) { _, options in
            asked.append(options)
            guard options.contains(.securityScopeAllowOnlyReadAccess) else {
                throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError)
            }
            return Data([7])
        }
        XCTAssertEqual(data, Data([7]))
        XCTAssertEqual(asked, [[.withSecurityScope], [.withSecurityScope, .securityScopeAllowOnlyReadAccess]])
    }

    /// A writable file keeps its read-write grant: the read-only option is never asked for. Red under: asking for
    /// read-only first.
    func testBookmarkStaysReadWriteWhenAllowed() throws {
        var asked: [URL.BookmarkCreationOptions] = []
        let data = try SecurityScopedBookmark.make(for: URL(fileURLWithPath: "/tmp/a.dm4")) { _, options in
            asked.append(options); return Data([1])
        }
        XCTAssertEqual(data, Data([1]))
        XCTAssertEqual(asked, [[.withSecurityScope]])
    }
    #endif

    /// Made and resolved by the system: the bookmark follows its file when it is renamed. Red under: resolving by the stored path.
    func testABookmarkFollowsItsFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bookmark-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("scan.dm4")
        try Data([1, 2, 3]).write(to: file)
        #if os(macOS)
        guard let bookmark = try? SecurityScopedBookmark.make(for: file) else {
            throw XCTSkip("this host cannot make a security-scoped bookmark")
        }
        #else
        let bookmark = try SecurityScopedBookmark.make(for: file)
        #endif
        let renamed = folder.appendingPathComponent("renamed.dm4")
        try FileManager.default.moveItem(at: file, to: renamed)
        let found = try SecurityScopedBookmark.resolve(bookmark).url
        XCTAssertEqual(found.lastPathComponent, "renamed.dm4")
        XCTAssertEqual(try Data(contentsOf: found), Data([1, 2, 3]))
    }

    /// Both refused (no access at all): the error still reaches the caller, whose `try?` keeps the item without a
    /// bookmark. The iPad has one kind of bookmark, so it is asked for once. Red under: swallowing the second error and
    /// returning empty data; a second try on iPad.
    func testBookmarkThrowsWhenNeitherScopeIsGranted() {
        var asked: [URL.BookmarkCreationOptions] = []
        XCTAssertThrowsError(try SecurityScopedBookmark.make(for: URL(fileURLWithPath: "/x.dm4")) { _, options in
            asked.append(options)
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError)
        })
        #if os(macOS)
        XCTAssertEqual(asked, [[.withSecurityScope], [.withSecurityScope, .securityScopeAllowOnlyReadAccess]])
        #else
        XCTAssertEqual(asked, [[]])
        #endif
    }
}
