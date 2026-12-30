//
//  PadSimulationStepSettings.swift
//  Role: the settings of the Crystal, Diffraction, HRTEM and CBED steps on iPad, and the rows several steps have (the crystal, its direction,
//        the thickness, the voltage). Every value is the shared document's, set by the Mac's own steps.
//

import DiffractoCore
import ShellControls
import ShellInspector
import ShellUndo
import SwiftUI
import TEMBase
import TEMCore
import TEMSession

// MARK: Rows of several steps

struct PadCrystalRow: View {
    let page: PadSimulationPage

    var body: some View {
        InspectorActionRow {
            Button("Change Crystal\u{2026}") {
                page.step = .crystal
                page.isChoosing = true
            }
            .accessibilityIdentifier("pad.simulation.change")
        }
    }
}

struct PadDirectionRow: View {
    let page: PadSimulationPage

    var body: some View {
        if let crystal = page.crystal {
            let analysis = page.item.diffraction, axis = analysis.simulation.zoneAxis
            // Tilted off its axis it looks along none of them, and a press turns it back.
            let isAlong = analysis.drawnOrientation.map { ZoneAxisOverlay.isAlong($0, zoneAxis: axis, cell: crystal.structure.cell) } ?? true
            SegmentedPicker(label: "Direction of view", items: ZoneAxisSettling.axes(for: crystal.structure).map { (Optional($0), .title(ZoneAxisText.text($0))) },
                            selection: Binding(get: { isAlong ? axis : nil }, set: { if let new = $0 { page.setDirection(new) } }))
                .accessibilityIdentifier("pad.simulation.direction")
        }
    }
}

struct PadThicknessRow: View {
    let page: PadSimulationPage

    var body: some View {
        InspectorRow("Thickness") {
            PadNumber(title: "Thickness", value: page.item.multislice.thicknessNM, digits: 2, unit: "nm") { new in
                if page.takes(new, in: SimulationSpecimen.thicknessRangeNM, "nm") { page.setSpecimen(.changeThickness) { $0.setThickness(nm: new) } }
            }
            .accessibilityIdentifier("pad.simulation.thickness")
        }
        if case .failure(let refusal) = page.item.multislice.specimen(crystal: page.crystal, zoneAxis: page.item.diffraction.simulation.zoneAxis) {
            InspectorWarning(refusal.sentence)
            if let strain = refusal.acceptableStrain {
                InspectorActionRow { Button("Build with Strain") { page.accept(strain: strain) }.accessibilityIdentifier("pad.simulation.strain") }
            }
        }
    }
}

struct PadVoltageRow: View {
    let page: PadSimulationPage

    var body: some View {
        InspectorRow("Voltage") {
            PadNumber(title: "Voltage", value: page.item.diffraction.typedBeamKV, digits: 1, unit: "kV") { new in
                if page.takes(new, in: 20...1000, "kV") { page.setLens(.changeVoltage) { $0.setVoltage(kV: new) } }
            }
            .accessibilityIdentifier("pad.simulation.voltage")
        }
    }
}

struct PadAberrationRow: View {
    let page: PadSimulationPage

    var body: some View {
        InspectorRow("Spherical aberration") {
            PadNumber(title: "Spherical aberration", value: page.item.multislice.optics.csMM, digits: 3, unit: "mm", isSigned: true) { new in
                if page.takes(new, in: -10...10, "mm") { page.setOptics(.changeSphericalAberration) { $0.csMM = new } }
            }
            .accessibilityIdentifier("pad.simulation.cs")
        }
    }
}

/// Goes through the exit waves stored at whole periods of the crystal.
private struct PadStoredThickness: View {
    let page: PadSimulationPage

    var body: some View {
        let model = page.item.multislice
        if let waves = model.exitWaves, waves.waves.count > 1, let index = model.shownThicknessIndex,
           model.exitWavesAreCurrent(crystal: page.crystal, zoneAxis: page.item.diffraction.simulation.zoneAxis) {
            PadIndexSlider(title: "Shown thickness", index: index, count: waves.waves.count, value: "\(UnitDisplay.number(waves.thicknessNM(at: index), digits: 3)) nm",
                           id: "pad.simulation.shownThickness") { page.showWaves(at: $0) }
        }
    }
}

/// Steps through what a run stored, with the value it has there.
private struct PadIndexSlider: View {
    let title: String
    let index: Int
    let count: Int
    let value: String
    let id: String
    let pick: (Int) -> Void

    var body: some View {
        InspectorRow(title) { Text(value).monospacedDigit().accessibilityIdentifier(id + ".value") }
        Slider(value: Binding(get: { Double(index) }, set: { pick(Int($0.rounded())) }), in: 0...Double(count - 1), step: 1) { Text(title) }
            .labelsHidden()
            .accessibilityValue("\(value), \(index + 1) of \(count)")
            .accessibilityIdentifier(id)
    }
}

