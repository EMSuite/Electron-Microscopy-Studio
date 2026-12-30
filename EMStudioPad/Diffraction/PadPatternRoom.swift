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
    /// Of the panes that are not zoomed.
    @State private var stillZoom = PaneZoomModel()
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        // Worked out once for all that shows it.
        let powder = page.step == .powder ? page.powderMatch(in: room.items) : nil
        ScrollViewReader { settings in
            PadFrame(state: frame, document: document, steps: steps, step: $page.step, stage: stage(powder), sentence: sentence(powder), verb: verb(settings, powder),
                     undo: PadUndo(room.undo)) { context in
                switch context.id {
                case Self.mapPane: PadZoneAxisMap(page: page, context: context)
                case Self.chartPane: if let powder { PadPowderChart(page: page, match: powder, context: context) }
                default: PadPatternPicture(page: page, context: context, powder: powder?.table).id(page.id)
                }
            } results: {
                switch page.step {
                case .calibrate: PadPatternTable(page: page)
                case .index: PadIndexTable(page: page)
                case .tiltPlan: PadTiltTable(page: page)
                case .powder: if let powder { PadPowderTable(page: page, match: powder) }
                case .thickness: PadThicknessResults(page: page)
                }
            } settings: {
                // A text typed for one pattern never reaches the next.
                Group {
                    switch page.step {
                    case .calibrate: PadPatternSettings(room: room, page: page)
                    case .index: PadIndexSettings(room: room, page: page, phases: phases)
                    case .tiltPlan: PadTiltSettings(room: room, page: page)
                    case .powder: PadPowderSettings(room: room, page: page, phases: phases)
                    case .thickness: PadThicknessSettings(room: room, page: page, phases: phases)
                    }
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
        .onChange(of: page.holder.selected) { forget() }
        .onChange(of: page.holder.settings) { forget() }
        .onChange(of: page.powder.setup) { forget() }
        .onChange(of: page.powderPeakID) { forget() }
        .onChange(of: page.analysis.isIndexing) { _, isIndexing in
            forget()
            if !isIndexing, page.step == .index, !page.analysis.indexSpotRows.isEmpty { withAnimation(reducesMotion ? nil : .smooth) { frame.show(.results) } }
        }
        .onChange(of: page.item.thickness.isMeasuring) { _, isMeasuring in
            forget()
            if !isMeasuring, page.step == .thickness, page.thicknessMeasured != nil { withAnimation(reducesMotion ? nil : .smooth) { frame.show(.results) } }
        }
        .onChange(of: page.item.frame) { forget() }
        .onChange(of: page.canvas.touch.isActive) { _, isActive in if isActive { forget() } }
        .onChange(of: isComingBack, initial: true) { _, isComingBack in if !isComingBack { page.cameBack() } }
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
        PadPatternStep.allCases.map { PadStep(id: $0, title: $0.rawValue) }
    }

    static let mapPane = "map", chartPane = "chart"

    private func stage(_ powder: PadPowderMatch?) -> PadStage<PadPatternTool> {
        let pattern = PadPane(id: "pattern", name: "Pattern", size: page.size, zoom: page.canvas.zoom)
        let panes: [PadPane], hasResults: Bool
        switch page.step {
        case .calibrate: (panes, hasResults) = ([pattern], !page.rows.isEmpty)
        case .index: (panes, hasResults) = ([pattern], !page.analysis.indexSpotRows.isEmpty)
        case .tiltPlan:
            hasResults = page.tiltPlan != nil
            panes = hasResults ? [PadPane(id: Self.mapPane, name: "Zone Axes", kind: .field, isStill: true, zoom: stillZoom), pattern] : [pattern]
        case .powder:
            (panes, hasResults) = ([pattern, PadPane(id: Self.chartPane, name: "Powder Pattern", kind: .spectrum, isStill: true, zoom: stillZoom)],
                                   powder?.table.rows.isEmpty == false)
        case .thickness: (panes, hasResults) = ([pattern], page.thicknessMeasured != nil)
        }
        return PadStage(panes: panes, tools: page.step == .calibrate ? PadPatternTool.allCases.map(\.pictureTool) : [], tool: $page.tool,
                        results: hasResults ? .filling : .none)
    }

    private func sentence(_ powder: PadPowderMatch?) -> PadSentence {
        if export.failure == nil, let failure = room.failure { return PadSentence(.check, failure.title, detail: failure.reason) }
        if let said = export.sentence { return said }
        if isComingBack { return PadSentence(.working(nil), "Bringing the rings and spots back\u{2026}") }
        if page.step == .calibrate, page.analysis.isFitting { return PadSentence(.working(nil), "Fitting the ring\u{2026}") }
        if page.analysis.isFindingCentre { return PadSentence(.working(nil), "Looking for the beam\u{2026}") }
        switch page.step {
        case .calibrate: return calibrateSentence
        case .index: return page.indexSentence
        case .tiltPlan: return page.tiltSentence
        case .powder: return powder.map(page.powderSentence) ?? PadSentence(.empty, "Powder")
        case .thickness: return page.thicknessSentence
        }
    }

    private var calibrateSentence: PadSentence {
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

    private func verb(_ settings: ScrollViewProxy, _ powder: PadPowderMatch?) -> PadVerb? {
        guard !isComingBack else { return nil }
        switch page.step {
        case .calibrate: return calibrateVerb
        case .index: return indexVerb(settings)
        case .tiltPlan: return tiltVerb
        case .powder: return powderVerb(powder)
        case .thickness: return thicknessVerb(settings)
        }
    }

    /// What leads to something a step still needs; nil for a need no button can answer.
    private func verb(for need: PadIndexNeed, _ isStillNeeded: @escaping @MainActor () -> Bool, _ settings: ScrollViewProxy) -> PadVerb? {
        switch need {
        case .centre, .scale: PadVerb("Calibrate") { page.step = .calibrate }
        case .voltage:
            PadVerb("Set Voltage") {
                PendingEdits.commitAll()
                guard isStillNeeded() else { return }
                withAnimation(reducesMotion ? nil : .smooth) { frame.show(.settings) }
                settings.scrollTo(PadIndexSettings.voltageID, anchor: .top)
            }
        case .phase, .crystal: PadVerb("Choose Phase") { phases.isChoosing = true }
        }
    }

    private var tiltVerb: PadVerb? {
        guard page.tiltPlan != nil, !page.indexIsOutdated else { return PadVerb("Index") { page.step = .index } }
        guard page.holder.settings.axisAngleDeg == nil, !page.tiltPartners(in: room.items).isEmpty else { return nil }
        let partner = page.tiltPartner(in: room.items)
        return PadVerb("Calibrate Axis", disabledReason: partner == nil ? "Choose the second pattern in Settings." : nil) {
            PendingEdits.run { if let partner { page.calibrateTiltAxis(from: partner) } }
        }
    }

    private func powderVerb(_ match: PadPowderMatch?) -> PadVerb? {
        guard let match, match.table.settings.kind == .rings else { return nil }
        if page.calibration == nil { return PadVerb("Calibrate") { page.step = .calibrate } }
        return match.telling.isEmpty && match.beyond.isEmpty ? PadVerb("Fit Rings") { page.step = .calibrate } : nil
    }

    private func thicknessVerb(_ settings: ScrollViewProxy) -> PadVerb? {
        guard !page.item.thickness.isMeasuring else { return nil }
        if let need = page.thicknessNeed {
            // Its words say why nothing is measured, and another crystal would not help.
            if case .crystal = need { return nil }
            return verb(for: need, { page.thicknessNeed == .voltage }, settings)
        }
        return page.thicknessOutcome == nil ? PadVerb("Measure Thickness") { PendingEdits.run { page.measureThickness() } } : nil
    }

    private func indexVerb(_ settings: ScrollViewProxy) -> PadVerb? {
        if page.analysis.isIndexing { return PadVerb("Stop", isQuiet: true) { page.analysis.stop() } }
        if let need = page.indexNeed { return verb(for: need, { page.indexNeed == .voltage }, settings) }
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
