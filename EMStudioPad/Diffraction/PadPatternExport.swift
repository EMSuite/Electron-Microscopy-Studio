//
//  PadPatternExport.swift
//  Role: the Diffraction room's exports on iPad: the pattern as a figure (PDF, SVG or PNG) with its rings, spots and their spacings, and the
//        rings and spots as a table. The figure, the table and the methods record in both are the Mac app's own.
//

import ShellControls
import ShellExport
import SwiftUI
import TEMBase
import TEMCore
import TEMSession

/// What the figure draws: the choices of the Mac's Export Figure panel, and what they start as there.
struct PadPatternChoices {
    var format = FigureExport.Format.pdf
    var width = FigureStyle.Width.mm90
    var scaleBar: Bool
    var labels = true
    var legend = true
    var table = true
    var fileName = !PadExport.leavesOutFileNames
}

/// The figure on its way: taken when Export is pressed, so that it is what was on screen then, and written once its sheet is gone.
@Observable
final class PadPatternFigure {
    var choices: PadPatternChoices?
    var isChoosing = false
    private(set) var snapshot: DiffractionFigureSnapshot?
    @ObservationIgnored private var isWanted = false

    /// False where the pattern has a side no figure takes, or is not drawn yet.
    func choose(for item: OpenItem) -> Bool {
        guard let snapshot = ExportSnapshot.diffractionFigureSnapshot(of: item) else { return false }
        self.snapshot = snapshot
        isWanted = false
        choices = PadPatternChoices(scaleBar: snapshot.showsScaleBar)
        isChoosing = true
        return true
    }

    func want() { isWanted = true }

    /// Files comes up in the sheet's place.
    func sheetIsGone(_ export: PadExport) {
        defer {
            snapshot = nil
            choices = nil
        }
        guard isWanted, let snapshot, let choices else { return }
        isWanted = false
        UserDefaults.standard.set(!choices.fileName, forKey: ExportMethods.leaveOutFileNamesKey)
        export.write(snapshot.defaultName, choices.format.rawValue) { url in
            let made = try await snapshot.write(to: url, format: choices.format, width: choices.width, scaleBar: choices.scaleBar,
                                                labels: choices.labels && snapshot.hasLabels, legend: choices.legend && snapshot.hasLegend,
                                                table: choices.table && !snapshot.table.isEmpty, leaveOutFileNames: !choices.fileName)
            return made.barLeftOut ? "Without the scale bar: the picture is too small for it." : nil
        }
    }
}

struct PadPatternExportMenu: View {
    let page: PadPatternPage
    let items: OpenItems
    let export: PadExport
    let figure: PadPatternFigure

    var body: some View {
        Button("Figure\u{2026}", systemImage: "photo", action: { PendingEdits.run { chooseFigure() } })
            .disabled(!page.view.showsCanvas(generation: page.item.session.generation) || export.isWriting)
            .accessibilityIdentifier("pad.pattern.export.figure")
        Button("Rings and Spots (CSV)\u{2026}", systemImage: "tablecells", action: { PendingEdits.run { writeTable() } })
            .disabled(page.rows.isEmpty || export.isWriting)
            .accessibilityIdentifier("pad.pattern.export.table")
        Button("Indexed Spots (CSV)\u{2026}", systemImage: "tablecells", action: { PendingEdits.run { writeSpots() } })
            .disabled(page.analysis.indexSpotRows.isEmpty || export.isWriting)
            .accessibilityIdentifier("pad.pattern.export.spots")
        switch page.step {
        case .calibrate, .index: EmptyView()
        case .tiltPlan:
            Button("Tilt List (CSV)\u{2026}", systemImage: "tablecells", action: { PendingEdits.run { writeTiltList() } })
                .disabled(page.tiltPlan == nil || export.isWriting)
                .accessibilityIdentifier("pad.pattern.export.tiltList")
        case .powder:
            Button("Powder Peaks (CSV)\u{2026}", systemImage: "tablecells", action: { PendingEdits.run { writePowder() } })
                .disabled(export.isWriting)
                .accessibilityIdentifier("pad.pattern.export.powder")
            Button("Powder Profile (XY)\u{2026}", systemImage: "waveform.path", action: { PendingEdits.run { writeProfile() } })
                .disabled(export.isWriting)
                .accessibilityIdentifier("pad.pattern.export.powderProfile")
        case .thickness:
            Button("Thickness (CSV)\u{2026}", systemImage: "tablecells", action: { PendingEdits.run { writeThickness() } })
                .disabled(page.thicknessMeasured == nil || export.isWriting)
                .accessibilityIdentifier("pad.pattern.export.thickness")
        }
    }