// MARK: Crystal

struct PadCrystalSettings: View {
    let page: PadSimulationPage

    var body: some View {
        InspectorSection("Turn to") {
            PadDirectionRow(page: page)
            InspectorNote("Drag the crystal to turn it, or two fingers to turn it in the plane. Near a zone axis it settles on it.")
        }
        if let crystal = page.crystal {
            InspectorSection("Crystal") {
                InspectorRow("Name") { Text(crystal.name) }
                if let group = crystal.structure.spaceGroupType?.internationalSymbol { InspectorRow("Space group") { Text(group) } }
                InspectorNote(DiffractionPhases.latticeText(crystal.structure.cell, locale: .autoupdatingCurrent))
                InspectorRow("Atoms in the cell") { Text("\(crystal.structure.sites.count)").monospacedDigit() }
                PadCrystalRow(page: page)
            }
        }
        InspectorSection("Specimen") {
            PadThicknessRow(page: page)
            if let crystal = page.crystal,
               case .success(let built) = page.item.multislice.specimen(crystal: crystal, zoneAxis: page.item.diffraction.simulation.zoneAxis) {
                InspectorNote(SimulationSpecimen.summary(built, phase: crystal.name, zoneAxis: page.item.diffraction.simulation.zoneAxis))
            }
        }
    }
}

// MARK: Diffraction

struct PadSpotSettings: View {
    let page: PadSimulationPage
    @AppStorage(LaueZoneSettings.circlesKey) private var showsCircles = LaueZoneSettings.circlesDefault

    var body: some View {
        let analysis = page.item.diffraction, model = page.item.multislice, image = page.item.session.imageOrBlank
        InspectorSection(page.name) {
            PadCrystalRow(page: page)
            PadDirectionRow(page: page)
        }
        InspectorSection("Beam") { PadVoltageRow(page: page) }
        InspectorSection("Intensities") {
            SegmentedPicker(label: "Intensities", items: [(false, .title("Kinematic")), (true, .title("Dynamical"))],
                            selection: Binding(get: { model.isDynamical }, set: { on in
                                page.setSpecimen(on ? .useDynamicalIntensities : .useKinematicIntensities) { $0.setDynamical(on) }
                            }))
                .accessibilityIdentifier("pad.simulation.intensities")
            if model.isDynamical {
                PadThicknessRow(page: page)
                PadStoredThickness(page: page)
                if !model.isComputing, let absence = model.dynamicalAbsence(crystal: page.crystal, zoneAxis: analysis.simulation.zoneAxis) { InspectorWarning(absence) }
                if model.thermal != nil {
                    InspectorActionRow {
                        Button("Let the Atoms Rest") { page.setLens(.turnOffFrozenPhonons) { $0.model.useThermalVibrations(false, crystal: page.crystal) } }
                            .accessibilityIdentifier("pad.simulation.rest")
                    }
                }
                if let offAxis = page.item.dynamicalOffAxis { InspectorWarning(offAxis) }
                if let beams = page.item.dynamicalBeams { InspectorNote(beams.methodLine(locale: .autoupdatingCurrent)) }
            } else {
                InspectorNote("Kinematic: each electron is scattered once. The specimen\u{2019}s thickness is left out.")
            }
        }
        InspectorSection("Show") {
            SegmentedPicker(label: "Spot names", items: HKLLabelMode.allCases.map { ($0, .title($0.title)) },
                            selection: Binding(get: { analysis.simulation.labelMode }, set: { analysis.simulation.labelMode = $0 }))
                .accessibilityIdentifier("pad.simulation.names")
            InspectorSwitchRow("Laue zone circles", isOn: $showsCircles).accessibilityIdentifier("pad.simulation.laue")
            let rings = page.item.laueZoneRings(image: image).filter { showsCircles || !$0.isOnPattern }
            if !rings.isEmpty { InspectorNote(LaueZoneRing.sentence(rings, locale: .autoupdatingCurrent)) }
            InspectorSwitchRow("Double diffraction", isOn: Binding(get: { analysis.simulation.doubleDiffraction }, set: { on in
                page.setPattern(.changeDoubleDiffraction) { $0.simulation.doubleDiffraction = on }
            }))
            .accessibilityIdentifier("pad.simulation.double")
            InspectorRow("Excitation error") {
                PadNumber(title: "Excitation error", value: analysis.simulation.excitationError, digits: 4, unit: "Å⁻¹") { new in
                    if page.takes(new, in: 0.001...1, "Å⁻¹") { page.setPattern(.changeExcitationError) { $0.setExcitationError(new) } }
                }
                .accessibilityIdentifier("pad.simulation.excitation")
            }
        }
    }
}

