//
//  IndexingSavedWork.swift
//  Role: the Indexing room's part of the work kept with an EBSD scan (#1378): the phases, the method and every setting, the master
//        patterns in use (each a link by its contents, with the bookmark that opens it again), and the last run of each method with the
//        Dictionary run's refinement. A run is minutes of work, so it is kept whole: its points as bytes beside the record
//        (`IndexingResult.archived()`), named by the run's key. What follows from the run and the scan (the Hough libraries, the
//        dictionary's orientations, the refinement's means) is made again.
//
//  `IndexingSession.work` takes it, `archive(_:)` gives what makes a run's bytes, and `restore(_:from:)` brings the room back: the
//  settings at once, the runs once read, and last the master patterns, which Best match and Refine wait for. A master pattern not found
//  leaves its run on screen; its link stays in the record, as the disk it is on may only be away.
//
//  A run is dropped from the record only by a newer one of its method that has ended with a row, and a finished one only by another that
//  finished: until then the record names the run before it (`keptRun(of:)`), and closing says that the newer rows go (`unkeptRun`).
//

import CryptoKit
import FormatoEBSD
import Foundation
import TEMCore

/// The defaults are the room as a scan opens: a value equal to `IndexingSavedWork()` is no work. A field added later is optional.
package nonisolated struct IndexingSavedWork: Codable, Equatable, Sendable {
    /// A master pattern file: the path the runs' inputs and the picks name it by, and the way back to it.
    package struct Master: Codable, Equatable, Sendable {
        package var path: String
        package var link: LinkedFile
        package var bookmark: Data
        package init(path: String, link: LinkedFile, bookmark: Data) { self.path = path; self.link = link; self.bookmark = bookmark }
    }

    package struct Run: Codable, Equatable, Sendable {
        /// The run's key, and the name of its bytes.
        package var key: String
        package var inputs: IndexingInputs
        package var source: IndexingSource.Kind
        package var seconds: Double?
        package var wasStopped = false
        package var failure: String?
        package var unusable: [EBSDSavedWork.Place] = []
        /// A refinement's settings; nil for a run as indexed.
        package var refinement: IndexingRefineSettings?
        /// The detector it was made on (`EBSDDetectorGeometry.fingerprint`), and that one's mean projection centre.
        package var detector: String?
        package var projectionCenter: [Double]?

        package init(_ run: IndexingRun, detector: String?) {
            self.detector = run.otherDetector ?? detector
            projectionCenter = run.projectionCenter.map { [$0.x, $0.y, $0.z] }
            key = run.key; inputs = run.inputs; source = run.source; seconds = run.seconds; wasStopped = run.wasStopped
            failure = run.failure; unusable = run.unusable.map(EBSDSavedWork.Place.init); refinement = run.refinement?.settings
        }
    }

    /// Nil: the file's own.
    package var phases: [IndexingPhase]?
    package var hough = HoughIndexingSettings.roomDefault
    package var method = IndexingMethod.hough
    package var dictionary = DictionaryIndexingSettings.roomDefault
    package var masters: [Master] = []
    package var masterPicks: [String: String] = [:]
    package var layer = IndexingLayer.ipfZ
    package var refines = false
    package var refine = IndexingRefineSettings.roomDefault
    /// The last run of each method, in the order they ran.
    package var runs: [Run] = []
    /// The Dictionary run's refinement.
    package var refinement: Run?

    package init() {}

    /// The names of the runs' bytes.
    package var archives: [String] { (runs + [refinement].compactMap(\.self)).map(\.key) }
}

