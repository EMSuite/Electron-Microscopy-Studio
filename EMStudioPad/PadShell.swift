//
//  PadShell.swift
//  Role: the iPad app's first window: the frame the Mac app has (workspaces on the left, the document in the centre), empty
//        until a room is ported. `PadWorkspace` names the workspaces in the Mac app's order.
//  SPDX-License-Identifier: GPL-3.0-only
//

import SwiftUI

/// The workspaces of the Mac app, in its sidebar's order.
enum PadWorkspace: String, CaseIterable, Identifiable {
    case image = "Image"
    case fft = "FFT"
    case diffraction = "Diffraction"
    case eds = "EDS"
    case eels = "EELS"
    case patterns = "Patterns"
    case maps = "Maps"
    case simulation = "Simulation"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .image: "photo"
        case .fft: "waveform"
        case .diffraction: "circle.dotted"
        case .eds: "chart.bar"
        case .eels: "chart.xyaxis.line"
        case .patterns: "square.grid.3x3"
        case .maps: "map"
        case .simulation: "atom"
        }
    }
}

struct PadShell: View {
    @State private var workspace: PadWorkspace? = .image

    var body: some View {
        NavigationSplitView {
            List(PadWorkspace.allCases, selection: $workspace) { item in
                Label(item.rawValue, systemImage: item.systemImage)
                    .tag(item)
            }
            .navigationTitle("Microscopy Studio")
            .accessibilityIdentifier("pad.workspaces")
        } detail: {
            NavigationStack {
                if workspace == .image {
                    PadImageRoom()
                } else {
                    ContentUnavailableView {
                        Label(workspace?.rawValue ?? "Microscopy Studio", systemImage: workspace?.systemImage ?? "sparkles")
                    } description: {
                        Text("This workspace is not on iPad yet.")
                    }
                    .accessibilityIdentifier("pad.detail")
                }
            }
        }
    }
}
