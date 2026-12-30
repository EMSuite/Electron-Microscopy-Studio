//
//  PadSpotTable.swift
//  Role: the simulated spots in the tray: which reflection each one is, its spacing, and its intensity where the pattern is dynamical. The rows
//        are the Mac's Spots table.
//

import SwiftUI
import TEMBase
import TEMCore
import TEMSession

struct PadSpotTable: View {
    let page: PadSimulationPage

    var body: some View {
        let rows = page.item.simulatedSpotRows(image: page.item.session.imageOrBlank), isDynamical = page.item.dynamicalBeams != nil
        ScrollView([.vertical, .horizontal]) {
            LazyVStack(alignment: .leading, spacing: 0) {
                PadTableColumns(first: 92) {
                    Text("Spot")
                    Text("Spacing")
                    Text("q")
                    if isDynamical { Text("Intensity") }
                }
                .padTableHeader()
                ForEach(rows) { row in
                    PadTableColumns(first: 92) {
                        Text(row.hklText)
                        Text("\(UnitDisplay.number(row.d, digits: 4)) Å")
                        Text("\(UnitDisplay.number(row.q, digits: 4)) Å⁻¹")
                        if isDynamical { Text(row.dynamicalPercent.map { "\(UnitDisplay.number($0, digits: 3)) %" } ?? "\u{2013}") }
                    }
                    .padTableRow(isSelected: false)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .accessibilityIdentifier("pad.simulation.spots")
    }
}

/// The transfer function of the lens as it is set, with the crystal's strongest spacings on its axis.
struct PadTransfer: View {
    let page: PadSimulationPage

    var body: some View {
        let model = page.item.multislice
        switch Result(catching: { try HRTEMTransferCurve.of(model.optics, defocusNM: model.effectiveDefocusNM) }) {
        case .success(let curve):
            let reach = curve.frequencies.last ?? 0
            SimulationTransferChart(curve: curve, spacings: page.item.diffraction.strongestSpacings().filter { 10 / $0.d <= reach })
                .padding(.horizontal, 12)
        case .failure(let error):
            Text("No transfer function: \(ErrorDetail.text(error))").padding(12)
        }
    }
}