extension IndexingSession {
    /// The room's choices and ended runs as they are kept; nil while the room is as its scan opened. While restored runs are being
    /// read it names them still.
    package var work: IndexingSavedWork? {
        guard patterns.hasDataset else { return nil }
        var work = IndexingSavedWork()
        if phases != phasesAtOpen { work.phases = phases }
        work.hough = settings; work.method = method; work.dictionary = dictionarySettings; work.masterPicks = masterPicks
        work.layer = layer; work.refines = refinesAfterIndexing; work.refine = refineSettings
        let kept = IndexingMethod.allCases.compactMap(keptRun).filter { isKept($0.run) }.sorted { $0.run.id < $1.run.id }
        if !kept.isEmpty, detectorFingerprint == nil { detectorFingerprint = patterns.dataset?.detector.fingerprint }
        work.runs = kept.map { IndexingSavedWork.Run($0.run, detector: detectorFingerprint) }
        work.refinement = kept.compactMap(\.refinement).first { isKept($0) }.map { IndexingSavedWork.Run($0, detector: detectorFingerprint) }
        if let returning {
            // A finished run on its way back is not given up for one that ended before the end.
            let finished = finishedOnTheWay
            let own = Set(kept.map(\.run).filter { $0.result.isComplete || !finished.contains($0.method) }.map(\.method))
            work.runs = returning.runs.filter { !own.contains($0.inputs.method) } + work.runs.filter { own.contains($0.inputs.method) }
            if !own.contains(.dictionary) { work.refinement = returning.refinement }
        }
        var paths = Set(masterPicks.values).union(work.runs.flatMap { $0.inputs.masterIDs.compactMap(\.self) })
        if method == .dictionary { paths.formUnion(phasesOn.compactMap { master(for: $0)?.id }) }
        work.masters = paths.sorted().compactMap { masterLinks[$0] }
        return work == IndexingSavedWork() ? nil : work
    }

    /// The run of `method` to keep, with its refinement: the last that ended with a row, but never one that ended before the end of the scan
    /// in place of a finished one.
    private func keptRun(of method: IndexingMethod) -> (run: IndexingRun, refinement: IndexingRun?)? {
        func refinement(of run: IndexingRun) -> IndexingRun? {
            guard run.method == .dictionary else { return nil }
            let before = replacedRefinement?.refinement?.base == run.id ? replacedRefinement : nil
            if !isRefining, let held = refinedRun, held.refinement?.base == run.id, Self.takesPlace(held, of: before) { return held }
            return before
        }
        let isRunning = isIndexing && !isRefining && runningMethod == method, before = replacedRuns[method]
        if !isRunning, let run = runs[method], Self.takesPlace(run, of: before) { return (run, refinement(of: run)) }
        return before.map { ($0, refinement(of: $0)) }
    }

    private static func takesPlace(_ run: IndexingRun, of before: IndexingRun?) -> Bool {
        run.result.rowsDone > 0 && (run.result.isComplete || !(before?.result.isComplete ?? false))
    }

    /// The run going would not take the place of the one kept unless it reaches the end: closing now loses its rows.
    package var isBehindFinishedRun: Bool {
        guard isIndexing, let method = runningMethod else { return false }
        guard isRefining else { return (replacedRuns[method]?.result.isComplete ?? false) || finishedOnTheWay.contains(method) }
        let kept = keptRun(of: .dictionary)
        return kept?.run.id != refinedRun?.refinement?.base || (kept?.refinement?.result.isComplete ?? false)
    }

    /// The methods with a finished run on its way back from the record.
    private var finishedOnTheWay: Set<IndexingMethod> {
        Set((returning?.runs ?? []).filter { !$0.wasStopped && $0.failure == nil }.map(\.inputs.method))
    }

    /// The newer run of `method`, or refinement of its run, whose rows the kept work leaves out for a finished one.
    private func leftOutRun(of method: IndexingMethod) -> IndexingRun? {
        if isIndexing, runningMethod == method {
            guard isBehindFinishedRun, let run = isRefining ? refinedRun : runs[method], run.result.rowsDone > 0 else { return nil }
            return run
        }
        let kept = keptRun(of: method)
        if let run = runs[method], run.result.rowsDone > 0 {
            if !run.result.isComplete, finishedOnTheWay.contains(method) { return run }
            if let kept, kept.run.id != run.id { return run }
        }
        // A refinement is kept only with its run.
        guard method == .dictionary, let kept, isKept(kept.run), let before = kept.refinement,
              let held = heldRefinement, held.result.rowsDone > 0 else { return nil }
        return held.id == before.id ? nil : held
    }

    private func name(of run: IndexingRun) -> String { run.refinement == nil ? run.method.title + " run" : "refinement" }

    private func leftOutWords(_ run: IndexingRun) -> String {
        "The last \(name(of: run)) did not reach the end of the scan: the finished one before it is kept with the file instead."
    }

