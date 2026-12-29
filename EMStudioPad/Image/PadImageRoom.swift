//
//  PadImageRoom.swift
//  Role: the Image room on iPad: the shared iPad frame with the picture, the tools, the profile in the tray, the settings and the export.
//

import ImagoCore
import ShellCanvas
import ShellControls
import ShellLibrary
import ShellPad
import ShellUndo
import SwiftUI
import TEMBase
import TEMCore
import TEMSession

struct PadImageRoom: View {
    @Bindable var room: PadImages
    let library: LibraryModel
    @State private var frame = PadFrameState()
    @State private var export = PadImageExport()
    /// The library's row of each image opened from it.
    @State private var rows: [OpenItem.ID: UUID] = [:]
    @Environment(\.undoManager) private var undoManager
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        // Set Scale opens at the top of the settings, wherever they were scrolled to: its field is what comes next.
        ScrollViewReader { settings in
            withLibrary
                .followsWindowUndo(room.undo)
                .onChange(of: undoManager.map(ObjectIdentifier.init), initial: true) { room.undoManager = undoManager }
                .onChange(of: room.scaleEntry == nil) { _, isClosed in
                    if !isClosed { settings.scrollTo(PadImageSettings.scaleEntryID, anchor: .top) }
                }
        }
    }

    @ViewBuilder private var frameAndTray: some View {
        let page = room.page
        PadFrame(state: frame, document: document, steps: steps, step: $room.step, stage: stage, sentence: sentence, verb: verb,
                 undo: PadUndo(room.undo)) { context in
            if let fft { PadFFTPicture(page: fft, context: context).id(fft.item.id) } else if let page { PadImagePicture(page: page, context: context).id(page.id) }
        } notice: {
            if !room.hasPicture { LibraryView(model: library, contentTypes: PadImageFiles.contentTypes) }
        } results: {
            if let fft { PadFFTSpots(page: fft) } else if let page { PadProfileChart(page: page) }
        } settings: {
            if let fft { PadFFTSettings(page: fft) } else { PadImageSettings(room: room) }
        } export: {
            if let fft {
                PadFFTExportMenu(page: fft, items: room.items, export: export)
            } else if let page {
                Button("Picture\u{2026}", systemImage: "photo") { export.choosePicture(of: page.item) }
                    .accessibilityIdentifier("pad.image.export.picture")
                Button("Profile (CSV)\u{2026}", systemImage: "chart.xyaxis.line") { export.profile(of: page.item) }
                    .accessibilityIdentifier("pad.image.export.profile")
                    .disabled(ExportSnapshot.selectedProfile(in: page.measurements) == nil)
                Button("All Measurements (CSV)\u{2026}", systemImage: "tablecells") { export.measurements(of: page.item) }
                    .disabled(page.measurements.marks.isEmpty)
                    .accessibilityIdentifier("pad.image.export.measurements")
            }
        }
        // The first profile of an image shows its values at once; after that the tray stays as the person leaves it.
        .onChange(of: page?.measurements.marks.count { $0.kind == .profile }) { old, new in
            if old == 0, new == 1 { withAnimation(reducesMotion ? nil : .smooth) { frame.show(.results) } }
        }
    }

    /// What the bottom line says about an export or a failure stands until the person goes on: the next mark, tool or image takes the line back.
    private var forgetful: some View {
        let page = room.page
        return frameAndTray
        .onChange(of: page?.measurements.marks) { forget() }
        .onChange(of: room.tool) { forget() }
        .onChange(of: room.step) { forget() }
        .onChange(of: fft?.analysis.region) { forget() }
        .onChange(of: fft?.analysis.selection) { forget() }
        .onChange(of: fft?.tool) { forget() }
        .onChange(of: fft?.analysis.isFindingSpots) { forget() }
        .onChange(of: page?.item.frame) { forget() }
    }

    private var framed: some View {
        let page = room.page
        return forgetful
        // "Exported" makes room as soon as the person looks at something else.
        .onChange(of: page?.id) { export.forget() }
        .onChange(of: page?.measurements.selection) { export.forget() }
        .onChange(of: room.scaleEntry == nil) { export.forget() }
        .onChange(of: page?.canvas.touch.isActive) { _, isActive in if isActive == true { export.forget() } }
        .onChange(of: page?.canvas.tool) { _, shape in room.followCanvas(shape ?? nil) }
        .sheet(isPresented: $export.isChoosing, onDismiss: export.sheetIsGone) {
            if let choices = Binding($export.choices) { PadPictureSheet(choices: choices, export: export.want) }
        }
        .fileMover(isPresented: $export.isMoving, file: export.file) { export.moved($0) }
    }

    private var withLibrary: some View {
        framed
            // The panel belongs to the picture: over the start page, which is the library itself, it would show the same list twice.
            .accessibilityHidden(room.hasPicture && frame.isLibraryOpen)
            .overlay {
                if room.hasPicture {
                    Color.clear
                        .allowsHitTesting(false)
                        .libraryPanel(isPresented: $frame.isLibraryOpen, model: library) {
                            LibraryView(model: library, contentTypes: PadImageFiles.contentTypes) { frame.isLibraryOpen = false }
                        }
                }
            }
            // The library marks the image on screen, also after one was closed or an undo brought another one back.
            .onChange(of: library.openFile) { if let id = room.page?.id, let row = library.openFile { rows[id] = row } }
            .onChange(of: room.page?.id) { _, id in library.openFile = id.flatMap { rows[$0] } }
            .onChange(of: frame.isLibraryOpen) { if !room.hasPicture { frame.isLibraryOpen = false } }
            .dropDestination(for: URL.self) { urls, _ in library.open(urls) }
            .onOpenURL { library.open([$0]) }
            .libraryWindow()
    }

    /// The image on screen in the FFT step; nil in the others.
    private var fft: PadFFTPage? { room.step == .fft ? room.page?.fft : nil }

    private func forget() {
        room.failure = nil
        export.forget()
    }

    // MARK: What the frame shows

    private var document: PadDocument? {
        guard let item = room.items.selected else { return nil }
        guard let image = item.session.image else { return PadDocument(name: item.url.lastPathComponent, detail: item.openStage?.sentence ?? "Opening\u{2026}") }
        return PadDocument(name: image.fileName, detail: "\(image.width) \u{00D7} \(image.height) px, " + ImageInfoFormat.sampling(of: image, hand: item.measurements.handScale).lowercasedFirst)
    }

    private var steps: [PadStep<PadImageStep>] {
        PadImageStep.allCases.map { PadStep(id: $0, title: $0.rawValue, disabledReason: $0 == .particles ? "Not on iPad yet." : nil) }
    }

    /// The tools of both steps: the frame has one strip.
    private enum Tool: Hashable { case image(PadImageTool), fft(PadFFTTool) }

    private var tool: Binding<Tool> {
        Binding(get: { fft.map { .fft($0.tool) } ?? .image(room.tool) }, set: { new in
            switch new {
            case .image(let tool): room.tool = tool
            case .fft(let tool): fft?.tool = tool
            }
        })
    }

    private var stage: PadStage<Tool> {
        if let fft { return PadStage(panes: fft.panes, tools: PadFFTTool.allCases.map { $0.pictureTool.with(id: .fft($0)) }, tool: tool, results: fft.results) }
        var panes: [PadPane] = []
        if let page = room.page {
            let canvas = page.canvas
            panes = [PadPane(id: "image", name: "Image", size: canvas.image, zoom: canvas.zoom)]
        }
        return PadStage(panes: panes, tools: panes.isEmpty ? [] : PadImageTool.allCases.map { $0.pictureTool.with(id: Tool.image($0)) }, tool: tool,
                        results: room.page?.current?.kind == .profile ? .filling : .none)
    }

    private var sentence: PadSentence {
        if let failure = export.failure { return PadSentence(.check, failure) }
        if let failure = room.failure { return PadSentence(.check, failure.title, detail: failure.reason) }
        if export.isWriting { return PadSentence(.working(nil), "Writing the export\u{2026}") }
        if let outcome = export.outcome { return outcome }
        guard let page = room.page, let image = page.image else {
            guard let item = room.items.selected else { return PadSentence(.empty, "Open an image", detail: "DM, TIFF, MRC, TIA or a picture from Files.") }
            if let failure = item.readFailure { return Self.check(failure) }
            return PadSentence(.working(nil), item.openStage?.sentence ?? "Opening\u{2026}")
        }
        if let fft { return fft.sentence }
        // While a finger draws or reads, its value comes first.
        if !page.canvas.touch.isActive, let said = page.refusal ?? page.measurements.notes.first(where: \.isAboutAnUndo)?.sentence {
            return Self.check(said)
        }
        if let entry = room.scaleEntry {
            let hint = SetScaleFormat.hint(hasLine: SetScaleFormat.linePixels(page.measurements) != nil, hasLength: entry.length() != nil,
                                           usesSelection: SetScaleFormat.usesSelection(page.measurements),
                                           hidesDatabar: page.item.databarCut != nil && !page.item.keepsDatabar)
            return PadSentence(.empty, "Set Scale", detail: hint)
        }
        if room.tool == .value, let reading = page.reading { return PadSentence(.result, reading) }
        if let mark = page.current {
            let value = MarkFormat.short(mark, x: image.x, y: image.y), pixels = MarkFormat.short(mark, x: nil, y: nil)
            let doubt = MarkFormat.angleDoubt(mark, x: image.x, y: image.y)
            // A line still under the finger is no result yet.
            return PadSentence(page.canvas.touch.live == nil ? .result : .empty, "\(MarkFormat.kindName(mark.kind)) \(value)",
                               detail: doubt ?? (mark.kind == .angle || value == pixels ? nil : pixels),
                               spokenTitle: doubt == nil ? MarkFormat.spoken(mark, x: image.x, y: image.y) : nil)
        }
        if room.tool == .pan, page.measurements.marks.isEmpty, let way = page.leftOutMarks {
            return PadSentence(.check, "Marks beside the image are not shown", detail: way)
        }
        if room.tool == .pan { return PadSentence(.empty, "Pick a tool to measure", detail: "Distance, angle or profile. Two fingers always zoom.") }
        return PadSentence(.empty, room.tool.pictureTool.title, detail: room.tool.pictureTool.instruction)
    }

    /// What happened, and beside it what to do about it.
    private static func check(_ text: String) -> PadSentence {
        guard let end = text.firstRange(of: ". ") else { return PadSentence(.check, text) }
        return PadSentence(.check, String(text[..<end.lowerBound]), detail: String(text[end.upperBound...]))
    }

    private var verb: PadVerb? {
        if let fft { return fft.verb }
        guard room.scaleEntry != nil else { return nil }
        return PadVerb("Set Scale", disabledReason: room.typedScale == nil ? "It needs a line and its length." : nil) { room.applyScale() }
    }
}

private extension String {
    /// "Not calibrated" inside a sentence: "not calibrated"; a number stays.
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

private extension PictureTool {
    func with<New: Hashable>(id: New) -> PictureTool<New> {
        PictureTool<New>(id: id, title: title, systemImage: systemImage, name: name, instruction: instruction, shortcut: shortcut,
                         disabledReason: disabledReason, accessibilityIdentifier: accessibilityIdentifier ?? "pad.tool.\(self.id)")
    }
}

private extension PadUndo {
    /// The window's undo in the frame's top row. The availability has the menu's words ("Undo Add Distance"); the frame wants the step's alone.
    init(_ undo: UndoAvailability) {
        func step(_ title: String, _ verb: String) -> String? { title.hasPrefix(verb + " ") ? String(title.dropFirst(verb.count + 1)) : nil }
        self.init(canUndo: undo.canUndo, canRedo: undo.canRedo, undoName: step(undo.undoTitle, "Undo"), redoName: step(undo.redoTitle, "Redo"),
                  undo: undo.undo, redo: undo.redo)
    }
}
