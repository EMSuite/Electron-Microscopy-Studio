//
//  UnusablePatterns.swift
//  Role: the scan positions whose pattern no processing stage could take (a flat one cannot be rescaled), collected while a run reads
//        the scan row by row, a row's patterns on every core: the run indexes the rest and names these when it ends (#1258).
//

import Synchronization

package nonisolated final class UnusablePatterns: Sendable {
    private let found = Mutex<Set<EBSDPosition>>([])

    package init() {}

    package func add(_ position: EBSDPosition) {
        found.withLock { _ = $0.insert(position) }
    }

    /// Every position, once, in scan order.
    package var positions: [EBSDPosition] {
        found.withLock { $0 }.sorted { ($0.row, $0.column) < ($1.row, $1.column) }
    }
}
