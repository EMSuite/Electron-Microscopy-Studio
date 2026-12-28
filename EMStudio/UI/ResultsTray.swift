//
//  ResultsTray.swift
//  Role: the Results tray (#1313, Paul 2026-12-10): one tab of the bottom area in every room, instead of a workspace of its own, so a
//        number just measured is read without leaving the room that made it. Collapsed, the status strip says how many results there
//        are and the newest (`ResultsTrayLine`); open, one native `Table` lists them, a `Section` per kind, with Copy, CSV… and
//        Report… over it (`ResultsTrayPane`). It makes no number and keeps none: the rows are `AppState.resultsTrayRows`, read once per
//        body and handed down as values; what it remembers is `ResultsTrayState`'s.
//
//        A row's method, its numbers and its parameters are the inspector's Info tab (ResultsTrayInfo.swift); the report's choices are
//        a sheet (ResultsReportSheet.swift). KEYS: ↑ ↓ select, ⌘C copies the selected rows. There is no ⌫: a result is removed in the
//        room that made it.
//

import ShellLayout
import SwiftUI
import TEMCore
import TEMSession

/// The tray's tab.
struct ResultsTrayPane: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        let rows = appState.resultsTrayRows
        let state = appState.resultsTray
        VStack(spacing: 0) {
            ResultsTrayHeader(rows: rows, hasReport: SEMSessionLedger.hasRows(appState))
            Divider()
            if rows.isEmpty {
                ContentUnavailableView(ResultsFormat.emptyTitle, systemImage: "tablecells", description: Text(ResultsFormat.emptyDetail))
            } else {
                ResultsTrayTable(sections: ResultsTraySection.sections(rows), state: state)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("results.tray")
    }
}

/// How many results there are, and what can be done with them. A button is there while there is something it writes.
private struct ResultsTrayHeader: View {
    @Environment(AppState.self) private var appState
    let rows: [ResultsTrayRow]
    let hasReport: Bool

    var body: some View {
        HStack(spacing: LayoutPolicy.inspectorRowSpacing) {
            Text(ResultsFormat.count(rows.count))
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .accessibilityIdentifier("results.header")
            Spacer(minLength: LayoutPolicy.inspectorRowSpacing)
            if !rows.isEmpty {
                Button("Copy") {
                    SystemPaneTextWriter().write(ResultsTrayRow.copyText(appState.resultsTray.copied(rows)))
                }
                .help("Copy the selected rows, or every row when none is selected")
                .accessibilityIdentifier("results.copy")
            }
            // The file's own measurements: not under the rows of a spectrum image that is no open item.
            if appState.trayMeasurements.image != nil, ExportSnapshot.availability(of: appState).results {
                Button("CSV…") { ExportPanels.exportResults(appState: appState) }
                    .help("Save every measurement of this file with its exact numbers")
                    .accessibilityIdentifier("results.csv")
            }
            if hasReport {
                Button("Report…") { appState.resultsTray.showsReport = true }
                    .help(ResultsReportFormat.exportHelp)
                    .accessibilityIdentifier("results.report")
            }
        }
        .controlSize(.large)
        .padding(.horizontal, LayoutPolicy.infobarHorizontalPadding)
        .frame(height: LayoutPolicy.touchRowHeight)
    }
}

/// The native table: a `Section` per kind of result, one row per result, the selection the state's.
private struct ResultsTrayTable: View {
    let sections: [ResultsTraySection]
    @Bindable var state: ResultsTrayState

    var body: some View {
        Table(of: ResultsTrayRow.self, selection: $state.selection) {
            TableColumn("Measurement") { row in
                Text(row.label)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .accessibilityLabel(row.spoken)
                    .accessibilityIdentifier("results.row.\(row.id)")
            }
            .width(min: 110, ideal: 170)
            TableColumn("Value") { row in
                Text(row.value)
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(row.value)
            }
            .width(min: 120, ideal: 280)
            TableColumn("±") { row in
                Text(row.uncertainty)
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .width(min: 50, ideal: 110)
            TableColumn("From") { row in
                Text(row.from)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(row.from)
            }
            .width(min: 90, ideal: 200)
        } rows: {
            ForEach(sections) { section in
                Section(section.title) {
                    ForEach(section.rows) { row in TableRow(row) }
                }
            }
        }
        .onCopyCommand { copied() }
        .accessibilityIdentifier("results.table")
    }

    /// ⌘C: the selected rows, in table order; nothing when nothing is selected.
    private func copied() -> [NSItemProvider] {
        let rows = sections.flatMap(\.rows).filter { state.selection.contains($0.id) }
        guard !rows.isEmpty else { return [] }
        return [NSItemProvider(object: ResultsTrayRow.copyText(rows) as NSString)]
    }
}

/// The collapsed tray, in the status strip while the bottom area is shut and nothing runs: the tab in front when it is a room's table,
/// then the results, each a button that opens the area on it.
struct ResultsTrayLine: View {
    /// The bottom area's tabs, by id and title.
    let tabs: [(id: ProcessPaneID, title: String)]
    @Environment(AppState.self) private var appState

    var body: some View {
        let panels = appState.navigation.panels
        if !panels.showProcessArea {
            let rows = appState.resultsTrayRows
            let words = ResultsTrayRow.line(count: rows.count, newest: appState.resultsTray.newest(in: rows))
            HStack(spacing: LayoutPolicy.infobarItemSpacing) {
                if let table = tabs.first(where: { $0.id == panels.selectedProcessPane }), ![.output, ResultsTrayState.paneID].contains(table.id) {
                    Button(table.title) { panels.selectProcessPane(table.id) }
                        .fixedSize()
                        .accessibilityIdentifier("results.line.table")
                }
                Button { panels.selectProcessPane(ResultsTrayState.paneID) } label: {
                    Text(words)
                        .monospacedDigit()
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .help("Show the results (⌘5)")
                .accessibilityLabel(words)
                .accessibilityIdentifier("results.line")
            }
        }
    }
}

/// What the tray needs from the window whether it is open or not: the newest result followed, and the report's sheet.
struct ResultsTrayHost: ViewModifier {
    @Environment(AppState.self) private var appState

    private struct Listed: Equatable {
        let file: UUID?
        let ids: [String]
    }

    func body(content: Content) -> some View {
        @Bindable var state = appState.resultsTray
        content
            .onChange(of: Listed(file: appState.openItems.selected?.id, ids: appState.resultsTrayRows.map(\.id)), initial: true) { _, listed in
                state.follow(listed.ids, of: listed.file)
            }
            .sheet(isPresented: $state.showsReport, onDismiss: exportReport) {
                ResultsReportSheet(rows: SEMSessionLedger.rows(of: appState), state: state)
            }
    }

    /// The save panel, once the sheet has gone and only after its Export.
    private func exportReport() {
        guard appState.resultsTray.exportsReportAfterSheet else { return }
        appState.resultsTray.exportsReportAfterSheet = false
        ExportPanels.exportSessionReport(appState: appState)
    }
}