    private func isKept(_ run: IndexingRun) -> Bool { (run.keptBytes ?? 0) <= largestKeptRun }

    /// Why closing the scan would lose a run on it, a sentence for each; nil when it would not.
    package var unkeptRun: String? { whyUnkept(IndexingMethod.allCases) }

    /// The same without the rows of the run going: what the question about it adds. The run a refinement going refines counts.
    package var unkeptBesideRunning: String? { whyUnkept(IndexingMethod.allCases.filter { $0 != runningMethod }) }

    /// The refinement going goes with the run it refines: that one is too large to keep, so neither the rows so far nor a refinement before
    /// them are kept.
    package var isRefiningUnkeptRun: Bool { isIndexing && isRefining && !(keptRun(of: .dictionary).map { isKept($0.run) } ?? false) }

    private func whyUnkept(_ methods: [IndexingMethod]) -> String? {
        let ended = IndexingMethod.allCases.compactMap(keptRun).flatMap { [$0.run, $0.refinement].compactMap(\.self) }
        let sentences = ended.filter { !isKept($0) }.map(tooLargeWords) + methods.compactMap(leftOutRun).map(leftOutWords)
        return sentences.isEmpty ? nil : sentences.joined(separator: " ")
    }

    private func tooLargeWords(_ run: IndexingRun) -> String {
        "The \(name(of: run)) is too large to keep with the file (\((run.keptBytes ?? 0) / 1_000_000) MB)."
    }

    /// `method` is about to run again: its last ended run stays in the kept work until the new one has ended with a row. Its plans go. One
    /// too large to keep is not held beside the new run.
    func setAside(_ method: IndexingMethod) {
        guard var run = runs[method], isKept(run), Self.takesPlace(run, of: replacedRuns[method]) else { return }
        if method == .dictionary { setAsideRefinement() }
        run.houghPlan = nil; run.dictionaryPlans = []
        replacedRuns[method] = run
    }

    func setAsideRefinement() {
        // Of the run kept only: a finished run's refinement is not given up for one of a run that is not kept.
        guard var refined = heldRefinement, isKept(refined), keptRun(of: .dictionary)?.refinement?.id == refined.id else { return }
        refined.dictionaryPlans = []
        replacedRefinement = refined
    }

    /// The run in flight has ended: with a row it takes the place of the one before it in the kept work, unless only that one was finished.
    func keepEndedRun(ofRefinement refined: Bool, method: IndexingMethod?) {
        if refined {
            guard let run = refinedRun, run.result.rowsDone > 0 else { return }
            refinedRun?.keptBytes = run.result.archivedBytes
            if keptRun(of: .dictionary)?.refinement?.id == run.id { replacedRefinement = nil }
        } else if let method, let run = runs[method], run.result.rowsDone > 0 {
            runs[method]?.keptBytes = run.result.archivedBytes
            if keptRun(of: method)?.run.id == run.id {
                replacedRuns[method] = nil
                if method == .dictionary { replacedRefinement = nil }
            }
        }
        if let method = refined ? .dictionary : method, let run = leftOutRun(of: method) { onEvent?(leftOutWords(run)) }
        if let ended = refined ? refinedRun : method.flatMap({ runs[$0] }), !isKept(ended) {
            onEvent?(tooLargeWords(ended) + " Export its map to keep it")
        }
    }

    /// What makes the bytes of the run `key`, off the main actor; nil when the room no longer holds it.
    package func archive(_ key: String) -> WorkBlobMaker? {
        let held = Array(runs.values) + Array(replacedRuns.values) + [refinedRun, replacedRefinement].compactMap(\.self)
        guard let run = held.first(where: { $0.key == key }) else { return nil }
        let result = run.result
        return { try result.archived() }
    }

