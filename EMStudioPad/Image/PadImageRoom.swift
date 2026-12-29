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
    let frame: PadFrameState
    let export: PadImageExport
    @State private var step = Step.measure
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    enum Step: String, CaseIterable { case measure = "Measure", particles = "Particles", fft = "FFT" }

    var body: some View {
        // Set Scale opens at the top of the settings, wherever they were scrolled to: its field is what comes next.
        ScrollViewReader { settings in
            framed
                .onChange(of: room.scaleEntry == nil) { _, isClosed in
                    if !isClosed { settings.scrollTo(PadImageSettings.scaleEntryID, anchor: .top) }
                }
        }
    }

    @ViewBuilder private var framed: some View {
        let page = room.page
        PadFrame(state: frame, document: document, steps: steps, step: $step, stage: stage, sentence: sentence, verb: verb,
                 undo: PadUndo(room.undo)) { context in
            if let page { PadImagePicture(page: page, context: context).id(page.id) }
        } notice: {
            if !room.hasPicture { LibraryView(model: library, contentTypes: PadImageFiles.contentTypes) }
        } results: {
            if let page { PadProfileChart(page: page) }
        } settings: {
            PadImageSettings(room: room)
        } export: {
            if let page {
                Button("Picture\u{2026}", systemImage: "photo") { export.choosePicture(of: page.item) }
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
        .onChange(of: page?.item.frame) { forget() }
        // "Exported" makes room as soon as the person looks at something else.
        .onChange(of: page?.measurements.selection) { export.forget() }
        .onChange(of: room.scaleEntry == nil) { export.forget() }
        .onChange(of: page?.canvas.touch.isActive) { _, isActive in if isActive == true { export.forget() } }
        .onChange(of: page?.canvas.tool) { _, shape in room.followCanvas(shape ?? nil) }
    }

    private func forget() {
        room.failure = nil
        export.forget()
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
        if let outcome = export.outcome { return outcome }
        guard let page = room.page, let image = page.image else {
            guard let item = room.items.selected else { return PadSentence(.empty, "Open an image", detail: "DM, TIFF, MRC, TIA or a picture from Files.") }
            if let failure = item.readFailure { return Self.check(failure) }
            return PadSentence(.working(nil), item.openStage?.sentence ?? "Opening\u{2026}")
        }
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
        if room.tool == .pan, page.measurements.marks.isEmpty, page.leavesMacMarks {
            return PadSentence(.check, "Marks from the Mac are not shown", detail: "Their session file is beside the image. The iPad cannot read it yet.")
        }
        if room.tool == .pan { return PadSentence(.empty, "Pick a tool to measure", detail: "Distance, angle or profile. Two fingers always zoom.") }
        return PadSentence(.empty, room.tool.pictureTool.title, detail: room.tool.pictureTool.instruction)
    }

    /// What happened, and beside it what to do about it.
    static func check(_ text: String) -> PadSentence {
        guard let end = text.firstRange(of: ". ") else { return PadSentence(.check, text) }
        return PadSentence(.check, String(text[..<end.lowerBound]), detail: String(text[end.upperBound...]))
    }

    private var verb: PadVerb? {
        guard room.scaleEntry != nil else { return nil }
        return PadVerb("Set Scale", disabledReason: room.typedScale == nil ? "It needs a line and its length." : nil) { room.applyScale() }
    }
}

extension String {
    /// "Not calibrated" inside a sentence: "not calibrated"; a number stays.
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

extension PadUndo {
    /// The window's undo in the frame's top row. The availability has the menu's words ("Undo Add Distance"); the frame wants the step's alone.
    init(_ undo: UndoAvailability) {
        func step(_ title: String, _ verb: String) -> String? { title.hasPrefix(verb + " ") ? String(title.dropFirst(verb.count + 1)) : nil }
        self.init(canUndo: undo.canUndo, canRedo: undo.canRedo, undoName: step(undo.undoTitle, "Undo"), redoName: step(undo.redoTitle, "Redo"),
                  undo: undo.undo, redo: undo.redo)
    }
}
