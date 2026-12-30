//
//  PadEELSSettings.swift
//  Role: the EELS room's settings on iPad, those of the step on screen: the maps and the processing under Thickness, the periodic table, the
//        windows of the edge in hand and the file under Edges, the maps and the fit under Fit. The sections are the Mac's.
//

import ShellControls
import ShellInspector
import ShellUndo
import SpectroEELS
import SwiftUI
import TEMCore
import TEMSession

struct PadEELSSettings: View {
    let room: PadEELS

    var body: some View {
        let session = room.session
        switch room.step {
        case .thickness:
            EELSMapsSection(session: session, state: room.state)
            EELSProcessingSection(session: session)
            if session.workingCoreLoss == nil {
                file
                info
            }
        case .edges:
            EELSEdgesSection(session: session) { room.changeWindows(.change(.windows)) { session.resetAllWindows() } }
            file
            if let edge = room.chosenEdge { PadEELSWindowsSection(room: room, edge: edge) }
            info
        case .fit:
            EELSMapsSection(session: session, state: room.state)
            EELSFittingSection(session: session)
        }
    }

    private var file: some View {
        InspectorSection("File") {
            InspectorActionRow {
                Button("Start Over\u{2026}") { room.appState.requestStartOver() }
                    .disabled(!room.appState.canStartOver)
                    .accessibilityIdentifier("pad.eels.startOver")
                Button("Close File") { room.close() }
                    .accessibilityIdentifier("pad.eels.close")
            }
        }
    }

    private var info: some View { EELSRoomInfo().environment(room.appState) }
}

/// The windows of the edge in hand as numbers, for an energy a finger does not hit.
private struct PadEELSWindowsSection: View {
    let room: PadEELS
    let edge: CoreLossEdge

    var body: some View {
        let windows = room.session.windows(for: edge), title = EELSFitCompute.title(edge)
        InspectorSection("\(title) Windows") {
            row("Background from", windows.background.lowerBound, .backgroundLower)
            row("Background to", windows.background.upperBound, .backgroundUpper)
            row("Signal from", windows.signal.lowerBound, .signalLower)
            row("Signal to", windows.signal.upperBound, .signalUpper)
            InspectorActionRow {
                Button("Reset \(title)") { room.changeWindows(.change(.windows)) { room.session.resetWindows(for: edge) } }
                    .accessibilityIdentifier("pad.eels.windows.resetEdge")
            }
        }
    }

    /// A typed end stops where a dragged one does.
    private func row(_ name: String, _ value: Double, _ handle: EELSEdgeWindows.Handle) -> some View {
        InspectorRow(name) {
            OptionalNumericField(title: name, value: value, format: FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...6)),
                                 unit: "eV", prompt: "") { typed in
                guard let core = room.session.plot?.core else { return }
                let now = room.session.windows(for: edge)
                room.changeWindows(.change(.windows)) { room.session.setWindows(now.moved(handle, by: typed - value, within: core.range), for: edge) }
            }
            .accessibilityIdentifier("pad.eels.window.\(handle)")
        }
    }
}

extension UndoThing {
    static let windows = UndoThing("Windows", many: "Windows")
}
