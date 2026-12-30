//
//  PadEDSRoom.swift
//  Role: the EDS room on iPad: the shared iPad frame with the spectrum, the maps, the composition in the tray, the step's settings and the
//        export. The pictures, the results and the words are EMSuiteUI's parts of the Mac's room.
//

import ShellControls
import ShellEDXModel
import ShellPad
import ShellSpectroscopy
import ShellUndo
import SwiftUI
import TEMCore
import TEMSession

struct PadEDSRoom: View {
    @Bindable var room: PadEDS
    let frame: PadFrameState
    let export: PadExport
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        @Bindable var appState = room.appState
        forgetful
            .edxRoomLife(session: room.session, state: room.state, actions: appState.edxActions, openExtensions: EDXOpening.readableExtensions)
            .asksBeforeClosing(appState)
            .followsWindowUndo(room.undo)
            .alert(appState.startOverRequest?.title ?? "", isPresented: Binding($appState.startOverRequest), presenting: appState.startOverRequest) { request in
                Button("Start Over", role: .destructive) { appState.startOver(request) }
                Button("Cancel", role: .cancel) {}
            } message: { Text($0.detail) }
            .onChange(of: room.session.hasImage) { _, hasImage in if !hasImage { room.fileIsGone() } }
    }

    private var framed: some View {
        PadFrame(state: frame, document: document, steps: steps, step: $room.step, stage: stage, sentence: sentence, verb: verb, undo: PadUndo(room.undo)) { context in
            if context.id == Self.mapPane { PadEDSMixPicture(room: room, context: context) } else { PadEDSSpectrum(room: room, context: context) }
        } colourKey: {
            if showsMaps { EDXMixElements(session: room.session, state: room.state) }
        } results: {
            EDXResults(session: room.session)
        } settings: {
            PadEDSSettings(room: room)
        } export: {
            PadEDSExportMenu(room: room, export: export)
        }
    }

    /// What the bottom line says about an export or a failure stands until the person goes on.
    private var forgetful: some View {
        let session = room.session
        return framed
            .onChange(of: room.step) { forget() }
            .onChange(of: room.state.tool) { forget() }
            .onChange(of: session.region) { forget() }
            .onChange(of: session.picks.map(\.symbol)) { forget() }
            .onChange(of: session.isFitting) { forget() }
            // The first composition shows its table; after that the tray stays as the person leaves it.
            .onChange(of: session.fit != nil) { _, hasFit in
                if hasFit, room.step == .composition { withAnimation(reducesMotion ? nil : .smooth) { frame.show(.results) } }
            }
    }

    private func forget() {
        // What did not fit of the kept work is said after the file's own first spectrum and elements have come in.
        if !room.session.isBusy { room.notice = nil }
        export.forget()
    }

    // MARK: What the frame shows

    static let mapPane = "maps", spectrumPane = "spectrum"

    private var showsMaps: Bool { room.step != .elements && room.session.hasImage && !room.session.isSingleSpectrum }

    private var document: PadDocument? {
        guard let source = room.session.source else { return nil }
        let size = "\(source.nx) \u{00D7} \(source.ny) px"
        return PadDocument(name: source.metadata.fileName, detail: room.session.isSingleSpectrum ? "EDS spectrum" : "EDS map, \(size)")
    }

    private var steps: [PadStep<PadEDSStep>] {
        PadEDSStep.allCases.map { step in
            PadStep(id: step, title: step.rawValue, disabledReason: step == .maps && room.session.isSingleSpectrum ? "A single spectrum has no maps." : nil)
        }
    }

    private var stage: PadStage<RegionTool> {
        let spectrum = PadPane(id: Self.spectrumPane, name: "Spectrum", kind: .spectrum, isStill: true, zoom: room.spectrumZoom)
        let results: PadResults = room.step == .composition ? .fitting : .none
        guard showsMaps, let source = room.session.source else {
            return PadStage(panes: [spectrum], tools: [], tool: Bindable(room.state).tool, results: results)
        }
        let maps = PadPane(id: Self.mapPane, name: "Maps", size: CGSize(width: source.nx, height: source.ny), zoom: room.mapZoom)
        return PadStage(panes: [maps, spectrum], tools: RegionTool.allCases.map { $0.pictureTool(room: "edx") }, tool: Bindable(room.state).tool,
                        hasColourKey: true, results: results)
    }

    private var sentence: PadSentence {
        if export.failure == nil, let notice = room.notice { return .check(notice) }
        return export.sentence ?? PadSentence(room.state.sentence(for: room.session))
    }

    private var verb: PadVerb? {
        let session = room.session
        if session.isFitting || session.isChecking || session.mapsState == .running { return PadVerb("Stop", isQuiet: true) { session.stop() } }
        // A fit follows every change by itself, so there is nothing to press while one is shown.
        guard session.fit == nil, !session.isOpening else { return nil }
        let isSearching = session.autoID == .running && !session.canQuantify
        return PadVerb("Quantify", disabledReason: isSearching ? "Auto ID is still looking for elements." : session.quantifyBlocker) { room.quantify() }
    }
}

extension PadSentence {
    /// The room's own line in the frame's words.
    init(_ said: EDXRoomSentence) {
        let status: Status = switch said.status {
        case .empty: .empty
        case .result: .result
        case .check: .check
        case .working: .working(nil)
        }
        self.init(status, said.title, detail: said.detail)
    }
}

private extension Binding where Value == Bool {
    /// Whether there is a question; false takes it away.
    init(_ question: Binding<StartOverRequest?>) {
        self.init(get: { question.wrappedValue != nil }, set: { if !$0 { question.wrappedValue = nil } })
    }
}