    /// Sets the room, just bound to the scan `saved` was kept for, to that work; `archives` gives a run's bytes by its key and is
    /// read off the main actor. The settings stand when this returns; the returned task ends when the runs are on screen and the master
    /// patterns found are open. With `runsOnly` the room keeps its own choices and takes the runs of the methods it has none of: the person
    /// was faster than the disk.
    @discardableResult
    package func restore(_ saved: IndexingSavedWork, runsOnly: Bool = false,
                         from archives: @escaping @Sendable (String) -> Data?) -> Task<Void, Never> {
        guard let dataset = patterns.dataset else { return Task {} }
        var saved = saved
        if runsOnly {
            let used = Set(saved.runs.flatMap { $0.inputs.masterIDs.compactMap(\.self) })
            saved.masters.removeAll { !used.contains($0.path) }
        } else {
            setChoices(saved)
        }
        for master in saved.masters where masterLinks[master.path] == nil { masterLinks[master.path] = master }
        guard !saved.runs.isEmpty || !saved.masters.isEmpty else { return Task {} }
        returning = saved
        let scan = generation
        restoredRuns -= saved.archives.count
        let first = restoredRuns
        return Task { [weak self, saved] in
            let back = await Self.read(saved, of: dataset, from: archives, numbered: first)
            guard let self, scan == generation else { return }
            land(back)
            for url in back.masters { await openMasterPattern(url: url, quietly: true).value }
            guard scan == generation else { return }
            for name in back.missing { onEvent?("The master pattern \(name) was not found: open it again for Best match and Refine") }
            await rebuildDictionaryPlans()
        }
    }

    private func setChoices(_ saved: IndexingSavedWork) {
        if let kept = saved.phases { phases = kept }
        settings = saved.hough; method = saved.method; dictionarySettings = saved.dictionary; masterPicks = saved.masterPicks
        layer = saved.layer; refinesAfterIndexing = saved.refines; refineSettings = saved.refine
        phasesChanged()
    }

    /// A record read back: runs without their dictionaries, which wait for the master patterns.
    nonisolated struct Returned: Sendable {
        var runs: [IndexingRun] = []
        var refinement: IndexingRun?
        /// What could not be read, in words.
        var lost: [String] = []
        /// The master patterns found, and the names of those not found.
        var masters: [URL] = []
        var missing: [String] = []
        /// The links that changed as they were followed, by the record's path: a file moved, or its bookmark renewed.
        var moved: [String: IndexingSavedWork.Master] = [:]
    }

    @concurrent
    nonisolated private static func read(_ saved: IndexingSavedWork, of dataset: EBSDDataset,
                                         from archives: @Sendable (String) -> Data?, numbered first: Int) async -> Returned {
        var back = Returned()
        let detector = dataset.detector.fingerprint
        for master in saved.masters {
            let found = await LinkedFiles.resolve(master.link, bookmark: master.bookmark, within: LinkedFiles.resolveSeconds)
            guard case .connected(let url) = found.state else {
                back.missing.append(master.link.name)
                continue
            }
            back.masters.append(url)
            let path = url.standardizedFileURL.path
            if path != master.path || found.renewedBookmark != nil {
                back.moved[master.path] = IndexingSavedWork.Master(path: path, link: master.link, bookmark: found.renewedBookmark ?? master.bookmark)
            }
        }
        for (k, run) in saved.runs.enumerated() {
            guard let data = archives(run.key), let result = IndexingResult(archive: data, rows: dataset.scanRows, columns: dataset.scanColumns),
                  result.method == run.inputs.method else {
                back.lost.append("\(run.inputs.method.title) indexing")
                continue
            }
            back.runs.append(IndexingRun(run, id: first + k, result: result, dataset: dataset, detector: detector, moved: back.moved))
            back.runs[back.runs.count - 1].keptBytes = data.count
        }
        if let run = saved.refinement, let base = back.runs.first(where: { $0.method == .dictionary }), let settings = run.refinement {
            if let data = archives(run.key),
               let result = IndexingResult(archive: data, rows: dataset.scanRows, columns: dataset.scanColumns, base: base.result) {
                var refined = IndexingRun(run, id: first + saved.runs.count, result: result, dataset: dataset, detector: detector, moved: back.moved)
                refined.keptBytes = data.count
                var record = IndexingRefinementRecord(base: base.id, settings: settings)
                record.scores.add(base: base.result, refined: result, rows: 0..<result.rowsDone)
                record.projectionCentre = IndexingRefinement.meanAndDeviation(result.refinedProjectionCenters)
                refined.refinement = record
                back.refinement = refined
            } else {
                back.lost.append("refinement")
            }
        }
        return back
    }

