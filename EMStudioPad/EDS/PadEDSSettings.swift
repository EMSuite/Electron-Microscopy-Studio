//
//  PadEDSSettings.swift
//  Role: the EDS room's settings on iPad, those of the step on screen: the periodic table and the file under Elements, the maps under Maps, the
//        method under Composition. The sections are the Mac's.
//

import ShellInspector
import ShellSpectroscopy
import SwiftUI

struct PadEDSSettings: View {
    let room: PadEDS

    var body: some View {
        EDXRoomSettings(session: room.session, state: room.state, actions: room.appState.edxActions, parts: room.step.settings)
        if room.step == .elements {
            InspectorSection("File") {
                InspectorActionRow {
                    Button("Start Over\u{2026}") { room.appState.requestStartOver() }
                        .disabled(!room.appState.canStartOver)
                        .accessibilityIdentifier("pad.eds.startOver")
                    Button("Close File") { room.close() }
                        .accessibilityIdentifier("pad.eds.close")
                }
            }
            // Long lists of what the file says: below what can be done with it.
            SEMEDSInfo(state: room.appState.semEDS)
            EDXRoomInfo(session: room.session)
        }
    }
}

private extension PadEDSStep {
    var settings: Set<EDXRoomSettings.Part> {
        switch self {
        case .elements: [.elements]
        case .maps: [.maps, .tools]
        case .composition: [.quantification]
        }
    }
}
