//
//  PadMaps.swift
//  Role: the EBSD room's state on iPad: one orientation map (the Mac's `OrientationMapSession` with its reader, colours and grains) or a scan with
//        its patterns and their indexing (`PadScan.swift`), the step, the tool in hand and what the second picture shows. The grains are found as soon as a map is open and again when a setting changes; the
//        settings go to the window's undo.
//

import DiffractoOrientation
import Foundation
import Observation
import ShellCanvas
import ShellControls
import ShellLibrary
import ShellOrientation
import ShellUndo
import SwiftUI
import TEMCore
import TEMSession

@Observable
final class PadMaps {
    let session = OrientationMapSession()
    let patterns = EBSDSession()
    let indexing: IndexingSession
    let work: WorkKeeping
    var step = PadMapStep.maps {
        didSet { if step != oldValue { arrive() } }
    }
    var tool = PadMapTool.probe {
        didSet {
            canvasHeld?.tool = shape
            scanHeld?.tool = shape
        }
    }
    /// What stands beside the map.
    var second = PadMapSecond.point
    /// A point or a grain was picked; until then the map's origin is not one.
    var hasPoint = false
    private(set) var facts: PadGrainFacts?
    let texture = PadTexture()
    let undo = UndoAvailability()
    /// Why the grains could not be found, or an undo changed nothing.
    var failure: String?
    /// What the patterns or the indexing could not do.
    var problem: String?
    /// The run ended because the app left the screen: iPadOS gives an app out of sight neither time nor the graphics chip.
    var stoppedOutOfSight = false
    private(set) var fileID: UUID?

    /// The window's undo manager, handed in by the window.
    @ObservationIgnored weak var undoManager: UndoManager?
    @ObservationIgnored var comeForward: () -> Void = {}
    @ObservationIgnored let secondZoom = PaneZoomModel()
    @ObservationIgnored private var mapZoom = PaneZoomModel()
    @ObservationIgnored private var canvasHeld: CanvasModel?
    @ObservationIgnored private var access: LibraryAccess?
    @ObservationIgnored private var analysing: Task<Void, Never>?
    @ObservationIgnored let patternZoom = PaneZoomModel()
    @ObservationIgnored var scanZoom = PaneZoomModel()
    /// The canvases over the scan's map and over a pattern.
    @ObservationIgnored var scanHeld: CanvasModel?
    @ObservationIgnored var patternHeld: CanvasModel?
    /// The last run Maps was given: a map chosen there since then stays.
    @ObservationIgnored var handedRun: Int?
    /// The choices the undo list knows, and as they were for its next step.
    @ObservationIgnored var known: IndexingChoices?
    @ObservationIgnored var before: UndoRecorder<PadMaps, ValueChange<IndexingChoices>>.Snapshot?
    @ObservationIgnored lazy var choiceSteps = UndoRecorder<PadMaps, ValueChange<IndexingChoices>>(
        self, scope: { $0.fileID }, read: { $0.indexing.choices }, write: { room, choices, _ in room.bringBack(choices) })

    /// What an undo brings back.
    nonisolated struct Setup: Equatable, Sendable {
        var analysis = MapAnalysisSettings()
        var sampleX = SampleXOnMap.up
        var load = SampleDirection.x
    }

    @ObservationIgnored private lazy var steps = UndoRecorder<PadMaps, ValueChange<Setup>>(
        self, scope: { $0.fileID }, read: { $0.setup }, write: { room, setup, _ in
            room.apply(setup)
            if room.step == .patterns || room.step == .index { room.step = .maps }
            room.comeForward()
        })

    init(workStore: WorkStore? = .standard()) {
        indexing = IndexingSession(patterns: patterns)
        work = WorkKeeping(store: workStore)
        // The slip pane is not on iPad yet, so its lines are not either.
        session.showsSlipTraces = false
        session.onFailure = { [weak self] in self?.failure = ErrorDetail.text($0) }
        connect()
    }

    // MARK: The map

    /// The map or the scan at `url` once it is on screen. Until then, and after a refusal or Stop, what was open before it stays.
    func open(_ url: URL, access: LibraryAccess? = nil) async throws {
        if await Self.hasPatterns(url) {
            let document = try await EBSDSession.read(url)
            try Task.checkCancellation()
            close()
            begin(access)
            step = .patterns
            let shown = patterns.bind(document)
            adopt()
            await shown.value
        } else {
            let document = try await OrientationMapSession.read(url)
            try Task.checkCancellation()
            close()
            begin(access)
            if step == .patterns || step == .index { step = .maps }
            await show(document)
        }
    }

