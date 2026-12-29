//
//  SimulationStep.swift
//  Role: a simulation is one document with steps (#1311): Crystal, Diffraction, HRTEM, CBED, STEM. The sidebar of every window that
//        shows a part of a simulation lists them in a section of their own, above the shown workspace's other steps, so what was made
//        from one crystal is found in one place, whichever tab it is in.
//
//        Crystal and Diffraction are the Simulation document's own parts (`DiffractionPart.crystal` and `.simulate`). HRTEM, CBED and
//        STEM are pictures of their own, each in its tab, on their Simulate step: a row brings that tab forward, or opens it the first
//        time. Opening a picture starts no long run; the toolbar's Simulate does. A static lattice's HRTEM image is live, as before.
//

import Foundation
import ShellUndo
import TEMCore
import TEMSession

nonisolated enum SimulationStep: String, CaseIterable, Identifiable, Sendable {
    case crystal, diffraction, hrtem, cbed, stem

    var id: String { rawValue }

    /// The sidebar section's title, and the first word of the toolbar's name for a step.
    static let sectionTitle = "Simulation"

    var title: String {
        switch self {
        case .crystal: "Crystal"
        case .diffraction: "Diffraction"
        case .hrtem: "HRTEM"
        case .cbed: "CBED"
        case .stem: "STEM"
        }
    }

    var subtitle: String {
        switch self {
        case .crystal: "The phase, its orientation and the specimen every simulation here is made from"
        case .diffraction: "The spot pattern, kinematic or dynamical"
        case .hrtem: "The high-resolution image, with defocus and thickness"
        case .cbed: "The convergent-beam pattern of a focused probe"
        case .stem: "The scanned image, with its detectors"
        }
    }

    var systemImage: String {
        switch self {
        case .crystal: "cube.transparent"
        case .diffraction: "circle.grid.3x3"
        case .hrtem: "photo"
        case .cbed: "circle.circle"
        case .stem: "dot.scope"
        }
    }

    /// The toolbar's centre display: "Simulation · Crystal".
    var toolbarRoom: String { "\(Self.sectionTitle) · \(title)" }

    /// The item the step is shown in, for the Simulation document at `simulation`.
    func url(of simulation: URL) -> URL {
        switch self {
        case .crystal, .diffraction: simulation
        case .hrtem: DemoDocuments.hrtemURL(of: simulation)
        case .cbed: DemoDocuments.cbedURL(of: simulation)
        case .stem: DemoDocuments.stemURL(of: simulation)
        }
    }

    static let noCrystalSentence = "Needs a phase: choose one in Crystal"

    /// Why the step cannot be shown, nil when it can. Crystal always can: it is where the others get what they need.
    func unavailableReason(hasCrystal: Bool) -> String? {
        self == .crystal || hasCrystal ? nil : Self.noCrystalSentence
    }

    /// Where a step stands: the row's tick and its line.
    struct Standing: Sendable, Equatable {
        var isDone: Bool
        var line: String
    }

    /// CBED: whether the stored patterns are those of the settings now.
    static func cbedStanding(isRunning: Bool, hasPattern: Bool, isCurrent: Bool) -> Standing {
        if isRunning { return Standing(isDone: false, line: "Simulating…") }
        guard hasPattern else { return Standing(isDone: false, line: "Not simulated yet") }
        return isCurrent ? Standing(isDone: true, line: "Simulated") : Standing(isDone: false, line: "Settings changed: simulate again")
    }
}

extension AppState {
    /// The Simulation document the shown file is or was made from, while it is open in any window; nil for a measured file.
    var simulationFamily: OpenItem? {
        guard let item = openItems.selected else { return nil }
        if DemoDocuments.isSimulation(item.url) { return item }
        return simulationDocument(ofHRTEM: item) ?? simulationDocument(ofCBED: item) ?? simulationDocument(ofSTEM: item)
    }

    /// The shown simulation's title (`DemoDocuments.simulationTitle`); nil for a measured file.
    var simulationTitle: String? {
        guard let item = openItems.selected, let simulation = simulationFamily else { return nil }
        let source = simulation.multislice.sourceName(crystal: simulation.diffraction.simulatedPhase, zoneAxis: simulation.diffraction.simulation.zoneAxis)
        return DemoDocuments.simulationTitle(item.url, source: source,
                                             savedAs: SimulationSessions.file(of: simulation)?.deletingPathExtension().lastPathComponent)
    }

