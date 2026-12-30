//
//  PadEDS.swift
//  Role: the EDS room's state on iPad: the Mac app's own window state (`AppState`), of which only its EDS room is used, so the elements, the fit,
//        the work kept with a file, the SEM additions and every export are the Mac's; and beside it the step on screen, and why something failed.
//

import Foundation
import Observation
import ShellControls
import ShellEDXModel
import ShellLibrary
import ShellSpectroscopy
import ShellUndo
import SpectroCore
import TEMBase
import TEMCore
import TEMSession

@Observable
final class PadEDS {
    let appState: AppState
    var step = PadEDSStep.elements {
        // The step has no strip: a tool left in hand would draw nothing and still speak in the bottom line.
        didSet { if step == .elements { appState.edxRoom.tool = .pointer } }
    }
    /// The maps' zoom as the frame's buttons have it, kept equal to the maps' own (`PadEDSMixPicture`).
    let mapZoom = PaneZoomModel()
    /// The spectrum has its own buttons over it; the frame asks for a model all the same.
    let spectrumZoom = PaneZoomModel()
    /// What the bottom line says until the person goes on: a failure, or what of the kept work did not fit.
    var notice: String?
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
        appState.navigation.workspaceArea = .edx
        let edx = appState.edx, bound = edx.onBind, leaves = edx.onWillReplace, said = appState.work.onEvent
        // The Mac's status line, which the iPad does not have: work that is not kept, or could not be read, has to be known.
        appState.work.onEvent = { [weak self] line in
            said?(line)
            if !line.hasPrefix("Restored the work") { self?.notice = line }
        }
        edx.onWillReplace = { [weak self] in
            leaves?()
            self?.fileLeaves()
        }
        edx.onBind = { [weak self] source in
            bound?(source)
            self?.arrived()
        }
        edx.onFailure = { [weak self] error in
            guard let self else { return }
            // The library says what is wrong with a file it opens, in the file's row.
            if let arrival { arrival.yield(.failed(error)) } else { notice = ErrorDetail.text(error) }
        }
    }

    var session: EDXSession { appState.edx }
    var state: EDXRoomState { appState.edxRoom }

    /// Opens the file and returns once its spectra are there; Auto ID goes on by itself. After a refusal or Stop the file that was on screen stays.
    func open(_ url: URL, access: LibraryAccess? = nil) async throws {
        notice = nil
        openings += 1
        let opening = openings
        // The file on screen, unchanged on disk, comes back with everything done on it.
        if appState.spectrumFiles.holdsUnchanged(url, roomPath: session.source?.metadata.filePath ?? "", opening: session.isOpening) {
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
        let reading = appState.openEDS(url)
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

    /// The computed spectrum image: three elements, a round particle in a matrix.
    func openExample() {
        notice = nil
        openings += 1
        arrival = nil
        session.bind(DemoDocuments.edx())
        keep(nil)
    }

    /// Closes the file; the Mac's question comes first where work on it could not be kept.
    func close() { appState.requestCloseDocument(.eds) }

    /// The file is closed, or the next one takes its place.
    private func fileLeaves() {
        keep(nil)
        fileID = nil
        notice = nil
    }

    func quantify() {
        notice = nil
        PendingEdits.run {
            self.step = .composition
            self.session.quantify()
        }
    }

    private func keep(_ access: LibraryAccess?) {
        let before = self.access
        self.access = access
        before?.release()
    }

    private func arrived() {
        fileID = UUID()
        // Closing a file leaves the Mac's window in another room.
        appState.navigation.workspaceArea = .edx
        if session.isSingleSpectrum, step == .maps { step = .elements }
        state.tool = .pointer
        arrival?.yield(.bound)
        let file = fileID
        Task {
            await appState.addSEMToEDS()
            await appState.edsRestore?.value
            if fileID == file, let leftOut = session.workLeftOut { notice = leftOut }
        }
    }

    /// The Mac's peak for a file that is read whole, against the share of the memory iPadOS lets one app have: about 60 %, an estimate. The
    /// Mac's own rule leaves 4 GB to others, which is all some iPads have.
    @concurrent
    private nonisolated static func isTooLarge(_ url: URL) async -> Bool {
        RoomSizeRule.peakFactor(.eds) * Double(RoomSizeRule.readBytes(path: url.path)) > 0.6 * Double(ProcessInfo.processInfo.physicalMemory)
    }
}

/// The steps of the EDS room.
nonisolated enum PadEDSStep: String, CaseIterable { case elements = "Elements", maps = "Maps", composition = "Composition" }
