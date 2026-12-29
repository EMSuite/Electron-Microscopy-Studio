//
//  SimulationHRTEMSection.swift
//  Role: the HRTEM section of the Image room for a Simulation document's image (#894, plan row MA2): Defocus and Thickness, live,
//        with no Simulate button (a static crystal needs one orthogonal unit, computed once), Scherzer, and the method line that
//        names every setting. The section's task runs the multislice when the specimen, the beam energy or the aperture changes, and
//        each move puts a new image into the item. Presentation only; the state is `SimulationModel` and every number SimulatoKit's.
//        MA3 (#895) adds the objective aperture, the field of view, the Potential readout and the Table… sheet, and puts the
//        Microscope section under it; the transfer function strip is under the image (#921). MA4 (#896) adds the Thermal Vibrations section under it,
//        MA6 (#898) the Beside Measured section.
//        MA5 (#897) adds Atom columns, which rings the specimen's projected columns on the image (`SimulationColumnsOverlay`).
//

import ShellControls
import ShellInspector
import ShellUndo
import SwiftUI
import TEMCore
import TEMSession
import UniformTypeIdentifiers

struct SimulationHRTEMSection: View {
    let item: OpenItem
    @Environment(AppState.self) private var appState
    @Environment(\.undoManager) private var undoManager
    @State private var showsTable = false
    /// The script Export abTEM Script… writes while its panel is up.
    @State private var script: (name: String, text: String)?

    var body: some View {
        if let simulation = appState.simulationDocument(ofHRTEM: item) {
            content(simulation)
        } else {
            InspectorSection("HRTEM") {
                InspectorWarning("Its Simulation document is closed: this image no longer changes.")
            }
        }
    }

