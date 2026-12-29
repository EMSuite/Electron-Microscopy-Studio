//
//  PadImageExport.swift
//  Role: the exports of the Image room: the picture as PNG, PDF or SVG with what the person wants drawn on it, the profile and all measurements as CSV,
//        written by the Mac app's own export code into a temporary folder, then handed to Files, where the person says where it goes.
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
    var fileName = !PadImageExport.leavesOutFileNames
    /// "1280 × 960 px": the export is the whole image, whatever part of it is on screen.
    let size: String
}

@Observable
final class PadImageExport {
    /// The picture's choices, asked for in a sheet.
    var choices: PadPictureChoices?
    var isChoosing = false
    /// A written file on its way to Files.
    private(set) var file: URL?
    var isMoving = false
    private(set) var isWriting = false
    var failure: String?
    /// What to say once the file is in its place.
    private(set) var outcome: PadSentence?
    @ObservationIgnored private var snapshot: ExportImageSnapshot?
    @ObservationIgnored private var isWanted = false
    @ObservationIgnored private var leftOut: String?

    func choosePicture(of item: OpenItem) {
        guard let image = item.session.image, !isWriting else { return }
        forget()
        if let refusal = ExportSnapshot.refusal(width: image.width, height: image.height) {
            failure = ErrorDetail.text(refusal)
            return
        }
        guard let snapshot = ExportSnapshot.imageSnapshot(of: item) else { return }
        self.snapshot = snapshot
        isWanted = false
        choices = PadPictureChoices(scaleBar: snapshot.defaults.scaleBar, marks: snapshot.defaults.marks, offersMarks: snapshot.defaults.offersMarks,
                                    size: "\(image.width) \u{00D7} \(image.height) px")
        isChoosing = true
    }

    /// Export was pressed: the file is written once the sheet is gone, as Files comes up in its place.
    func want() { isWanted = true }

    func sheetIsGone() {
        defer {
            snapshot = nil
            choices = nil
        }
        guard isWanted, let snapshot, let choices else { return }
        isWanted = false
        let options = ExportSnapshot.options(scaleBar: choices.scaleBar, marks: choices.marks, offersMarks: choices.offersMarks)
        let leavesOutNames = !choices.fileName
        UserDefaults.standard.set(leavesOutNames, forKey: ExportMethods.leaveOutFileNamesKey)
        write(snapshot.defaultName, choices.format.rawValue) { url in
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

    /// What Files did with the file. A cancelled move says nothing.
    func moved(_ result: Result<URL, any Error>) {
        switch result {
        case .success(let url):
            let said = PadSentence(leftOut == nil ? .result : .check, "Exported \(url.lastPathComponent)", detail: leftOut)
            outcome = said
            // The bottom line announces a doubt itself, but not one result after another.
            if leftOut == nil { AccessibilityNotification.Announcement(said.spoken).post() }
        case .failure(let error): failure = "The export failed. \(ErrorDetail.text(error))"
        }
    }

    /// The person goes on.
    func forget() {
        failure = nil
        outcome = nil
    }

    /// Whether the exports without a sheet leave the source's name out: the choice made for the last picture.
    static var leavesOutFileNames: Bool { UserDefaults.standard.bool(forKey: ExportMethods.leaveOutFileNamesKey) }

    /// `body` answers what the file had to go without.
    func write(_ name: String, _ type: String, _ body: @escaping @Sendable (URL) async throws -> String?) {
        guard !isWriting else { return }
        forget()
        isWriting = true
        Task {
            defer { isWriting = false }
            do {
                // A folder of its own, so the file keeps its name; iPadOS empties the place.
                let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let url = folder.appending(path: name).appendingPathExtension(type)
                leftOut = try await body(url)
                file = url
                isMoving = true
            } catch {
                failure = "The export failed. \(ErrorDetail.text(error))"
            }
        }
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
