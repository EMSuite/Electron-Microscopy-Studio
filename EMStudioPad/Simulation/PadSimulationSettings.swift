//
//  PadSimulationSettings.swift
//  Role: the Simulation room's settings on iPad, in inspector rows, by step; the STEM step's own, and Close. The other steps' are in
//        PadSimulationStepSettings.swift. Every value is the shared document's; nothing here computes one.
//

import ShellControls
import ShellInspector
import ShellUndo
import SwiftUI
import TEMBase
import TEMCore
import TEMSession

struct PadSimulationSettings: View {
    let simulations: PadSimulations
    let page: PadSimulationPage

    var body: some View {
        switch page.step {
        case .crystal: PadCrystalSettings(page: page)
        case .diffraction: PadSpotSettings(page: page)
        case .hrtem: PadHRTEMSettings(page: page)
        case .cbed: PadCBEDSettings(page: page)
        case .stem: stem
        }
        InspectorSection("Simulation") { PadCloseRow(simulations: simulations, page: page) }
    }

    @ViewBuilder private var stem: some View {
        InspectorSection("Detector") { PadDetectorRows(page: page) }
        InspectorSection(page.name) { PadSpecimenRows(page: page) }
        InspectorSection("Beam") { PadBeamRows(page: page) }
        InspectorSection("Vibrations") { PadVibrationRows(page: page, atRest: STEMImage.notQuantitative) }
        if page.hasImage { PadContrastSection(presentation: page.picture.presentation) }
        InspectorSection("Model") { PadModelRows(page: page) }
    }
}

private struct PadDetectorRows: View {
    let page: PadSimulationPage

    var body: some View {
        let stem = page.stem, band = stem.band
        SegmentedPicker(label: "Detector", items: STEMDetector.allCases.map { detector in
            (Optional(detector), .title(detector.title, disabledReason: stem.fits(detector) ? nil : "Its ring runs past the angles collected"))
        }, selection: Binding(get: { stem.detector }, set: { new in if let new { page.setScan(.changeDetector) { $0.setDetector(new) } } }))
            .accessibilityIdentifier("pad.stem.detector")
        InspectorRow("Inner") {
            PadNumber(title: "Inner angle", value: band.inner, digits: 0, unit: "mrad") { page.setBand(STEMBand(inner: $0, outer: page.stem.band.outer)) }
                .accessibilityIdentifier("pad.stem.inner")
        }
        InspectorRow("Outer") {
            PadNumber(title: "Outer angle", value: band.outer, digits: 0, unit: "mrad") { page.setBand(STEMBand(inner: page.stem.band.inner, outer: $0)) }
                .accessibilityIdentifier("pad.stem.outer")
        }
        InspectorNote("The ring can move after a run: the image follows without a new one.")
    }
}

private struct PadSpecimenRows: View {
    let page: PadSimulationPage

    var body: some View {
        PadCrystalRow(page: page)
        PadDirectionRow(page: page)
        PadThicknessRow(page: page)
        if page.hasImage || page.field != nil {
            InspectorSwitchRow("Atom columns", isOn: Binding(get: { page.showsColumns || !page.hasImage }, set: { page.showsColumns = $0 }))
                .disabled(!page.hasImage)
                .accessibilityIdentifier("pad.stem.columns")
        }
        if page.showsColumns, page.hasImage, !page.fieldFitsImage {
            InspectorNote("The columns show again on an image of these settings.")
        }
    }
}

private struct PadBeamRows: View {
    let page: PadSimulationPage

    var body: some View {
        PadVoltageRow(page: page)
        InspectorRow("Convergence angle") {
            PadNumber(title: "Convergence angle", value: page.stem.settings.semiangleMrad, digits: 2, unit: "mrad") { new in
                if page.takes(new, in: STEMSettings.semiangleRangeMrad, "mrad") {
                    page.setScan(.changeSemiangle) { $0.changeSettings { $0.semiangleMrad = new } }
                }
            }
            .accessibilityIdentifier("pad.stem.convergence")
        }
        PadAberrationRow(page: page)
        InspectorNote(page.item.multislice.optics.csMM == 0 ? "A corrected lens, in focus." : "The focus follows the aberration (Scherzer).")
    }
}

