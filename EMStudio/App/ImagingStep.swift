//
//  ImagingStep.swift
//  Role: the Imaging workspace's steps, the rows under it in the sidebar (#1345): Measure, Particles, Atom Columns (#1443), FFT; a simulated HRTEM or STEM
//        image has Simulate before them. Each row carries a tick once the step has a result and one short line saying where it stands
//        ("24 counted", "29 spots"), and each step but Measure has its verb in the toolbar (`RoomPrimaryAction`).
//
//        Simulate, Measure, Particles and Atom Columns are the Image room (`WorkspaceArea.image`) with the inspector's sections of that step; FFT is
//        the FFT room. The step chosen in the Image room belongs to the file it was chosen for (`WorkspaceNavigation.imagingChoice`),
//        so another file opens on its own first step.
//

import Foundation
import TEMCore
import TEMSession

nonisolated enum ImagingStep: String, CaseIterable, Identifiable, Sendable {
    case simulate, measure, particles, columns, fft

    var id: String { rawValue }

    /// The room the step is shown in.
    var room: WorkspaceArea { self == .fft ? .fft : .image }

    var title: String {
        switch self {
        case .simulate: "Simulate"
        case .measure: "Measure"
        case .particles: "Particles"
        case .columns: "Atom Columns"
        case .fft: WorkspaceArea.fft.title
        }
    }

    var subtitle: String {
        switch self {
        case .simulate: "The simulated image: microscope, thickness and defocus, or the scan"
        case .measure: "Scale, contrast, distances, angles and profiles"
        case .particles: "Find, count and size the objects on the image"
        case .columns: "Fit the atom columns, and measure the distances and the strain between them"
        case .fft: WorkspaceArea.fft.subtitle
        }
    }

    var systemImage: String {
        switch self {
        case .simulate: "atom"
        case .measure: "ruler"
        case .particles: "circle.dashed"
        case .columns: "circle.grid.3x3"
        case .fft: WorkspaceArea.fft.systemImage
        }
    }

    /// The toolbar's centre display names the step: "Image · Particles"; the FFT room is its own step.
    var toolbarRoom: String { self == .fft ? room.title : "\(room.title) · \(title)" }

    /// The steps of an image of `kind`, in the order they are done; the first is the one a file opens on.
    static func steps(_ kind: ImageSections.Kind) -> [ImagingStep] {
        switch kind {
        case .measured: [.measure, .particles, .columns, .fft]
        case .hrtem, .stem: [.simulate, .measure, .particles, .columns, .fft]
        }
    }

    // MARK: What a step shows

    /// The sections of the step always listed, for an image of `kind`; empty for FFT, whose room has its own (`FFTRoomSections`).
    /// Export is drawn after them in every step.
    func mainSections(_ kind: ImageSections.Kind) -> [ImageSections.Section] {
        let list: [ImageSections.Section] = switch self {
        case .simulate: [.microscope, .hrtem, .thermalVibrations, .besideMeasured, .stem]
        case .measure: [.calibration, .images, .stack, .display, .series, .measure, .edit, .lineage]
        case .particles: [.images, .stack, .particles]
        case .columns: [.images, .stack, .columns]
        case .fft: []
        }
        return Self.held(list, by: kind)
    }

    /// The sections of the step that wait behind More Settings: what most images never need there.
    func moreSections(_ kind: ImageSections.Kind) -> [ImageSections.Section] {
        let list: [ImageSections.Section] = switch self {
        case .simulate: [.display]
        case .particles: [.particleDetails, .calibration, .display]
        case .columns: [.columnDetails, .calibration, .display]
        case .measure: [.seriesDetails, .editDetails]
        case .fft: []
        }
        return Self.held(list, by: kind)
    }

    /// Only sections an image of `kind` has: a step regroups them and adds none.
    private static func held(_ list: [ImageSections.Section], by kind: ImageSections.Kind) -> [ImageSections.Section] {
        let has = Set(ImageSections.order(kind))
        return list.filter(has.contains)
    }

    /// The next step (`forward`) or the one before, round from the last to the first, past the steps that cannot be entered; nil when
    /// there is no other.
    func neighbour(forward: Bool, in steps: [ImagingStep], canEnter: (ImagingStep) -> Bool) -> ImagingStep? {
        guard let index = steps.firstIndex(of: self) else { return nil }
        for offset in 1 ..< steps.count {
            let step = steps[(index + (forward ? offset : steps.count - offset)) % steps.count]
            if canEnter(step) { return step }
        }
        return nil
    }

    // MARK: Where a step stands

    /// Where a step stands: the row's tick and its line.
    struct Standing: Sendable, Equatable {
        var isDone: Bool
        var line: String
    }

    /// Measure: how many marks are on the image.
    static func measureStanding(marks: Int) -> Standing {
        guard marks > 0 else { return Standing(isDone: false, line: "Nothing measured yet") }
        return Standing(isDone: true, line: marks == 1 ? "1 mark" : "\(marks) marks")
    }

    /// Particles: the count. Done while it is the count for the settings now (`isCurrent`) and there is one.
    static func particlesStanding(counted: Int?, isRunning: Bool, isCurrent: Bool, failed: Bool) -> Standing {
        if isRunning { return Standing(isDone: false, line: "Finding…") }
        if failed { return Standing(isDone: false, line: "Could not be found") }
        guard let counted else { return Standing(isDone: false, line: "Not counted yet") }
        guard isCurrent else { return Standing(isDone: false, line: "Settings changed: show again") }
        return Standing(isDone: counted > 0, line: counted > 0 ? "\(counted) counted" : "None counted")
    }

    /// Atom Columns: how many were found. Done while they are the columns of the settings now and there is something to build on: they repeat,
    /// and most of their fits worked (`isSound`).
    static func columnsStanding(found: Int?, isRunning: Bool, isCurrent: Bool, failed: Bool, isSound: Bool) -> Standing {
        if isRunning { return Standing(isDone: false, line: "Finding…") }
        if failed { return Standing(isDone: false, line: "Could not be found") }
        guard let found else { return Standing(isDone: false, line: "Not found yet") }
        guard isCurrent else { return Standing(isDone: false, line: "Settings changed: find again") }
        return Standing(isDone: isSound, line: found == 1 ? "1 column" : "\(found) columns")
    }

    /// FFT: the spots on the transform.
    static func fftStanding(spots: Int, isRunning: Bool) -> Standing {
        if isRunning { return Standing(isDone: false, line: "Finding…") }
        guard spots > 0 else { return Standing(isDone: false, line: "No spots yet") }
        return Standing(isDone: true, line: spots == 1 ? "1 spot" : "\(spots) spots")
    }

    /// Simulate for a STEM image: whether a scan is held and complete, and how far it has come (`STEMScan.extentLine`).
    static func scanStanding(isRunning: Bool, isComplete: Bool?, extent: String) -> Standing {
        if isRunning { return Standing(isDone: false, line: extent.isEmpty ? "Scanning…" : extent) }
        guard let isComplete else { return Standing(isDone: false, line: "Not simulated yet") }
        return isComplete ? Standing(isDone: true, line: "Simulated") : Standing(isDone: false, line: "Stopped at \(extent)")
    }
}

