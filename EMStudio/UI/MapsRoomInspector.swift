//
//  MapsRoomInspector.swift
//  Role: the Maps room's inspector content, mounted by `WorkspaceInspector`'s Settings and Info switches, in the design's map-room order
//        (orientation-maps-room.md §4): Maps (which result the map is, a Source pop-up when the room holds several, D-SEM-99, and what
//        the layer the map pane's heading picks shows, #1065), Phases (the phases with their colours and point groups), Display (a scalar
//        layer's colormap, window and gamma; the picked point is the Detail panel's since #1089, so its switch went),
//        Misorientation, Grains, Slip and Texture (`MapsRoomAnalysis.swift`). Info: what the map is and how its colours are made (§5). Presentation only: the rows are `MapsRoomFormat`'s,
//        the state `OrientationMapSession`'s.
//

import ShellControls
import ShellInspector
import ShellLayout
import SwiftUI
import TEMCore
import TEMSession

struct MapsRoomSettings: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        let session = appState.maps
        if let document = session.document {
            InspectorSection("Maps") {
                if session.sources.count > 1 {
                    InspectorRow("Source") {
                        Picker("Source", selection: Binding(get: { document.id }, set: { appState.showMapsSource($0) })) {
                            ForEach(session.sources, id: \.id) { held in
                                Text(MapsRoomFormat.sourceTitle(held)).tag(held.id)
                            }
                        }
                        .labelsHidden()
                        .help("Which result the map shows: a map file, the pattern file's own indexing, or the Indexing room's run")
                        .accessibilityIdentifier("maps.source")
                    }
                } else {
                    InspectorValueRow("Source", MapsRoomFormat.sourceWords(document.source))
                        .accessibilityIdentifier("maps.source")
                }
                if let stale = appState.mapsStaleness {
                    InspectorNote(stale).accessibilityIdentifier("maps.source.stale")
                }
                if let offer = appState.mapsIndexingOffer {
                    InspectorNote(offer).accessibilityIdentifier("maps.source.indexingOffer")
                    InspectorActionRow {
                        Button("Show the Indexing Run") { appState.openIndexingInMaps() }
                            .help("The Indexing room's run on this scan, as its Open in Maps shows it")
                            .accessibilityIdentifier("maps.source.showIndexingRun")
                    }
                }
                // The map is chosen in the map pane's heading (#1065); here the one line on what it shows.
                InspectorNote(note(session.layer))
                    .accessibilityIdentifier("maps.layer.note")
            }
            InspectorSection("Phases") {
                // The document's own counts, made once when it was read (#690): counting the map's points here ran on every pass
                // of this body, per phase, while an Indexing run landed (#929).
                let phases = MapsRoomFormat.indexedPhases(document)
                ForEach(phases, id: \.id) { entry in
                    InspectorValueRow(MapsRoomFormat.phaseName(entry.phase, id: entry.id),
                                      MapsRoomFormat.phasePoints(entry.phase, count: document.phaseCounts[entry.id] ?? 0, of: document.size))
                        .accessibilityIdentifier("maps.phase.\(entry.id)")
                }
                if document.notIndexedCount > 0 {
                    InspectorValueRow("Not indexed", MapsRoomFormat.pointsAndShare(document.notIndexedCount, of: document.size))
                        .accessibilityIdentifier("maps.phase.notIndexed")
                }
                if phases.contains(where: { $0.phase.pointGroup == nil }) {
                    InspectorNote("A phase without a known point group has no IPF colours: its points are black.")
                }
            }
            MapsDisplaySection(session: session)
            MapsMisorientationSection(session: session)
            MapsGrainsSection(session: session)
            MapsSlipSection(session: session)
            MapsTextureSection(session: session)
        } else {
            ContentUnavailableView("No orientation map open", systemImage: "map",
                                   description: Text("Open an .ang or .ctf map, an .h5oina saved without patterns, orix's .h5, or an EBSD pattern file that carries one. Its controls appear here."))
        }
    }

    private func note(_ layer: OrientationMapLayer) -> String {
        switch layer {
        case .ipf(let d):
            "The crystal direction along the sample's \(d.rawValue), coloured by the TSL key of each phase's Laue group (orix). Not indexed points are black."
        case .phase: "Each point in its phase's colour, as orix's phase list gives it; not indexed points are white."
        case .property(let name): "The file's \(name) at every point, through the Display section's colormap."
        case .derived(let d): MapsRoomFormat.derivedNote(d, load: appState.maps.loadDirection)
        }
    }
}

/// Display: a scalar layer's colormap, window and gamma (the Image room's rows). The picked point's inset and its switch went with
/// #1089: the point is the Detail panel's Point tab, never over the map. A colour layer has nothing to set here, so the section is
/// left out for it.
struct MapsDisplaySection: View {
    let session: OrientationMapSession

    var body: some View {
        if !session.layer.isColour {
            InspectorSection("Display") {
                ImageRoomDisplayRows(presentation: session.propertyPresentation, colormapID: "maps.colormap")
            }
        }
    }
}

struct MapsRoomInfo: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if let document = appState.maps.document {
            InspectorSection("Map") {
                ForEach(MapsRoomFormat.infoRows(document)) { row in
                    InspectorValueRow(row.label, row.value)
                }
                InspectorNote(MapsRoomFormat.sourceNote(document.source))
            }
        } else {
            ContentUnavailableView("No orientation map open", systemImage: "map",
                                   description: Text("The map, its phases and how its colours are made appear here."))
        }
    }
}
