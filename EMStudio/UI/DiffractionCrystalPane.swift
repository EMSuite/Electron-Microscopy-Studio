//
//  DiffractionCrystalPane.swift
//  Role: the crystal pane beside the Diffraction room's pattern (#790, plan row R7): the phase in 3D, seen down the beam the way the
//        simulated spots beside it are drawn (EMSuiteUI's `CrystalView`). Empty until the simulated spots are shown; then it follows
//        their orientation (Index's, a solution, a typed zone axis, the Tilt tool, Flip), and turning the crystal turns the spots:
//        one orientation, `DiffractionAnalysis.simulation`, drives both (`turnByHand`). The scene is the full cell VESTA draws, with the
//        kit's bonds (`CrystalPaneModel`). In a Simulation document whose specimen builds, the pane shows the slab the multislice
//        runs on instead (#897, plan row MA5): its atoms in the crystal's frame and its box, capped at the drawn-atom limit and at a
//        depth no deeper than it is wide (the view frames a sphere round the drawing, #1020), with the count named under it
//        (`SlabDrawing`), so the columns in the pane are the ones marked on the HRTEM image. A Simulation document with no phase yet
//        draws no cell (#1111): the pane says the pattern's empty-state sentence.
//

import ShellCrystal
import ShellLayout
import ShellUndo
import SwiftUI
import DiffractoCore
import TEMCore
import TEMSession

struct DiffractionCrystalPane: View {
    let analysis: DiffractionAnalysis
    /// The Crystal section's Unit cell toggle (#789); for a slab, its box.
    var showsUnitCell = true
    /// A Simulation document's slab (#897); nil draws the phase's unit cell.
    var slab: SlabDrawing.Drawn?
    @Environment(\.undoManager) private var undoManager
    /// The crystal is being dragged. Kept here, not read from the recorder: an undo with the button still down ends the recorder's drag.
    @State private var isTurning = false

    var body: some View {
        Group {
            if let orientation = DiffractionCrystalScenes.shown(analysis) {
                let label = CrystalPaneModel.label(phase: analysis.crystal.name, orientation: orientation, cell: analysis.crystal.structure.cell)
                CrystalView(slab.map(DiffractionCrystalScenes.scene(for:)) ?? DiffractionCrystalScenes.scene(for: analysis.crystal),
                            orientation: CrystalPaneModel.view(orientation),
                            showsUnitCell: showsUnitCell,
                            accessibilityLabel: slab.map { "\(label). \($0.caption)" } ?? label,
                            onOrientationChange: { change in
                                // The crystal turned by hand: the simulated spots turn with it.
                                if let turned = CrystalPaneModel.orientation(view: change.orientation) {
                                    // An arrow key says "final" for every repeat, with no drag before it: a held key is one step.
                                    if change.isFinal, !isTurning {
                                        analysis.steps.nudge(.turnCrystal, in: undoManager) { $0.turnByHand(to: turned) }
                                    } else {
                                        analysis.steps.drag(.turnCrystal, in: undoManager) { $0.turnByHand(to: turned) }
                                    }
                                }
                                isTurning = !change.isFinal
                                if change.isFinal { analysis.steps.endDrag() }
                            })
                .onDisappear { analysis.steps.endDrag(); isTurning = false }
                .overlay(alignment: .bottom) {
                    if let slab {
                        Text(slab.caption)
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(.regularMaterial, in: .rect(cornerRadius: 6))
                            .padding(8)
                            .accessibilityHidden(true)   // said in the view's label
                            .allowsHitTesting(false)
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
}

/// The crystal scenes built so far (the kit's bonds are the costly part), by crystal; and what the pane shows.
@MainActor enum DiffractionCrystalScenes {
    private static var cache: (structure: CrystalStructure, scene: CrystalScene)?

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

    /// One unit cell of the crystal as VESTA draws it, with its bonds.
    static func scene(for crystal: DiffractionCrystal) -> CrystalScene {
        // Keyed by the structure itself: two crystals of one name, or one phase after a lattice edit, are two scenes.
        let s = crystal.structure
        if let cache, cache.structure == s { return cache.scene }
        let scene = CrystalScene.unitCell(
            cell: CrystalPaneModel.cell(s),
            sites: CrystalPaneModel.sites(s).map { CrystalSite(fractional: $0.fractional, atomicNumber: $0.atomicNumber, occupancy: $0.occupancy) },
            bonds: CrystalPaneModel.bonds(s).map { CrystalBondInput(from: $0.from, to: $0.to, image: $0.image) })
        cache = (s, scene)
        return scene
    }

    private static var slabCache: (slab: SlabDrawing.Drawn, scene: CrystalScene)?

    /// A Simulation document's slab, its box drawn as the cell (no bonds: a slab is many cells, and its columns are what it shows).
    static func scene(for slab: SlabDrawing.Drawn) -> CrystalScene {
        if let slabCache, slabCache.slab == slab { return slabCache.scene }
        let scene = CrystalScene(atoms: slab.atoms.map { CrystalAtom(position: $0.position, atomicNumber: $0.atomicNumber) }, cell: slab.cell)
        slabCache = (slab, scene)
        return scene
    }
}
