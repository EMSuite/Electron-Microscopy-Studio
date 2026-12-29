//
//  SimulationSteps.swift
//  Role: Edit > Undo in a Simulation document (#1408): what one step takes back, and what each step is called. The document has four recorders,
//        by where its controls are: the specimen's (`SimulationModel.steps`) and the CBED pattern's (`CBEDModel.steps`) in the Diffraction
//        room, the HRTEM image's microscope (`SimulationLens.steps`) and the STEM image's (`STEMModel.steps`) in the Image room.
//
//  Show and Simulate are no steps: they add a result and take none of the settings away. Nor is what is looked at: the stored thickness
//  shown, the rings on the atom columns.
//
//  A run takes from seconds to many minutes, so the one a new run replaces is kept beside it, and settings that go back to it show it again
//  (`SimulationModel.takeKept`, `CBEDModel.takeKept`, `STEMModel.takeKept`). One of each: older ones run again.
//

import Foundation
import ShellUndo
import TEMCore

extension SimulationModel {
    /// What a person sets of the specimen, and whether the spots are its dynamical beams (an atom model has none, so it switches them off).
    package nonisolated struct SpecimenSetup: PartedSetup {
        package var thicknessNM: Double
        package var acceptedStrain: AcceptedStrain?
        package var source: Source
        package var isDynamical: Bool

        /// The atom model with its beam axis: another model, or the phase, takes both.
        package nonisolated struct Source: Equatable {
            package var atomModel: AtomModelSpecimen?
            package var beamAxis: AtomModelSpecimen.BeamAxis
        }

        package static var parts: [SetupPart<Self>] {
            [SetupPart(\.thicknessNM), SetupPart(\.acceptedStrain), SetupPart(\.source), SetupPart(\.isDynamical)]
        }
    }
}

/// What a person sets of the HRTEM image: the microscope, the vibrations and Place Beside. The voltage is the document's, its pattern's too.
package nonisolated struct SimulationLensSetup: PartedSetup {
    package var beamKV: Double?
    package var optics: HRTEMOptics
    package var defocusNM: Double?
    package var thermal: HRTEMThermal?
    package var beside: HRTEMBeside?

    package static var parts: [SetupPart<Self>] {
        [SetupPart(\.beamKV), SetupPart(\.optics.csMM), SetupPart(\.optics.focalSpreadNM), SetupPart(\.optics.angularSpreadMrad),
         SetupPart(\.optics.apertureMrad), SetupPart(\.optics.fieldOfViewNM), SetupPart(\.defocusNM), SetupPart(\.thermal), beside]
    }

    /// The measured image opened again at another place is the same one, and no change by the person: its link says so.
    private static var beside: SetupPart<Self> {
        SetupPart(isSame: { a, b in
            guard var other = b.beside, let mine = a.beside, mine.link != nil, mine.link == other.link else { return a.beside == b.beside }
            other.measured = mine.measured
            return mine == other
        }, take: { state, to in
            let old = state.beside
            state.beside = to.beside
            if let old, old.link != nil, old.link == to.beside?.link { state.beside?.measured = old.measured }
        })
    }
}

extension CBEDModel {
    package nonisolated struct Setup: PartedSetup {
        package var isConvergent: Bool
        package var settings: CBEDSettings

        package static var parts: [SetupPart<Self>] { [SetupPart(\.isConvergent), SetupPart(\.settings)] }
    }
}

extension STEMModel {
    package nonisolated struct Setup: PartedSetup {
        package var settings: STEMSettings
        package var detector: Detector

        /// A preset, or the band typed: one choice of the two.
        package nonisolated struct Detector: Equatable {
            package var preset: STEMDetector?
            package var customBand: STEMBand
        }

        package static var parts: [SetupPart<Self>] { [SetupPart(\.settings), SetupPart(\.detector)] }
    }
}

