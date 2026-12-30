//
//  PadScanSettings.swift
//  Role: the settings of the steps Patterns and Index on iPad: the Mac's own sections, with what the map shows on top.
//

import ShellControls
import ShellInspector
import SwiftUI
import TEMCore
import TEMSession

struct PadScanSettings: View {
    let room: PadMaps

    var body: some View {
        if let document = room.patterns.document {
            if room.step == .patterns {
                PadScanMapRows(session: room.patterns)
                PatternsProcessingSections(session: room.patterns, dataset: document.dataset, hasPatternSwitch: false)
                PadContrastSection(presentation: room.patterns.mapPresentation, title: "Map Contrast")
                PadContrastSection(presentation: room.patterns.patternPresentation, title: "Pattern Contrast")
                PatternsSimulationSection(session: room.patterns)
                InspectorSection("Dataset", startsExpanded: false) {
                    ForEach(EBSDBrowsing.infoRows(document.dataset, fileName: document.fileName, phases: document.crystalMap?.phases)) { InspectorValueRow($0.label, $0.value) }
                }
                InspectorActionRow {
                    Button("Close Scan") { PendingEdits.run { room.close() } }.accessibilityIdentifier("pad.patterns.close")
                }
            } else {
                PadRunMapRows(room: room)
                IndexingPhasesSection(session: room.indexing)
                IndexingMethodSection(session: room.indexing)
                switch room.indexing.method {
                case .hough: IndexingHoughSection(session: room.indexing)
                case .dictionary:
                    IndexingDictionarySection(session: room.indexing)
                    IndexingRefineSection(session: room.indexing)
                }
                IndexingSimulationSection(session: room.indexing)
                IndexingCalibrationSection(session: room.indexing, dataset: document.dataset) { room.step = .patterns }
            }
        }
    }
}

private struct PadScanMapRows: View {
    let session: EBSDSession

    var body: some View {
        InspectorSection("Map") {
            InspectorRow("Show") {
                Picker("Map", selection: Binding(get: { session.mapChoice }, set: { session.showMap($0) })) {
                    ForEach(PatternsRoomState.mapMenu(session.virtualGrid, hasMix: false), id: \.self) { entry in
                        switch entry {
                        case .map(let choice, let title): Text(title).tag(choice)
                        case .divider: Divider()
                        }
                    }
                }
                .labelsHidden()
                .fixedSize()
                .disabled(session.virtualImages == nil)
                .accessibilityIdentifier("pad.patterns.map.choice")
            }
            if session.mapChoice == .imageQuality || session.mapChoice == .dotProduct {
                InspectorNote(EBSDSession.qualityNote(ofProcessed: session.qualityOfProcessed))
            }
        }
    }
}

private struct PadRunMapRows: View {
    let room: PadMaps

    var body: some View {
        let session = room.indexing
        InspectorSection("Map Colour") {
            if session.result == nil {
                InspectorNote("The map takes its colours as the points are indexed.")
            } else {
                InspectorRow("Colour by") {
                    Picker("Colour by", selection: Binding(get: { session.layer }, set: { session.setLayer($0) })) {
                        ForEach(session.availableLayers) { Text(verbatim: $0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityIdentifier("pad.index.layer")
                }
                IndexingLegend(session: session)
                if !session.isIndexing {
                    InspectorActionRow {
                        Button(session.method == .dictionary && session.refinesAfterIndexing && session.refinesAlone ? "Refine Again" : "Index Again from the Start") { PendingEdits.run { room.runAgain() } }
                            .disabled(!session.canIndex)
                            .accessibilityIdentifier("pad.index.again")
                    }
                }
            }
        }
    }
}
