//
//  PadPatternRoom.swift
//  Role: the Diffraction room on iPad: the shared iPad frame with the pattern, its two tools, the rings and spots in the tray, the settings
//        and the export.
//

import ShellCanvas
import ShellControls
import ShellPad
import ShellUndo
import SwiftUI
import TEMCore
import TEMSession

struct PadPatternRoom: View {
    let room: PadImages
    @Bindable var page: PadPatternPage
    let frame: PadFrameState
    let export: PadExport
    @State private var figure = PadPatternFigure()
    @State private var phases = PadPhaseSheets()
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        ScrollViewReader { settings in
            PadFrame(state: frame, document: document, steps: steps, step: $page.step, stage: stage, sentence: sentence, verb: verb(settings),
                     undo: PadUndo(room.undo)) { context in
                PadPatternPicture(page: page, context: context).id(page.id)
            } results: {
                if page.step == .index { PadIndexTable(page: page) } else { PadPatternTable(page: page) }
            } settings: {
                // A text typed for one pattern never reaches the next.
                Group {
                    if page.step == .index { PadIndexSettings(room: room, page: page, phases: phases) } else { PadPatternSettings(room: room, page: page) }
                }
                .id(page.id)
            } export: {
                PadPatternExportMenu(page: page, items: room.items, export: export, figure: figure)
            }
            // The standard is chosen in the settings, so they open with it.
            .onChange(of: page.isCalibrating) { _, isCalibrating in
                guard isCalibrating else { return }
                withAnimation(reducesMotion ? nil : .smooth) { frame.show(.settings) }
                settings.scrollTo(PadPatternSettings.standardID, anchor: .top)
            }
        }
        .sheet(isPresented: $figure.isChoosing) { figure.sheetIsGone(export) } content: {
            if let choices = Binding($figure.choices), let snapshot = figure.snapshot {
                PadPatternFigureSheet(choices: choices, snapshot: snapshot, export: figure.want)
            }
        }
        .sheet(isPresented: $phases.isChoosing) { phases.chooserIsGone(page) } content: { PadPhaseChooser(page: page, sheets: phases) }
        .sheet(isPresented: $phases.isFinding) { PadFindPhases(page: page, openItems: room.items) }
        .modifier(DiffractionAddPhaseSheet(item: page.item))
        .task { await PhaseServices.loadLibrary() }
        .followsWindowUndo(room.undo)
        // The first ring or spot shows the table; after that the tray stays as the person leaves it.
        .onChange(of: page.rows.count) { old, new in
            export.forget()
            if old == 0, new > 0 { withAnimation(reducesMotion ? nil : .smooth) { frame.show(.results) } }
        }
        // A failure and "Exported" stand until the person goes on.
        .onChange(of: page.view.selection) { export.forget() }
        .onChange(of: page.tool) { forget() }
        .onChange(of: page.isCalibrating) { forget() }
        .onChange(of: page.step) { forget() }
        .onChange(of: page.analysis.isIndexing) { _, isIndexing in
            forget()
            if !isIndexing, page.step == .index, !page.analysis.indexSpotRows.isEmpty { withAnimation(reducesMotion ? nil : .smooth) { frame.show(.results) } }
        }
        .onChange(of: page.item.frame) { forget() }
        .onChange(of: page.canvas.touch.isActive) { _, isActive in if isActive { forget() } }
        .onChange(of: isComingBack, initial: true) { _, isComingBack in if !isComingBack { page.noteFrames() } }
    }

    private func forget() {
        room.failure = nil
        export.forget()
    }

    /// The rings kept with the file are being fitted again: until then nothing can be said of its scale.
    private var isComingBack: Bool { room.work.restoring.contains(.image(page.item.id)) }

    private var document: PadDocument? {
        guard let image = page.image else { return PadDocument(name: page.item.url.lastPathComponent, detail: "Opening\u{2026}") }
        let scale = isComingBack ? "\u{2026}" : page.calibration.map { PadPatternFormat.scale($0.deltaQ) } ?? "no scale"
        return PadDocument(name: image.fileName, detail: "\(image.width) \u{00D7} \(image.height) px, \(scale)")
    }

    private var steps: [PadStep<PadPatternStep>] {
        PadPatternStep.allCases.map { PadStep(id: $0, title: $0.rawValue, disabledReason: $0 == .thickness ? "Not on iPad yet." : nil) }
    }

    private var stage: PadStage<PadPatternTool> {
        let isIndex = page.step == .index
        return PadStage(panes: [PadPane(id: "pattern", name: "Pattern", size: page.size, zoom: page.canvas.zoom)],
                        tools: isIndex ? [] : PadPatternTool.allCases.map(\.pictureTool), tool: $page.tool,
                        results: (isIndex ? page.analysis.indexSpotRows.isEmpty : page.rows.isEmpty) ? .none : .filling)
    }

    private var sentence: PadSentence {
        if export.failure == nil, let failure = room.failure { return PadSentence(.check, failure.title, detail: failure.reason) }
        if let said = export.sentence { return said }
        if isComingBack { return PadSentence(.working(nil), "Bringing the rings and spots back\u{2026}") }
        if page.step == .index { return page.analysis.isFindingCentre ? PadSentence(.working(nil), "Looking for the beam\u{2026}") : page.indexSentence }
        if page.analysis.isFitting { return PadSentence(.working(nil), "Fitting the ring\u{2026}") }
        if page.analysis.isFindingCentre { return PadSentence(.working(nil), "Looking for the beam\u{2026}") }
        let isTouched = page.canvas.touch.isActive
        if !isTouched, let refusal = page.refusal {
            return PadSentence(.check, refusal.title, detail: refusal.reason.asSentence)
        }
        if page.isCalibrating {
            let families = page.analysis.standardFamilies(), index = page.analysis.familyIndex
            let name = families.indices.contains(index) ? "\(page.analysis.standard.name) \(families[index].name)" : page.analysis.standard.name
            return PadSentence(.empty, "Drag the ring onto \(name)", detail: "The fit then finds it between the dashed circles.")
        }
        if !isTouched, let row = page.selected { return said(row) }
        if page.tool == .spot { return PadSentence(.empty, "Touch a spot", detail: "Its centre is fitted, and its spacing is read.") }
        guard let ring = page.shownRing?.ring else { return PadSentence(.empty, "No centre yet") }
        guard let d = page.spacing(of: ring.radius) else {
            return PadSentence(.empty, "Ring at \(PadPatternFormat.radius(ring.radius))", detail: "The pattern has no scale yet: calibrate it in Settings.")
        }
        // Where the ring stands is read, not measured: a fit gives the number to keep.
        return PadSentence(.empty, "d = \(PadPatternFormat.spacing(d))", detail: "Drag the ring onto spots or rings to read their spacing.")
    }

    private func said(_ row: DiffractionReadoutRow) -> PadSentence {
        let name = PadPatternFormat.name(row)
        guard let radius = row.radiusPx else { return PadSentence(.check, "\(name) was not fitted", detail: row.verdictWords.asSentence) }
        guard let d = row.d else { return PadSentence(.result, "\(name): \(PadPatternFormat.radius(radius))", detail: "The pattern has no scale yet.") }
        var detail = PadPatternFormat.radius(radius)
        if page.isScale(row.isCalibrating) {
            detail = "It set the scale."
        } else if page.expects {
            detail = if let listed = PadPatternFormat.listed(row), let difference = PadPatternFormat.difference(row) {
                "\(page.analysis.crystal.name) \(listed), \(difference)"
            } else {
                "\(page.analysis.crystal.name): \(PadPatternFormat.unlisted(row))."
            }
        }
        return PadSentence(.result, "\(name): d = \(PadPatternFormat.spacing(d))", detail: detail)
    }

    private func verb(_ settings: ScrollViewProxy) -> PadVerb? {
        page.step == .index ? isComingBack ? nil : indexVerb(settings) : calibrateVerb
    }

    private func indexVerb(_ settings: ScrollViewProxy) -> PadVerb? {
        if page.analysis.isIndexing { return PadVerb("Stop", isQuiet: true) { page.analysis.stop() } }
        switch page.indexNeed {
        case .centre, .scale: return PadVerb("Calibrate") { page.step = .calibrate }
        case .voltage:
            return PadVerb("Set Voltage") {
                PendingEdits.commitAll()
                guard page.indexNeed == .voltage else { return }
                withAnimation(reducesMotion ? nil : .smooth) { frame.show(.settings) }
                settings.scrollTo(PadIndexSettings.voltageID, anchor: .top)
            }
        case .phase, .crystal: return PadVerb("Choose Phase") { phases.isChoosing = true }
        case nil: break
        }
        guard page.analysis.indexOutcome == nil || page.indexIsOutdated else { return nil }
        return PadVerb("Index") { PendingEdits.run { page.index() } }
    }

    private var calibrateVerb: PadVerb? {
        guard page.tool == .adjust, !page.analysis.isFitting, !isComingBack else { return nil }
        if page.isCalibrating {
            return PadVerb("Calibrate", disabledReason: page.analysis.standardFamilies().isEmpty ? "The standard lists no ring." : nil) { PendingEdits.run { page.fit() } }
        }
        // A ring's or spot's result is on screen: the button comes back with the ring.
        return page.selected == nil && page.shownRing != nil ? PadVerb("Fit Ring") { PendingEdits.run { page.fit() } } : nil
    }
}

extension PadPatternTool {
    var pictureTool: PictureTool<PadPatternTool> {
        let (title, image, key, instruction): (String, String, KeyEquivalent, String) = switch self {
        case .adjust: ("Adjust", "circle.dashed", "1", "Drag the ring by its handle, or its centre. One finger beside it moves the picture.")
        case .spot: ("Spot", "scope", "2", "Touch a spot to read its spacing.")
        }
        return PictureTool(id: self, title: title, systemImage: image, instruction: instruction, shortcut: KeyboardShortcut(key, modifiers: [.command, .control]))
    }
}

nonisolated extension String {
    var uppercasedFirst: String { prefix(1).uppercased() + dropFirst() }
    /// The kits' reasons come with and without a capital and a full stop.
    var asSentence: String { uppercasedFirst + (hasSuffix(".") ? "" : ".") }
}
