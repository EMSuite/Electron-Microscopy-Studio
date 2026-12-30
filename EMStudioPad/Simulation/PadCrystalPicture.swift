//
//  PadCrystalPicture.swift
//  Role: the crystal of a simulation in 3D, seen down the beam and turned by touch: as large as its step allows, or beside a pattern, which
//        turns with it. The scene, the orientation and the words are those of the Mac's crystal pane.
//

import DiffractoCore
import ShellControls
import ShellCrystal
import ShellPad
import ShellUndo
import SwiftUI
import TEMCore
import TEMSession

struct PadCrystalPicture: View {
    let page: PadSimulationPage
    let context: PadPictureContext
    /// A finger turns it now. The recorder's own drag ends when an undo comes in between.
    @State private var isTurning = false

    var body: some View {
        let analysis = page.item.diffraction
        ZStack(alignment: .topLeading) {
            if let crystal = page.crystal, let orientation = analysis.drawnOrientation {
                CrystalView(DiffractionCrystalScenes.scene(for: crystal), orientation: CrystalPaneModel.view(orientation),
                            accessibilityLabel: CrystalPaneModel.label(phase: crystal.name, orientation: orientation, cell: crystal.structure.cell),
                            onReturnToZoneAxis: { page.setDirection(analysis.simulation.zoneAxis) },
                            onOrientationChange: { change in
                                let wasTurning = isTurning
                                isTurning = !change.isFinal
                                page.turn(to: change.orientation, isFinal: change.isFinal, afterDrag: wasTurning)
                            })
                    // Its legend and its menu stand clear of the glass.
                    .frame(width: context.clear.width, height: context.clear.height)
                    .offset(x: context.clear.minX, y: context.clear.minY)
                    .accessibilityIdentifier("pad.simulation.crystal")
            }
        }
        .frame(width: context.size.width, height: context.size.height, alignment: .topLeading)
        .onDisappear {
            isTurning = false
            analysis.steps.endDrag()
        }
    }
}
