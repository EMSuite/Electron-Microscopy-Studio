//
//  PatternsWork.swift
//  Role: the work kept with an EBSD scan (#1378), one record for the two rooms that share it: the Patterns room's part, the Indexing
//        room's, and the point picked, which alone is no work. The indexing runs' points are kept beside it as bytes (`blobs`).
//

import Foundation
import TEMCore

package nonisolated struct PatternsWork: FileWork {
    package static let schema = 1

    package var patterns: EBSDSavedWork?
    package var indexing: IndexingSavedWork?
    package var position: EBSDSavedWork.Place

    package init(patterns: EBSDSavedWork?, indexing: IndexingSavedWork?, position: EBSDSavedWork.Place) {
        self.patterns = patterns; self.indexing = indexing; self.position = position
    }

    package var blobs: [String] { indexing?.archives ?? [] }

    /// The two rooms' work now; nil while both are as the scan opened.
    @MainActor package init?(_ patterns: EBSDSession, _ indexing: IndexingSession) {
        let own = patterns.work, runs = indexing.work
        guard own != nil || runs != nil else { return nil }
        self.init(patterns: own, indexing: runs, position: EBSDSavedWork.Place(patterns.pinned))
    }

    /// Sets both rooms to this work, `archives` giving the runs' bytes. The choices stand when this returns; the task ends when the runs are
    /// on screen and the scan is processed again where that is quick. With an indexing run already going only the kept runs come back.
    @MainActor package func restore(to patterns: EBSDSession, _ indexing: IndexingSession,
                                    from archives: @escaping @Sendable (String) -> Data?) -> Task<Void, Never>? {
        guard !indexing.isIndexing else { return restoreRuns(to: indexing, from: archives) }
        patterns.pin(position.position)
        // The processing first: the runs are current while it is theirs.
        let processed = self.patterns.map { patterns.restore($0) }
        let indexed = self.indexing.map { indexing.restore($0, from: archives) }
        return Task {
            await indexed?.value
            await processed?.value
        }
    }

    /// The runs of the methods the room has none of, for a scan the person worked on before its record was read.
    @MainActor package func restoreRuns(to indexing: IndexingSession, from archives: @escaping @Sendable (String) -> Data?) -> Task<Void, Never>? {
        self.indexing.map { indexing.restore($0, runsOnly: true, from: archives) }
    }
}
