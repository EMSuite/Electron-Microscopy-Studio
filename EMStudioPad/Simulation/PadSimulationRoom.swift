//
//  PadSimulationRoom.swift
//  Role: the Simulation room on iPad: the shared iPad frame with the STEM image, its detector beside it, Compute Image, Stop and Continue in
//        the bottom line, the settings and the export.
//

import ShellPad
import ShellUndo
import SwiftUI
import TEMSession

struct PadSimulationRoom: View {
    let simulations: PadSimulations
    let page: PadSimulationPage
    let frame: PadFrameState
    let export: PadExport
    @State private var pictureExport = PadPictureExport()
    @State private var step = Step.stem

    enum Step: String, CaseIterable { case crystal = "Crystal", diffraction = "Diffraction", hrtem = "HRTEM", cbed = "CBED", stem = "STEM" }

    var body: some View {
        PadFrame(state: frame, document: document, steps: steps, step: $step, stage: stage, sentence: sentence, verb: verb,
                 undo: PadUndo(simulations.undo)) { context in
            if context.id == Self.imageID { PadSTEMPicture(page: page, context: context).id(page.id) } else { PadDetectorPicture(page: page, context: context).id(page.id) }
        } settings: {
            PadSimulationSettings(simulations: simulations, page: page)
        } export: {
            Button("Picture\u{2026}", systemImage: "photo") { pictureExport.choose(for: page.picture, export: export) }
                .disabled(!page.hasImage)
                .accessibilityIdentifier("pad.stem.export.picture")
        }
        .followsWindowUndo(simulations.undo)
        .sheet(isPresented: $pictureExport.isChoosing, onDismiss: { pictureExport.sheetIsGone(export) }, content: {
            if let choices = Binding($pictureExport.choices) { PadPictureSheet(choices: choices, export: pictureExport.want) }
        })
        // "Exported" and a failure stand until the person goes on.
        .onChange(of: page.field) { export.forget() }
        .onChange(of: page.stem.band) { export.forget() }
    }

    private static let imageID = "stem"
    /// The detector is drawn at any size. The frame shows a picture at up to 6 points for a pixel, so this lets it be as large as there is room.
    private static let detectorSize = CGSize(width: 400, height: 400)

    private var document: PadDocument? {
        PadDocument(name: page.name, detail: "Simulation, " + page.item.diffraction.crystal.lattice)
    }

    private var steps: [PadStep<Step>] {
        Step.allCases.map { PadStep(id: $0, title: $0.rawValue, disabledReason: $0 == .stem ? nil : "Not on iPad yet.") }
    }

    private var stage: PadStage<Never> {
        PadStage(panes: [PadPane(id: Self.imageID, name: "STEM image", size: page.size, zoom: page.pictureZoom),
                         PadPane(id: "detector", name: "Detector", size: Self.detectorSize, place: .inset, isStill: true, zoom: page.dialZoom)])
    }

    private var sentence: PadSentence {
        if export.failure == nil, let refusal = page.refusal { return PadSentence(.check, refusal.title, detail: refusal.reason) }
        if let said = export.sentence { return said }
        let report = page.document.report()
        let status: PadSentence.Status = switch report.status {
        case .empty: .empty
        case .working(let done): .working(done)
        case .result: .result
        case .check: .check
        }
        return PadSentence(status, page.isStopping ? "Stopping\u{2026}" : report.title, detail: report.detail)
    }

    private var verb: PadVerb? {
        let report = page.document.report()
        return report.verb.map { verb in
            PadVerb(verb.rawValue, disabledReason: page.isStopping ? "The positions under way end first." : report.verbRefusal) {
                export.forget()
                page.press(verb)
            }
        }
    }
}
