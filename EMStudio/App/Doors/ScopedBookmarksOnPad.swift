//
//  ScopedBookmarksOnPad.swift
//  Role: the Mac's security-scoped bookmark options under their own names on iPad, where every bookmark of a picked file carries its grant
//        and there is no option to ask for: both are empty. As `SecurityScopedBookmark` (TEMSession) does it. The Mac app compiles nothing
//        of this file.
//

#if !os(macOS)
import Foundation

nonisolated extension URL.BookmarkCreationOptions {
    static var withSecurityScope: Self { [] }
    static var securityScopeAllowOnlyReadAccess: Self { [] }
}

nonisolated extension URL.BookmarkResolutionOptions {
    /// The caller starts and stops the scope, as on the Mac.
    static var withSecurityScope: Self { .withoutImplicitStartAccessing }
}
#endif
