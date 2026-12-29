//
//  OpeningFile.swift
//  Role: the file a room is reading and since when, so the pane can say "Opening scan.h5oina" and how long it has taken. The readers count
//        nothing while they read, so there is no share to show.
//

import Foundation

package nonisolated struct OpeningFile: Equatable, Sendable {
    package let name: String
    package let since: Date

    package init(_ url: URL, since: Date = .now) {
        name = url.lastPathComponent
        self.since = since
    }
}
