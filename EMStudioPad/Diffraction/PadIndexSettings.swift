//
//  PadIndexSettings.swift
//  Role: the Index step's settings on iPad: the phase, the voltage, how Index runs, and the predicted spots over the pattern. Every value is
//        the shared analysis's, and every change is one step of the window's undo.
//

import DiffractoCore
import ShellControls
import ShellInspector
import ShellPhaseLibrary
import ShellUndo
import SwiftUI
import TEMBase
import TEMCore
import TEMSession

struct PadIndexSettings: View {
    let room: PadImages
    let page: PadPatternPage
    let phases: PadPhaseSheets
    static let voltageID = "Voltage"

    var body: some View {
        InspectorSection("Phase") { PadIndexPhaseRows(page: page, phases: phases) }
        InspectorSection("Microscope") { PadPatternVoltageRow(page: page) }.id(Self.voltageID)
        InspectorSection("Index") { PadIndexRows(page: page) }
        InspectorSection("Predicted Spots") { PadPredictedRows(page: page) }
        PadContrastSection(presentation: page.view.presentation)
        PadPatternFileSection(room: room, page: page)
    }
}

struct PadIndexPhaseRows: View {
    let page: PadPatternPage
    let phases: PadPhaseSheets
    /// What the standard is good for in this step, while no crystal is chosen; nil for Index's words.
    var standardNote: String?

    var body: some View {
        let analysis = page.analysis
        if analysis.isCrystalChosen {
            InspectorValueRow("Phase", analysis.crystal.name)
            if let group = analysis.crystal.structure.spaceGroupType?.internationalSymbol { InspectorValueRow("Space group", group) }
            InspectorValueRow("Lattice", DiffractionCrystal.latticeText(analysis.crystal.structure.cell, locale: UnitDisplay.reader))
        } else {
            InspectorNote(standardNote ?? "Index compares the pattern with a crystal. The standard \(analysis.standard.name) only calibrates.")
        }
        if let phase = PhaseServices.library.phases.first(where: { DiffractionPhases.isOutdated($0, in: analysis) }) {
            InspectorNote("Changed in My Phases since it was chosen here.")
            InspectorActionRow {
                Button("Update Phase") { page.use(DiffractionPhases.crystal(for: phase)) }
                    .accessibilityIdentifier("pad.pattern.phase.update")
            }
        }
        InspectorActionRow {
            Button(analysis.isCrystalChosen ? "Change Phase\u{2026}" : "Choose Phase\u{2026}") { phases.isChoosing = true }
                .accessibilityIdentifier("pad.pattern.phase.choose")
            Button("Find Phases\u{2026}") { phases.isFinding = true }
                .accessibilityIdentifier("pad.pattern.phase.find")
        }
        if let why = analysis.crystalFailure { InspectorWarning(why) }
    }
}

struct PadPatternVoltageRow: View {
    let page: PadPatternPage

    var body: some View {
        if let volts = page.image?.voltage, volts > 0 {
            InspectorValueRow("Voltage", "\(Num.sig(volts / 1000, 4)) kV")
        } else {
            InspectorRow("Voltage") {
                OptionalNumericField(title: "Voltage", value: page.analysis.typedBeamKV,
                                     format: FloatingPointFormatStyle<Double>.number.grouping(.never).precision(.fractionLength(0...2)), unit: "kV") { page.setVoltage($0) }
                .keyboardType(.decimalPad)
                .accessibilityIdentifier("pad.pattern.voltage")
            }
        }
    }
}

private struct PadIndexRows: View {
    let page: PadPatternPage

