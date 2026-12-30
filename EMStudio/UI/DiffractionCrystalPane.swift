//
//  DiffractionCrystalPane.swift
//  Role: the crystal pane beside the Diffraction room's pattern (#790, plan row R7): the phase in 3D, seen down the beam the way the
//        simulated spots beside it are drawn (EMSuiteUI's `CrystalView`). Empty until the simulated spots are shown; then it follows
//        their orientation (Index's, a solution, a typed zone axis, the Tilt tool, Flip), and turning the crystal turns the spots:
//        one orientation, `DiffractionAnalysis.simulation`, drives both (`turnByHand`). The scene is the full cell VESTA draws, with the
//        kit's bonds (`CrystalPaneModel`). In a Simulation document whose specimen builds, the pane shows the slab the multislice
//        runs on instead (#897, plan row MA5): its atoms in the crystal's frame and its box, capped at the drawn-atom limit and at a
//        depth no deeper than it is wide (the view frames a sphere round the drawing, #1020), with the count named under it
//        (`SlabDrawing`), so the columns in the pane are the ones marked on the HRTEM image. The style and the lens are the reader's
//        (`DiffractionViewState.crystalAppearance`, the Crystal View section and View > Crystal in Perspective). A Simulation
//        document with no phase yet draws no cell (#1111): the pane says the pattern's empty-state sentence.
//

import ShellCrystal
import ShellLayout
import ShellUndo
import simd
import SwiftUI
import DiffractoCore
import TEMCore
import TEMSession

struct DiffractionCrystalPane: View {
    let analysis: DiffractionAnalysis
    /// The Crystal section's Unit cell toggle (#789); for a slab, its box.
    var showsUnitCell = true
    /// The section's style, and the lens.
    let appearance: CrystalAppearance
    /// A Simulation document's slab (#897); nil draws the phase's unit cell.
    var slab: SlabDrawing.Drawn?
    @Environment(\.undoManager) private var undoManager
    /// The crystal is being dragged. Kept here, not read from the recorder: an undo with the button still down ends the recorder's drag.
    @State private var isTurning = false

    var body: some View {
        Group {
            if let orientation = DiffractionCrystalScenes.shown(analysis) {
                let label = CrystalPaneModel.label(phase: analysis.crystal.name, orientation: orientation, cell: analysis.crystal.structure.cell)
                VStack(spacing: 0) {
                    CrystalView(slab.map(DiffractionCrystalScenes.coordination(for:)) ?? DiffractionCrystalScenes.coordination(for: analysis.crystal),
                                appearance: appearance,
                                orientation: CrystalPaneModel.view(orientation),
                                showsUnitCell: showsUnitCell,
                                accessibilityLabel: slab.map { "\(label). \($0.caption)" } ?? label,
                                onOrientationChange: { turned(to: $0.orientation, isFinal: $0.isFinal) })
                    .onDisappear { analysis.steps.endDrag(); isTurning = false }
                    // Under the picture, not over it: in a narrow pane it takes two lines, and over the picture it hid the axes.
                    if let slab {
                        Text(slab.caption)
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit().multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 8).padding(.vertical, 6)
                            .accessibilityHidden(true)   // said in the view's label
                    }
                }
            } else {
                Text(DiffractionCrystalScenes.emptySentence(analysis))
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .accessibilityIdentifier("diffraction.crystalPane")
    }

    /// The crystal turned by hand: the simulated spots turn with it.
    private func turned(to view: simd_double3x3, isFinal: Bool) {
        if let orientation = CrystalPaneModel.orientation(view: view) {
            // An arrow key says "final" for every repeat, with no drag before it: a held key is one step.
            if isFinal, !isTurning {
                analysis.steps.nudge(.turnCrystal, in: undoManager) { $0.turnByHand(to: orientation) }
            } else {
                analysis.steps.drag(.turnCrystal, in: undoManager) { $0.turnByHand(to: orientation) }
            }
        }
        isTurning = !isFinal
        if isFinal { analysis.steps.endDrag() }
    }
}

/// The crystal scenes built so far (the kit's bonds are the costly part), by crystal; and what the pane shows.
@MainActor enum DiffractionCrystalScenes {
    private static var cache: (structure: CrystalStructure, coordination: CrystalCoordination)?

    /// The orientation the pane draws: the simulated spots', nil while they are off, and in a Simulation document with no phase yet
    /// (#1111: the room's standard, Au, is no specimen there), nor on a measured pattern before a phase is chosen (#1139).
    static func shown(_ analysis: DiffractionAnalysis) -> CrystalOrientation? {
        analysis.simulation.isShown && !analysis.awaitsPhase && analysis.phaseBlocker == nil ? analysis.drawnOrientation : nil
    }

