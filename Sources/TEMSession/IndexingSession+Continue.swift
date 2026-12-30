//
//  IndexingSession+Continue.swift
//  Role: goes on with a run that ended early, from the first row it had not reached, and hands the room's choices over as one value for undo. A
//        pattern is indexed on its own, so a run stopped and continued has the numbers of one that was never stopped.
//

import Foundation
import TEMCore

/// What a person sets before a run: the patterns' processing with the Indexing room's phases, method and settings.
package nonisolated struct IndexingChoices: Equatable, Sendable {
    package var pipeline: PatternPipeline
    package var phases: [IndexingPhase]
    package var method: IndexingMethod
    package var hough: HoughIndexingSettings
    package var dictionary: DictionaryIndexingSettings
    package var masterPicks: [String: String]
    package var refines: Bool
    package var refine: IndexingRefineSettings
}

extension IndexingSession {
    package var choices: IndexingChoices {
        IndexingChoices(pipeline: patterns.pipeline, phases: phases, method: method, hough: settings, dictionary: dictionarySettings,
                        masterPicks: masterPicks, refines: refinesAfterIndexing, refine: refineSettings)
    }

    /// Sets the room to `choices`, each part as its own control would.
    package func take(_ choices: IndexingChoices) {
        patterns.setPipeline(choices.pipeline)
        if phases != choices.phases {
            phases = choices.phases
            phasesChanged()
        }
        masterPicks = choices.masterPicks
        editSettings { $0 = choices.hough }
        editDictionarySettings { $0 = choices.dictionary }
        editRefineSettings { $0 = choices.refine }
        setRefinesAfterIndexing(choices.refines)
        setMethod(choices.method)
    }

    /// The run of the method picked that Continue goes on with: it ended before the last row, and a run now would read the same patterns with the
    /// same settings.
    package var unfinishedRun: IndexingRun? {
        guard !isIndexing, let run = runs[method], run.endedEarly, run.result.rowsDone > 0, !run.result.isComplete, !isStale(of: method),
              case .success(let source) = source(), source.kind == run.source else { return nil }
        return run
    }

    package var canContinue: Bool { unfinishedRun != nil && canIndex }

    /// Goes on with `unfinishedRun`; without one it does nothing. The returned task ends as `index()`'s does.
    @discardableResult
    package func continueIndexing() -> Task<Void, Never> {
        guard canContinue, let old = unfinishedRun, let document = patterns.document, case .success(let source) = source() else { return Task {} }
        guard old.method == .dictionary else { return indexWithHough(document, source: source, after: old) }
        let indexed = indexWithDictionary(document, source: source, after: old)
        guard refinesAfterIndexing else { return indexed }
        return Task { [weak self] in
            await indexed.value
            await self?.runTask?.value
        }
    }

    /// Notes when the run about to start began, with the time the one it goes on from had worked.
    func began(after old: IndexingRun?) -> Date {
        let now = Date()
        runBegan = old.map { run in run.spent.map { now.addingTimeInterval(-$0) } } ?? now
        return runBegan ?? now
    }
}
