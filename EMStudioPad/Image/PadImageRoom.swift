//
//  PadImageRoom.swift
//  Role: the Image room on iPad: the shared iPad frame with the picture, the tools, the profile in the tray, the settings and the export.
//

import ImagoCore
import ShellCanvas
import ShellControls
import ShellPad
import SwiftUI
import TEMBase
import TEMCore
import TEMSession

struct PadImageRoom: View {
    @State private var room = PadImages()
    @State private var frame = PadFrameState()
    @State private var export = PadImageExport()
    @State private var step = Step.measure
    @State private var isPicking = false
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    enum Step: String, CaseIterable { case measure = "Measure", particles = "Particles", fft = "FFT" }

    var body: some View {
        let page = room.page
        PadFrame(state: frame, document: document, steps: steps, step: $step, stage: stage, sentence: sentence, verb: verb,
                 undo: PadUndo(canUndo: page?.canUndo ?? false, canRedo: page?.canRedo ?? false, undoName: page?.undoName, redoName: page?.redoName,
                               undo: { page?.undo() }, redo: { page?.redo() })) { context in
            if let page { PadImagePicture(page: page, context: context).id(page.id) }
        } notice: {
            if room.items.selected == nil { PadImageStart(failure: room.failure) { isPicking = true } }
        } results: {
            if let page { PadProfileChart(page: page) }
        } settings: {
            PadImageSettings(room: room)
        } library: {
            PadImageLibrary(room: room) { frame.isLibraryOpen = false; isPicking = true } onPick: { frame.isLibraryOpen = false }
        } export: {
            if let page {
                Button("Picture (PNG)\u{2026}", systemImage: "photo") { export.picture(of: page.item) }
                Button("Profile (CSV)\u{2026}", systemImage: "chart.xyaxis.line") { export.profile(of: page.item) }
                    .disabled(ExportSnapshot.selectedProfile(in: page.measurements) == nil)
            }
        }
        // The first profile of an image shows its values at once; after that the tray stays as the person leaves it.
        .onChange(of: page?.measurements.marks.count { $0.kind == .profile }) { old, new in
            if old == 0, new == 1 { withAnimation(reducesMotion ? nil : .smooth) { frame.show(.results) } }
        }
        // A failure stands until the person goes on: the next mark or tool takes the line back.
        .onChange(of: page?.measurements.marks) { forget() }
        .onChange(of: room.tool) { forget() }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: PadImageFiles.contentTypes, allowsMultipleSelection: true) { room.open($0) }
        .fileMover(isPresented: $export.isMoving, file: export.file) { result in
            if case .failure(let error) = result { export.failure = "The export failed. \(ErrorDetail.text(error))" }
        }
    }

    private func forget() {
        room.failure = nil
        export.failure = nil
    }

    // MARK: What the frame shows

    private var document: PadDocument? {
        guard let item = room.items.selected else { return nil }
        guard let image = item.session.image else { return PadDocument(name: item.url.lastPathComponent, detail: item.openStage?.sentence ?? "Opening\u{2026}") }
        return PadDocument(name: image.fileName, detail: "\(image.width) \u{00D7} \(image.height) px, " + ImageInfoFormat.sampling(image.x).lowercasedFirst)
    }

    private var steps: [PadStep<Step>] {
        Step.allCases.map { PadStep(id: $0, title: $0.rawValue, disabledReason: $0 == .measure ? nil : "Not on iPad yet.") }
    }

    private var stage: PadStage<PadImageTool> {
        var panes: [PadPane] = []
        if let page = room.page {
            let canvas = page.canvas
            panes = [PadPane(id: "image", name: "Image", size: canvas.image, zoom: canvas.zoom)]
        }
        return PadStage(panes: panes, tools: panes.isEmpty ? [] : PadImageTool.allCases.map(\.pictureTool), tool: $room.tool,
                        results: room.page?.current?.kind == .profile ? .filling : .none)
    }

    private var sentence: PadSentence {
        if let failure = export.failure { return PadSentence(.check, failure) }
        if let failure = room.failure { return PadSentence(.check, failure.title, detail: failure.reason) }
        if export.isWriting { return PadSentence(.working(nil), "Writing the export\u{2026}") }
        guard let page = room.page, let image = page.image else {
            guard let item = room.items.selected else { return PadSentence(.empty, "Open an image", detail: "DM, TIFF, MRC, TIA or a picture from Files.") }
            return PadSentence(.working(nil), item.openStage?.sentence ?? "Opening\u{2026}")
        }
        if let refusal = page.refusal { return PadSentence(.check, refusal) }
        if let entry = room.scaleEntry {
            let hasLine = SetScaleFormat.linePixels(page.measurements) != nil
            return PadSentence(.empty, "Set Scale", detail: SetScaleFormat.hint(hasLine: hasLine, hasLength: entry.length() != nil))
        }
        if room.tool == .value, let reading = page.reading { return PadSentence(.result, reading) }
        if let mark = page.current {
            let value = MarkFormat.short(mark, x: image.x, y: image.y), pixels = MarkFormat.short(mark, x: nil, y: nil)
            return PadSentence(.result, "\(MarkFormat.kindName(mark.kind)) \(value)", detail: mark.kind == .angle || value == pixels ? nil : pixels,
                               spokenTitle: MarkFormat.spoken(mark, x: image.x, y: image.y))
        }
        if room.tool == .pan { return PadSentence(.empty, "Pick a tool to measure", detail: "Distance, angle or profile. Two fingers always zoom.") }
        return PadSentence(.empty, room.tool.pictureTool.title, detail: room.tool.pictureTool.instruction)
    }

    private var verb: PadVerb? {
        guard room.scaleEntry != nil else { return nil }
        return PadVerb("Set Scale", disabledReason: room.typedScale == nil ? "It needs a line and its length." : nil) { room.applyScale() }
    }
}

private extension String {
    /// "Not calibrated" inside a sentence: "not calibrated"; a number stays.
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

/// Before a file is open: what to do, and why the last one did not open.
private struct PadImageStart: View {
    let failure: PadImages.Failure?
    let open: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(failure?.title ?? "No image open", systemImage: failure == nil ? "photo" : "exclamationmark.triangle")
        } description: {
            Text(failure.map { $0.reason ?? "" } ?? "Open a DM, TIFF, MRC, TIA or picture file from Files. Its scale comes with it.")
        } actions: {
            Button("Open Image\u{2026}", action: open)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut("o", modifiers: .command)
                .accessibilityIdentifier("pad.image.open")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The open images, until the shared library is here.
private struct PadImageLibrary: View {
    let room: PadImages
    let open: () -> Void
    let onPick: () -> Void

    var body: some View {
        List {
            Section {
                Button("Open Image\u{2026}", systemImage: "folder", action: open)
                    .accessibilityIdentifier("pad.library.open")
            }
            if !room.items.items.isEmpty {
                Section("Open") {
                    ForEach(room.items.items) { item in
                        Button { room.items.select(item.id); room.scaleEntry = nil; onPick() } label: {
                            Label(item.url.lastPathComponent, systemImage: item === room.items.selected ? "checkmark" : "photo")
                                .lineLimit(2)
                        }
                        .swipeActions { Button("Close", role: .destructive) { room.close(item) } }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
    }
}
