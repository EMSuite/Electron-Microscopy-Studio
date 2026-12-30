//
//  PadScanResults.swift
//  Role: what the bottom line and the tray of the EBSD room say of a scan's patterns and of its indexing on iPad: the state with the one button that
//        goes on from it, and the points as the Mac's Results table lists them.
//

import ShellCanvas
import ShellControls
import ShellPad
import SwiftUI
import TEMCore
import TEMSession

extension PadMaps {
    /// Why nothing can be indexed, stopped or shown, in the bottom line of Patterns and Index.
    var scanSentence: PadSentence {
        if let problem { return PadSentence(.check, "That did not work", detail: problem) }
        return step == .index ? indexSentence : patternsSentence
    }

    private var patternsSentence: PadSentence {
        let session = patterns, point = session.pinned
        if session.isProcessing { return PadSentence(.working(session.processProgress), "Processing the patterns\u{2026}") }
        if session.isQualityMapping { return PadSentence(.working(session.qualityProgress), "Making the quality maps\u{2026}") }
        if session.isMapping { return PadSentence(.working(session.mapProgress), "Reading the patterns\u{2026}") }
        if let why = session.previewFailure ?? session.mapFailure { return PadSentence(.check, "Not as set", detail: why) }
        let stage = session.document == nil ? nil : waitingStage.map { "\($0.title) needs the whole scan: Process it." }
        if let shown = session.mapValue(at: point) {
            return PadSentence(.result, "\(shown.label) \(UnitDisplay.number(Double(shown.value), digits: 4)) here", detail: stage ?? "Touch the map to see another pattern.")
        }
        if let mean = session.meanIntensity(at: point) {
            return PadSentence(.result, "Mean \(UnitDisplay.number(Double(mean), digits: 4)) here", detail: stage ?? "Touch the map to see another pattern.")
        }
        return PadSentence(.empty, "Touch the map to see a pattern", detail: stage)
    }

    /// The stage on that needs a point's neighbours and has not run over the scan as set.
    private var waitingStage: PatternPipeline.Stage? {
        guard patterns.firstStaleStage != nil else { return nil }
        return [PatternPipeline.Stage.averaging, .nlpar].first { patterns.pipeline.isActive($0) }
    }

    private var indexSentence: PadSentence {
        let session = indexing
        if session.isIndexing {
            guard !session.isRefining, let result = session.result else { return PadSentence(.working(session.progress), "Refining\u{2026}") }
            guard result.rowsDone > 0 else { return PadSentence(.working(session.progress), "Indexing\u{2026}", detail: session.method == .dictionary ? "The first points come when the dictionary has run." : nil) }
            return PadSentence(.working(session.progress), "Indexing \(result.reachedCount) of \(result.pointCount)", detail: "\(result.indexedCount) indexed so far")
        }
        guard let result = session.result, let run = session.shownRun, result.reachedCount > 0 else {
            if let failure = session.failure { return PadSentence(.check, "The run failed", detail: failure) }
            return PadSentence(.empty, "Not indexed yet", detail: session.refusal ?? session.patternFailure ?? session.verbHelp + ".")
        }
        let count = IndexingInfoFormat.mapCount(result, stopped: run.wasStopped, failed: run.failure != nil).uppercasedFirst
        // What a run that ended early costs, or that it is not kept with the file.
        let loss = session.unkeptRun ?? (work.hasFailed(.patterns) ? "This work could not be saved with the file." : nil)
        let doubt = [session.patternFailure, stoppedOutOfSight ? "It stopped when the app left the screen." : nil, loss].compactMap(\.self).joined(separator: " ")
        if session.isStale { return PadSentence(.check, "The settings changed since this run", detail: count) }
        if let failure = run.failure { return PadSentence(.check, count, detail: failure) }
        if run.wasStopped { return PadSentence(.check, count, detail: doubt.isEmpty ? nil : doubt) }
        if !doubt.isEmpty { return PadSentence(.check, count, detail: doubt) }
        return PadSentence(.result, count, detail: session.readout(at: patterns.pinned)?.uppercasedFirst)
    }