    var body: some View {
        let analysis = page.analysis, count = analysis.solutions.count
        if count > 1 {
            InspectorRow("Solution") {
                Stepper("\(analysis.solutionIndex + 1) of \(count)", onIncrement: { page.selectSolution(analysis.solutionIndex + 1) },
                        onDecrement: { page.selectSolution(analysis.solutionIndex - 1) })
                    .monospacedDigit()
                    .fixedSize()
                    .accessibilityLabel("Solution")
                    .accessibilityValue("\(analysis.solutionIndex + 1) of \(count)")
                    .accessibilityIdentifier("pad.pattern.index.solution")
            }
            InspectorNote("The pattern cannot tell these orientations apart. The best is first.")
        }
        InspectorSwitchRow("Fit scale", isOn: Binding(get: { analysis.fitScale }, set: { isOn in page.set(.changeFitScale) { $0.fitScale = isOn } }))
            .accessibilityIdentifier("pad.pattern.index.fitScale")
        InspectorRow("Tolerance") {
            OptionalNumericField(title: "Tolerance", value: analysis.tolerancePercent,
                                 format: FloatingPointFormatStyle<Double>.number.grouping(.never).precision(.fractionLength(0...2)), unit: "%") { percent in
                page.set(.changeTolerance) { $0.setTolerance(percent: percent) }
            }
            .keyboardType(.decimalPad)
            .accessibilityIdentifier("pad.pattern.index.tolerance")
        }
        InspectorNote("Fit scale lets the scale move by up to 3 % to suit the crystal. The tolerance is how far a spacing may be off.")
        let canFlip = analysis.simulation.isShown && analysis.isCrystalChosen && analysis.drawnOrientation != nil
        if canFlip || !analysis.spots.isEmpty {
            InspectorActionRow {
                if canFlip {
                    Button("Flip 180°") { page.set(.flip) { $0.flip() } }
                        .accessibilityIdentifier("pad.pattern.index.flip")
                }
                if !analysis.spots.isEmpty {
                    Button("Remove Spots") { page.set(.removeSpots) { $0.removeSpots() } }
                        .accessibilityIdentifier("pad.pattern.index.removeSpots")
                }
            }
            if !analysis.spots.isEmpty { InspectorNote("Without marked spots, Index finds them again.") }
        }
    }
}

private struct PadPredictedRows: View {
    let page: PadPatternPage

    var body: some View {
        let analysis = page.analysis, settings = analysis.simulation
        let simulated = page.image.flatMap { page.item.simulatedSpots(image: $0) }
        InspectorSwitchRow("Show", isOn: Binding(get: { analysis.simulation.isShown }, set: { analysis.simulation.isShown = $0 }))
            .accessibilityIdentifier("pad.pattern.predicted.show")
        InspectorRow("Labels") {
            Picker("Labels", selection: Binding(get: { analysis.simulation.labelMode }, set: { analysis.simulation.labelMode = $0 })) {
                ForEach(HKLLabelMode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            .accessibilityIdentifier("pad.pattern.predicted.labels")
        }
        InspectorSwitchRow("Double diffraction", isOn: Binding(get: { settings.doubleDiffraction }, set: { isOn in
            page.set(.changeDoubleDiffraction) { $0.simulation.doubleDiffraction = isOn }
        }))
        .accessibilityIdentifier("pad.pattern.predicted.double")
        InspectorRow("Excitation error") {
            OptionalNumericField(title: "Excitation error", value: settings.excitationError,
                                 format: FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...4)), unit: "Å⁻¹") { sigma in
                page.set(.changeExcitationError) { $0.setExcitationError(sigma) }
            }
            .keyboardType(.decimalPad)
            .accessibilityIdentifier("pad.pattern.predicted.excitation")
        }
        DiffractionOrientationRows(analysis: analysis)
        // Why nothing is drawn is said by the bottom line while the phase, the scale or the voltage is missing.
        if page.indexNeed == nil, let line = DiffractionSimulationText.summary(simulated, crystal: analysis.crystal.name, zoneAxis: settings.zoneAxis) {
            if case .failure? = simulated { InspectorWarning(line) } else { InspectorNote(line) }
        }
        ForEach(legend(simulated), id: \.spoken) { entry in
            HStack(spacing: 10) {
                if entry.isHollow { Image(systemName: "circle").imageScale(.small).frame(width: 16) } else { SpotMarkSample(entry.mark) }
                Text(entry.spoken.uppercasedFirst)
            }
            .font(.callout)
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
        }
    }

    private func legend(_ simulated: DiffractionAnalysis.SimulatedSpots?) -> [DiffractionLegend.Entry] {
        guard case .success(let spots)? = simulated else { return [] }
        let analysis = page.analysis
        return DiffractionLegend.entries(overlayShown: true, phase: analysis.crystal.name, hasFound: !analysis.spots.isEmpty,
                                         hasUnexplained: !DiffractionLegend.unexplained(in: analysis.indexSpotRows).isEmpty,
                                         hasDoubleDiffraction: spots.contains(where: \.isDoubleDiffraction))
    }
}
