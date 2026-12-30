//
//  PadImageRoom.swift
//  Role: the Image room on iPad: the shared iPad frame with the picture, the tools, the measurements in the tray, the settings and the export.
//

import ImagoCore
import ShellCanvas
import ShellControls
import ShellPad
import ShellUndo
import SwiftUI
import TEMBase
import TEMCore
import TEMSession

struct PadImageRoom: View {
    @Bindable var room: PadImages
    let frame: PadFrameState
    let export: PadExport
    @State private var pictureExport = PadPictureExport()
    /// The keyboard is up for Set Scale's length: the button on the bottom line lets go of it too.
    @FocusState private var isTypingLength: Bool
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        // Set Scale opens at the top of the settings, wherever they were scrolled to: its field is what comes next.
        ScrollViewReader { settings in
            framed
                .followsWindowUndo(room.undo)
                .onChange(of: room.scaleEntry == nil) { _, isClosed in
                    if !isClosed { settings.scrollTo(PadImageSettings.scaleEntryID, anchor: .top) }
                }
                // A particle touched on the picture is in sight in the table; one touched there is already.
                .onChange(of: particles?.analysis.selectedLabel) { _, label in
                    if let label = label ?? nil { settings.scrollTo(PadParticlesTable.RowID(label: label)) }
                }
        }
    }

    @ViewBuilder private var frameAndTray: some View {
        let page = room.page
        PadFrame(state: frame, document: document, steps: steps, step: $room.step, stage: stage, sentence: sentence, verb: verb,
                 undo: PadUndo(room.undo)) { context in
            picture(context)
        } colourKey: {
            if let columns { PadColumnsKey(page: columns) }
        } results: {
            results
        } settings: {
            settings
        } export: {
            exports
        }
        // The first profile of an image shows its values at once; after that the tray stays as the person leaves it.
        .onChange(of: page?.measurements.marks.count { $0.kind == .profile }) { old, new in
            if old == 0, new == 1 { withAnimation(reducesMotion ? nil : .smooth) { frame.show(.results) } }
        }
        // So does the first table of particles.
        .onChange(of: particles.map { FoundParticles(item: $0.item.id, isThere: $0.analysis.report != nil) }) { old, new in
            // Not on the way to another image, whose particles were found before.
            if let old, let new, old.item == new.item, !old.isThere, new.isThere { withAnimation(reducesMotion ? nil : .smooth) { frame.show(.results) } }
        }
    }

    /// What the bottom line says about an export or a failure stands until the person goes on: the next mark, tool or image takes the line back.
    private var forgetful: some View {
        let page = room.page
        return frameAndTray
        .onChange(of: page?.measurements.marks) { forget() }
        .onChange(of: room.tool) { forget() }
        .onChange(of: room.step) { forget() }
        .onChange(of: page?.item.columns.isComputing) { forget() }
        .onChange(of: fft?.analysis.region) { forget() }
        .onChange(of: fft?.analysis.selection) { forget() }
        .onChange(of: fft?.tool) { forget() }
        .onChange(of: fft?.analysis.isFindingSpots) { forget() }
        .onChange(of: page?.item.frame) { forget() }
        .onChange(of: particles?.occasion) { forget() }
    }

    private var framed: some View {
        let page = room.page
        return forgetful
        // "Exported" makes room as soon as the person looks at something else.
        .onChange(of: page?.measurements.selection) { export.forget() }
        .onChange(of: room.scaleEntry == nil) { export.forget() }
        .onChange(of: page?.canvas.touch.isActive) { _, isActive in if isActive == true { export.forget() } }
        .onChange(of: page?.canvas.tool) { _, shape in room.followCanvas(shape ?? nil) }
        .sheet(isPresented: $pictureExport.isChoosing, onDismiss: { pictureExport.sheetIsGone(export) }, content: {
            if let choices = Binding($pictureExport.choices) { PadPictureSheet(choices: choices, export: pictureExport.want) }
        })
    }

    // MARK: The step on screen

    @ViewBuilder private func picture(_ context: PadPictureContext) -> some View {
        if let fft {
            PadFFTPicture(page: fft, context: context).id(fft.item.id)
        } else if let particles {
            PadParticlesPicture(page: particles, context: context).id(particles.item.id)
        } else if let page = room.page {
            if room.step == .columns {
                PadImageColumnsPicture(page: page, context: context).id(page.id)
            } else {
                PadImagePicture(page: page, context: context).id(page.id)
            }
        }
    }

    @ViewBuilder private var results: some View {
        if let fft { PadFFTSpots(page: fft) } else if let particles { PadParticlesTable(page: particles) } else if let page = room.page { PadImageResults(page: page, step: room.step) }
    }

    @ViewBuilder private var settings: some View {
        if let fft { PadFFTSettings(page: fft) } else if let particles { PadParticlesSettings(page: particles) } else { PadImageSettings(room: room, isTypingLength: $isTypingLength) }
    }

    @ViewBuilder private var exports: some View {
        if let fft {
            PadFFTExportMenu(page: fft, items: room.items, export: export)
        } else if let particles {
            PadParticlesExportMenu(page: particles, items: room.items, export: export)
        } else if let page = room.page {
            PadImageExportMenu(page: page, step: room.step, pictureExport: pictureExport, export: export)
        }
    }

    private nonisolated struct FoundParticles: Equatable {
        let item: OpenItem.ID
        let isThere: Bool
    }

    /// The image on screen in the FFT step; nil in the others.
    private var fft: PadFFTPage? { room.step == .fft ? room.page?.fft : nil }

    /// The image on screen in the Particles step; nil in the others.
    private var particles: PadParticlesPage? { room.step == .particles ? room.page?.particles : nil }

    /// The image on screen in the Atom Columns step; nil in the others.
    private var columns: PadColumns? { room.step == .columns ? room.page?.columns : nil }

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
        PadImageStep.allCases.map { PadStep(id: $0, title: $0.rawValue) }
    }

    /// The tools of all steps: the frame has one strip.
    private enum Tool: Hashable { case image(PadImageTool), particles(PadParticlesTool), column(PadColumnTool), fft(PadFFTTool) }

    private var tool: Binding<Tool> {
        Binding(get: {
            fft.map { .fft($0.tool) } ?? particles.map { .particles($0.tool) } ?? columns.map { .column($0.tool) } ?? .image(room.tool)
        }, set: { new in
            switch new {
            case .image(let tool): room.tool = tool
            case .particles(let tool): particles?.tool = tool
            case .fft(let tool): fft?.tool = tool
            case .column(let tool): columns?.tool = tool
            }
        })
    }

    private var stage: PadStage<Tool> {
        if let fft { return PadStage(panes: fft.panes, tools: PadFFTTool.allCases.map { $0.pictureTool.with(id: .fft($0)) }, tool: tool, results: fft.results) }
        if let particles {
            return PadStage(panes: particles.panes, tools: PadParticlesTool.allCases.map { $0.pictureTool.with(id: .particles($0)) }, tool: tool, results: particles.results)
        }
        var panes: [PadPane] = []
        if let page = room.page {
            let canvas = page.canvas
            panes = [PadPane(id: "image", name: "Image", size: canvas.image, zoom: canvas.zoom)]
        }
        if let columns {
            return PadStage(panes: panes, tools: columns.tools.map { $0.pictureTool.with(id: .column($0)) }, tool: tool, hasColourKey: columns.hasSwitch,
                            results: columns.results)
        }
        return PadStage(panes: panes, tools: panes.isEmpty ? [] : PadImageTool.allCases.map { $0.pictureTool.with(id: Tool.image($0)) }, tool: tool,
                        // Always the same height, with nothing measured too: another mark in hand must not move the picture under the finger.
                        results: room.page?.image == nil ? .none : .filling)
    }

    private var sentence: PadSentence {
        if export.failure == nil, let failure = room.failure { return PadSentence(.check, failure.title, detail: failure.reason) }
        if let said = export.sentence { return said }
        guard let page = room.page, let image = page.image else {
            if let failure = room.items.selected?.readFailure { return .check(failure) }
            return PadSentence(.working(nil), room.openStage ?? "Opening\u{2026}")
        }
        if let fft { return fft.sentence }
        if let particles { return particles.sentence }
        // While a finger draws or reads, its value comes first.
        if !page.canvas.touch.isActive, let said = page.refusal ?? page.measurements.notes.first(where: \.isAboutAnUndo)?.sentence {
            return .check(said)
        }
        if let entry = room.scaleEntry {
            let hint = SetScaleFormat.hint(hasLine: SetScaleFormat.linePixels(page.measurements) != nil, hasLength: entry.length() != nil,
                                           usesSelection: SetScaleFormat.usesSelection(page.measurements),
                                           hidesDatabar: page.item.databarCut != nil && !page.item.keepsDatabar)
            return PadSentence(.empty, "Set Scale", detail: hint)
        }
        if let columns { return columns.sentence }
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
        if room.tool == .pan, !page.measurements.marks.isEmpty {
            let count = page.measurements.marks.count
            return PadSentence(.result, count == 1 ? "1 measurement" : "\(count) measurements", detail: "Touch one to change it.")
        }
        if room.tool == .pan { return PadSentence(.empty, "Pick a tool to measure", detail: "Distance, angle or profile. Two fingers always zoom.") }
        return PadSentence(.empty, room.tool.pictureTool.title, detail: room.tool.pictureTool.instruction)
    }

    private var verb: PadVerb? {
        if let fft { return fft.verb }
        if let particles { return particles.verb }
        guard room.scaleEntry != nil else { return columns?.verb }
        return PadVerb("Set Scale", disabledReason: room.typedScale == nil ? "It needs a line and its length." : nil) {
            // As Return and Cancel do: with its field gone first, the keyboard's room stays free and the new scale is behind it.
            isTypingLength = false
            room.applyScale()
        }
    }
}