    /// The Dictionary run is there and only its refinement is missing, unfinished or made with other settings.
    var refinesNext: Bool {
        guard indexing.method == .dictionary, indexing.refinesAfterIndexing, indexing.refinesAlone else { return false }
        guard let shown = indexing.shownRun, shown.refinement != nil else { return true }
        return shown.endedEarly || indexing.isStale
    }

    /// The one button of the bottom line; none while there is nothing to go on with.
    var scanVerb: PadVerb? {
        if step == .patterns {
            if patterns.isProcessing || patterns.isQualityMapping { return PadVerb("Stop", isQuiet: true) { [self] in patterns.stop() } }
            guard waitingStage != nil else { return nil }
            let refusal = patterns.processingRefusal ?? patterns.processAdmission
            return PadVerb("Process", disabledReason: refusal?.sentence ?? (patterns.canProcess ? nil : "The patterns are still being read.")) { [self] in
                PendingEdits.run {
                    self.problem = nil
                    self.patterns.process()
                }
            }
        }
        guard step == .index else { return nil }
        if indexing.isIndexing { return PadVerb("Stop", isQuiet: true) { [self] in indexing.stop() } }
        if indexing.canContinue { return PadVerb("Continue", isQuiet: true) { [self] in PendingEdits.run { self.run() } } }
        if refinesNext { return PadVerb("Refine", disabledReason: indexing.refusal) { [self] in PendingEdits.run { self.run() } } }
        if let shown = indexing.shownRun, shown.method == indexing.method, !indexing.isStale, !shown.endedEarly { return PadVerb("Open in Maps") { [self] in step = .maps } }
        return PadVerb("Index All Points", disabledReason: indexing.refusal ?? (indexing.canIndex ? nil : "The patterns are still being processed.")) { [self] in PendingEdits.run { self.run() } }
    }

    func followScanCanvas() {
        guard let scanHeld, scanHeld.tool != shape else { return }
        tool = tool == .probe ? .pan : .probe
    }
}

/// The points in map order. Each row reads its own from the session: a view that held the result would have it copied at every landing.
struct PadRunTable: View {
    let room: PadMaps
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let session = room.indexing
        if let method = session.result?.method, let score = session.result?.scoreTitle, let rows = session.result?.rowsDone, let columns = session.result?.scanColumns {
            let titles = IndexingTableFormat.titles(method: method, scoreTitle: score)
            VStack(alignment: .leading, spacing: 0) {
                if !textSize.isAccessibilitySize {
                    PadRunLine(texts: titles).padTableHeader()
                }
                ScrollViewReader { list in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(0..<rows * columns, id: \.self) { PadRunRow(room: room, index: $0, method: method, titles: titles) }
                        }
                    }
                    .scrollDisabled(false)
                    .onChange(of: room.patterns.pinned, initial: true) { _, point in
                        let index = point.index(columns: columns)
                        if index < rows * columns { list.scrollTo(index) }
                    }
                }
            }
        }
    }
}

private struct PadRunRow: View {
    let room: PadMaps
    let index: Int
    let method: IndexingMethod
    let titles: [String]
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        if let row = room.indexing.result?.row(at: index) {
            let position = EBSDPosition(row: row.row, column: row.column), isSelected = room.patterns.pinned == position
            let cells = IndexingTableFormat.cells(row, method: method)
            Button { room.pickOnScan(position) } label: {
                Group {
                    if textSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(titles.indices, id: \.self) { Text(verbatim: "\(titles[$0]) \(cells[$0])") }
                        }
                        .padding(.horizontal, 12)
                    } else {
                        PadRunLine(texts: cells)
                    }
                }
                .padTableRow(isSelected: isSelected)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(zip(titles, cells).map { "\(SEMColumnSpeech.spoken($0)) \($1)" }.joined(separator: ", "))
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityIdentifier("pad.index.row.\(index)")
        }
    }
}

/// Ten columns side by side: narrower than the other tables' (`PadTableColumns`), each cut at its end where the window is narrow.
private struct PadRunLine: View {
    let texts: [String]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(texts.indices, id: \.self) { Text(verbatim: texts[$0]).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity, alignment: .leading) }
        }
        .padding(.horizontal, 12)
    }
}