// MARK: HRTEM

struct PadHRTEMSettings: View {
    let page: PadSimulationPage

    var body: some View {
        let model = page.item.multislice
        InspectorSection("Focus") {
            InspectorRow("Defocus") {
                PadNumber(title: "Defocus", value: model.effectiveDefocusNM, digits: 2, unit: "nm", isSigned: true) { page.setDefocus($0) }
                    .accessibilityIdentifier("pad.simulation.defocus")
            }
            Slider(value: Binding(get: { model.effectiveDefocusNM }, set: { page.slideDefocus(to: $0) }), in: PadSimulationPage.defocusRange, step: 0.5) { Text("Defocus") }
                .labelsHidden()
                .accessibilityValue("\(UnitDisplay.number(model.effectiveDefocusNM, digits: 4)) nanometres")
                .accessibilityIdentifier("pad.simulation.defocus.slider")
            InspectorNote("Positive is underfocus.")
            InspectorActionRow {
                Button("Scherzer Defocus") { page.useScherzerDefocus() }
                    .disabled(model.defocusNM == nil)
                    .accessibilityIdentifier("pad.simulation.scherzer")
            }
        }
        InspectorSection(page.name) {
            PadCrystalRow(page: page)
            PadDirectionRow(page: page)
            PadThicknessRow(page: page)
            PadStoredThickness(page: page)
            InspectorSwitchRow("Atom columns", isOn: Binding(get: { model.marksColumns }, set: { model.setMarksColumns($0) }))
                .accessibilityIdentifier("pad.simulation.columns")
            if model.marksColumns, let blocker = model.columnsBlocker(crystal: page.crystal, zoneAxis: page.item.diffraction.simulation.zoneAxis) { InspectorNote(blocker) }
        }
        InspectorSection("Microscope") { PadOpticsRows(page: page) }
        InspectorSection("Vibrations") {
            PadVibrationRows(page: page, atRest: "The atoms rest, and the image follows each setting at once.")
            if case .success(let line)? = model.thermalPlanLine(crystal: page.crystal, zoneAxis: page.item.diffraction.simulation.zoneAxis) { InspectorNote(line) }
        }
        if page.hasHRTEM {
            PadContrastSection(presentation: page.hrtemPicture.presentation)
            if let waves = model.exitWaves, let index = model.shownThicknessIndex {
                InspectorSection("Model") {
                    InspectorNote(HRTEMImage.methodLine(waves, thicknessIndex: index, defocusNM: model.effectiveDefocusNM, optics: model.optics, locale: .autoupdatingCurrent))
                }
            }
        }
    }
}

private struct PadOpticsRows: View {
    let page: PadSimulationPage

    var body: some View {
        let optics = page.item.multislice.optics
        PadVoltageRow(page: page)
        SegmentedPicker(label: "Optics", items: [HRTEMPreset.uncorrected, .csCorrected].map { (Optional($0), .title($0.rawValue)) },
                        selection: Binding(get: { HRTEMPreset.of(optics) }, set: { preset in
                            if let preset { page.setOptics(.changeOptics) { $0 = preset.applied(to: $0) } }
                        }))
            .accessibilityIdentifier("pad.simulation.optics")
        PadAberrationRow(page: page)
        InspectorRow("Focal spread") {
            PadNumber(title: "Focal spread", value: optics.focalSpreadNM, digits: 3, unit: "nm") { new in take(new, 0...1000, "nm", .changeFocalSpread) { $0.focalSpreadNM = new } }
                .accessibilityIdentifier("pad.simulation.focalSpread")
        }
        InspectorRow("Angular spread") {
            PadNumber(title: "Angular spread", value: optics.angularSpreadMrad, digits: 3, unit: "mrad") { new in take(new, 0...100, "mrad", .changeAngularSpread) { $0.angularSpreadMrad = new } }
                .accessibilityIdentifier("pad.simulation.angularSpread")
        }
        InspectorSwitchRow("Objective aperture", isOn: Binding(get: { optics.apertureMrad != nil }, set: { on in
            page.setOptics(.changeObjectiveAperture) { $0.apertureMrad = on ? SimulationHRTEMSection.defaultApertureMrad : nil }
        }))
        .accessibilityIdentifier("pad.simulation.aperture")
        if let aperture = optics.apertureMrad {
            InspectorRow("Semiangle") {
                PadNumber(title: "Aperture semiangle", value: aperture, digits: 2, unit: "mrad") { new in take(new, 0.1...100, "mrad", .changeObjectiveAperture) { $0.apertureMrad = new } }
                    .accessibilityIdentifier("pad.simulation.aperture.semiangle")
            }
        }
        InspectorRow("Field of view") {
            PadNumber(title: "Field of view", value: optics.fieldOfViewNM, digits: 2, unit: "nm") { new in
                take(new, 0.1...SimulationModel.largestFieldOfViewNM, "nm", .changeFieldOfView) { $0.fieldOfViewNM = new }
            }
            .accessibilityIdentifier("pad.simulation.fieldOfView")
        }
    }

