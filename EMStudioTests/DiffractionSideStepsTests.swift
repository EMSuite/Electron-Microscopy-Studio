//
//  DiffractionSideStepsTests.swift
//  Edit > Undo in the Holder, Precipitate and Powder sections of the Diffraction room (#1408; `DiffractionHolder.steps`,
//  `DiffractionVariants.steps`, `DiffractionPowder.steps`): each change is one named step back and forward, and a calibrated tilt axis lost to
//  Clear or to another β sense comes back with its calibration.
//  Red before: none of the three could be undone; the axis needed the second pattern and Calibrate again.
//

import DiffractoCore
import DiffractoGeometry
import DiffractoScattering
import Foundation
import ShellUndo
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class DiffractionSideStepsTests: XCTestCase {
    /// Makes each change as one step on `recorder` and takes all of them back and forward: the state is the one before and after each, whole.
    @MainActor private func walk<Target, State: Equatable>(_ recorder: UndoRecorder<Target, ValueChange<State>>, of state: () -> State,
                                                          _ changes: [(name: UndoName, text: String, change: (Target) -> Void)]) {
        let undo = UndoManager()
        undo.groupsByEvent = false
        var states = [state()]
        for (name, text, change) in changes {
            undo.beginUndoGrouping()
            recorder.perform(name, in: undo, change)
            undo.endUndoGrouping()
            XCTAssertEqual(undo.undoActionName, text)
            XCTAssertNotEqual(state(), states.last, "\(text) changed something")
            states.append(state())
        }
        for (index, change) in changes.enumerated().reversed() {
            XCTAssertEqual(undo.undoActionName, change.text)
            undo.undo()
            XCTAssertEqual(state(), states[index], "undone: \(change.text)")
        }
        XCTAssertFalse(undo.canUndo)
        for (index, change) in changes.enumerated() {
            undo.redo()
            XCTAssertEqual(state(), states[index + 1], "redone: \(change.text)")
        }
    }

    /// A holder whose axis a second pattern calibrated.
    @MainActor private func calibrated() -> DiffractionHolder {
        var settings = HolderSettings()
        settings.axisAngleDeg = 41.5
        settings.calibration = HolderSettings.Calibration(otherPattern: "second.dm4", tiltChangeDeg: 12, misfitDeg: 0.2, betaSense: .positive)
        let holder = DiffractionHolder()
        holder.restore(settings)
        return holder
    }

    @MainActor func testEveryHolderChangeIsOneNamedStep() {
        let holder = calibrated()
        walk(holder.steps, of: { holder.settings }, [
            (.changeStageTilt, "Change Stage Tilt", { $0.setTilts(alphaDeg: 12, betaDeg: -4) }),
            (.changeTiltLimit, "Change Tilt Limit", { $0.setLimits(alphaDeg: 40, betaDeg: 20) }),
            (.changeBetaSense, "Change β Sense", { $0.setBetaSense(.negative) }),
            (.changeTiltAxis, "Change Tilt Axis", { $0.setAxis(degrees: 30) }),
            (.clearTiltAxis, "Clear Tilt Axis", { $0.forgetAxis() }),
        ])
    }

    /// The costly click: the axis took a second pattern to find.
    @MainActor func testACalibratedAxisComesBack() {
        let losses: [(UndoName, (DiffractionHolder) -> Void)] = [(.clearTiltAxis, { $0.forgetAxis() }), (.changeBetaSense, { $0.setBetaSense(.negative) })]
        for (name, lose) in losses {
            let holder = calibrated(), before = holder.settings, undo = UndoManager()
            holder.steps.perform(name, in: undo, lose)
            XCTAssertNil(holder.settings.axisAngleDeg)
            undo.undo()
            XCTAssertEqual(holder.settings, before)
            XCTAssertEqual(holder.settings.calibration?.otherPattern, "second.dm4")
        }
    }

    /// A refused Calibrate changes nothing, so there is nothing to undo; the undo of an earlier change takes the refusal's words away.
    @MainActor func testARefusedCalibrationIsNoStep() {
        let holder = calibrated(), undo = UndoManager(), analysis = DiffractionAnalysis()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        holder.steps.perform(.changeStageTilt, in: undo) { $0.setTilts(alphaDeg: 12, betaDeg: -4) }
        undo.endUndoGrouping()
        holder.steps.perform(.calibrateTiltAxis, in: undo) {
            $0.calibrate(analysis: analysis, other: DiffractionAnalysis(), otherHolder: DiffractionHolder(), otherName: "other")
        }
        XCTAssertNotNil(holder.calibrationRefusal)
        XCTAssertEqual(undo.undoActionName, "Change Stage Tilt")
        undo.undo()
        XCTAssertNil(holder.calibrationRefusal)
        XCTAssertEqual(holder.settings, calibrated().settings)
    }

    /// The work of an earlier opening, and Start Over, leave no step.
    @MainActor func testARestoredHolderHasNoSteps() {
        let holder = calibrated(), undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        holder.steps.perform(.clearTiltAxis, in: undo) { $0.forgetAxis() }
        undo.endUndoGrouping()
        XCTAssertTrue(undo.canUndo)
        holder.restore(nil)
        XCTAssertFalse(undo.canUndo)
    }

    /// A new precipitate or relationship shows every variant again: undo brings back which were hidden.
    @MainActor func testEveryPrecipitateChangeIsOneNamedStep() throws {
        let variants = DiffractionVariants()
        let silicon = DiffractionVariants.Precipitate(name: "Si", structure: try XCTUnwrap(StandardCrystals.named("Si")).structure)
        let gold = DiffractionVariants.Precipitate(name: "Au", structure: try XCTUnwrap(StandardCrystals.named("Au")).structure)
        func relationship(_ h: Int) -> PrecipitateRelationship {
            PrecipitateRelationship(first: (RelationshipVector(.direction, 1, 0, 0), RelationshipVector(.direction, h, 2, 0)),
                                    second: (RelationshipVector(.plane, 0, 0, 1), RelationshipVector(.plane, 0, 0, 1)))
        }
        walk(variants.steps, of: { variants.setup }, [
            (.changePrecipitate, "Change Precipitate", { $0.setPrecipitate(silicon) }),
            (.changeRelationship, "Change Relationship", { $0.setRelationship(relationship(3)) }),
            (.hideVariant, "Hide Variant", { $0.setHidden(2, true) }),
            (.hideVariant, "Hide Variant", { $0.setHidden(4, true) }),
            (.showVariant, "Show Variant", { $0.setHidden(2, false) }),
            (.changeRelationship, "Change Relationship", { $0.setRelationship(relationship(1)) }),
            (.hideVariant, "Hide Variant", { $0.setHidden(1, true) }),
            (.changePrecipitate, "Change Precipitate", { $0.setPrecipitate(gold) }),
            (.changeDoubleDiffraction, "Change Double Diffraction", { $0.doubleDiffraction = true }),
        ])
    }

    /// Whether the variants are drawn is how the pattern is looked at: an undo leaves it.
    @MainActor func testShowingTheVariantsIsNoStep() throws {
        let variants = DiffractionVariants(), undo = UndoManager()
        let silicon = DiffractionVariants.Precipitate(name: "Si", structure: try XCTUnwrap(StandardCrystals.named("Si")).structure)
        variants.steps.perform(.changePrecipitate, in: undo) { $0.setPrecipitate(silicon) }
        variants.isShown = true
        undo.undo()
        XCTAssertNil(variants.precipitate)
        XCTAssertTrue(variants.isShown)
    }

    @MainActor func testEveryPowderChangeIsOneNamedStep() throws {
        let powder = DiffractionPowder()
        let line = try XCTUnwrap(XRayRadiation.pymatgenLines.first { $0 != powder.settings.radiation })
        let text = "Change Powder Pattern"
        walk(powder.steps, of: { powder.setup }, [
            (.changePowderPattern, text, { $0.setRadiation(line) }),
            (.changePowderPattern, text, { $0.setTwoTheta(from: 20, to: 120) }),
            (.changePowderPattern, text, { $0.setKind(.rings) }),
            (.changePowderPattern, text, { $0.setReach(2) }),
            (.changeComparedPhase, "Change Compared Phase", { $0.setCompareWith("Al") }),
            (.changePowderPattern, text, { $0.setMarkOverlaps(false) }),
        ])
    }
}
