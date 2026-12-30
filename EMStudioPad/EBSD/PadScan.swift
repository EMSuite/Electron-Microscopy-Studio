//
//  PadScan.swift
//  Role: a scan with its patterns in the EBSD room on iPad: the Mac's Patterns and Indexing sessions, wired as the Mac wires them, with one point for
//        both pictures and for Maps, the run that goes on after Stop, the hand-over of its result to Maps, and one undo step for each change of a
//        setting. The settings are the Mac's own sections, so the room watches what they set (`followChoices`).
//

import Foundation
import ShellCanvas
import ShellUndo
import SwiftUI
import TEMCore
import TEMSession
import UIKit

nonisolated enum PadPatternMarks: String, CaseIterable { case bands = "Bands", both = "Both", simulation = "Simulation" }

extension PadMaps {
    /// The step works on the scan's patterns, not on a map.
    var isOnPatterns: Bool { step == .patterns || step == .index }

    func connect() {
        patterns.onBind = { [weak self] document in
            guard let self else { return }
            // Made once for both: it walks every point of the map.
            let map = OrientationMapSession.patternsDocument(fileName: document.fileName, url: document.url, dataset: document.dataset, crystalMap: document.crystalMap)
            indexing.bind(document, mapsDocument: map)
            session.patternsChanged(to: map)
        }
        patterns.onClose = { [weak self] in
            self?.indexing.close()
            self?.session.patternsClosed()
        }
        patterns.onWillReplace = { [weak self] in
            self?.indexing.stop()
            self?.work.leave(.patterns)
        }
        patterns.onOpened = { [weak self] in self?.follow($0) }
        patterns.onFailure = { [weak self] in self?.problem = ErrorDetail.text($0) }
        indexing.onFailure = { [weak self] in self?.problem = ErrorDetail.text($0) }
    }

    /// The choices and runs kept with the file come back, and are kept from here on. An example opens as it is.
    private func follow(_ document: EBSDSession.Document) {
        guard let url = document.url, !DemoDocuments.isAnyDemo(url) else { return }
        work.follow(.patterns, file: url, name: document.fileName, section: "patterns", read: { [weak self] () -> PatternsWork? in
            self.flatMap { PatternsWork($0.patterns, $0.indexing) }
        }, maker: { [weak self] in self?.indexing.archive($0) },
        complete: { [weak self] saved, archives in
            self.flatMap { saved.restoreRuns(to: $0.indexing, from: { archives[$0] }) }
        },
        restore: { [weak self] saved, archives in
            guard let self else { return nil }
            let coming = saved.restore(to: patterns, indexing, from: { archives[$0] })
            adopt()
            return coming
        })
    }

    // MARK: Steps

    /// What a step shows is made when the person comes to it.
    func arrive() {
        guard patterns.hasDataset else { return }
        problem = nil
        switch step {
        case .patterns: break
        case .index:
            indexing.refreshMap()
            indexing.showPattern()
        case .maps, .texture: showResult()
        }
    }

    /// Why Maps and Texture have nothing to show; nil when they have.
    var mapsRefusal: String? { session.document != nil ? nil : indexing.openInMapsRefusal.map { $0 + "." } }

    /// The newest result in Maps, once; without one the file's own map.
    private func showResult() {
        if indexing.openInMapsRefusal == nil, let run = indexing.shownRun, run.id != handedRun {
            do {
                handedRun = run.id
                guard let document = try indexing.mapsDocument() else {
                    if session.analysis == nil, !isAnalysing { examine() }
                    return
                }
                hasPoint = hasPoint || patterns.pinned != .origin
                let file = fileID
                Task { if file == fileID { await show(document, at: patterns.pinned) } }
            } catch { problem = ErrorDetail.text(error) }
        } else if session.analysis == nil, !isAnalysing {
            examine()
        }
    }

    /// Another of the maps of this scan: the file's own, or a run's.
    func show(source id: OrientationMapSession.Document.ID) {
        guard let drawn = session.showSource(id) else { return }
        forgetMapSteps()
        Task {
            await drawn.value
            if session.document?.id == id { examine() }
        }
    }

    // MARK: The point