    /// The simulation's step the window is in; nil in a step of the workspace itself (Thickness, Measure) and with no simulation shown.
    var simulationStep: SimulationStep? {
        guard let item = openItems.selected, simulationFamily != nil else { return nil }
        switch navigation.workspaceArea {
        case .diffraction:
            let step = diffractionStep
            if DemoDocuments.isCBED(item.url) { return step == .simulate ? .cbed : nil }
            guard DemoDocuments.isSimulation(item.url) else { return nil }
            return step == .crystal ? .crystal : step == .simulate ? .diffraction : nil
        case .image:
            guard imageRoomStep == .simulate else { return nil }
            return DemoDocuments.isSTEM(item.url) ? .stem : DemoDocuments.isHRTEM(item.url) ? .hrtem : nil
        default:
            return nil
        }
    }

    /// Why `step` cannot be shown now, nil when it can.
    func simulationStepUnavailableReason(_ step: SimulationStep) -> String? {
        guard let simulation = simulationFamily else { return DiffractionPart.simulationOnlySentence }
        return step.unavailableReason(hasCrystal: simulation.diffraction.simulatedPhase != nil || simulation.multislice.atomModel != nil)
    }

    /// The steps of the shown workspace the sidebar lists under it: without those the Simulation section has.
    var listedDiffractionSteps: [DiffractionStep] {
        simulationFamily == nil ? diffractionSteps : diffractionSteps.filter { $0 != .crystal && $0 != .simulate }
    }

    var listedImagingSteps: [ImagingStep] {
        simulationFamily == nil ? imagingSteps : imagingSteps.filter { $0 != .simulate }
    }

    /// Shows `step`: in this window when it holds the step's picture, else its tab is brought forward, or opened the first time. A step
    /// that cannot be shown is not. Returns the task of an opening.
    @discardableResult
    func selectSimulationStep(_ step: SimulationStep) -> Task<Void, Never>? {
        guard simulationStepUnavailableReason(step) == nil, let simulation = simulationFamily else { return nil }
        // The step is the convergent beam's pattern; a parallel beam has none. It changes the beam a person set, so Undo has it back.
        if step == .cbed { simulation.cbed.steps.perform(.useConvergentBeam, in: undoManager) { $0.setConvergent(true) } }
        let url = step.url(of: simulation.url)
        let held = pairedItem(at: url)
        if let held {
            if held.state !== self { held.state.showWindow?() }
            held.state.enter(step, item: held.item)
        }
        if held?.state !== self { navigation.simulationTabsShown += 1 }
        // The HRTEM image follows the crystal as it is now, with its inspector hidden too (`showHRTEMImage`).
        if step == .hrtem { return showHRTEMImage(of: simulation) }
        return held == nil ? open(urls: [url]) : nil
    }

    /// Shows `step` of `item`, a file of this window.
    func enter(_ step: SimulationStep, item: OpenItem) {
        if openItems.selected?.id != item.id { openItems.select(item.id) }
        switch step {
        case .crystal: selectDiffractionPart(.crystal)
        case .diffraction, .cbed: selectDiffractionPart(.simulate)
        case .hrtem, .stem: selectImagingStep(.simulate)
        }
    }

    /// Where `step` stands; for a step that cannot be shown, its reason. Nil with no simulation shown.
    func simulationStanding(_ step: SimulationStep) -> SimulationStep.Standing? {
        guard let simulation = simulationFamily else { return nil }
        if let reason = simulationStepUnavailableReason(step) { return SimulationStep.Standing(isDone: false, line: reason) }
        switch step {
        case .crystal:
            let analysis = simulation.diffraction
            if let model = simulation.multislice.atomModel { return SimulationStep.Standing(isDone: true, line: model.name) }
            guard let phase = analysis.simulatedPhase else { return SimulationStep.Standing(isDone: false, line: "No phase yet") }
            return SimulationStep.Standing(isDone: true, line: "\(phase.name) \(PatternIndexing.zoneText(analysis.simulation.zoneAxis))")
        case .diffraction:
            // Live: nothing to finish, so no tick.
            return SimulationStep.Standing(isDone: false, line: simulation.multislice.isDynamical ? "Dynamical" : "Kinematic")
        case .hrtem:
            guard hrtemItem(of: simulation) != nil else { return SimulationStep.Standing(isDone: false, line: "Not opened yet") }
            let standing = hrtemStanding(of: simulation)
            return SimulationStep.Standing(isDone: standing.isDone, line: standing.line)
        case .cbed:
            let model = simulation.cbed
            var isCurrent = false
            if model.pattern != nil, case .success(let run) = cbedRun(of: simulation) { isCurrent = model.isCurrent(run.key) }
            return SimulationStep.cbedStanding(isRunning: model.isComputing, hasPattern: model.pattern != nil, isCurrent: isCurrent)
        case .stem:
            let standing = stemStanding(of: simulation)
            return SimulationStep.Standing(isDone: standing.isDone, line: standing.line)
        }
    }
}
