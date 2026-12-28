//
//  ResultsReportSheet.swift
//  Role: the Results tray's Report… (#1313; design export-and-reports §4, D-SEM-103): what goes in the SEM session's report, its format
//        and title, and Export, which closes the sheet and opens the save panel (`ResultsTrayHost`). A checkbox per part of the report with
//        what it holds beside it, as 4DSTEM Studio's Figure section has. The PDF embeds every figure and the Markdown links the
//        exported files, so the format says it. The choices are `ResultsTrayState`'s and stay for the next report.
//

import ShellLayout
import SwiftUI
import TEMCore

struct ResultsReportSheet: View {
    let rows: [SEMSessionRow]
    @Bindable var state: ResultsTrayState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let outline = SEMSessionReport.outline(rows)
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Title", text: $state.reportTitle, prompt: Text(SEMSessionReport.defaultTitle(rows)))
                        .accessibilityIdentifier("results.report.title")
                    Picker("Format", selection: $state.reportFormat) {
                        ForEach(SEMSessionReport.Format.allCases, id: \.self) { format in Text(format.title).tag(format) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("results.report.format")
                    Toggle("Name me in the report", isOn: $state.reportNamesAuthor)
                        .accessibilityIdentifier("results.report.author")
                }
                Section {
                    ForEach(SEMSessionReport.Section.allCases) { section in
                        Toggle("\(section.title) · \(outline[section] ?? 0)",
                               isOn: Binding(get: { state.includes(section) }, set: { state.setIncludes(section, $0) }))
                            .accessibilityIdentifier("results.report.include.\(section.rawValue)")
                    }
                } header: {
                    Text("Include")
                } footer: {
                    Text(state.reportSections.isEmpty ? "Tick a part to put in the report." : ResultsReportFormat.reportNote)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("results.report.cancel")
                Button(ResultsReportFormat.exportTitle) {
                    state.exportsReportAfterSheet = true
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(state.reportSections.isEmpty)
                .accessibilityIdentifier("results.report.export")
            }
            .controlSize(.large)
            .padding()
        }
        .frame(width: LayoutPolicy.readableWidth)
    }
}

// MARK: - Words

nonisolated enum ResultsReportFormat {
    static let exportTitle = "Export Report…"
    static let exportHelp = "Every SEM result and exported figure of this session, with its parameters and methods, as one file"
    static let reportNote = "Every figure the SEM rooms exported this session with its parameters, the methods with their literature and the reference package each port is held to, and the versions. The PDF draws the figures; the Markdown links the exported files."

    /// "16:42:10"; empty when the session logged none.
    static func time(_ date: Date?) -> String { date?.formatted(date: .omitted, time: .standard) ?? "" }

    /// A method's sentence, its literature and its reference package.
    static func methodNote(_ method: SEMMethod) -> String {
        method.sentence + " " + method.references.joined(separator: "; ") + ". Parity reference: " + method.parityReference + "."
    }

    /// Where a row is changed.
    static func owner(_ row: SEMSessionRow) -> String {
        row.kind == .export ? "Written by the room named in From; export again there." : "Change it in the \(row.kind.room) room."
    }
}
