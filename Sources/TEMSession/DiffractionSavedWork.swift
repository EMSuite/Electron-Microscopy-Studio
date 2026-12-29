//
//  DiffractionSavedWork.swift
//  Role: the Diffraction room's work on one pattern as it is kept (#1378): the centre, the crystal as its frozen copy (never a reference
//        into the library, as a saved simulation's: `SimulationSessionFile.SavedPhase`), the calibration's inputs, the rings' annuli, the
//        spots, whether Index had answered and which solution was drawn, and the simulated spots' settings. The rings are fitted again and
//        Index answers again from these (`DiffractionAnalysis.restore(_:on:)`), so no fitted number is kept.
//
//  A Simulation document is not kept here: it has its own file (`SimulationSessionFile`).
//

import Foundation
import DiffractoCore
import DiffractoOrientation
import TEMCore

/// The defaults are the room as a pattern opens: a value equal to `DiffractionSavedWork()` is no work.
package nonisolated struct DiffractionSavedWork: Codable, Equatable, Sendable {
    package struct Centre: Codable, Equatable, Sendable {
        package enum Source: String, Codable, Sendable { case file, typed, ring, beam, spots }
        package var row, column: Double
        package var source: Source

        package init(_ centre: DiffractionCentre) {
            row = centre.row; column = centre.column
            source = switch centre.source {
            case .fileCentre: .file
            case .typed: .typed
            case .ring: .ring
            case .beam: .beam
            case .spots: .spots
            }
        }

        package var centre: DiffractionCentre {
            let source: DiffractionCentre.Source = switch source {
            case .file: .fileCentre
            case .typed: .typed
            case .ring: .ring
            case .beam: .beam
            case .spots: .spots
            }
            return DiffractionCentre(row: row, column: column, source: source)
        }

        /// The room found it, as the pattern opened or with Index: the person did not set it.
        package var isTheRoomsOwn: Bool { source == .file || source == .beam || source == .spots }
    }

    /// The specimen's crystal: a standard by its name, or a phase as its frozen copy.
    package struct Crystal: Codable, Equatable, Sendable {
        package var standard: String?
        package var phase: SimulationSessionFile.SavedPhase?

        package init(_ crystal: DiffractionCrystal) {
            switch crystal {
            case .preset(let s): standard = s.name
            case .cif(let c): phase = .init(id: "cif-" + c.sha256.prefix(16), name: c.displayName, structure: .init(c.structure))
            case .phase(let p): phase = .init(id: p.id, name: p.name, structure: .init(p.structure))
            }
        }

        /// Nil for a standard this version does not have, and for a phase that does not rebuild to the same structure in it.
        package var crystal: DiffractionCrystal? {
            if let phase {
                let structure = phase.structure.structure()
                guard structure.fingerprint == phase.structure.fingerprint else { return nil }
                return .phase(PhaseCrystal(id: phase.id, name: phase.name, structure: structure))
            }
            return standard.flatMap(StandardCrystals.named).map { .preset($0) }
        }
    }

    /// A fitted ring: its annulus, the centre it was fitted about, and the standard's family it calibrated the scale on, when it did.
    package struct Ring: Codable, Equatable, Sendable {
        package var inner, outer: Double
        package var centre: Centre?
        package var standard, family: String?
    }

    package struct Spot: Codable, Equatable, Sendable {
        package var clickRow, clickColumn: Double
        package var row, column, intensity: Double?
        package var refusal: String?

        package init(_ spot: MeasuredSpot) {
            clickRow = spot.clickRow; clickColumn = spot.clickColumn
            row = spot.row; column = spot.column; intensity = spot.intensity; refusal = spot.refusal
        }

        package var spot: MeasuredSpot {
            MeasuredSpot(clickRow: clickRow, clickColumn: clickColumn, row: row, column: column, radius: nil, refusal: refusal, intensity: intensity)
        }
    }

    /// The simulated spots drawn over the pattern.
    package struct Simulation: Codable, Equatable, Sendable {
        package var isShown = false
        /// [u v w], three integers.
        package var zoneAxis = [0, 0, 1]
        package var turnDegrees = 0.0
        package var labelMode = HKLLabelMode.strongest.rawValue
        package var doubleDiffraction = false
        package var excitationError = ZoneAxisOverlay.Settings.defaultExcitationError
        /// They are drawn at Index's orientation, not at the zone axis and turn.
        package var followsIndex = false
        /// The orientation turned by hand; nil when it was not.
        package var orientation: CrystalOrientation?
        /// The scale the orientation turned by hand is drawn at, and whether under the stretch Index measured: that one comes back with Index's
        /// answer, so without an answer to make again the spots are drawn unstretched. Nil in work saved before, and when nothing was turned by hand.
        package var scale: Double?
        package var isStretched: Bool?

        package init(_ settings: ZoneAxisOverlay.Settings = .init(), isTurnedByHand: Bool = false) {
            isShown = settings.isShown
            zoneAxis = [settings.zoneAxis.x, settings.zoneAxis.y, settings.zoneAxis.z]
            turnDegrees = settings.inPlaneDegrees
            labelMode = settings.labelMode.rawValue
            doubleDiffraction = settings.doubleDiffraction
            excitationError = settings.excitationError
            followsIndex = settings.indexed != nil && !isTurnedByHand
            orientation = isTurnedByHand ? settings.indexed : nil
            scale = isTurnedByHand ? settings.scale : nil
            isStretched = isTurnedByHand ? settings.stretch != nil : nil
        }

        package var axis: SIMD3<Int> { zoneAxis.count == 3 ? SIMD3(zoneAxis[0], zoneAxis[1], zoneAxis[2]) : SIMD3(0, 0, 1) }
    }

    /// Nil: the centre the room finds itself, with nothing measured about it.
    package var centre: Centre?
    /// Nil: no crystal was chosen.
    package var crystal: Crystal?
    /// The standard a ring is calibrated on, and its family in the list.
    package var standard = StandardCrystals.all[0].name
    package var familyIndex = 0
    /// Nil: the k_max the pattern opens with.
    package var kMax: Double?
    package var tolerancePercent = 1.0
    package var typedDeltaQ, typedBeamKV, pitchMM: Double?
    package var rings: [Ring] = []
    package var spots: [Spot] = []
    package var fitScale = true
    /// Index had answered, and the solution drawn (0 the best).
    package var isIndexed = false
    package var solution = 0
    package var simulation = Simulation()

    package init() {}
}
