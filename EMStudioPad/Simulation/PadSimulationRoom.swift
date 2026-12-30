//
//  PadSimulationRoom.swift
//  Role: the Simulation room on iPad: the shared iPad frame with the five steps of one simulation (Crystal, Diffraction, HRTEM, CBED, STEM),
//        each with its pictures, its tools, what the bottom line says and does, its settings and its exports.
//

import ShellControls
import ShellPad
import ShellUndo
import SwiftUI
import TEMBase
import TEMCore
import TEMSession

struct PadSimulationRoom: View {
    let simulations: PadSimulations
    @Bindable var page: PadSimulationPage
    let frame: PadFrameState
    let export: PadExport
    @State private var pictureExport = PadPictureExport()
    @State private var figure = PadPatternFigure()

    var body: some View {
        PadFrame(state: frame, document: document, steps: steps, step: $page.step, stage: stage, sentence: sentence, verb: verb,
                 undo: PadUndo(simulations.undo)) { context in
            picture(context)
        } notice: {
            if asks { PadCrystalChooser(page: page) }
        } results: {
            switch page.step {
            case .diffraction: PadSpotTable(page: page)
            case .hrtem: PadTransfer(page: page)
            case .crystal, .cbed, .stem: EmptyView()
            }
        } settings: {
            if !asks { PadSimulationSettings(simulations: simulations, page: page) }
        } export: {
            PadSimulationExports(page: page, items: simulations.items, export: export, picture: pictureExport, figure: figure)
        }
        .followsWindowUndo(simulations.undo)
        .modifier(DiffractionAddPhaseSheet(item: page.item))
        .sheet(isPresented: $pictureExport.isChoosing, onDismiss: { pictureExport.sheetIsGone(export) }, content: {
            if let choices = Binding($pictureExport.choices) { PadPictureSheet(choices: choices, export: pictureExport.want) }
        })
        .sheet(isPresented: $figure.isChoosing) { figure.sheetIsGone(export) } content: {
            if let choices = Binding($figure.choices), let snapshot = figure.snapshot {
                PadPatternFigureSheet(choices: choices, snapshot: snapshot, export: figure.want)
            }
        }
        // Read once for each launch, when it is first needed.
        .task { await PhaseServices.loadLibrary() }
        .task(id: page.wavesKey) { await page.updateWaves() }
        .onChange(of: page.crystal) { page.crystalChanged() }
        // "Exported" and a failure stand until the person goes on.
        .onChange(of: page.field) { export.forget() }
        .onChange(of: page.stem.band) { export.forget() }
        .onChange(of: page.step) { export.forget() }
        .onChange(of: page.item.diffraction.simulation) { export.forget() }
        .onChange(of: page.item.multislice.effectiveDefocusNM) { export.forget() }
        .onChange(of: page.item.cbed.settings) { export.forget() }
    }

    /// The page to choose a crystal stands in the picture's place.
    private var asks: Bool { page.step == .crystal && page.asksForCrystal }

    private static let stem = "stem", detector = "detector", crystal = "crystal", beside = "crystal.beside", pattern = "pattern", hrtem = "hrtem", cbed = "cbed"
    /// The detector is drawn at any size. The frame shows a picture at up to 6 points for a pixel, so this lets it be as large as there is room.
    private static let detectorSize = CGSize(width: 400, height: 400)

    @ViewBuilder private func picture(_ context: PadPictureContext) -> some View {
        switch context.id {
        case Self.stem: PadSTEMPicture(page: page, context: context)
        case Self.detector: PadDetectorPicture(page: page, context: context)
        case Self.crystal, Self.beside: PadCrystalPicture(page: page, context: context)
        case Self.pattern: PadSpotPicture(page: page, context: context)
        case Self.hrtem: PadHRTEMPicture(page: page, context: context)
        case Self.cbed: PadCBEDPicture(page: page, context: context)
        default: EmptyView()
        }
    }

    private var document: PadDocument? {
        PadDocument(name: page.name, detail: page.crystal.map { "Simulation, " + $0.lattice } ?? "Simulation")
    }

    private var steps: [PadStep<SimulationStep>] {
        SimulationStep.allCases.map { PadStep(id: $0, title: $0.title, disabledReason: $0.unavailableReason(hasCrystal: page.crystal != nil)) }
    }

