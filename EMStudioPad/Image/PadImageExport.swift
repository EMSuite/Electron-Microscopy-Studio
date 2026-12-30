//
//  PadImageExport.swift
//  Role: the exports of the Image room: the picture as PNG, PDF or SVG with what the person wants drawn on it, the profile, all measurements and the
//        atom columns as CSV, written by the Mac app's own export code.
//

import Foundation
import ImagoCore
import ShellExport
import ShellPad
import SwiftUI
import TEMBase
import TEMCore
import TEMSession

/// What the picture's export draws: the Mac panel's choices.
struct PadPictureChoices {
    var format = FigureExport.Format.png
    var width = FigureStyle.Width.mm90
    var scaleBar: Bool
    var marks: Bool
    let offersMarks: Bool
    /// The source's name in the file's record, for the tables too; remembered once something is exported.
    var fileName = !PadExport.leavesOutFileNames
    /// "1280 × 960 px": the export is the whole image, whatever part of it is on screen.
    let size: String
}

/// The picture's export while its choices are asked for.
@Observable
final class PadPictureExport {
    /// The picture's choices, asked for in a sheet.
    var choices: PadPictureChoices?
    var isChoosing = false
    @ObservationIgnored private var snapshot: ExportImageSnapshot?
    @ObservationIgnored private var isWanted = false

    /// `showingColumns`: the Atom Columns step is in front, so its marks are part of the picture, and the measuring marks are not.
    func choose(for item: OpenItem, showingColumns: Bool = false, export: PadExport) {
        guard let image = item.session.image, !export.isWriting else { return }
        export.forget()
        if let refusal = ExportSnapshot.refusal(width: image.width, height: image.height) {
            export.failure = ErrorDetail.text(refusal)
            return
        }
        guard let snapshot = ExportSnapshot.imageSnapshot(of: item, showingColumns: showingColumns, drawsMarks: !showingColumns) else { return }
        self.snapshot = snapshot
        isWanted = false
        choices = PadPictureChoices(scaleBar: snapshot.defaults.scaleBar, marks: snapshot.defaults.marks, offersMarks: snapshot.defaults.offersMarks,
                                    size: "\(image.width) \u{00D7} \(image.height) px")
        isChoosing = true
    }

    /// Export was pressed: the file is written once the sheet is gone, as Files comes up in its place.
    func want() { isWanted = true }

    func sheetIsGone(_ export: PadExport) {
        defer {
            snapshot = nil
            choices = nil
        }
        guard isWanted, let snapshot, let choices else { return }
        isWanted = false
        let options = ExportSnapshot.options(scaleBar: choices.scaleBar, marks: choices.marks, offersMarks: choices.offersMarks)
        let leavesOutNames = !choices.fileName
        UserDefaults.standard.set(leavesOutNames, forKey: ExportMethods.leaveOutFileNamesKey)
        export.write(snapshot.defaultName, choices.format.rawValue) { url in
            guard choices.format.isVector else {
                let made = try await snapshot.write(to: url, options: options, leaveOutFileNames: leavesOutNames)
                return made.barLeftOut ? Self.withoutBar : nil
            }
            let made = try await snapshot.writeFigure(to: url, options: options, width: choices.width, format: choices.format, leaveOutFileNames: leavesOutNames)
            return made.barLeftOut ? Self.withoutBar : nil
        }
    }

    /// An image without a scale has its bar in pixels: only a small picture goes without.
    private nonisolated static let withoutBar = "Without the scale bar: the picture is too small for it."
}

extension PadExport {
    func profile(of item: OpenItem) {
        guard let snapshot = ExportSnapshot.profileSnapshot(of: item) else { return }
        let leavesOutNames = Self.leavesOutFileNames
        write(snapshot.defaultName, "csv") { try await snapshot.write(to: $0, leaveOutFileNames: leavesOutNames); return nil }
    }

    /// Every distance, angle and profile of the image, and the spots found in its FFT, as one table, as the Mac's Export Results writes it.
    func measurements(of item: OpenItem) {
        guard let snapshot = ExportSnapshot.resultsSnapshot(of: item) else { return }
        let leavesOutNames = Self.leavesOutFileNames
        write(snapshot.defaultName, "csv") { try await snapshot.write(to: $0, leaveOutFileNames: leavesOutNames); return nil }
    }

    func columns(_ table: ColumnTableFile, of item: OpenItem) {
        guard let image = item.session.image,
              let text = ExportSnapshot.columnsCSV(table, of: item, leaveOutFileNames: Self.leavesOutFileNames) else { return }
        write(table.baseName(of: image.fileName), "csv") { try Data(text.utf8).write(to: $0, options: .atomic); return nil }
    }
}

/// What the exported picture is and what is drawn on it.
struct PadPictureSheet: View {
    @Binding var choices: PadPictureChoices
    let export: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    // The segments do not grow with the text.
                    if textSize.isAccessibilitySize { format.pickerStyle(.menu) } else { format.pickerStyle(.segmented) }
                    if choices.format.isVector {
                        Picker("Width", selection: $choices.width) {
                            Text("One column (90 mm)").tag(FigureStyle.Width.mm90)
                            Text("1.5 columns (140 mm)").tag(FigureStyle.Width.mm140)
                            Text("Two columns (190 mm)").tag(FigureStyle.Width.mm190)
                        }
                        .accessibilityIdentifier("pad.export.width")
                    }
                } footer: {
                    Text(choices.format.isVector ? "The whole image. Scale bar, marks and numbers stay lines and text."
                        : "The whole image in its own pixels, \(choices.size).")
                }
                Section {
                    Toggle("Scale bar", isOn: $choices.scaleBar).accessibilityIdentifier("pad.export.scaleBar")
                    if choices.offersMarks { Toggle("Marks", isOn: $choices.marks).accessibilityIdentifier("pad.export.marks") }
                    Toggle("File name inside", isOn: $choices.fileName).accessibilityIdentifier("pad.export.names")
                } footer: {
                    Text("Scale, settings and app version are kept inside the file.")
                }
            }
            .navigationTitle("Export Picture")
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
            ForEach([FigureExport.Format.png, .pdf, .svg], id: \.self) { Text($0.title).tag($0) }
        }
        .accessibilityIdentifier("pad.export.format")
    }
}
