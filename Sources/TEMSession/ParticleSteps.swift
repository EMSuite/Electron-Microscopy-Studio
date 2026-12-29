//
//  ParticleSteps.swift
//  Role: Edit > Undo in the Particles view (#1408): what each step is called. A step holds all the settings, and every control, the drag of
//        the region and the agent door change them through `ParticleAnalysis.steps`.
//
//  Show Objects is no step: it adds objects and takes no setting away. Nor is what is looked at: the outlines, the tinted mask, the
//  selected object. Settings that go back to those of the objects found before have them again (`ParticleAnalysis.take`).
//

import Foundation
import ImagoCore
import ShellUndo
import TEMCore

/// The steps as Edit > Undo names them, by the words of their controls; the smoothing's and the region's are the FFT room's.
package nonisolated extension UndoName {
    static let chooseAutomaticSide = UndoName("Choose Automatic Side")
    static let chooseBrightObjects = UndoName("Choose Bright Objects")
    static let chooseDarkObjects = UndoName("Choose Dark Objects")
    static let changeThresholdMethod = UndoName("Change Threshold Method")
    static let levelBackground = UndoName("Level Background")
    static let keepBackground = UndoName("Keep Background")
    static let leaveOutWeakerParticles = UndoName("Leave Out Weaker Particles")
    static let keepWeakerParticles = UndoName("Keep Weaker Particles")
    static let changeLevel = UndoName("Change Level")
    static let changeMinimumArea = UndoName("Change Minimum Area")
    static let changeConnectivity = UndoName("Change Connectivity")
    static let splitTouchingParticles = UndoName("Split Touching Particles")
    static let joinTouchingParticles = UndoName("Join Touching Particles")
    static let changeSplit = UndoName("Change Split")
    static let changeCentreDistance = UndoName("Change Centre Distance")
    static let leaveOutEdgeParticles = UndoName("Leave Out Edge Particles")
    static let keepEdgeParticles = UndoName("Keep Edge Particles")
    static let useWholeImage = UndoName("Use Whole Image")

    /// The agent door's `set_particles`, which changes several at once.
    static let changeParticleSettings = UndoName("Change Particle Settings")
}

package extension ParticleAnalysis {
    /// One choice, switch, button or typed number.
    func change(_ name: UndoName, undoManager: UndoManager?, _ edit: (inout ParticleSettings) -> Void) {
        steps.perform(name, in: undoManager) { $0.setSettings(edit) }
    }

    /// One position of a slider or one press of a stepper: those that follow each other are one step.
    func adjust(_ name: UndoName, undoManager: UndoManager?, _ edit: (inout ParticleSettings) -> Void) {
        steps.nudge(name, in: undoManager) { $0.setSettings(edit) }
    }

    /// One position of the drag that draws the region, which `steps.endDrag()` ends: the whole drag is one step.
    func dragRegion(to region: PixelCrop, undoManager: UndoManager?) {
        steps.drag({ _, _ in .drawRegion }, in: undoManager) { $0.setRegion(region) }
    }

    /// The whole image is analysed again, and no drag draws a region.
    func useWholeImage(undoManager: UndoManager?) {
        change(.useWholeImage, undoManager: undoManager) { $0.region = nil }
        setDrawingRegion(false)
    }
}