    @ViewBuilder
    private func content(_ simulation: OpenItem) -> some View {
        let model = simulation.multislice
        let analysis = simulation.diffraction
        let crystal = analysis.simulatedPhase
        let zoneAxis = analysis.simulation.zoneAxis
        let waves = model.exitWaves
        InspectorSection("HRTEM") {
            InspectorRow("Defocus") {
                OptionalNumericField(title: "Defocus", value: model.effectiveDefocusNM, format: defocusFormat, unit: "nm") {
                    setDefocus($0, of: simulation)
                }
                .help("Positive is underfocus (abTEM's sign); Scherzer is \(scherzerText(model))")
                .accessibilityIdentifier("simulation.hrtem.defocusField")
                Button("Scherzer") { change(simulation, .useScherzerDefocus) { $0.useScherzerDefocus() } }
                    .help("Sets the defocus to Scherzer defocus, √(3/2 Cs λ): \(scherzerText(model))")
                    .accessibilityIdentifier("simulation.hrtem.scherzer")
            }
            Slider(value: Binding(get: { model.effectiveDefocusNM },
                                  set: { slideDefocus(to: $0, of: simulation) }),
                   in: Self.defocusRange, step: 0.5) {
                Text("Defocus")
            }
            .labelsHidden()
            .accessibilityValue("\(UnitDisplay.number(model.effectiveDefocusNM, digits: 4)) nanometres")
            .accessibilityIdentifier("simulation.hrtem.defocus")
            // Said beside the field, not only on hover: Williams and Carter write underfocus negative (#931's review).
            Text("Positive is underfocus.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let waves, waves.waves.count > 1, let index = model.shownThicknessIndex {
                InspectorRow("Thickness") {
                    Text("\(UnitDisplay.number(waves.thicknessNM(at: index), digits: 3)) nm")
                        .monospacedDigit()
                        .accessibilityIdentifier("simulation.hrtem.thicknessValue")
                }
                Slider(value: Binding(get: { Double(index) },
                                      set: { model.setThicknessIndex(Int($0.rounded())); appState.refreshHRTEMImage(of: simulation) }),
                       in: 0 ... Double(waves.waves.count - 1), step: 1) {
                    Text("Thickness")
                }
                .labelsHidden()
                .help("Steps through the exit waves stored at whole periods of the specimen")
                .accessibilityValue("\(UnitDisplay.number(waves.thicknessNM(at: index), digits: 3)) nanometres, "
                                    + "\(index + 1) of \(waves.waves.count) stored thicknesses")
                .accessibilityIdentifier("simulation.hrtem.thickness")
            }
            InspectorRow("Objective aperture") {
                Toggle("Objective aperture", isOn: Binding(get: { model.optics.apertureMrad != nil },
                                                           set: { on in
                                                               change(simulation, .changeObjectiveAperture) {
                                                                   $0.changeOptics { $0.apertureMrad = on ? Self.defaultApertureMrad : nil }
                                                               }
                                                           }))
                    .toggleStyle(.switch).labelsHidden()
                    .help("An objective aperture cuts the transfer at its semiangle; a new aperture computes the exit waves again")
                    .accessibilityIdentifier("simulation.hrtem.aperture")
            }
            if let aperture = model.optics.apertureMrad {
                InspectorRow("Semiangle") {
                    OptionalNumericField(title: "Aperture semiangle", value: aperture, format: defocusFormat, unit: "mrad") { mrad in
                        change(simulation, .changeObjectiveAperture) { $0.changeOptics { $0.apertureMrad = mrad } }
                    }
                    .accessibilityIdentifier("simulation.hrtem.apertureSemiangle")
                }
            }
            InspectorRow("Field of view") {
                OptionalNumericField(title: "Field of view", value: model.optics.fieldOfViewNM, format: defocusFormat, unit: "nm") { nm in
                    change(simulation, .changeFieldOfView) { $0.changeOptics { $0.fieldOfViewNM = nm } }
                }
                .help("The image's width and height, up to \(UnitDisplay.number(SimulationModel.largestFieldOfViewNM, digits: 3)) nm: whole units of the specimen are tiled to cover it")
                .accessibilityIdentifier("simulation.hrtem.fieldOfView")
            }
            InspectorRow("Potential") {
                Text(HRTEMImage.potentialName).foregroundStyle(.secondary)
                    .accessibilityIdentifier("simulation.hrtem.potential")
            }
            InspectorRow("Atom columns") {
                Toggle("Atom columns", isOn: Binding(get: { model.marksColumns }, set: { model.setMarksColumns($0) }))
                    .toggleStyle(.switch).labelsHidden()
                    .help("Rings on the specimen's projected atom columns, the slab the crystal pane shows, so each contrast has its column")
                    .accessibilityValue(columnsValue(simulation))
                    .accessibilityIdentifier("simulation.hrtem.columns")
            }
            if model.marksColumns, let blocker = model.columnsBlocker(crystal: crystal, zoneAxis: zoneAxis) {
                InspectorNote(blocker)
            }
            InspectorActionRow {
                Button("Defocus and Thickness Table…") { showsTable = true }
                    .disabled(waves == nil)
                    .help("Images of the specimen at five defocus values and five thicknesses; a click picks one")
                    .accessibilityIdentifier("simulation.hrtem.table")
            }
            InspectorActionRow {
                Button("Export abTEM Script…") {
                    script = model.abTEMScript(crystal: crystal, zoneAxis: zoneAxis, appVersion: MacTEMAgentDoor.version())
                }
                .disabled(waves == nil || model.isComputing || !model.exitWavesAreCurrent(crystal: crystal, zoneAxis: zoneAxis))
                .help("A Python script that runs this image again in abTEM \(AbTEMScript.abTEMVersion): the same specimen, grid, slices, lens and defocus")
                .accessibilityIdentifier("simulation.hrtem.saveScript")
            }
            if model.isComputing {
                InspectorNote("Computing the exit waves…")
            } else if let failure = model.computeFailure {
                InspectorWarning("No exit waves: \(failure)")
            } else if let failure = model.imageFailure {
                InspectorWarning("No image: \(failure)")
            } else if case .failure(let refusal) = model.specimen(crystal: crystal, zoneAxis: zoneAxis) {
                InspectorWarning(refusal.sentence)
            }
            // The method line is a record, not a setting: the Info tab's Simulation section (#1043, `SimulationRecordSection`).
        }
        .roomExporter(isPresented: Binding(get: { script != nil }, set: { if !$0 { script = nil } }),
                      data: Data((script?.text ?? "").utf8), contentType: .pythonScript, defaultFilename: script?.name ?? "HRTEM.py",
                      didWrite: { _ in script = nil }, didFinish: { script = nil })
        .sheet(isPresented: $showsTable) {
            SimulationHRTEMTableSheet(model: model) { defocusNM, thicknessIndex in
                // The thickness is what is looked at, as with its slider.
                model.setThicknessIndex(thicknessIndex)
                setDefocus(defocusNM, of: simulation)
            }
        }
        .task(id: RunKey(crystal: model.sourceIdentity(crystal: crystal), zoneAxis: zoneAxis, thicknessNM: model.thicknessNM,
                         beamKV: analysis.typedBeamKV, apertureMrad: model.optics.apertureMrad,
                         strain: crystal.map { model.maximumStrain(crystal: $0, zoneAxis: zoneAxis) }, thermal: model.thermal != nil)) {
            await appState.computeHRTEMImage(of: simulation)
        }
        // Microscope, Thermal Vibrations and Beside Measured are the Image room's own sections, in its order (`ImageSections`, #1043).
        // The transfer function is a strip under the image (#921, `HRTEMTransferStrip`), not a section here.
    }

