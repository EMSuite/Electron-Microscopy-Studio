//
//  SecurityScopedBookmark.swift
//  Makes and resolves the security-scoped bookmarks of linked files and session files. Mac: read-write when the sandbox grants it, read-only
//  otherwise. iPad: a plain bookmark, which carries the grant when it is made while the file's scope is held.
//

import Foundation

package nonisolated enum SecurityScopedBookmark {
    /// A read-write security-scoped bookmark, or a read-only one when the sandbox grants only read access. In the
    /// sandbox a read-write bookmark fails (NSCocoaErrorDomain 256, "couldn't be opened") whenever the process may read
    /// the file but not write it: a file the user picked on a read-only volume (a disk image, a read-only share) or
    /// under a read-only grant. Without the fallback such a file got no bookmark and could not be reopened later
    /// (mac4DSTEM #132 measured the same refusal and the same fix). The read-write attempt stays first, so a writable
    /// file keeps a writable grant. The iPad has one kind of bookmark, so nothing is tried twice there.
    /// `make` is the system's, injected so a test can stand for the sandbox's refusal.
    package static func make(
        for url: URL,
        make: (URL, URL.BookmarkCreationOptions) throws -> Data = { url, options in
            try url.bookmarkData(options: options, includingResourceValuesForKeys: nil, relativeTo: nil)
        }
    ) throws -> Data {
        #if os(macOS)
        do {
            return try make(url, [.withSecurityScope])
        } catch {
            return try make(url, [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
        }
        #else
        return try make(url, [])
        #endif
    }

    /// The file a bookmark names and whether the bookmark is stale, found without interface and without mounting a volume, unless
    /// `mayAsk`: a file the person is waiting for may mount its volume. The scope is the caller's to start and stop, on both systems.
    package static func resolve(_ data: Data, mayAsk: Bool = false) throws -> (url: URL, isStale: Bool) {
        #if os(macOS)
        let scope: URL.BookmarkResolutionOptions = .withSecurityScope
        #else
        let scope: URL.BookmarkResolutionOptions = .withoutImplicitStartAccessing
        #endif
        let options = mayAsk ? scope : scope.union([.withoutUI, .withoutMounting])
        var stale = false
        let url = try URL(resolvingBookmarkData: data, options: options, relativeTo: nil, bookmarkDataIsStale: &stale)
        return (url, stale)
    }
}