/// The tray: the measurements, or the Atom Columns step's chart and table.
private struct PadImageResults: View {
    let page: PadImagePage
    let step: PadImageStep

    var body: some View {
        if step != .columns {
            PadMeasurements(page: page)
        } else if let image = page.image {
            PadColumnsResults(page: page.columns, scale: ColumnCompute.scale(of: image))
        }
    }
}

/// The Export menu: the picture as it is shown, and the numbers of the step in front.
private struct PadImageExportMenu: View {
    let page: PadImagePage
    let step: PadImageStep
    let pictureExport: PadPictureExport
    let export: PadExport

    var body: some View {
        Button("Picture\u{2026}", systemImage: "photo") { pictureExport.choose(for: page.item, showingColumns: step == .columns, export: export) }
            .accessibilityIdentifier("pad.image.export.picture")
        if step == .columns {
            ForEach(ColumnTableFile.allCases, id: \.self) { table in
                Button(table.exportTitle, systemImage: "tablecells") { export.columns(table, of: page.item) }
                    .accessibilityIdentifier("pad.columns.export.\(table.rawValue)")
                    .disabled(table.blocker(page.item.columns) != nil)
            }
        } else {
            Button("Profile (CSV)\u{2026}", systemImage: "chart.xyaxis.line") { export.profile(of: page.item) }
                .accessibilityIdentifier("pad.image.export.profile")
                .disabled(ExportSnapshot.selectedProfile(in: page.measurements) == nil)
            Button("All Measurements (CSV)\u{2026}", systemImage: "tablecells") { export.measurements(of: page.item) }
                .disabled(page.measurements.marks.isEmpty)
                .accessibilityIdentifier("pad.image.export.measurements")
        }
    }
}

private extension ColumnTableFile {
    var exportTitle: String {
        switch self {
        case .columns: "Atom Columns (CSV)\u{2026}"
        case .distances: "Column Distances (CSV)\u{2026}"
        case .strain: "Column Strain (CSV)\u{2026}"
        }
    }
}

private extension PictureTool {
    func with<New: Hashable>(id: New) -> PictureTool<New> {
        PictureTool<New>(id: id, title: title, systemImage: systemImage, name: name, instruction: instruction, shortcut: shortcut,
                         disabledReason: disabledReason, accessibilityIdentifier: accessibilityIdentifier ?? "pad.tool.\(self.id)")
    }
}
