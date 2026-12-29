//
//  DiffractionSteps.swift
//  Role: Edit > Undo in the Diffraction room (#1408, after #325): what one step takes back, and what each step is called. Every control of
//        the room, and the agent door, makes its change through the pattern's one recorder: `analysis.steps.perform(.addSpot, in: undoManager) { … }`.
//
//  A step looks only at the parts of the room it changed. It runs while those are as it left them, so the beam found meanwhile or another
//  setting changed since neither stops it nor is lost.
//
//  The tilt plan, the precipitate and the powder pattern are models of their own beside the analysis, each with its own recorder on the same
//  undo manager (`holder.steps`, `variants.steps`, `powder.steps`). They are small, so a step is the whole of one.
//

import Foundation
import ShellUndo
import TEMCore

/// The parts of `DiffractionAnalysis.Setup` a step changed, from one setup to the other.
package nonisolated struct DiffractionSetupChange: UndoChange {
    package typealias State = DiffractionAnalysis.Setup

    /// One part a step takes back as a whole.
    private struct Part {
        let isSame: (State, State) -> Bool
        let take: (inout State, State) -> Void

        init<Value: Equatable>(_ path: WritableKeyPath<State, Value>) {
            isSame = { $0[keyPath: path] == $1[keyPath: path] }
            take = { $0[keyPath: path] = $1[keyPath: path] }
        }
    }

    private static var parts: [Part] {
        [Part(\.centre), Part(\.crystal), Part(\.isCrystalChosen), Part(\.standard), Part(\.familyIndex), Part(\.kMax), Part(\.tolerancePercent),
         Part(\.scale), Part(\.typedDeltaQ), Part(\.typedBeamKV), Part(\.pitchMM), Part(\.cameraLengthMM), Part(\.rings), Part(\.spots),
         Part(\.fitScale), Part(\.answer), Part(\.overlay)]
    }

    private let from: State
    private let to: State

    package init?(from: State, to: State) {
        guard Self.parts.contains(where: { !$0.isSame(from, to) }) else { return nil }
        self.from = from
        self.to = to
    }

    package func applied(to state: State) -> State? {
        var new = state
        for part in Self.parts where !part.isSame(from, to) {
            guard part.isSame(state, from) else { return nil }
            part.take(&new, to)
        }
        // Index, Flip and a turn by hand also switch the simulated spots on. Shown or hidden by hand since does not make the step unfit.
        if from.isOverlayShown != to.isOverlayShown { new.isOverlayShown = to.isOverlayShown }
        return new
    }
}

/// The room's steps as Edit > Undo names them.
package nonisolated extension UndoName {
    static let addSpot = UndoName.add(.spot)
    static let removeSpots = UndoName("Remove Spots")
    static let removeAllMarks = UndoName("Remove All Rings and Spots")
    /// The agent door's `set_diffraction_marks`, when it adds a spot and removes a mark.
    static let changeMarks = UndoName("Change Rings and Spots")
    static let fitRing = UndoName("Fit Ring")
    static let calibrateOnRing = UndoName("Calibrate on Ring")
    static let clearCalibration = UndoName("Clear Calibration")

    static let changeCentre = UndoName("Change Centre")
    static let useRingsCentre = UndoName("Use Ring's Centre")
    static let resetCentre = UndoName("Reset Centre")
    static let changeStandard = UndoName("Change Standard")
    static let changeStandardRing = UndoName("Change Standard Ring")
    static let changeDeltaQ = UndoName("Change Δq")
    static let changeVoltage = UndoName("Change Voltage")
    static let changeCamera = UndoName("Change Camera")
    static let changePixelPitch = UndoName("Change Pixel Pitch")
    static let changeCameraLength = UndoName("Change Camera Length")
    /// The agent door's `set_diffraction`, which sets several at once.
    static let changePatternSettings = UndoName("Change Pattern Settings")

    static let showPhase = UndoName("Show Phase")
    static let hidePhase = UndoName("Hide Phase")
    static let updatePhase = UndoName("Update Phase")
    static let changeQMax = UndoName("Change q Max")
    static let changeTolerance = UndoName("Change Tolerance")

    static let index = UndoName("Index")
    static let changeFitScale = UndoName("Change Fit Scale")
    static let changeSolution = UndoName("Change Solution")
    static let changeZoneAxis = UndoName("Change Zone Axis")
    static let changeRotation = UndoName("Change In-Plane Rotation")
    static let flip = UndoName("Flip 180°")
    static let tiltSpots = UndoName("Tilt Simulated Spots")
    static let turnCrystal = UndoName("Turn Crystal")
    static let changeDoubleDiffraction = UndoName("Change Double Diffraction")
    static let changeExcitationError = UndoName("Change Excitation Error")
    /// The agent door's `set_simulation`: phase, zone axis, voltage and camera length in one call.
    static let changeSimulation = UndoName("Change Simulation")

    static let changeStageTilt = UndoName("Change Stage Tilt")
    static let changeTiltLimit = UndoName("Change Tilt Limit")
    static let changeTiltAxis = UndoName("Change Tilt Axis")
    static let changeBetaSense = UndoName("Change β Sense")
    static let calibrateTiltAxis = UndoName("Calibrate Tilt Axis")
    static let clearTiltAxis = UndoName("Clear Tilt Axis")
    /// The agent door's `plan_tilt`.
    static let changeHolder = UndoName("Change Holder")

    static let changePrecipitate = UndoName("Change Precipitate")
    static let changeRelationship = UndoName("Change Relationship")
    static let showVariant = UndoName("Show Variant")
    static let hideVariant = UndoName("Hide Variant")
    /// The agent door's `set_relationship`.
    static let changeVariants = UndoName("Change Variants")

    static let changePowderPattern = UndoName("Change Powder Pattern")
    static let changeComparedPhase = UndoName("Change Compared Phase")
}

package extension DiffractionAnalysis {
    /// Removes the ring or spot `id`, as one step.
    func remove(_ id: UUID, undoManager: UndoManager?) {
        steps.perform(.remove(rings.contains { $0.id == id } ? .ring : .spot), in: undoManager) { $0.remove(id) }
    }

    /// The crystal of the room set from the Phases section, the empty state, the sheets or the door, as one step; nil shows none.
    func show(_ new: DiffractionCrystal?, undoManager: UndoManager?) {
        let isUpdate = new != nil && isCrystalChosen && new?.phaseID != nil && new?.phaseID == crystal.phaseID
        steps.perform(new == nil ? .hidePhase : isUpdate ? .updatePhase : .showPhase, in: undoManager) { analysis in
            if let new { analysis.setCrystal(new) } else { analysis.clearCrystal() }
        }
    }
}
