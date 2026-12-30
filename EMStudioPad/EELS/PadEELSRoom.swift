//
//  PadEELSRoom.swift
//  Role: the EELS room on iPad: the shared iPad frame with the maps, the spectrum, the results in the tray, the step's settings and the export.
//        The maps and their regions are the Mac's block, worked by touch.
//

import ShellControls
import ShellPad
import ShellSpectroscopy
import ShellUndo
import SpectroEELS
import SwiftUI
import TEMCore
import TEMSession

struct PadEELSRoom: View {
    @Bindable var room: PadEELS
    let frame: PadFrameState
    let export: PadExport
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @State private var hasShownResults = false

    var body: some View {
        @Bindable var appState = room.appState
        forgetful
            .asksBeforeClosing(appState)
            .followsWindowUndo(room.undo)
            .alert(appState.startOverRequest?.title ?? "", isPresented: Binding(get: { appState.startOverRequest != nil }, set: { if !$0 { appState.startOverRequest = nil } }),
                   presenting: appState.startOverRequest) { request in
                Button("Start Over", role: .destructive) { appState.startOver(request) }
                Button("Cancel", role: .cancel) {}
            } message: { Text($0.detail) }
    }

    private var framed: some View {
        PadFrame(state: frame, document: document, steps: steps, step: $room.step, stage: stage, sentence: sentence, verb: verb, undo: PadUndo(room.undo)) { context in
            if context.id == Self.mapPane { PadEELSMaps(room: room, context: context) } else { PadEELSSpectrum(room: room).placedForEELS(at: context.clear) }
        } results: {
            PadEELSResults(session: room.session)
        } settings: {
            PadEELSSettings(room: room)
        } export: {
            PadEELSExportMenu(room: room, export: export)
        }
    }

    private var forgetful: some View {
        let session = room.session
        return framed
            .onChange(of: room.step) {
                forget()
                showFirstResults()
            }
            .onChange(of: room.fileID) { hasShownResults = false }
            .onChange(of: room.state.tool) { forget() }
            .onChange(of: session.selectedPinID) { export.forget() }
            .onChange(of: session.pickedEdges.map(EELSFitCompute.id)) { old, _ in
                export.forget()
                room.edgesChanged(from: old)
            }
            .onChange(of: session.isComputing) { export.forget() }
            // The first composition shows its maps.
            .onChange(of: session.model != nil) { _, hasFit in
                guard hasFit, room.step == .fit else { return }
                room.showMapsOfStep()
                showFirstResults()
            }
    }

    /// The first composition of a file opens its table, also one that came back with the kept work; after that the tray stays as the person leaves it.
    private func showFirstResults() {
        guard room.step == .fit, room.session.model != nil, !hasShownResults else { return }
        hasShownResults = true
        withAnimation(reducesMotion ? nil : .smooth) { frame.show(.results) }
    }

    private func forget() {
        room.notice = nil
        export.forget()
    }

    // MARK: What the frame shows

    static let mapPane = "maps", spectrumPane = "spectrum"

    private var showsMaps: Bool { room.step != .edges && !room.session.isSingleSpectrum }

    /// The scan's size, never the file: a view that holds it holds its cubes (macTEM#571).
    private var scan: (nx: Int, ny: Int)? { room.session.source.map { ($0.image.nx, $0.image.ny) } }

    private var document: PadDocument? {
        guard let scan else { return nil }
        return PadDocument(name: room.session.fileName, detail: room.session.isSingleSpectrum ? "EELS spectrum" : "EELS map, \(scan.nx) \u{00D7} \(scan.ny) px")
    }

    private var steps: [PadStep<PadEELSStep>] {
        let hasCore = room.session.workingCoreLoss != nil
        return PadEELSStep.allCases.map { step in
            let reason: String? = switch step {
            case .thickness: room.session.onlyCoreLoss ? "This file holds no low loss, so it has no thickness." : nil
            case .edges, .fit: hasCore ? nil : "This file holds no core loss."
            }
            return PadStep(id: step, title: step.rawValue, disabledReason: reason)
        }
    }

    private var stage: PadStage<RegionTool> {
        let spectrum = PadPane(id: Self.spectrumPane, name: "Spectrum", kind: .spectrum, isStill: true, zoom: room.spectrumZoom)
        let results: PadResults = room.step == .edges ? .none : .fitting
        guard showsMaps, let scan else { return PadStage(panes: [spectrum], tools: [], tool: Bindable(room.state).tool, results: results) }
        // A field, not an image: the mix and the single maps beside it take the whole place, and an image's outline would cut them off.
        let maps = PadPane(id: Self.mapPane, name: "Maps", size: CGSize(width: scan.nx, height: scan.ny), kind: .field, zoom: room.mapZoom)
        return PadStage(panes: [maps, spectrum], tools: RegionTool.allCases.map { $0.pictureTool(room: "eels") }, tool: Bindable(room.state).tool, results: results)
    }

    private var sentence: PadSentence {
        if export.failure == nil, let notice = room.notice { return .check(notice) }
        return export.sentence ?? room.sentence
    }

    /// Run does the stages that are not current, as on the Mac; where all are, there is nothing to press.
    private var verb: PadVerb? {
        let session = room.session
        if session.isComputing { return PadVerb("Stop", isQuiet: true) { room.appState.stopEELSRoom() } }
        guard !session.isOpening else { return nil }
        if session.canRun, room.step == .thickness || session.fitBlockerBeforeDeconvolution == nil { return PadVerb("Run") { room.run() } }
        guard room.step != .thickness, session.fitState != .current else { return nil }
        return PadVerb("Run", disabledReason: session.fitBlockerBeforeDeconvolution) { room.run() }
    }
}

/// The maps in the frame's place, zoomed by the frame's buttons and by the fingers alike.
private struct PadEELSMaps: View {
    let room: PadEELS
    let context: PadPictureContext

    var body: some View {
        let size = context.fit.size
        // The free area, not the fitted picture: beside the mix the single maps find their place there too.
        EELSMapsBlock(session: room.session, state: room.state)
            .placedForEELS(at: context.clear)
            .onChange(of: Shown(view: room.state.mapView, size: size), initial: true) {
                if let state = PadEDSZoom.pane(for: room.state.mapView, now: context.zoom.state, in: size) { context.zoom.update { $0 = state } }
            }
            .onChange(of: context.zoom.state) {
                if let view = PadEDSZoom.maps(for: context.zoom.state, now: room.state.mapView, in: size) { room.state.mapView = view }
            }
    }

    private struct Shown: Equatable {
        let view: MapViewTransform
        let size: CGSize
    }
}

private extension View {
    /// This view at `place` of a picture's view.
    func placedForEELS(at place: CGRect) -> some View {
        frame(width: max(0, place.width), height: max(0, place.height))
            .offset(x: place.minX, y: place.minY)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
