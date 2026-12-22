//
//  ResultsTrayInfo.swift
//  Role: the selected result in the inspector's Info tab, over the room's own facts, while the Results tray is open with one row
//        selected (#1313): what the row says, the method that made it and every number or parameter behind it. A measurement of the file
//        shows its record and each quantity with the unit the CSV names; an SEM result its time, its parameters, its methods with their
//        literature and the file it came from. The words of trust are the producers' (`ResultRow.Product`, `SEMMethod`), none is written here.
//

import ShellInspector
import SwiftUI
import TEMCore
import TEMSession

struct ResultsTrayInfo: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if appState.showsProcessPane(ResultsTrayState.paneID), let id = appState.resultsTray.selectedID {
            if let row = appState.trayMeasurements.rows.first(where: { $0.id == id }) {
                InspectorSection("Result") { MeasurementInfo(row: row, item: appState.openItems.selected) }
            } else if let row = SEMSessionLedger.rows(of: appState).first(where: { $0.id == id }) {
                InspectorSection("Result") { SessionResultInfo(row: row) }
            }
        }
    }
}

private struct MeasurementInfo: View {
    let row: ResultRow
    /// The selected file; nil for a spectrum image with no picture.
    let item: OpenItem?
    /// Read from the item, never stored (macTEM#574, `ImagePane.image`).
    private var image: CalibratedImage? { item?.session.image }

    var body: some View {
        InspectorValueRow("Result", row.label)
        InspectorValueRow("Value", ResultsFormat.value(row, x: image?.x, y: image?.y))
        InspectorValueRow("From", ResultsFormat.source(row, imageWidth: image?.width ?? 0, imageHeight: image?.height ?? 0))
        InspectorValueRow("Record", ResultsFormat.record(row))
        InspectorValueRow("Method", ResultsFormat.badge(row))
        InspectorNote(ResultsFormat.validation(row))
        ForEach(Array(row.entries.enumerated()), id: \.offset) { _, entry in
            let field = ResultsFormat.field(entry)
            InspectorValueRow(field.name, field.text, mono: true)
        }
        InspectorNote("Remove it in \(ResultsFormat.owner(row.group)).")
    }
}

private struct SessionResultInfo: View {
    let row: SEMSessionRow

    var body: some View {
        InspectorValueRow("Result", row.label)
        InspectorValueRow("Value", row.value)
        InspectorValueRow("From", row.source)
        if row.time != nil { InspectorValueRow("Time", ResultsReportFormat.time(row.time)) }
        ForEach(Array(row.fields.enumerated()), id: \.offset) { _, field in
            InspectorValueRow(field.name, field.value)
        }
        ForEach(row.methods) { method in
            InspectorValueRow("Method", method.title)
            InspectorNote(ResultsReportFormat.methodNote(method))
        }
        if let file = row.file {
            InspectorValueRow("File", file.lastPathComponent)
            InspectorActionRow {
                Button("Show in Finder") { DatasetLocationActions.reveal(url: file) }
                    .accessibilityIdentifier("results.session.reveal")
            }
        }
        InspectorNote(ResultsReportFormat.owner(row))
    }
}