    private func write(_ text: String, _ name: String, _ type: String = "csv") {
        export.write(name, type) { url in
            try text.write(to: url, atomically: true, encoding: .utf8)
            return nil
        }
    }

    private func writeTiltList() {
        guard let image = page.image, let plan = page.tiltPlan else { return }
        write(ExportSnapshot.tiltListCSV(plan, image: image, openItems: items), DiffractionTiltListExport.baseName(of: image.fileName))
    }

    private func writePowder() {
        guard let image = page.image else { return }
        write(ExportSnapshot.powderCSV(DiffractionPowderSection.table(of: page.item, openItems: items), image: image, openItems: items),
              DiffractionPowderExport.baseName(of: image.fileName))
    }

    /// The profile of the pattern's own crystal, as the Mac writes it.
    private func writeProfile() {
        guard let image = page.image else { return }
        let table = DiffractionPowderSection.table(of: page.item, openItems: items)
        guard let phase = table.phases.first, let text = table.xy(phase: 0) else { return export.failure = "There is no pattern to write." }
        write(text, DiffractionPowderExport.baseName(of: image.fileName, phase: phase.name), "xy")
    }

    private func writeThickness() {
        guard let image = page.image, let measured = page.thicknessMeasured else { return }
        let text = ExportSnapshot.embeddingMethods(in: PadThicknessExport.csv(measured), of: image, openItems: items) {
            PadThicknessExport.record(app: $0, source: $1, measured: measured)
        }
        write(text, PadThicknessExport.baseName(of: image.fileName))
    }

    private func chooseFigure() {
        export.forget()
        if figure.choose(for: page.item) { return }
        let refusal = page.image.flatMap { ExportSnapshot.refusal(width: $0.width, height: $0.height) }
        export.failure = refusal.map(ErrorDetail.text) ?? "The pattern is not drawn yet."
    }

    private func writeSpots() {
        guard let image = page.image else { return }
        let text = ExportSnapshot.diffractionSpotsCSV(page.analysis, image: image, openItems: items)
        export.write(DiffractionReadoutExport.spotsBaseName(of: image.fileName), "csv") { url in
            try text.write(to: url, atomically: true, encoding: .utf8)
            return nil
        }
    }

    private func writeTable() {
        guard let image = page.image else { return }
        let text = ExportSnapshot.diffractionCSV(page.analysis, image: image, openItems: items)
        export.write("\((image.fileName as NSString).deletingPathExtension) diffraction", "csv") { url in
            try text.write(to: url, atomically: true, encoding: .utf8)
            return nil
        }
    }
}

struct PadPatternFigureSheet: View {
    @Binding var choices: PadPatternChoices
    let snapshot: DiffractionFigureSnapshot
    let export: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    // The segments do not grow with the text.
                    if textSize.isAccessibilitySize { format.pickerStyle(.menu) } else { format.pickerStyle(.segmented) }
                    Picker("Width", selection: $choices.width) {
                        ForEach(FigureStyle.Width.allCases, id: \.self) { Text(ExportImageOptions.widthTitle($0)).tag($0) }
                    }
                    .accessibilityIdentifier("pad.export.width")
                } footer: {
                    Text(choices.format.isVector ? "The whole pattern. Rings, spots and numbers stay lines and text."
                        : "The whole pattern at 300 dpi.")
                }
                Section {
                    Toggle("Scale bar", isOn: $choices.scaleBar).accessibilityIdentifier("pad.export.scaleBar")
                    if snapshot.hasLabels { Toggle("Spacings", isOn: $choices.labels).accessibilityIdentifier("pad.export.labels") }
                    if snapshot.hasLegend { Toggle("Legend", isOn: $choices.legend).accessibilityIdentifier("pad.export.legend") }
                    if !snapshot.table.isEmpty { Toggle("Table", isOn: $choices.table).accessibilityIdentifier("pad.export.table") }
                    Toggle("File name inside", isOn: $choices.fileName).accessibilityIdentifier("pad.export.names")
                } footer: {
                    Text("Scale, settings and app version are kept inside the file.")
                }
            }
            .navigationTitle("Export Figure")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }.accessibilityIdentifier("pad.export.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Export", role: .confirm) { export(); dismiss() }
                        .buttonStyle(.glassProminent)
                        .accessibilityIdentifier("pad.export.go")
                }
            }
        }
        .presentationSizing(.form)
    }

    private var format: some View {
        Picker("Format", selection: $choices.format) {
            ForEach(FigureExport.Format.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .accessibilityIdentifier("pad.export.format")
    }
}
