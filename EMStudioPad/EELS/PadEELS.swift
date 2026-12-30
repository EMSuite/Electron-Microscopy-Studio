//
//  PadEELS.swift
//  Role: the EELS room's state on iPad: the Mac app's own window state (`AppState`), of which only its EELS room is used, so the thickness, the
//        edges, the fit, the work kept with a file and every export are the Mac's; and beside it the step on screen, the edge whose windows a
//        finger moves, the energy it reads, and why something failed.
//

import Foundation
import Observation
import ShellControls
import ShellEDXModel
import ShellLibrary
import ShellSpectroscopy
import ShellUndo
import SpectroEELS
import TEMBase
import TEMCore
import TEMSession

@Observable
final class PadEELS {
    let appState: AppState
    var step = PadEELSStep.edges { didSet { if step != oldValue { stepChanged(from: oldValue) } } }
    /// The maps' zoom as the frame's buttons have it, kept equal to the maps' own.
    let mapZoom = PaneZoomModel()
    /// The spectrum has its own buttons over it; the frame asks for a model all the same.
    let spectrumZoom = PaneZoomModel()
    /// What the bottom line says until the person goes on: a failure, or work that is not kept.
    var notice: String?
    /// The energy a tap reads on the spectrum.
    var energyCursor: Double?
    private var chosenID: String?
    private(set) var fileID: UUID?
    @ObservationIgnored weak var undoManager: UndoManager? {
        didSet { appState.undoManager = undoManager }
    }
    let undo = UndoAvailability()
    @ObservationIgnored var comeForward: () -> Void = {}

    /// The access to the file on screen, kept as long as it is open.
    @ObservationIgnored private var access: LibraryAccess?
    /// The newest opening and who waits for it: a file that came late must not answer for the next one.
    @ObservationIgnored private var openings = 0
    @ObservationIgnored private var arrival: AsyncStream<Arrival>.Continuation?

    private enum Arrival: Sendable { case bound, failed(any Error) }

    init(workStore: WorkStore? = .standard()) {
        appState = AppState(workStore: workStore)
        appState.navigation.workspaceArea = .eels
        let eels = appState.eels, bound = eels.onBind, leaves = eels.onWillReplace, said = appState.work.onEvent
        // The Mac's status line, which the iPad does not have: work that is not kept, or could not be read, has to be known.
        appState.work.onEvent = { [weak self] line in
            said?(line)
            if !line.hasPrefix("Restored the work") { self?.notice = line }
        }
        eels.onWillReplace = { [weak self] in
            leaves?()
            self?.fileLeaves()
        }
        eels.onBind = { [weak self] loaded, url in
            bound?(loaded, url)
            self?.arrived()
        }
        eels.onFailure = { [weak self] error in
            guard let self else { return }
            // The library says what is wrong with a file it opens, in the file's row.
            if let arrival { arrival.yield(.failed(error)) } else { notice = ErrorDetail.text(error) }
        }
    }

    var session: EELSSession { appState.eels }
    var state: EELSRoomState { appState.eelsRoom }

    // MARK: The file

    /// Opens the file and returns once its spectra are there; the thickness map follows by itself. After a refusal or Stop the file that was on
    /// screen stays.
    func open(_ url: URL, access: LibraryAccess? = nil) async throws {
        notice = nil
        openings += 1
        let opening = openings
        // The file on screen, unchanged on disk, comes back with everything done on it.
        if appState.spectrumFiles.holdsUnchanged(url, roomPath: session.filePath, opening: session.isOpening) {
            keep(access)
            return
        }
        if await Self.isTooLarge(url) {
            throw PadRooms.Refusal(sentence: "\(url.lastPathComponent) is too large for this iPad's memory. Open a binned copy, or open it on a Mac.")
        }
        try Task.checkCancellation()
        guard opening == openings else { throw CancellationError() }
        let (arrivals, continuation) = AsyncStream<Arrival>.makeStream()
        arrival = continuation
        let reading = appState.holdingFolder(of: url) { session.open(url: $0) }
        // An opening that is stopped or replaced ends without a word.
        Task {
            await reading.value
            continuation.finish()
        }
        var first: Arrival?
        for await arrival in arrivals {
            first = arrival
            break
        }
        guard opening == openings else { throw CancellationError() }
        arrival = nil
        switch first {
        case .bound:
            appState.spectrumFiles.noteOpened(url)
            keep(access)
        case .failed(let error): throw error
        case nil:
            if session.isOpening { session.stop() }
            throw CancellationError()
        }
    }

    /// The computed spectrum image: an interface with a thinner and a thicker side.
    func openExample() throws {
        notice = nil
        openings += 1
        arrival = nil
        session.bind(try DemoDocuments.eels())
        keep(nil)
    }

    /// Closes the file; the Mac's question comes first where work on it could not be kept.
    func close() { appState.requestCloseDocument(.eels) }

    /// The file is closed, or the next one takes its place.
    private func fileLeaves() {
        keep(nil)
        fileID = nil
        notice = nil
    }

