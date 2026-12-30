//
//  PadSimulationExports.swift
//  Role: what each step of the Simulation room exports on iPad: the STEM and HRTEM images as pictures, the two patterns as figures, and the
//        spots as a table. The files are the Mac app's own.
//

import ShellControls
import SwiftUI
import TEMBase
import TEMCore
import TEMSession

struct PadSimulationExports: View {
    let page: PadSimulationPage
    let items: OpenItems
    let export: PadExport
    let picture: PadPictureExport
    let figure: PadPatternFigure

    var body: some View {
        switch page.step {
        case .crystal: Button("Nothing to Export Here", systemImage: "square.and.arrow.up") {}.disabled(true)
        case .diffraction:
            figureButton(of: page.item, isThere: page.crystal != nil)
            Button("Spots (CSV)\u{2026}", systemImage: "tablecells") { PendingEdits.run { writeSpots() } }
                .disabled(page.item.simulatedSpotRows(image: page.item.session.imageOrBlank).isEmpty || export.isWriting)
                .accessibilityIdentifier("pad.simulation.export.spots")
        case .hrtem:
            Button("Picture\u{2026}", systemImage: "photo") { PendingEdits.run { picture.choose(for: page.hrtemPicture, export: export) } }
                // An image of other settings is not exported under these.
                .disabled(!page.hasHRTEM || !page.item.hrtemDocument.isCurrent)
                .accessibilityIdentifier("pad.simulation.export.picture")
        case .cbed: figureButton(of: page.cbedPicture, isThere: page.hasCBED)
        case .stem:
            Button("Picture\u{2026}", systemImage: "photo") { picture.choose(for: page.picture, export: export) }
                .disabled(!page.hasImage)
                .accessibilityIdentifier("pad.stem.export.picture")
        }
    }

    private func figureButton(of item: OpenItem, isThere: Bool) -> some View {
        Button("Figure\u{2026}", systemImage: "photo") {
            PendingEdits.run {
                export.forget()
                page.showCanvas(of: item)
                if !figure.choose(for: item) { export.failure = "The pattern is not drawn yet." }
            }
        }
        .disabled(!isThere || export.isWriting)
        .accessibilityIdentifier("pad.simulation.export.figure")
    }

    private func writeSpots() {
        guard let image = page.item.session.image else { return }
        let text = ExportSnapshot.diffractionSpotsCSV(page.item.diffraction, image: image, openItems: items, simulation: true,
                                                      dynamical: page.item.dynamicalBeams)
        export.write("\(page.name) spots", "csv") { url in
            try text.write(to: url, atomically: true, encoding: .utf8)
            return nil
        }
    }
}