/// The step chosen in the Image room and the file it was chosen for.
nonisolated struct ImagingChoice: Equatable, Sendable {
    var item: UUID?
    var step: ImagingStep
}

extension AppState {
    /// The steps the sidebar lists under Imaging for the image in front.
    var imagingSteps: [ImagingStep] { ImagingStep.steps(ImageSections.kind(of: openItems.selected?.url)) }

    /// The step the Image room shows: the one chosen for this file, else its first.
    var imageRoomStep: ImagingStep {
        let steps = imagingSteps
        if let choice = navigation.imagingChoice, choice.step != .fft, let selected = openItems.selected,
           openItems.images(ofFileOf: selected).contains(where: { $0.id == choice.item }), steps.contains(choice.step) {
            return choice.step
        }
        return steps[0]
    }

    /// The step the Imaging workspace is in.
    var imagingStep: ImagingStep { navigation.workspaceArea == .fft ? .fft : imageRoomStep }

    /// Why `step` cannot be shown now, nil when it can.
    func imagingStepUnavailableReason(_ step: ImagingStep) -> String? {
        if let reason = roomUnavailableReason(step.room) { return reason }
        return imagingSteps.contains(step) ? nil : "Only a simulated image has a Simulate step"
    }

    /// Shows `step`, and its room with it; a step that cannot be shown is not.
    func selectImagingStep(_ step: ImagingStep) {
        guard imagingStepUnavailableReason(step) == nil else { return }
        // Draw Region's Cancel is in Particles alone, so it ends with the step (`ImagePane` takes the drag in Particles only, #1375).
        if step != .particles { openItems.selected?.particles.setDrawingRegion(false) }
        if step != .columns { openItems.selected?.columns.setTool(.select) }
        if step != .fft { navigation.imagingChoice = ImagingChoice(item: openItems.selected?.id, step: step) }
        if navigation.workspaceArea != step.room { selectWorkspace(step.room) }
    }