    private func begin(_ access: LibraryAccess?) {
        self.access = access
        fileID = UUID()
    }

    /// Reads the file's names, not its data.
    @concurrent private nonisolated static func hasPatterns(_ url: URL) async -> Bool {
        FileRouting.inventory(path: url.path).landings.contains(.patterns)
    }

    /// Puts a map on screen, its grains and its texture after it.
    func show(_ document: OrientationMapSession.Document, at point: EBSDPosition = .origin) async {
        let file = fileID
        forgetMapSteps()
        await session.bind(document, pinned: point).value
        guard file == fileID, session.document?.id == document.id else { return }
        examine()
    }

    /// A setting of one map (where X points) is not another's, so its steps end with it.
    func forgetMapSteps() {
        steps.forget()
        undo.refresh()
    }

    /// Finds the grains and the texture of the map on screen.
    func examine() {
        guard let document = session.document else { return }
        analyse()
        texture.show(document)
    }

    func close() {
        if patterns.hasDataset { patterns.close() }
        clear()
        session.close()
    }

    private func clear() {
        steps.forget()
        choiceSteps.forget()
        undo.refresh()
        known = nil
        before = nil
        handedRun = nil
        scanHeld = nil
        patternHeld = nil
        scanZoom = PaneZoomModel()
        problem = nil
        stoppedOutOfSight = false
        analysing?.cancel()
        access?.release()
        access = nil
        fileID = nil
        canvasHeld = nil
        mapZoom = PaneZoomModel()
        hasPoint = false
        facts = nil
        failure = nil
        texture.clear()
    }

    // MARK: Settings

    var setup: Setup {
        Setup(analysis: session.analysisSettings, sampleX: session.document?.sampleX ?? .up, load: session.loadDirection)
    }

    /// One change of the settings, one step back.
    func set(_ name: UndoName, _ change: (inout Setup) -> Void) {
        var next = setup
        change(&next)
        steps.perform(name, in: undoManager) { $0.apply(next) }
    }

    private func apply(_ next: Setup) {
        failure = nil
        session.setAnalysisSettings(next.analysis)
        session.setLoadDirection(next.load)
        if session.document?.sampleX != next.sampleX {
            session.setSampleX(next.sampleX)
            if let document = session.document { texture.show(document) }
        }
        // Back to the settings of the grains on screen while others are looked for: that search must not land.
        if session.analysis == nil || session.analysisIsStale || session.isSegmenting { analyse() }
    }

    // MARK: Grains

    /// Finds the grains with the settings as they are; one still being looked for ends first.
    private func analyse() {
        let before = analysing, file = fileID
        before?.cancel()
        session.stop()
        analysing = Task { [weak self] in
            await before?.value
            guard let self, !Task.isCancelled, file == fileID else { return }
            if session.analysis == nil || session.analysisIsStale { await session.segment().value }
            guard !Task.isCancelled, file == fileID, let analysis = session.analysis, let map = session.map else { return }
            // The session picks the grain at the map's origin, which nobody touched.
            if !hasPoint { session.selectGrain(nil) }
            let found = await PadGrainFacts.make(analysis, map: map)
            guard !Task.isCancelled, file == fileID else { return }
            facts = found
        }
    }

    var isAnalysing: Bool { session.isSegmenting }

    /// Waits for the grains of the settings as they are and answers whether they are there: a number still being typed is set as an export begins.
    func settled() async -> Bool {
        while let running = analysing {
            await running.value
            if running == analysing { break }
        }
        return session.analysis != nil && !session.analysisIsStale && facts != nil
    }

    func pick(row: Int, column: Int) {
        failure = nil
        hasPoint = true
        let position = EBSDPosition(row: row, column: column)
        session.pin(position)
        if let dataset = patterns.dataset, session.isOnScan(of: dataset) { patterns.pin(position) }
    }

    /// A press on the selected row lets go of it.
    func pick(grain: Int) {
        failure = nil
        if session.selectedGrain == grain, hasPoint {
            hasPoint = false
            session.selectGrain(nil)
        } else {
            hasPoint = true
            session.selectGrain(grain)
        }
    }