    private var stage: PadStage<PadSimulationTool> {
        let tools = PadSimulationTool.of(page.step).enumerated().map { $1.pictureTool(at: $0) }
        var stage = PadStage(panes: panes, tools: tools, tool: $page.tool, results: page.step == .diffraction ? .filling : page.step == .hrtem ? .fitting : .none)
        if asks { stage.hasSettings = false }
        return stage
    }

    private var panes: [PadPane] {
        let crystal = PadPane(id: Self.beside, name: "Crystal", place: .inset, kind: .field, isStill: true, zoom: page.crystalZoom)
        switch page.step {
        case .crystal:
            return asks ? [] : [PadPane(id: Self.crystal, name: "Crystal", kind: .field, isStill: true, zoom: page.crystalZoom)]
        case .diffraction:
            return [PadPane(id: Self.pattern, name: "Diffraction pattern", size: Self.size(of: page.item), zoom: page.spotZoom), crystal]
        case .hrtem:
            return [PadPane(id: Self.hrtem, name: "HRTEM image", size: page.hasHRTEM ? Self.size(of: page.hrtemPicture) : Self.detectorSize, zoom: page.hrtemZoom)]
        case .cbed:
            return [PadPane(id: Self.cbed, name: "CBED pattern", size: page.hasCBED ? Self.size(of: page.cbedPicture) : Self.detectorSize, zoom: page.cbedZoom), crystal]
        case .stem:
            return [PadPane(id: Self.stem, name: "STEM image", size: page.size, zoom: page.pictureZoom),
                    PadPane(id: Self.detector, name: "Detector", size: Self.detectorSize, place: .inset, isStill: true, zoom: page.dialZoom)]
        }
    }

    private static func size(of item: OpenItem) -> CGSize {
        let image = item.session.imageOrBlank
        return CGSize(width: image.width, height: image.height)
    }

    // MARK: The bottom line

    private var sentence: PadSentence {
        if export.failure == nil, let refusal = page.refusal { return PadSentence(.check, refusal.title, detail: refusal.reason) }
        if let said = export.sentence { return said }
        if let failure = page.item.diffraction.crystalFailure { return PadSentence(.check, "The crystal was not taken", detail: failure.asSentence) }
        if asks { return PadSentence(.empty, "Which phase?", detail: "Choose one of My Phases, search online, or open a CIF.") }
        switch page.step {
        case .crystal:
            return PadSentence(.empty, page.item.diffraction.orientationHeaderLine(locale: .autoupdatingCurrent) ?? page.name,
                               detail: "Drag to turn it. It settles on a zone axis when it is close.")
        case .diffraction: return spots
        case .hrtem, .cbed, .stem:
            let report = page.report
            let status: PadSentence.Status = switch report.status {
            case .empty: .empty
            case .working(let done): .working(done)
            case .result: .result
            case .check: .check
            }
            return PadSentence(status, page.step == .stem && page.isStopping ? "Stopping\u{2026}" : report.title, detail: report.detail)
        }
    }

    private var spots: PadSentence {
        let item = page.item, analysis = item.diffraction
        if item.multislice.isDynamical, item.multislice.isComputing { return PadSentence(.working(nil), "Computing the intensities") }
        let title = analysis.orientationHeaderLine(locale: .autoupdatingCurrent) ?? page.name
        switch item.simulatedSpots(image: item.session.imageOrBlank) {
        case .success(let spots)?:
            let count = "\(UnitDisplay.count(spots.count, "spot", "spots")) on the pattern" + DiffractionSimulationText.doubleDiffraction(spots, of: " of them") + "."
            // The person asked for dynamical intensities and sees others: that comes before the count.
            let doubt = item.multislice.isDynamical && item.dynamicalBeams == nil
                ? item.dynamicalOffAxis ?? item.multislice.dynamicalAbsence(crystal: page.crystal, zoneAxis: analysis.simulation.zoneAxis) : nil
            return PadSentence(doubt == nil ? .result : .check, title, detail: doubt ?? count)
        case .failure(let absence)?: return PadSentence(.check, title, detail: absence.sentence.asSentence)
        case nil: return PadSentence(.empty, title)
        }
    }

    private var verb: PadVerb? {
        guard page.step == .hrtem || page.step == .cbed || page.step == .stem, page.crystal != nil else { return nil }
        let report = page.report
        return report.verb.map { verb in
            PadVerb(verb == .compute && page.step == .cbed ? "Compute Pattern" : verb.rawValue,
                    disabledReason: page.step == .stem && page.isStopping ? "The positions under way end first." : report.verbRefusal) {
                export.forget()
                page.press(verb)
            }
        }
    }
}