    private func keep(_ access: LibraryAccess?) {
        let before = self.access
        self.access = access
        before?.release()
    }

    private func arrived() {
        fileID = UUID()
        // Closing a file leaves the Mac's window in another room.
        appState.navigation.workspaceArea = .eels
        state.reset()
        state.tool = .pointer
        energyCursor = nil
        chosenID = nil
        step = session.workingCoreLoss == nil ? .thickness : .edges
        arrival?.yield(.bound)
    }

    /// The Mac's peak for a file that is read whole, against the share of the memory iPadOS lets one app have: about 60 %, an estimate, as in the
    /// EDS room.
    @concurrent
    private nonisolated static func isTooLarge(_ url: URL) async -> Bool {
        RoomSizeRule.peakFactor(.eels) * Double(RoomSizeRule.readBytes(path: url.path)) > 0.6 * Double(ProcessInfo.processInfo.physicalMemory)
    }

    // MARK: Steps

    /// Runs the stages that are not current, in order, as the Mac's Run.
    func run() {
        notice = nil
        PendingEdits.run {
            if self.step == .edges, !self.session.pickedEdges.isEmpty { self.step = .fit }
            self.session.run()
        }
    }

    /// The step has no strip where it shows no maps: a tool left in hand would draw nothing and still speak in the bottom line.
    private func stepChanged(from old: PadEELSStep) {
        if step == .edges { state.tool = .pointer }
        // The thickness comes from the low loss, the rest from the edge in hand: each step shows its part of the spectrum.
        if step == .thickness { showWholeSpectrum() } else if old == .thickness, let edge = chosenEdge { look(at: edge) }
        showMapsOfStep()
    }

    /// The maps a step is about: the composition under Fit, the thickness under Thickness. The Maps control changes them from there.
    func showMapsOfStep() {
        let isComposition = state.maps == .atomicPercent || state.maps == .weightPercent
        switch step {
        case .edges: break
        case .thickness: if isComposition { state.maps = .tOverLambda }
        case .fit: if !isComposition, session.mapsAvailability.disabledReason(.atomicPercent) == nil { state.maps = .atomicPercent }
        }
        state.mapsNotice = nil
    }

    // MARK: The edge in hand

    /// The edge whose windows a finger moves: the one touched last, else the one picked last.
    var chosenEdge: CoreLossEdge? {
        session.pickedEdges.first { EELSFitCompute.id($0) == chosenID } ?? session.pickedEdges.last
    }

    /// Shows the edge with both of its windows, large enough for a finger, on a linear axis: its own height counts there, not the zero-loss peak's.
    func look(at edge: CoreLossEdge) {
        chosenID = EELSFitCompute.id(edge)
        energyCursor = nil
        let windows = session.windows(for: edge)
        let low = windows.background.lowerBound, high = windows.signal.upperBound, margin = 0.12 * (high - low)
        guard high > low else { return }
        state.spectrumWindow = (low - margin)...(high + margin)
        state.spectrumYZoom = 1
        state.spectrumIsLog = false
    }

    func showWholeSpectrum() {
        state.spectrumWindow = nil
        state.spectrumYZoom = 1
        state.spectrumIsLog = true
    }

    /// Edges were picked or taken out: a new one is shown at once.
    func edgesChanged(from old: [String]) {
        guard let new = session.pickedEdges.last(where: { !old.contains(EELSFitCompute.id($0)) }) else {
            if session.pickedEdges.isEmpty { showWholeSpectrum() }
            return
        }
        look(at: new)
    }

    // MARK: Windows, each change one step of the window's undo

    struct EdgeWindowsNow: Equatable {
        let edge: CoreLossEdge
        let windows: EELSEdgeWindows
    }

    var windowsNow: [EdgeWindowsNow] { session.pickedEdges.map { EdgeWindowsNow(edge: $0, windows: session.windows(for: $0)) } }

    func changeWindows(_ name: UndoName, _ change: () -> Void) {
        let before = windowsNow
        change()
        recordWindows(name, from: before)
    }

    /// Records what changed since `before`; nothing where nothing did.
    func recordWindows(_ name: UndoName, from before: [EdgeWindowsNow]) {
        let after = windowsNow
        guard before != after, let fileID else { return }
        register(name, file: fileID, from: after, to: before)
    }

    private func register(_ name: UndoName, file: UUID, from: [EdgeWindowsNow], to: [EdgeWindowsNow]) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { room in
            MainActor.assumeIsolated {
                // Another file has other edges: its windows are not this step's.
                guard room.fileID == file else { return }
                for old in to where room.session.pickedEdges.contains(old.edge) { room.session.setWindows(old.windows, for: old.edge) }
                room.register(name, file: file, from: to, to: from)
                room.comeForward()
            }
        }
        undoManager.setActionName(name.text)
    }
}

/// The steps of the EELS room.
nonisolated enum PadEELSStep: String, CaseIterable { case thickness = "Thickness", edges = "Edges", fit = "Fit" }
