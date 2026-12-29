//
//  RoomStates.swift
//  Role: the centre of the window while a file opens, before there is one, and when it could not be read: the suite's shared screens
//        (ShellStates) with this app's words. One table holds each room's words, so the rooms read alike and a test can read them.
//

import ShellStates
import SwiftUI
import TEMCore
import TEMSession

/// A room's words while it has no file, and the drawing of what will stand in it.
nonisolated struct EmptyRoom: Equatable {
    let title: String
    let text: String
    let action: String
    let drawing: StateDrawing
    /// What the inspector's two tabs will hold. Said of the place, not of the file, so both are true before a file and while one opens.
    let settings: String
    let info: String

    static let eels = EmptyRoom(title: "No EELS spectrum image open",
                                text: "Open a spectrum image, a line scan or a spectrum that holds an EELS signal: GMS .dm3 or .dm4, Velox .emd, TIA .ser, HyperSpy .hspy or .msa.",
                                action: "Open EELS Spectrum Image…", drawing: .spectrum,
                                settings: "The thickness map, the edges and the fit are set here.",
                                info: "The file, its grid and its energy axis appear here.")
    static let patterns = EmptyRoom(title: "No EBSD dataset open",
                                    text: "Open an h5ebsd pattern file (kikuchipy, Bruker, EDAX or Oxford H5OINA), or try the demo dataset from the Help menu.",
                                    action: "Open EBSD Dataset…", drawing: .scan,
                                    settings: "The display of the scan and its patterns, and their processing, are set here.",
                                    info: "The file, its scan and its detector appear here.")
    static let indexing = EmptyRoom(title: "No EBSD dataset open",
                                    text: "Open an h5ebsd pattern file to index its scan, or try the nickel scan from the Help menu's demo data.",
                                    action: "Open EBSD Dataset…", drawing: .scan,
                                    settings: "The phases, the geometry and the method of indexing are set here.",
                                    info: "The file and the indexing run appear here.")
    static let maps = EmptyRoom(title: "No orientation map open",
                                text: "Open an indexed map (.ang, .ctf, an .h5oina saved without patterns, or orix's .h5) or an EBSD pattern file that carries one, "
                                    + "or try the demo map from the Help menu.",
                                action: "Open Orientation Map…", drawing: .map,
                                settings: "What the map shows, its grains and its texture are set here.",
                                info: "The map, its phases and how its colours are made appear here.")
}

/// A room without a file: what belongs here, and the one button that opens it.
struct EmptyRoomScreen: View {
    let room: EmptyRoom
    let open: () -> Void

    var body: some View {
        EmptyScreen(room.title, text: room.text, drawing: room.drawing, action: StateAction(room.action, perform: open))
    }
}

/// The inspector while the room has nothing to set or to list: what this place is for. The centre says what to open, or what is opening.
struct InspectorPlaceholder: View {
    private let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.vertical, 32)
            .accessibilityIdentifier("inspector.placeholder")
    }
}

/// A file on its way: its name, what is done now, from two seconds on the time it has taken, and Stop.
struct OpeningScreen: View {
    let name: String
    /// Nil before the read has begun: no clock then.
    let since: Date?
    var stage: OpenStage?
    let drawing: StateDrawing
    /// Esc stops, as in the rooms whose centre this fills.
    var answersKeys = false
    let stop: (() -> Void)?
    @State private var appearedAt = Date.now

    init(_ file: OpeningFile, room: EmptyRoom, stop: @escaping () -> Void) {
        name = file.name
        since = file.since
        drawing = room.drawing
        answersKeys = true
        self.stop = stop
    }

    init(_ item: OpenItem, stop: @escaping () -> Void) {
        name = item.url.lastPathComponent
        since = item.openingSince
        stage = item.openStage
        drawing = .image
        self.stop = item.openingSince == nil ? nil : stop
    }

    var body: some View {
        TimelineView(.periodic(from: since ?? appearedAt, by: 1)) { tick in
            LoadingScreen("Opening \(name)", stage: OpeningStatus.line(stage: stage, elapsed: since.map { tick.date.timeIntervalSince($0) } ?? 0),
                          drawing: drawing, answersKeys: answersKeys, stop: stop)
        }
    }
}

extension AppState {
    /// The room on screen shows a file on its way in place of its data. The image rooms' line is quiet meanwhile.
    var isOpenShownInCentre: Bool {
        switch navigation.workspaceArea {
        case .eels: eels.opening != nil
        case .patterns, .indexing: ebsd.opening != nil
        case .maps: maps.opening != nil
        case .image, .fft, .diffraction, .edx: false
        }
    }
}

/// The same over the image already shown, which stays if the read fails. The plate comes with the words, not before them: a quick read
/// would otherwise flash.
struct OpeningOverImage: View {
    let item: OpenItem
    let stop: () -> Void
    @State private var isShown = false

    var body: some View {
        OpeningScreen(item, stop: stop)
            .background(.regularMaterial.opacity(isShown ? 1 : 0))
            .task {
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.25)) { isShown = true }
            }
    }
}

/// A file in the list that could not be read again.
struct UnreadableScreen: View {
    /// Kept: the screen speaks each new problem once, and one made in `body` is new at every redraw.
    @State private var problem: Problem
    private let actions: [WayOut: () -> Void]

    init(name: String, failure: String, actions: [WayOut: () -> Void]) {
        _problem = State(initialValue: Self.problem(name: name, failure: failure))
        self.actions = actions
    }

    nonisolated static func problem(name: String, failure: String) -> Problem {
        Problem(title: "Can't read \(name)", reason: failure, waysOut: [.tryAgain, .chooseFile, .close])
    }

    var body: some View {
        ProblemScreen(problem, actions: actions)
    }
}

/// The EELS room between the file and its first map: the map on its way, why there is none, or that it was stopped.
struct FirstMapScreen: View {
    let session: EELSSession

    /// What the first map shows: a file with only a core loss has no thickness, its map is the total counts.
    nonisolated static func subject(onlyCoreLoss: Bool) -> String { onlyCoreLoss ? "total counts" : "thickness" }

    /// Any stage may have been the one refused, so the button says what it does, not "Try Again".
    nonisolated static let makeTheMap = "Make the Map"

    var body: some View {
        let subject = Self.subject(onlyCoreLoss: session.onlyCoreLoss)
        if let failure = session.failure {
            NoMapScreen(failure: failure) { session.mapAgain() }
                .id(failure)
        } else if session.isComputing {
            LoadingScreen(session.computingStage == .thickness ? "Mapping the \(subject)" : EELSStage.spinnerLabel(session.computingStage),
                          drawing: .map) { session.stop() }
        } else {
            EmptyScreen("No map yet", text: "Mapping the \(subject) was stopped.", drawing: .map,
                        action: StateAction(Self.makeTheMap, isNextStep: false) { session.mapAgain() })
        }
    }
}

private struct NoMapScreen: View {
    @State private var problem: Problem
    private let makeMap: () -> Void

    init(failure: String, makeMap: @escaping () -> Void) {
        _problem = State(initialValue: Problem(title: "No map yet", reason: failure, waysOut: [.other(FirstMapScreen.makeTheMap)]))
        self.makeMap = makeMap
    }

    var body: some View {
        ProblemScreen(problem, actions: [.other(FirstMapScreen.makeTheMap): makeMap])
    }
}