    /// Changes the microscope as one step, through the model's own setters, and redraws the image; an aperture change also re-runs the
    /// multislice through the task.
    private func change(_ simulation: OpenItem, _ name: UndoName, _ edit: (SimulationModel) -> Void) {
        simulation.lens.steps.perform(name, in: undoManager) { edit($0.model) }
        appState.refreshHRTEMImage(of: simulation)
    }

    private func setDefocus(_ nm: Double, of simulation: OpenItem) {
        change(simulation, .changeDefocus) { $0.setDefocus(nm: nm) }
    }

    /// One position of the slider: those that follow each other are one step.
    private func slideDefocus(to nm: Double, of simulation: OpenItem) {
        simulation.lens.steps.nudge(.changeDefocus, in: undoManager) { $0.model.setDefocus(nm: nm) }
        appState.refreshHRTEMImage(of: simulation)
    }

    /// What a change of re-runs the multislice; every other setting only re-images the stored waves.
    private struct RunKey: Equatable {
        // periphery:ignore - read by the synthesized == (and hash)
        let crystal: String?
        // periphery:ignore - read by the synthesized == (and hash)
        let zoneAxis: SIMD3<Int>
        // periphery:ignore - read by the synthesized == (and hash)
        let thicknessNM: Double
        // periphery:ignore - read by the synthesized == (and hash)
        let beamKV: Double?
        // periphery:ignore - read by the synthesized == (and hash)
        let apertureMrad: Double?
        // periphery:ignore - read by the synthesized == (and hash)
        let strain: Double?
        /// Frozen phonons off again: the static lattice runs (on, Simulate runs).
        // periphery:ignore - read by the synthesized == (and hash)
        let thermal: Bool
    }

    static let defocusRange = -100.0 ... 200.0
    /// The semiangle an objective aperture starts at when it is turned on: abTEM's examples use 20 mrad.
    static let defaultApertureMrad = 20.0

    /// VoiceOver's value of the Atom columns switch: how many columns are marked on the image.
    private func columnsValue(_ simulation: OpenItem) -> String {
        let model = simulation.multislice, analysis = simulation.diffraction
        guard model.marksColumns else { return "Off" }
        let crystal = analysis.simulatedPhase, zoneAxis = analysis.simulation.zoneAxis
        if let blocker = model.columnsBlocker(crystal: crystal, zoneAxis: zoneAxis) { return "On, none drawn: \(blocker)" }
        guard let image = item.session.image, let columns = model.drawnColumns(crystal: crystal, zoneAxis: zoneAxis, on: image) else {
            return "On, no specimen"
        }
        return "On, \(UnitDisplay.count(columns.count, "column", "columns")) marked"
    }

    private func scherzerText(_ model: SimulationModel) -> String {
        (try? model.optics.scherzerDefocusNM()).map { "\(UnitDisplay.number($0, digits: 4)) nm" } ?? "not defined for these optics"
    }
}

private let defocusFormat = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...2))
