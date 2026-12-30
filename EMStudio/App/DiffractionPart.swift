//
//  DiffractionPart.swift
//  Role: the Diffraction workspace's parts (#1044, Paul's design review of 25 Nov 2026): Calibrate, Index, Crystal, Simulate,
//        Tilt Plan, Powder, Thickness, as 4DSTEM Studio lists the parts of the workspace in front, each with a status mark, and the
//        inspector shows that part's few sections. HIG Layout: "Use progressive disclosure… An interface with too much content and
//        too many choices makes it harder to find information quickly" — the room stacked up to fifteen sections in one inspector.
//        A regrouping of what exists: no new feature, no changed number. The pattern stays in the centre in every part (zoom,
//        selection and overlays carry over); only the inspector's sections, the side pane and the tables (tabs of the shell's
//        bottom area, #1094) follow the part.
//
//        One `WorkspaceArea.diffraction` stays, so no switch over the rooms changes; the part the window shows is
//        `WorkspaceNavigation.diffractionPart`, its sidebar row `SidebarRoute.diffractionPart`. What each part lists, when it can be
//        entered and which one a document opens on are this file's, pure, so a test reads them as data.
//
//        The sidebar lists the document's steps (`DiffractionStep`, #1345), not all the parts: Tilt Plan and Powder are chosen inside
//        Index and Simulate, and what a step needs rarely sits behind More Settings (`moreSections`).
//

import Foundation
import TEMCore
import TEMSession