    /// Show Next Room and Show Previous Room in the Imaging workspace: its steps, as they step through Diffraction's.
    func neighbourImagingStep(forward: Bool) -> ImagingStep? {
        guard navigation.workspaceArea.group == .imaging else { return nil }
        return imagingStep.neighbour(forward: forward, in: imagingSteps) { imagingStepUnavailableReason($0) == nil }
    }

    /// Where `step` stands for the image in front; for a step that cannot be shown, its reason. Nil with no image.
    func imagingStanding(_ step: ImagingStep) -> ImagingStep.Standing? {
        guard let item = openItems.selected else { return nil }
        if let reason = imagingStepUnavailableReason(step) { return ImagingStep.Standing(isDone: false, line: reason) }
        switch step {
        case .simulate:
            if let simulation = simulationDocument(ofSTEM: item) { return stemStanding(of: simulation) }
            return simulationDocument(ofHRTEM: item).map { hrtemStanding(of: $0) }
        case .measure:
            return ImagingStep.measureStanding(marks: item.measurements.marks.count)
        case .particles:
            let analysis = item.particles
            return ImagingStep.particlesStanding(counted: analysis.report?.summary.counted, isRunning: analysis.isComputing,
                                                 isCurrent: analysis.isCurrent, failed: analysis.failure != nil)
        case .columns:
            let analysis = item.columns
            return ImagingStep.columnsStanding(found: analysis.report?.columns.count, isRunning: analysis.isComputing,
                                               isCurrent: analysis.isCurrent, failed: analysis.failure != nil,
                                               isSound: analysis.report.map(ColumnFormat.isSound) ?? false)
        case .fft:
            return ImagingStep.fftStanding(spots: item.fft.spotCount, isRunning: item.fft.isFindingSpots)
        }
    }

    /// Where the STEM image of `simulation` stands: its Simulate row in either section.
    func stemStanding(of simulation: OpenItem) -> ImagingStep.Standing {
        var isComplete: Bool?
        if simulation.stem.scan != nil, case .success(let run) = stemRun(of: simulation), simulation.stem.holds(run.key) {
            isComplete = simulation.stem.scan?.isComplete == true
        }
        return ImagingStep.scanStanding(isRunning: simulation.stem.isRunning, isComplete: isComplete,
                                        extent: isComplete == nil ? "" : simulation.stem.scan?.extentLine ?? "")
    }

    /// Where the HRTEM image of `simulation` stands. Live with a static lattice: nothing to finish, so no tick; a finished
    /// frozen-phonon run has one.
    func hrtemStanding(of simulation: OpenItem) -> ImagingStep.Standing {
        let model = simulation.multislice
        if model.isSimulating { return ImagingStep.Standing(isDone: false, line: "Simulating…") }
        let analysis = simulation.diffraction
        if model.thermalRunIsComplete(crystal: analysis.simulatedPhase, zoneAxis: analysis.simulation.zoneAxis) {
            return ImagingStep.Standing(isDone: true, line: "Simulated")
        }
        return ImagingStep.Standing(isDone: false, line: model.thermal == nil ? "Follows the settings" : "Frozen phonons")
    }
}