    var scanCanvas: CanvasModel {
        let size = CGSize(width: patterns.dataset?.scanColumns ?? 1, height: patterns.dataset?.scanRows ?? 1)
        if let scanHeld, scanHeld.image == size { return scanHeld }
        let canvas = CanvasModel(image: size, tool: shape, zoom: scanZoom)
        canvas.onChange = { [weak self, weak canvas] change in
            guard case .added(let mark) = change else { return }
            canvas?.marks = []
            self?.followScan(mark)
        }
        scanHeld = canvas
        return canvas
    }

    /// A pattern is only looked at: one finger moves it.
    var patternCanvas: CanvasModel {
        let shown = step == .index ? indexing.patternPresentation.canvas : patterns.patternPresentation.canvas
        let size = CGSize(width: shown?.width ?? patterns.dataset?.patternColumns ?? 1, height: shown?.height ?? patterns.dataset?.patternRows ?? 1)
        if let patternHeld, patternHeld.image == size { return patternHeld }
        let canvas = CanvasModel(image: size, tool: nil, zoom: patternZoom)
        patternHeld = canvas
        return canvas
    }

    func followScan(_ mark: CanvasMark?) {
        guard let place = mark?.points.first, let dataset = patterns.dataset else { return }
        pickOnScan(EBSDPosition(row: Int(place.y), column: Int(place.x)).clamped(rows: dataset.scanRows, columns: dataset.scanColumns))
    }

    func pickOnScan(_ position: EBSDPosition) {
        problem = nil
        guard let dataset = patterns.dataset, position != patterns.pinned else { return }
        if step == .index { indexing.pin(position) } else { patterns.pin(position) }
        if session.isOnScan(of: dataset) {
            hasPoint = true
            session.pin(position)
        }
    }

    // MARK: The run

    func run() {
        problem = nil
        stoppedOutOfSight = false
        holdScreen(for: indexing.canContinue ? indexing.continueIndexing() : indexing.index())
    }

    func runAgain() {
        problem = nil
        stoppedOutOfSight = false
        holdScreen(for: indexing.index())
    }

    /// A run ends when the screen locks, so it stays on until the run has ended, whichever room is seen.
    private func holdScreen(for run: Task<Void, Never>) {
        UIApplication.shared.isIdleTimerDisabled = true
        Task {
            await run.value
            if !indexing.isIndexing { UIApplication.shared.isIdleTimerDisabled = false }
        }
    }

    /// The app may be ended out of sight, and a run there has no graphics chip: it ends with its rows, and a button goes on with it.
    func leaveScreen() {
        if UIApplication.shared.applicationState == .background, indexing.isIndexing {
            indexing.stop()
            stoppedOutOfSight = true
        }
        work.flush()
    }

    var marks: PadPatternMarks? {
        get {
            switch (indexing.showsDetectedBands, indexing.showsSimulation) {
            case (true, true): .both
            case (true, false): .bands
            case (false, true): .simulation
            case (false, false): nil
            }
        }
        set {
            guard let newValue else { return }
            indexing.showsDetectedBands = newValue != .simulation
            indexing.showsSimulation = newValue != .bands
        }
    }

    // MARK: Undo

    /// The choices as they are now are no change of the person's: a file was opened, or an undo set them.
    func adopt() {
        known = indexing.choices
        before = choiceSteps.snapshot()
    }

    /// The person changed a setting: one step back.
    func followChoices() {
        let now = indexing.choices
        guard let known, let before, known != now else { return }
        problem = nil
        choiceSteps.register(Self.name(from: known, to: now), since: before, in: undoManager)
        adopt()
    }

    func bringBack(_ choices: IndexingChoices) {
        let pipelineChanges = choices.pipeline != patterns.pipeline
        indexing.take(choices)
        adopt()
        if !isOnPatterns { step = pipelineChanges ? .patterns : .index }
        comeForward()
    }

    private static func name(from old: IndexingChoices, to new: IndexingChoices) -> UndoName {
        if let stage = new.pipeline.firstDifference(from: old.pipeline) { return .change(.init(stage.title.localizedCapitalized)) }
        if old.phases != new.phases { return .change(.init("Phases")) }
        if old.method != new.method { return .change(.init("Method")) }
        if old.masterPicks != new.masterPicks { return .change(.init("Master Pattern")) }
        return .change(.init(old.refine != new.refine || old.refines != new.refines ? "Refinement" : "Indexing Settings"))
    }
}