nonisolated enum DiffractionPart: String, CaseIterable, Identifiable, Sendable {
    case calibrate, index, crystal, simulate, tiltPlan, powder, thickness

    var id: String { rawValue }

    var title: String {
        switch self {
        case .calibrate: "Calibrate"
        case .index: "Index"
        case .crystal: "Crystal"
        case .simulate: "Simulate"
        case .tiltPlan: "Tilt Plan"
        case .powder: "Powder"
        case .thickness: "Thickness"
        }
    }

    var subtitle: String {
        switch self {
        case .calibrate: "The centre, the scale from a standard's ring, and the rings and spots measured"
        case .index: "The phases, Index's orientation and the simulated spots over the pattern"
        case .crystal: "The simulation's phase, orientation and specimen"
        case .simulate: "The simulation's microscope and its spots over the pattern"
        case .tiltPlan: "The holder's tilts to the zone axes near the orientation"
        case .powder: "The powder pattern of the phases"
        case .thickness: "The specimen's thickness from the two-beam intensity across a disc"
        }
    }

    var systemImage: String {
        switch self {
        case .calibrate: "scope"
        case .index: "number"
        case .crystal: "cube.transparent"
        case .simulate: "wand.and.rays"
        case .tiltPlan: "rotate.3d"
        case .powder: "chart.bar.xaxis"
        case .thickness: "square.stack.3d.down.right"
        }
    }

    /// The toolbar's centre display names the part: "Diffraction · Index".
    static func toolbarRoom(_ part: DiffractionPart) -> String { "\(WorkspaceArea.diffraction.title) · \(part.title)" }

    /// The sidebar row's and the door's identifier.
    var identifier: String { "diffraction.part.\(rawValue)" }

    // MARK: What a part shows

    /// The inspector's sections of `part` for a document of `kind`, in order.
    /// Empty for a part the document has nothing for. Calibrate and Index are a measured pattern's; Simulate stands where they do
    /// for a computed one, with its read-only Calibration first (#1043), and holds what a computed pattern had beside Index (the
    /// Precipitate's variants, the rings and spots clicked), so no section of the document is lost. The tools (Ring, Spot, Tilt)
    /// are beside the pattern in every part (#1346), not a section.
    static func sections(_ part: DiffractionPart, kind: DiffractionSections.Kind) -> [DiffractionSections.Section] {
        // Only sections the document has (#1043's list): a part regroups them and adds none.
        let has = Set(DiffractionSections.order(kind))
        let list: [DiffractionSections.Section] = switch (part, kind) {
        case (.calibrate, .measured): [.centre, .calibration, .display, .rings]
        case (.index, .measured): [.phases, .index, .simulation, .crystalView, .precipitate, .display]
        // What every simulation of the document is made from, apart from how its spots are drawn (#1311).
        case (.crystal, .simulation): [.phases, .orientation, .specimen, .crystalView, .precipitate]
        case (.simulate, .simulation): [.simulatedCalibration, .microscope, .simulation, .rings, .display]
        case (.simulate, .cbed):
            [.simulatedCalibration, .phases, .index, .simulation, .crystalView, .precipitate, .rings, .display]
        case (.tiltPlan, _): [.holder]
        case (.powder, _): [.phases, .powder]
        // Phases above Thickness (#1083): the phase shown sets the rings the discs are looked for on, so it is picked where it is needed.
        case (.thickness, _): [.phases, .thickness, .display]
        case (.calibrate, _), (.index, _), (.crystal, _), (.simulate, _): []
        }
        return list.filter(has.contains)
    }

    /// The sections of `part` that wait behind More Settings (#1345): what most patterns never need. The others are the step's main ones.
    static func moreSections(_ part: DiffractionPart, kind: DiffractionSections.Kind) -> [DiffractionSections.Section] {
        let more: Set<DiffractionSections.Section> = switch part {
        case .index: [.crystalView, .precipitate, .display]
        case .crystal: [.crystalView, .precipitate]
        case .simulate: [.simulatedCalibration, .crystalView, .precipitate, .rings, .display]
        case .thickness: [.display]
        case .calibrate, .tiltPlan, .powder: []
        }
        return sections(part, kind: kind).filter(more.contains)
    }

    /// The sections of `part` always listed: `sections` without `moreSections`.
    static func mainSections(_ part: DiffractionPart, kind: DiffractionSections.Kind) -> [DiffractionSections.Section] {
        let more = Set(moreSections(part, kind: kind))
        return sections(part, kind: kind).filter { !more.contains($0) }
    }

    /// The sections that start closed in `part`: Display, where the part's job is not the picture.
    static func startsClosed(_ section: DiffractionSections.Section, in part: DiffractionPart) -> Bool {
        section == .display && part != .calibrate
    }

    /// The pane beside the pattern: the crystal in Index and Simulate (View > Show Crystal shows and hides it there), none elsewhere.
    static func showsCrystalPane(_ part: DiffractionPart) -> Bool { part == .index || part == .crystal || part == .simulate }

    /// What the pane beside the pattern shows in `part` (#921): the crystal in Index and Simulate, the zone-axis map in Tilt Plan, the
    /// powder pattern in Powder; none in Calibrate and Thickness, where the pattern has the room.
    static func sidePane(_ part: DiffractionPart) -> DiffractionViewState.SidePane? {
        switch part {
        case .index, .crystal, .simulate: .crystal
        case .tiltPlan: .zoneAxisMap
        case .powder: .powder
        case .calibrate, .thickness: nil
        }
    }

    /// The part's tables, left to right after Output in the bottom area's header (#1094, #1112: tabs of the bottom area behind its
    /// draggable bar, one at a time at full width, where a fixed strip under the pattern held one at a time): Calibrate's readout;
    /// Index's and Simulate's readout and spots; Powder's peaks (#921); none in Tilt Plan and Thickness.
    static func tables(_ part: DiffractionPart) -> [DiffractionTable] {
        switch part {
        case .calibrate: [.readout]
        case .index, .crystal, .simulate: [.readout, .spots]
        case .powder: [.peaks]
        case .tiltPlan, .thickness: []
        }
    }

    /// The table the strip under the pattern showed in `part` before #1094, which the window selects on its own the first time
    /// (`DiffractionRoomState.offer`): the readout in Calibrate, and in Index and Simulate until there are spots to list
    /// (`hasSpots`: a Simulation document's, or Index's once it answers), then the spots; Powder's peaks; none elsewhere. The readout
    /// waits for its first ring or spot (`hasMarks`), the peaks for a phase to list them of (`hasPhase`): the bottom area's dot says that a table is new, never over an empty one (#1397).
    static func openingTable(_ part: DiffractionPart, hasMarks: Bool, hasSpots: Bool, hasPhase: Bool = true) -> DiffractionTable? {
        switch part {
        case .calibrate: hasMarks ? .readout : nil
        case .index, .crystal, .simulate: hasSpots ? .spots : hasMarks ? .readout : nil
        case .powder: hasPhase ? .peaks : nil
        case .tiltPlan, .thickness: nil
        }
    }

    // MARK: When a part can be entered

    /// What the document in front holds, for the parts' availability.
    struct Facts: Sendable, Equatable {
        var kind: DiffractionSections.Kind
        /// The pattern has a scale: fitted, typed or the file's (a computed pattern's is the simulation's).
        var hasScale = false
        /// Index has an answer.
        var isIndexed = false
        /// The room has a crystal whose reflections can be listed (an atom model's pattern has none, #953).
        var hasPhase = true
    }

    static let measuredOnlySentence = "A measured pattern's: a computed pattern's scale and centre are the simulation's"
    static let simulationOnlySentence = "A Simulation document's: open one with File > New Simulation"
    static let noOrientationSentence = "Needs an orientation: index the pattern first"
    static let noPhaseSentence = "Needs a phase: choose one in Phases"

    /// Why `part` cannot be entered for the document `facts` describes, nil when it can. A step that
    /// cannot be entered is listed, dimmed, with this under its name; a view inside a step has it under the control that chooses the view.
    static func unavailableReason(_ part: DiffractionPart, facts: Facts) -> String? {
        switch part {
        case .calibrate, .index: facts.kind == .measured ? nil : measuredOnlySentence
        case .crystal: facts.kind == .simulation ? nil : simulationOnlySentence
        case .simulate: facts.kind == .measured ? simulationOnlySentence : nil
        case .tiltPlan: facts.isIndexed || facts.kind != .measured ? nil : noOrientationSentence
        case .powder, .thickness: facts.hasPhase ? nil : noPhaseSentence
        }
    }

    /// The part a document opens on: a measured pattern on Calibrate until it has a scale, then on Index; a Simulation document on
    /// Crystal, its first step; the CBED pattern derived from one on Simulate, whose verb computes it (#1311).
    static func opening(_ facts: Facts) -> DiffractionPart {
        switch facts.kind {
        case .measured: facts.hasScale ? .index : .calibrate
        case .simulation: .crystal
        case .cbed: .simulate
        }
    }

    /// The part shown: `chosen` while it can be entered, else the one the document opens on.
    static func shown(chosen: DiffractionPart?, facts: Facts) -> DiffractionPart {
        if let chosen, unavailableReason(chosen, facts: facts) == nil { return chosen }
        return opening(facts)
    }

    // MARK: Show Next Room and Show Previous Room

    /// The part the next step opens on, in sidebar order, round from the last to the first, a step that cannot be entered passed over;
    /// nil when there is no other. From a view inside a step (Powder in Index) it is the next step, not the next view.
    func neighbour(forward: Bool, facts: Facts) -> DiffractionPart? {
        let steps = DiffractionStep.steps(facts.kind)
        guard let index = steps.firstIndex(of: DiffractionStep.containing(self, kind: facts.kind)) else { return nil }
        for offset in 1 ..< steps.count {
            let part = steps[(index + (forward ? offset : steps.count - offset)) % steps.count].part
            if Self.unavailableReason(part, facts: facts) == nil { return part }
        }
        return nil
    }
}