/// The microscope of a Simulation document's HRTEM image: the model's optics, vibrations and Place Beside, with the document's voltage, which
/// is its pattern's too.
package final class SimulationLens {
    package let model: SimulationModel
    package let analysis: DiffractionAnalysis

    package init(model: SimulationModel, analysis: DiffractionAnalysis) {
        self.model = model
        self.analysis = analysis
    }

    /// The image's steps of Edit > Undo.
    package private(set) lazy var steps = UndoRecorder<SimulationLens, PartsChange<SimulationLensSetup>>(self, read: { lens in
        SimulationLensSetup(beamKV: lens.analysis.typedBeamKV, optics: lens.model.optics, defocusNM: lens.model.defocusNM,
                            thermal: lens.model.thermal, beside: lens.model.beside)
    }, write: { lens, setup, _ in
        if lens.analysis.typedBeamKV != setup.beamKV { lens.analysis.typedBeamKV = setup.beamKV }
        lens.model.take(setup)
    })

    /// The voltage, pattern and image alike; false, and nothing changed, for one no microscope has.
    @discardableResult
    package func setVoltage(kV: Double) -> Bool {
        guard model.changeOptics({ $0.volts = kV * 1000 }) else { return false }
        analysis.typedBeamKV = kV
        return true
    }
}

/// The steps as Edit > Undo names them, by the words of their controls; the voltage's is the Diffraction room's `.changeVoltage`.
package nonisolated extension UndoName {
    static let changeThickness = UndoName("Change Thickness")
    static let buildWithStrain = UndoName("Build with Strain")
    static let openAtomModel = UndoName("Open Atom Model")
    static let usePhase = UndoName("Use Phase")
    static let changeBeamDirection = UndoName("Change Beam Direction")
    static let useDynamicalIntensities = UndoName("Use Dynamical Intensities")
    static let useKinematicIntensities = UndoName("Use Kinematic Intensities")

    static let changeDefocus = UndoName("Change Defocus")
    static let useScherzerDefocus = UndoName("Use Scherzer Defocus")
    static let changeOptics = UndoName("Change Optics")
    static let changeSphericalAberration = UndoName("Change Spherical Aberration")
    static let changeFocalSpread = UndoName("Change Focal Spread")
    static let changeAngularSpread = UndoName("Change Angular Spread")
    static let changeObjectiveAperture = UndoName("Change Objective Aperture")
    static let changeFieldOfView = UndoName("Change Field of View")
    static let turnOnFrozenPhonons = UndoName("Turn On Frozen Phonons")
    static let turnOffFrozenPhonons = UndoName("Turn Off Frozen Phonons")
    static let changeVibration = UndoName("Change σ")
    static let changeConfigurations = UndoName("Change Configurations")
    static let changePlaceBeside = UndoName("Change Place Beside")
    static let changeBesideLayout = UndoName("Change Place Beside Layout")
    static let changeBesideRotation = UndoName("Change Place Beside Rotation")
    static let changeInsetSize = UndoName("Change Inset Size")
    static let linkMeasuredImage = UndoName("Link Measured Image")

    static let useConvergentBeam = UndoName("Use Convergent Beam")
    static let useParallelBeam = UndoName("Use Parallel Beam")
    static let changeSemiangle = UndoName("Change Semiangle")
    static let fitDiscs = UndoName("Fit Discs")
    static let changeLargestThickness = UndoName("Change Largest Thickness")
    static let changeAngularStep = UndoName("Change Angular Step")
    static let changePatternEdge = UndoName("Change Pattern Edge")

    static let changeScanStep = UndoName("Change Scan Step")
    static let changeCollectionAngle = UndoName("Change Collection Angle")
    static let changeDetector = UndoName("Change Detector")
    static let changeDetectorBand = UndoName("Change Detector Band")

    /// The agent door's tools, which change several settings at once.
    static let changeSpecimen = UndoName("Change Specimen")
    static let changeMicroscope = UndoName("Change Microscope")
    static let changeCBEDSettings = UndoName("Change CBED Settings")
    static let changeSTEMSettings = UndoName("Change STEM Settings")
}
