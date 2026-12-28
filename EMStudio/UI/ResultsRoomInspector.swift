#if os(macOS)
//
//  ResultsRoomInspector.swift
//  Role: the Results room's inspector content,
//        mounted by `WorkspaceInspector`'s Settings and Info switches.
//        Settings: Show (one switch per group) and Session (the Image room's tail: where the marks are kept, Save to Session).
//        Info: Result (the selected row: its name, value, source, record, its method — the producer's sentence —
//        and every number with its unit as the CSV names it) and Source Image (the file, its size and calibration).
//
//  COST (design estimates, unverified on screen): Show 44 + 2 × 34 = 112 + 12; Session ~90 + 12 — about 226 pt,
//  inside the 570 pt of a 915 × 640 window.
//
//  SKILL NOTES (swiftui-macos): observation.md "State Capture at Body Level" — the ledger is read once per body;
//  accessibility.md — every switch carries its title.
//

import ShellInspector
import SwiftUI
import TEMCore
import TEMSession

/// The room's Settings tab content.
struct ResultsRoomSettings: View {
    let item: OpenItem
    @Environment(AppState.self) private var appState

    var body: some View {
        let state = appState.resultsRoom
        let rows = appState.resultRows(of: item)
        InspectorSection("Show") {
            ForEach(ResultRow.Group.allCases, id: \.self) { group in
                InspectorRow("\(ResultsFormat.title(group)) · \(rows.filter { $0.group == group }.count)") {
                    Toggle(ResultsFormat.title(group), isOn: Binding(get: { state.isShown(group) },
                                                                     set: { state.setShown(group, $0) }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .accessibilityIdentifier("results.show.\(group.rawValue)")
                }
            }
        }
        InspectorSection("Session") {
            ImageRoomSessionTail(item: item)
        }
    }
}

/// The room's Info tab content: the selected result, then the image it was measured on.
struct ResultsRoomInfo: View {
    let item: OpenItem
    private var image: CalibratedImage { item.session.imageOrBlank }
    @Environment(AppState.self) private var appState

    var body: some View {
        let state = appState.resultsRoom
        let rows = appState.resultRows(of: item)
        InspectorSection("Result") {
            if let row = state.selected(in: rows) {
                let value = ResultsFormat.value(row, x: image.x, y: image.y)
                InspectorValueRow("Result", row.label)
                InspectorValueRow("Value", value)
                InspectorValueRow("Source", ResultsFormat.source(row, imageWidth: image.width, imageHeight: image.height))
                InspectorValueRow("Record", ResultsFormat.record(row))
                InspectorValueRow("Method", ResultsFormat.badge(row))
                InspectorNote(ResultsFormat.validation(row))
                ForEach(Array(row.entries.enumerated()), id: \.offset) { _, entry in
                    let field = ResultsFormat.field(entry)
                    InspectorValueRow(field.name, field.text, mono: true)
                }
                InspectorNote("Remove it in \(ResultsFormat.owner(row.group)).")
            } else {
                InspectorNote(state.selection.count > 1 ? ResultsFormat.severalSelected : ResultsFormat.noSelection)
            }
        }
        InspectorSection("Source Image") {
            InspectorValueRow("File", image.fileName)
            InspectorValueRow("Object", image.source)
            InspectorValueRow("Size", "\(image.width) × \(image.height) px")
            InspectorValueRow("x axis", ImageInfoFormat.axis(image.x))
            InspectorValueRow("y axis", ImageInfoFormat.axis(image.y))
            if !image.notes.isEmpty { InspectorValueRow("Notes", image.notes.joined(separator: "; ")) }
        }
    }
}
#endif // os(macOS) whole file