    private func take(_ value: Double, _ range: ClosedRange<Double>, _ unit: String, _ name: UndoName, _ edit: (inout HRTEMOptics) -> Void) {
        if page.takes(value, in: range, unit) { page.setOptics(name, edit) }
    }
}

// MARK: CBED

struct PadCBEDSettings: View {
    let page: PadSimulationPage

    var body: some View {
        let model = page.item.cbed, document = page.item.cbedDocument
        InspectorSection(page.name) {
            PadCrystalRow(page: page)
            PadDirectionRow(page: page)
            if let tilt = document.tilt, let note = CBEDTilt.note(tilt, zoneAxis: page.item.diffraction.simulation.zoneAxis) { InspectorNote(note) }
        }
        InspectorSection("Beam") {
            PadVoltageRow(page: page)
            InspectorRow("Convergence angle") {
                PadNumber(title: "Convergence angle", value: page.item.diffraction.typedBeamKV.flatMap { model.semiangle(shortestG: document.shortestG, volts: $0 * 1000) },
                          digits: 3, unit: "mrad") { new in
                    if page.takes(new, in: CBEDSettings.semiangleRangeMrad, "mrad") { page.setCBED(.changeSemiangle) { $0.semiangleMrad = new } }
                }
                .accessibilityIdentifier("pad.cbed.convergence")
            }
            InspectorActionRow {
                Button("Fit Discs") { page.fitDiscs() }
                    .disabled(model.settings.semiangleMrad == nil)
                    .accessibilityIdentifier("pad.cbed.fit")
            }
            InspectorNote(document.overlapSentence ?? "Fit Discs sets the largest angle that keeps the discs apart.")
        }
        InspectorSection("Thickness") {
            InspectorRow("Largest") {
                PadNumber(title: "Largest thickness", value: model.settings.largestThicknessNM, digits: 1, unit: "nm") { new in
                    if page.takes(new, in: CBEDSettings.largestThicknessRangeNM, "nm") { page.setCBED(.changeLargestThickness) { $0.largestThicknessNM = new } }
                }
                .accessibilityIdentifier("pad.cbed.largest")
            }
            if let pattern = model.pattern, pattern.patterns.count > 1, let index = model.shownIndex {
                PadIndexSlider(title: "Shown", index: index, count: pattern.patterns.count, value: "\(UnitDisplay.number(pattern.thicknessesNM[index], digits: 3)) nm",
                               id: "pad.cbed.thickness") { page.showCBED(at: $0) }
            }
            InspectorNote("One run stores a pattern about every \(UnitDisplay.number(model.settings.thicknessStepNM, digits: 3)) nm.")
        }
        InspectorSection("Pattern") {
            InspectorSwitchRow("Disc names", isOn: Binding(get: { page.namesDisks }, set: { page.namesDisks = $0 })).accessibilityIdentifier("pad.cbed.names")
            InspectorRow("Angular step") {
                PadNumber(title: "Angular step", value: model.settings.angularStepMrad, digits: 3, unit: "mrad/px") { new in
                    if page.takes(new, in: CBEDSettings.angularStepRangeMrad, "mrad/px") { page.setCBED(.changeAngularStep) { $0.angularStepMrad = new } }
                }
                .accessibilityIdentifier("pad.cbed.step")
            }
            InspectorRow("Pattern edge") {
                PadNumber(title: "Pattern edge", value: model.settings.edgeMrad, digits: 2, unit: "mrad") { new in
                    if page.takes(new, in: CBEDSettings.edgeRangeMrad, "mrad") { page.setCBED(.changePatternEdge) { $0.edgeMrad = new } }
                }
                .accessibilityIdentifier("pad.cbed.edge")
            }
        }
        if page.hasCBED {
            let view = page.cbedPicture.diffractionView
            PadContrastSection(presentation: view.presentation)
            InspectorSection("Scale") {
                InspectorSwitchRow("Logarithmic", isOn: Binding(get: { view.useLog }, set: { view.useLog = $0 })).accessibilityIdentifier("pad.cbed.log")
            }
        }
        InspectorSection("Model") {
            if let pattern = model.pattern, let index = model.shownIndex { InspectorNote(pattern.methodLine(at: index, locale: .autoupdatingCurrent)) }
            if let plan = document.plan {
                InspectorNote(plan.sentence)
                if let small = plan.smallBoxSentence { InspectorWarning(small) }
            }
        }
    }
}