    /// The sentence of an empty pane: a Simulation document's empty state, as its pattern beside says it, or how to fill the pane.
    static func emptySentence(_ analysis: DiffractionAnalysis) -> String {
        if analysis.awaitsPhase { return SimulationEmptyState.sentence }
        if let why = analysis.phaseBlocker { return why + "." }
        return "Show the simulated spots, or Index, to see the crystal down the beam."
    }

    /// The slab the pane of `item` draws: a Simulation document's, the one its multislice runs on (#897); nil draws the unit cell.
    static func slab(_ item: OpenItem) -> SlabDrawing.Drawn? {
        guard DemoDocuments.isSimulation(item.url) else { return nil }
        return item.multislice.drawnSlab(crystal: item.diffraction.simulatedPhase, zoneAxis: item.diffraction.simulation.zoneAxis)
    }

    /// What the pane of `item` draws, for the pane, its settings and the agent door alike: the slab, else one unit cell of the crystal.
    static func coordination(shownFor item: OpenItem) -> CrystalCoordination {
        slab(item).map(coordination(for:)) ?? coordination(for: item.diffraction.crystal)
    }

    /// Why the pane of `item` draws no polyhedra, for the Style control and the agent door alike; nil where it draws them, and where
    /// it draws no crystal yet, so nothing speaks against them. A slab has none because it is drawn without bonds, whatever its phase.
    /// - Parameters:
    ///   - chosen: the style is on already, so ball and stick stands in for it.
    ///   - next: a standard set in the same step, which the pane draws once it is; a Simulation document draws no standard (#1111).
    static func noPolyhedra(_ item: OpenItem, chosen: Bool, next: StandardCrystal? = nil) -> String? {
        let analysis = item.diffraction
        if let next {
            guard analysis.simulation.isShown, !analysis.isSimulationDocument else { return nil }
            return coordination(for: .preset(next)).polyhedra.isEmpty ? CrystalStyle.noPolyhedra(chosen: chosen) : nil
        }
        guard shown(analysis) != nil else { return nil }
        if slab(item) != nil {
            return chosen ? "Drawn as ball and stick: the simulated slab is drawn without bonds."
                : "No polyhedra: the simulated slab is drawn without bonds."
        }
        return coordination(for: analysis.crystal).polyhedra.isEmpty ? CrystalStyle.noPolyhedra(chosen: chosen) : nil
    }

    /// One unit cell of the crystal as VESTA draws it, with its bonds and the polyhedra they span.
    static func coordination(for crystal: DiffractionCrystal) -> CrystalCoordination {
        // Keyed by the structure itself: two crystals of one name, or one phase after a lattice edit, are two scenes.
        let s = crystal.structure
        if let cache, cache.structure == s { return cache.coordination }
        let coordination = CrystalCoordination.unitCell(
            cell: CrystalPaneModel.cell(s),
            sites: CrystalPaneModel.sites(s).map { CrystalSite(fractional: $0.fractional, atomicNumber: $0.atomicNumber, occupancy: $0.occupancy) },
            bonds: CrystalPaneModel.bonds(s).map { CrystalBondInput(from: $0.from, to: $0.to, image: $0.image) })
        cache = (s, coordination)
        return coordination
    }

    private static var slabCache: (slab: SlabDrawing.Drawn, coordination: CrystalCoordination)?

    /// A Simulation document's slab, its box drawn as the cell (no bonds: a slab is many cells, and its columns are what it shows).
    static func coordination(for slab: SlabDrawing.Drawn) -> CrystalCoordination {
        if let slabCache, slabCache.slab == slab { return slabCache.coordination }
        let coordination = CrystalCoordination(CrystalScene(atoms: slab.atoms.map { CrystalAtom(position: $0.position, atomicNumber: $0.atomicNumber) }, cell: slab.cell))
        slabCache = (slab, coordination)
        return coordination
    }
}

extension DiffractionViewState {
    /// How the crystal pane draws the crystal: the style and the lens as EMSuiteUI's one value.
    var crystalAppearance: CrystalAppearance {
        get { CrystalAppearance(style: crystalStyle.flatMap(CrystalStyle.init) ?? .ballAndStick, perspective: showsCrystalInPerspective) }
        set { crystalStyle = newValue.style.rawValue; showsCrystalInPerspective = newValue.perspective }
    }
}
