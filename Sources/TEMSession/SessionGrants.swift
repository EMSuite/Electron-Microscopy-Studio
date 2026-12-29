//
//  SessionGrants.swift
//  Role: the sandbox grant for a session file. Opening an image grants that file only, so the sidecar beside it is
//        reachable through a security-scoped bookmark made when the user chose it in the save panel (or Choose Session
//        File…), kept in UserDefaults by the image's path — mac4DSTEM's way. `@AppStorage` does nothing in an
//        `@Observable`, so the defaults are read directly. A grant is a fact about the process and the file system, not
//        about any open file, so it lives here and not on `AppState`.
//
//        The scope is never held for a file's life: `outcome` holds it for one read.
//

import Foundation
import TEMCore

package nonisolated enum SessionGrants {
    private static let keyPrefix = "session.grant."

    /// The key for the grant of `source`'s sidecar: the image's path as the open resolved it.
    package static func key(forSource source: URL) -> String {
        keyPrefix + source.standardizedFileURL.path
    }

    package static func bookmark(forSource source: URL, defaults: UserDefaults = .standard) -> Data? {
        defaults.data(forKey: key(forSource: source))
    }

    /// Stores `bookmark`, or drops the grant when nil.
    package static func store(_ bookmark: Data?, forSource source: URL, defaults: UserDefaults = .standard) {
        if let bookmark { defaults.set(bookmark, forKey: key(forSource: source)) }
        else { drop(forSource: source, defaults: defaults) }
    }

    package static func drop(forSource source: URL, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key(forSource: source))
    }

    /// Stores `bookmark` for `item`'s file (or drops the grant when nil) and says so on the item, whose `hasGrant` the
    /// Save titles observe (the defaults are not observed).
    @MainActor package static func store(_ bookmark: Data?, for item: OpenItem, defaults: UserDefaults = .standard) {
        store(bookmark, forSource: item.sessionSource, defaults: defaults)
        item.hasGrant = bookmark != nil
    }

    @MainActor package static func drop(for item: OpenItem, defaults: UserDefaults = .standard) {
        drop(forSource: item.sessionSource, defaults: defaults)
        item.hasGrant = false
    }

    /// The Save command's title: with an ellipsis while a save will ask where (no grant stored, or no file selected).
    @MainActor package static func saveTitle(for item: OpenItem?) -> String {
        item?.hasGrant == true ? "Save to Session" : "Save to Session…"
    }

    /// The two texts of the session file of `source`, whatever picture they are of; nil when it cannot be read.
    static func contents(source: URL, defaults: UserDefaults = .standard) -> SessionSidecarFile.Contents? {
        let granted = bookmark(forSource: source, defaults: defaults).flatMap { SessionSaving.grantedURL($0, source: source) }
        let scoped = granted?.startAccessingSecurityScopedResource() ?? false
        defer { if scoped { granted?.stopAccessingSecurityScopedResource() } }
        guard let url = granted ?? (try? SessionSidecarFile.sidecarURL(forSource: source)) else { return nil }
        return try? SessionSidecarFile.read(url: url)
    }

    /// What the sidecar beside `source` made of its first read, off the main actor: through the stored grant when there is
    /// one (its scope held for the read), else the derived name beside the image. A grant that no longer resolves is
    /// no grant, and the derived name is tried (the sandbox then says `needsAccess`).
    package static func outcome(source: URL, opened: SessionSourceIdentity, image: CalibratedImage,
                        defaults: UserDefaults = .standard) -> SidecarOutcome {
        var granted: URL?
        if let data = bookmark(forSource: source, defaults: defaults) {
            granted = SessionSaving.grantedURL(data, source: source)
            if granted == nil { drop(forSource: source, defaults: defaults) }   // moved, renamed, trashed or gone: no grant
        }
        let scoped = granted?.startAccessingSecurityScopedResource() ?? false
        defer { if scoped { granted?.stopAccessingSecurityScopedResource() } }
        return SessionOpening.outcome(source: source, sidecar: granted, opened: opened, image: image)
    }
}
