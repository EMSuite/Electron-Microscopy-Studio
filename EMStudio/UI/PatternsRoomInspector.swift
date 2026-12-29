//
//  PatternsRoomInspector.swift
//  Role: the Patterns room's inspector content, mounted by `WorkspaceInspector`'s Settings and Info switches, in the Image room's order
//        (control placement §2; design §4; processing: pattern-processing.md §3): Calibration (the geometry the file states, as value rows), Display (`PaneDisplaySection`: a Map · Pattern
//        switch over the picked picture's colormap, window, gamma and scale bar, so the two keep their own contrast), Virtual images (the detector grid, the map's image, the colour mix, the tiles pane), the processing stages (`PatternsProcessingSections`),
//        Simulation (the Kikuchi overlay, `PatternsSimulationOverlay.swift`). Info: what the file is (design §5). Presentation only: the rows are
//        `EBSDBrowsing`'s (TEMCore), the state `EBSDSession`'s (TEMSession).
//

import ShellControls
import ShellInspector
import ShellLayout
import SwiftUI
import TEMCore
import TEMSession

struct PatternsRoomSettings: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        let session = appState.ebsd
        if let dataset = session.dataset {
            InspectorSection("Calibration") {
                ForEach(EBSDBrowsing.calibrationRows(dataset, phases: session.document?.crystalMap?.phases)) { row in
                    InspectorValueRow(row.label, row.value)
                        .accessibilityIdentifier("patterns.calibration.\(row.key)")
                }
                InspectorNote("The file's own values. The projection centre is shown in the Bruker convention, as kikuchipy stores it.")
            }
            PaneDisplaySection(map: session.mapPresentation, pattern: session.patternPresentation, room: "patterns",
                               mapColormapID: "patterns.colormap", patternColormapID: "patterns.pattern.colormap")
            PatternsVirtualImagesSection(session: session, dataset: dataset)
            PatternsProcessingSections(session: session, dataset: dataset)
            PatternsSimulationSection(session: session)
        } else {
            ContentUnavailableView("No EBSD dataset open", systemImage: "square.grid.3x3.square",
                                   description: Text("Open an h5ebsd pattern file to browse its patterns. Its controls appear here."))
        }
    }
}

/// Virtual images (design §4, north star F1): the detector grid, which image the map shows, the three tiles of the colour mix, the tiles pane.
struct PatternsVirtualImagesSection: View {
    let session: EBSDSession
    let dataset: EBSDDataset

    /// The grids offered: the whole detector, 3 x 3, 5 x 5 (kikuchipy's default), 7 x 7; one the pattern is too small for is left out.
    private var grids: [Int] { [1, 3, 5, 7].filter { $0 <= min(dataset.patternRows, dataset.patternColumns) } }

    var body: some View {
        let landed = session.virtualImages != nil
        InspectorSection("Virtual images") {
            SegmentedPicker(label: "Grid", items: grids.map { n in (n, .title(n == 1 ? "1" : "\(n) × \(n)", help: n == 1 ? "The whole detector: the virtual BSE" : "The detector cut into \(n) by \(n) tiles")) },
                            selection: Binding(get: { session.virtualGrid.rows }, set: { session.setVirtualGrid(VirtualBSEGrid($0)) }))
                .accessibilityIdentifier("patterns.grid")
            InspectorRow("Map") {
                Picker("Map", selection: Binding(get: { session.mapChoice }, set: { session.showMap($0) })) {
                    ForEach(PatternsRoomState.mapMenu(session.virtualGrid, hasMix: session.hasMix), id: \.self) { entry in
                        switch entry {
                        case .map(let choice, let title): Text(title).tag(choice)
                        case .divider: Divider()
                        }
                    }
                }
                .labelsHidden()
                .disabled(!landed)
                .help(landed ? "The image the scan map draws" : "Waiting for the pass over the scan")
                .accessibilityIdentifier("patterns.map.choice")
            }
            if session.mapChoice == .imageQuality || session.mapChoice == .dotProduct {
                InspectorNote(EBSDSession.qualityNote(ofProcessed: session.qualityOfProcessed))
            }
            if session.virtualGrid.tileCount > 1 {
                ForEach(Array(["Red", "Green", "Blue"].enumerated()), id: \.offset) { channel, name in
                    InspectorRow(name) {
                        Picker(name, selection: Binding(get: { session.mixTiles[channel] }, set: { session.setMixTile($0, channel: channel) })) {
                            Text("None").tag(VirtualBSETile?.none)
                            ForEach(session.virtualGrid.tiles) { tile in Text(tile.label).tag(VirtualBSETile?.some(tile)) }
                        }
                        .labelsHidden()
                        .disabled(!landed)
                        .help("The tile summed into the \(name.lowercased()) channel of the colour mix")
                        .accessibilityIdentifier("patterns.mix.\(name.lowercased())")
                    }
                }
                InspectorNote(session.hasMix ? "The colour mix: each channel normalised to its median and spread, then the three rescaled together (kikuchipy)."
                              : "Pick a tile for each of red, green and blue to see the colour mix on the map.")
            }
            InspectorRow("Tiles") {
                Toggle("Show the tiles", isOn: Binding(get: { session.showsTiles }, set: { session.showsTiles = $0 }))
                    .toggleStyle(.switch).labelsHidden()
                    .help("Every tile's image in a pane under the map; a click makes it the map")
                    .accessibilityIdentifier("patterns.tiles")
            }
        }
    }
}

struct PatternsRoomInfo: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        let session = appState.ebsd
        if let document = session.document {
            InspectorSection("Dataset") {
                ForEach(EBSDBrowsing.infoRows(document.dataset, fileName: document.fileName, phases: document.crystalMap?.phases)) { row in
                    InspectorValueRow(row.label, row.value)
                }
                if document.dataset.format == .generated {
                    InspectorNote("A generated demo dataset, not data: six grains of cosine bands with fixed-seed noise.")
                } else {
                    InspectorNote(session.processed == nil ? "Patterns are as the file stores them; Process runs the Processing stages over the scan."
                                  : "The scan is processed in memory; the file is unchanged.")
                }
            }
        } else {
            ContentUnavailableView("No EBSD dataset open", systemImage: "square.grid.3x3.square",
                                   description: Text("The file, its scan and its detector appear here."))
        }
    }
}