extension AppState {
    /// What the selected document holds, for the parts (`DiffractionPart.Facts`); nil with no document.
    var diffractionPartFacts: DiffractionPart.Facts? {
        guard let item = openItems.selected else { return nil }
        let kind = DiffractionSections.kind(of: item.url)
        let analysis = item.diffraction
        let image = item.session.imageOrBlank
        let model = kind == .measured ? nil : (DemoDocuments.isSimulation(item.url) ? item : simulationDocument(ofCBED: item))
        return DiffractionPart.Facts(kind: kind, hasScale: analysis.calibration(for: image) != nil, isIndexed: analysis.indexOutcome != nil,
                                     hasPhase: model?.multislice.atomModel == nil)
    }

    /// The part the window's Diffraction workspace shows.
    var diffractionPart: DiffractionPart {
        guard let item = openItems.selected, let facts = diffractionPartFacts else { return .calibrate }
        return DiffractionPart.shown(chosen: navigation.diffractionParts[item.id], facts: facts)
    }

    /// Why `part` cannot be entered now, nil when it can.
    func diffractionPartUnavailableReason(_ part: DiffractionPart) -> String? {
        guard let facts = diffractionPartFacts else { return RoomAvailability.reason(.diffraction, holdings: roomHoldings) }
        return DiffractionPart.unavailableReason(part, facts: facts)
    }