struct PadVibrationRows: View {
    let page: PadSimulationPage
    /// What an image of atoms at rest is good for.
    let atRest: String

    var body: some View {
        let multislice = page.item.multislice
        InspectorSwitchRow("Atoms vibrate", isOn: Binding(get: { multislice.thermal != nil }, set: { new in
            page.setLens(new ? .turnOnFrozenPhonons : .turnOffFrozenPhonons) {
                $0.model.useThermalVibrations(new, crystal: page.item.diffraction.simulatedPhase)
            }
        }))
        .accessibilityIdentifier("pad.stem.vibrations")
        if let thermal = multislice.thermal {
            InspectorRow("Averaged") {
                PadNumber(title: "Vibrations averaged", value: Double(thermal.configurations), digits: 0, unit: nil) { new in
                    let range = HRTEMThermal.configurationRange
                    guard page.takes(new.rounded(), in: Double(range.lowerBound)...Double(range.upperBound), "vibrations") else { return }
                    var changed = thermal
                    changed.configurations = Int(new.rounded())
                    page.setLens(.changeConfigurations) { $0.model.setThermal(changed) }
                }
                .accessibilityIdentifier("pad.stem.averaged")
            }
            InspectorNote("The image is the mean over this many frozen vibrations (configurations). Each atom moves by \(thermal.sigmaText()) along each axis.")
        } else {
            InspectorNote(atRest)
        }
    }
}

/// What the image is computed with, and what a run costs.
private struct PadModelRows: View {
    let page: PadSimulationPage

    var body: some View {
        if let scan = page.stem.scan, !scan.isEmpty {
            InspectorNote(scan.methodLine(band: page.stem.band, locale: .current))
        }
        if case .success(let run) = page.document.run(), !page.stem.holds(run.key),
           let line = try? STEMImage.planLine(run.built, settings: page.stem.settings, volts: run.key.volts, configurations: page.item.multislice.thermal?.configurations ?? 1) {
            InspectorNote(line)
        }
        if let wrap = page.document.wrapSentence() { InspectorWarning(wrap) }
        InspectorNote("Multislice. Noise and electrons that lost energy are left out. The detector\u{2019}s picture is the mean brightness at each angle, drawn evenly round the beam.")
    }
}

private struct PadCloseRow: View {
    let simulations: PadSimulations
    let page: PadSimulationPage
    @State private var isAsking = false

    var body: some View {
        InspectorActionRow {
            Button("Close Simulation") { if page.stem.scan == nil, !page.hasCBED, page.item.multislice.exitWaves?.thermal == nil { simulations.close(page) } else { isAsking = true } }
                .accessibilityIdentifier("pad.simulation.close")
                .confirmationDialog("Close \(page.name)?", isPresented: $isAsking, titleVisibility: .visible) {
                    Button("Close Simulation", role: .destructive) { simulations.close(page) }
                } message: {
                    Text("Its pictures are not kept yet. Export them first if you need them.")
                }
        }
    }
}

/// A number to type, with the pad that has a point, or the keys that have a minus too (a corrected microscope often has a negative aberration).
struct PadNumber: View {
    let title: String
    let value: Double?
    let digits: Int
    let unit: String?
    var isSigned = false
    let commit: (Double) -> Void

    var body: some View {
        OptionalNumericField(title: title, value: value, format: FloatingPointFormatStyle<Double>.number.grouping(.never).precision(.fractionLength(0...digits)),
                             unit: unit, onCommit: commit)
            .keyboardType(isSigned ? .numbersAndPunctuation : digits == 0 ? .numberPad : .decimalPad)
    }
}
