//
//  PadFFTExport.swift
//  Role: the FFT step's Export menu: the transform as PNG, the spots and the radial profile as CSV, each by the Mac app's own export code.
//

import SwiftUI
import TEMCore
import TEMSession

extension PadImageExport {
    /// In the shape it has on screen, also where the image is not square: there is no panel that could offer one pixel for a bin instead.
    func transform(in items: OpenItems) {
        guard let snapshot = ExportSnapshot.transformSnapshot(in: items) else { return }
        let options = ExportSnapshot.options(scaleBar: snapshot.defaults.scaleBar, marks: snapshot.defaults.marks, offersMarks: snapshot.defaults.offersMarks)
        let leavesOutNames = Self.leavesOutFileNames
        write(snapshot.defaultName, "png") { _ = try await snapshot.write(to: $0, options: options, asShown: snapshot.offersAsShown, leaveOutFileNames: leavesOutNames); return nil }
    }

    func spots(in items: OpenItems) {
        guard let snapshot = ExportSnapshot.spotsSnapshot(in: items) else { return }
        let leavesOutNames = Self.leavesOutFileNames
        write(snapshot.defaultName, "csv") { try await snapshot.write(to: $0, leaveOutFileNames: leavesOutNames); return nil }
    }

    func radialProfile(in items: OpenItems) {
        guard let snapshot = ExportSnapshot.radialProfileSnapshot(in: items) else { return }
        let leavesOutNames = Self.leavesOutFileNames
        write(snapshot.defaultName, "csv") { try await snapshot.write(to: $0, leaveOutFileNames: leavesOutNames); return nil }
    }
}

struct PadFFTExportMenu: View {
    let page: PadFFTPage
    let items: OpenItems
    let export: PadImageExport

    var body: some View {
        let analysis = page.analysis
        Button("Transform (PNG)\u{2026}", systemImage: "photo") { export.transform(in: items) }
            .disabled(!analysis.isSpectrumCurrent)
        Button("Spots (CSV)\u{2026}", systemImage: "tablecells") { export.spots(in: items) }
            .disabled(!analysis.isSpectrumCurrent || !page.spots.contains { $0.measured != nil })
        Button("Radial Profile (CSV)\u{2026}", systemImage: "chart.xyaxis.line") { export.radialProfile(in: items) }
            .disabled(!analysis.isSpectrumCurrent || analysis.spectrum?.profile == nil)
    }
}