    // MARK: The canvas

    var shape: CanvasShape? { tool == .probe ? .spot : nil }

    /// The canvas over the map. It keeps no marks: a touch picks the point under it.
    var canvas: CanvasModel {
        let size = CGSize(width: session.document?.columns ?? 1, height: session.document?.rows ?? 1)
        if let canvasHeld, canvasHeld.image == size { return canvasHeld }
        let canvas = CanvasModel(image: size, tool: shape, zoom: mapZoom)
        canvas.onChange = { [weak self, weak canvas] change in
            guard case .added(let mark) = change else { return }
            canvas?.marks = []
            self?.follow(mark)
        }
        canvasHeld = canvas
        return canvas
    }

    /// The point under the finger, while it moves and when it lifts.
    func follow(_ mark: CanvasMark?) {
        guard let place = mark?.points.first, let document = session.document else { return }
        let row = min(max(Int(place.y), 0), document.rows - 1), column = min(max(Int(place.x), 0), document.columns - 1)
        guard !hasPoint || session.pinned.row != row || session.pinned.column != column else { return }
        pick(row: row, column: column)
    }

    /// The Pencil's double tap or squeeze changes the canvas's tool.
    func followCanvas() {
        guard let canvasHeld, canvasHeld.tool != shape else { return }
        tool = tool == .probe ? .pan : .probe
    }
}

nonisolated enum PadMapStep: String, CaseIterable { case patterns = "Patterns", index = "Index", maps = "Maps", texture = "Texture" }

nonisolated enum PadMapTool: String, CaseIterable { case probe, pan }

nonisolated enum PadMapSecond: String, CaseIterable { case point = "Point", boundaries = "Boundary Angles" }

/// What the room says of the grains besides the Mac's table, made once for each analysis.
nonisolated struct PadGrainFacts: Sendable {
    /// Grains that touch the map's edge: their size is only a least one.
    let cut: Set<Int>
    /// The angle across every boundary drawn on the map between two points of one phase, degrees. As on the Mac that includes the outlines of
    /// regions too small to be a grain.
    let angles: [Double]
    let histogram: MisorientationHistogram

    @concurrent static func make(_ analysis: MapAnalysis, map: CrystalMap) async -> PadGrainFacts { PadGrainFacts(analysis, map: map) }

    init(_ analysis: MapAnalysis, map: CrystalMap) {
        let (rows, columns) = (analysis.rows, analysis.columns)
        var cut: Set<Int> = []
        for column in 0..<columns {
            for row in [0, rows - 1] { if let grain = analysis.grain(atRow: row, column: column) { cut.insert(grain) } }
        }
        for row in 0..<rows {
            for column in [0, columns - 1] { if let grain = analysis.grain(atRow: row, column: column) { cut.insert(grain) } }
        }
        self.cut = cut

        let boundaries = analysis.grains.boundaries, phase = analysis.grainMap.phase
        var angles: [Double] = []
        for i in phase.indices where phase[i] > 0 {
            if boundaries.grainX[i], !boundaries.phaseX[i] { angles.append(boundaries.angleX[i] * 180 / .pi) }
            if boundaries.grainY[i], !boundaries.phaseY[i] { angles.append(boundaries.angleY[i] * 180 / .pi) }
        }
        self.angles = angles
        let lowest = analysis.settings.boundaryDegrees
        histogram = MisorientationHistogram(angles: angles, lowest: lowest, random: Self.byChance(map, above: lowest))
    }

    /// The angles between randomly turned grains, as evenly spread shares of them; nil where the phases have different symmetries.
    private static func byChance(_ map: CrystalMap, above lowest: Double) -> [Double]? {
        let groups = map.phasesInData.entries.filter { $0.id != PhaseList.notIndexedID }.map(\.phase.pointGroup)
        guard let group = groups.first ?? nil, groups.allSatisfy({ $0?.laue.name == group.laue.name }) else { return nil }
        let random = RandomDisorientation(group), count = 4000
        return (0..<count).map { k in
            let share = (Double(k) + 0.5) / Double(count)
            var low = 0.0, high = random.largest
            for _ in 0..<30 {
                let middle = (low + high) / 2
                if random.share(below: middle) < share { low = middle } else { high = middle }
            }
            return (low + high) / 2
        }.filter { $0 >= lowest }
    }
}