    /// Shows `part`, and the Diffraction workspace with it; a part that cannot be entered is not.
    func selectDiffractionPart(_ part: DiffractionPart) {
        guard diffractionPartUnavailableReason(part) == nil else { return }
        if let item = openItems.selected { navigation.diffractionParts[item.id] = part }
        if navigation.workspaceArea != .diffraction { selectWorkspace(.diffraction) }
    }

    /// The part the window shows when the Diffraction workspace first draws: `restored` (the scene's) when it can be entered, else
    /// the one the document opens on (`DiffractionPart.opening`). Pinned, so a scale found while calibrating does not move the
    /// inspector to Index under the person's hands. A part already chosen for this file is kept.
    func settleDiffractionPart(restored: DiffractionPart?) {
        guard let item = openItems.selected, navigation.diffractionParts[item.id] == nil, let facts = diffractionPartFacts else { return }
        // The scene's part is the first file's: a file opened later starts on its own.
        if let restored, navigation.diffractionParts.isEmpty, DiffractionPart.unavailableReason(restored, facts: facts) == nil {
            navigation.diffractionParts[item.id] = restored
        } else {
            navigation.diffractionParts[item.id] = DiffractionPart.opening(facts)
        }
    }

    /// A file that says it is a diffraction pattern (`DiffractionPatternFile`) lands in the Diffraction workspace, on the step it opens
    /// on: Calibrate without a scale, else Index (#1312). It opened in the Image room, in linear grey. Only the file shown decides: of
    /// several files opened together that is the one selected. A file that says nothing stays an image, and the sidebar has Diffraction.
    func landPattern(_ made: [(id: OpenItem.ID, url: URL)]) {
        guard let item = openItems.selected, made.contains(where: { $0.id == item.id }), !DemoDocuments.isSimulated(item.url),
              let image = item.session.image, DiffractionPatternFile.isPattern(image, metadata: item.session.metadata) else { return }
        selectWorkspace(.diffraction)
    }

    /// Show Next Room and Show Previous Room in the Diffraction workspace: its steps, as they step through Image and FFT.
    func neighbourDiffractionPart(forward: Bool) -> DiffractionPart? {
        guard navigation.workspaceArea == .diffraction, let facts = diffractionPartFacts else { return nil }
        return diffractionPart.neighbour(forward: forward, facts: facts)
    }

    /// Whether Show Next Room (`forward`) or Show Previous Room has somewhere to go: another room of the workspace, or another part.
    func canShowNeighbour(forward: Bool) -> Bool {
        neighbourRoom(forward: forward) != nil || neighbourDiffractionPart(forward: forward) != nil
            || neighbourImagingStep(forward: forward) != nil
    }

    /// Show Next Room (`forward`) or Show Previous Room.
    func showNeighbour(forward: Bool) {
        if let part = neighbourDiffractionPart(forward: forward) {
            selectDiffractionPart(part)
        } else if let step = neighbourImagingStep(forward: forward) {
            selectImagingStep(step)
        } else if let room = neighbourRoom(forward: forward) {
            selectWorkspace(room)
        }
    }
}

/// One of the Diffraction room's tables (#1094): a tab of the shell's bottom area beside Output, chosen in the area's header (#1112),
/// as Output is. Its tab identity is `DiffractionRoomState`'s (`paneID`).
nonisolated enum DiffractionTable: String, CaseIterable, Sendable {
    case readout, spots, peaks

    /// The tab's name in the area's header, and its VoiceOver label.
    var title: String {
        switch self {
        case .readout: "Readout"
        case .spots: "Spots"
        case .peaks: "Peaks"
        }
    }

    /// The tab's symbol (`ProcessTab`'s; the header names the tab by its title, the shell's `.panes` style drew it on a toggle).
    var systemImage: String {
        switch self {
        case .readout: "tablecells"
        case .spots: "circle.grid.3x3"
        case .peaks: "chart.bar.xaxis"
        }
    }
}