    /// The runs read come on screen, each unless its method has run again meanwhile; one whose method is running waits behind that run.
    private func land(_ back: Returned) {
        returning = nil
        for (path, link) in back.moved {
            masterLinks[link.path] = link
            for (phase, pick) in masterPicks where pick == path { masterPicks[phase] = link.path }
        }
        for run in back.runs {
            if runs[run.method] == nil {
                runs[run.method] = run
                if run.method == .dictionary { refinedRun = back.refinement }
            } else if keptRun(of: run.method).map({ run.result.isComplete && !$0.run.result.isComplete }) ?? true {
                replacedRuns[run.method] = run
                if run.method == .dictionary { replacedRefinement = back.refinement }
            }
        }
        for what in back.lost { onEvent?("The \(what) kept with this scan could not be read: Index again") }
        if !isIndexing { shownResultChanged() }
    }

    /// The dictionaries of a restored Dictionary run, once every master pattern it took is open: what Best match, Refine and the method
    /// record read. Nothing for a run that has them.
    func rebuildDictionaryPlans() async {
        guard let dataset = patterns.dataset, let run = runs[.dictionary], run.dictionaryPlans.isEmpty, run.otherDetector == nil,
              runningMethod != .dictionary else { return }
        let inputs = run.inputs, id = run.id
        var masters: [String: IndexingMasterPattern] = [:], rotations: [[SIMD4<Double>]] = []
        for (phase, path) in zip(inputs.phases, inputs.masterIDs) {
            guard let master = masterPatterns.first(where: { $0.id == path }),
                  let sample = await orientations(for: phase, resolution: inputs.dictionary.resolution) else { return }
            masters[phase.id] = master
            rotations.append(sample)
        }
        let source = IndexingSource(releasedOf: dataset, kind: run.source, pipeline: inputs.pipeline)
        let plans = await offMainActor { [masters, rotations] in
            try? DictionaryIndexingPlan.plans(source: source, phases: inputs.phases, masters: masters, settings: inputs.dictionary,
                                              fileDetector: dataset.detector, beamEnergy: dataset.sem.beamEnergyKeV, rotations: rotations)
        }
        guard let plans, runs[.dictionary]?.id == id else { return }
        runs[.dictionary]?.dictionaryPlans = plans
        if heldRefinement != nil { refinedRun?.dictionaryPlans = plans }
        showBestMatch()
    }
}

nonisolated extension IndexingRun {
    /// A run kept in an earlier session, with its Hough libraries built again; not those of another detector than the scan's now.
    fileprivate init(_ saved: IndexingSavedWork.Run, id: Int, result: IndexingResult, dataset: EBSDDataset, detector: String,
                     moved: [String: IndexingSavedWork.Master]) {
        let centre = saved.projectionCenter.flatMap { $0.count == 3 ? SIMD3($0[0], $0[1], $0[2]) : nil }
        var inputs = saved.inputs
        inputs.masterIDs = inputs.masterIDs.map { id in id.map { moved[$0]?.path ?? $0 } }
        self.init(id: id, key: saved.key, result: result, inputs: inputs, source: saved.source,
                  projectionCenter: centre)
        if let made = saved.detector, made != detector { otherDetector = made }
        seconds = saved.seconds; wasStopped = saved.wasStopped; failure = saved.failure; unusable = saved.unusable.map(\.position)
        guard inputs.method == .hough, otherDetector == nil else { return }
        let source = IndexingSource(releasedOf: dataset, kind: saved.source, pipeline: inputs.pipeline)
        // Without its libraries the run keeps its map; the bands' families and the .ang wait for the next Index.
        houghPlan = try? IndexingPlan(probe: IndexingProbe(source: source, settings: inputs.settings), phases: inputs.phases,
                                      settings: inputs.settings, detector: dataset.detector)
    }
}

nonisolated extension EBSDDetectorGeometry {
    /// Tells two detectors apart: every angle, size and projection centre an orientation depends on, bit for bit.
    package var fingerprint: String {
        var hasher = SHA256()
        for value in [Double(rows), Double(columns), pixelSize, Double(binning), tilt, azimuthal, twist, sampleTilt] {
            withUnsafeBytes(of: value.bitPattern.littleEndian) { hasher.update(bufferPointer: $0) }
        }
        projectionCenters.withUnsafeBytes { hasher.update(bufferPointer: $0) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
