//
//  SimulationStepsTests.swift
//  Edit > Undo for every change in a Simulation document (#1408; TEMSession/SimulationSteps.swift): each control is one named step back and
//  forth, and a finished run that a newer one replaced is shown again, without a run, when the settings go back to it.
//  Red before: no control registered anything, and Frozen phonons off threw the finished configurations away.
//

import DiffractoCore
import Foundation
import ShellUndo
import SimulatoCore
import TEMCore
import TEMSession
import XCTest

nonisolated final class SimulationStepsTests: XCTestCase {
    private static let axis = SIMD3(1, 1, 0)

    @MainActor private struct Room {
        let lens = SimulationLens(model: SimulationModel(), analysis: DiffractionAnalysis())
        let cbed = CBEDModel()
        let stem = STEMModel()
        let undo = UndoManager()
        let crystal = DiffractionCrystal.phase(PhaseCrystal(id: "mp-149", name: "Si", structure: CrystalPresets.silicon))
        var model: SimulationModel { lens.model }

        init() {
            undo.groupsByEvent = false
            lens.analysis.typedBeamKV = 200
            lens.model.setThickness(nm: 0.5)
        }

        /// One press of a control, as the menu groups it.
        func act(_ body: () -> Void) {
            undo.beginUndoGrouping()
            body()
            undo.endUndoGrouping()
        }

        /// `change` is the step `title`, and an undo and a redo go between the two states `read` gives.
        func check<Value: Equatable>(_ title: String, _ read: () -> Value, line: UInt = #line, _ change: () -> Void) {
            let before = read()
            act(change)
            let after = read()
            XCTAssertNotEqual(before, after, "\(title) changed nothing", line: line)
            XCTAssertEqual(undo.undoActionName, title, line: line)
            undo.undo()
            XCTAssertEqual(read(), before, "undo \(title)", line: line)
            XCTAssertEqual(undo.redoActionName, title, line: line)
            undo.redo()
            XCTAssertEqual(read(), after, "redo \(title)", line: line)
        }

        func turnPhonons(on: Bool) {
            act { lens.steps.perform(on ? .turnOnFrozenPhonons : .turnOffFrozenPhonons, in: undo) { $0.model.useThermalVibrations(on, crystal: crystal) } }
        }

        func setVibrations(_ sigma: Double, configurations: Int) {
            act {
                lens.steps.perform(.changeVibration, in: undo) {
                    $0.model.setThermal(HRTEMThermal(sigmas: [14: sigma], configurations: configurations))
                }
            }
        }

        func simulate() async { await model.simulate(crystal: crystal, zoneAxis: axis) }
        @discardableResult func takeKept() -> Bool { model.takeKept(crystal: crystal, zoneAxis: axis) }

        /// What the app does after an undo or a redo.
        func followUndo(zoneAxis: SIMD3<Int> = axis) -> Bool { model.followUndo(kV: lens.analysis.typedBeamKV, crystal: crystal, zoneAxis: zoneAxis) }
    }

    // MARK: Every control

    /// The pattern's, the specimen's and the microscope's settings in one call of an agent. Mutation: a step in each list, so that one undo leaves
    /// a mixture nobody asked for; an empty undo after a call that changed nothing.
    @MainActor func testChangesInSeveralListsAreOneUndo() {
        let room = Room(), lens = room.lens, undo = room.undo
        undo.groupsByEvent = true
        func call(kV: Double, thickness: Double, zoneAxis: SIMD3<Int>) {
            JointSteps.perform(.changeSimulation, in: undo) { steps in
                steps.change(lens.analysis, lens.analysis.steps, read: \.setup) { $0.setZoneAxis(zoneAxis) }
                steps.change(lens.model, lens.model.steps, read: \.setup) { $0.setThickness(nm: thickness) }
                steps.change(lens, lens.steps, read: \.setup) { $0.setVoltage(kV: kV) }
            }
        }
        func now() -> [Double] {
            let axis = lens.analysis.simulation.zoneAxis
            return [lens.analysis.typedBeamKV ?? 0, lens.model.optics.volts, lens.model.thicknessNM, Double(axis.x), Double(axis.y), Double(axis.z)]
        }
        lens.setVoltage(kV: 200)
        let before = now()
        call(kV: 200, thickness: lens.model.thicknessNM, zoneAxis: lens.analysis.simulation.zoneAxis)
        XCTAssertFalse(undo.canUndo, "nothing changed")
        XCTAssertTrue(undo.groupsByEvent)

        call(kV: 120, thickness: 7, zoneAxis: SIMD3(1, 1, 1))
        let after = now()
        XCTAssertEqual(after, [120, 120_000, 7, 1, 1, 1])
        XCTAssertTrue(undo.groupsByEvent)
        XCTAssertEqual(undo.undoActionName, "Change Simulation")
        undo.undo()
        XCTAssertEqual(now(), before)
        XCTAssertFalse(undo.canUndo)
        XCTAssertEqual(undo.redoActionName, "Change Simulation")
        call(kV: 200, thickness: lens.model.thicknessNM, zoneAxis: lens.analysis.simulation.zoneAxis)
        XCTAssertTrue(undo.canRedo, "a call that changes nothing keeps the redo")
        undo.redo()
        XCTAssertEqual(now(), after)

        call(kV: 120, thickness: 9, zoneAxis: SIMD3(1, 1, 1))
        undo.undo()
        XCTAssertEqual(now(), after, "one list alone")
    }

    @MainActor func testEverySpecimenSettingIsOneNamedStep() throws {
        let room = Room(), model = room.model, undo = room.undo
        let atoms = try AtomModelSpecimen(bytes: Data("2\n\nSi 0 0 0\nSi 1.4 1.4 1.4\n".utf8), fileName: "two.xyz")
        room.check("Change Thickness", { model.thicknessNM }) { model.steps.perform(.changeThickness, in: undo) { $0.setThickness(nm: 12) } }
        room.check("Build with Strain", { model.acceptedStrain }) {
            model.steps.perform(.buildWithStrain, in: undo) { $0.acceptStrain(0.01, crystal: room.crystal, zoneAxis: Self.axis) }
        }
        room.check("Use Dynamical Intensities", { model.isDynamical }) {
            model.steps.perform(.useDynamicalIntensities, in: undo) { $0.setDynamical(true) }
        }
        room.check("Use Kinematic Intensities", { model.isDynamical }) {
            model.steps.perform(.useKinematicIntensities, in: undo) { $0.setDynamical(false) }
        }
        model.setDynamical(true)
        // An atom model has no dynamical spots: opening one switches them off, and its undo has them again.
        room.check("Open Atom Model", { [model.atomModel?.name, "\(model.isDynamical)"] }) {
            model.steps.perform(.openAtomModel, in: undo) { $0.useAtomModel(atoms) }
        }
        room.check("Change Beam Direction", { model.beamAxis }) { model.steps.perform(.changeBeamDirection, in: undo) { $0.setBeamAxis(.a) } }
        // Back at the phase the direction is c; the undo has the model along a.
        room.check("Use Phase", { [model.atomModel?.name, model.beamAxis.rawValue] }) { model.steps.perform(.usePhase, in: undo) { $0.useAtomModel(nil) } }
        while undo.canUndo { undo.undo() }
        XCTAssertEqual(model.thicknessNM, 0.5)
        XCTAssertNil(model.acceptedStrain)
        XCTAssertNil(model.atomModel)
    }

    @MainActor func testEveryMicroscopeSettingIsOneNamedStep() {
        let room = Room(), lens = room.lens, model = room.model, undo = room.undo
        func optics(_ title: String, _ name: UndoName, line: UInt = #line, _ edit: (inout HRTEMOptics) -> Void) {
            room.check(title, { model.optics }, line: line) { lens.steps.perform(name, in: undo) { $0.model.changeOptics(edit) } }
        }
        room.check("Change Voltage", { [model.optics.volts / 1000, lens.analysis.typedBeamKV] }) {
            lens.steps.perform(.changeVoltage, in: undo) { $0.setVoltage(kV: 300) }
        }
        optics("Change Optics", .changeOptics) { $0 = HRTEMPreset.csCorrected.applied(to: $0) }
        optics("Change Spherical Aberration", .changeSphericalAberration) { $0.csMM = 0.5 }
        optics("Change Focal Spread", .changeFocalSpread) { $0.focalSpreadNM = 2 }
        optics("Change Angular Spread", .changeAngularSpread) { $0.angularSpreadMrad = 0.1 }
        optics("Change Objective Aperture", .changeObjectiveAperture) { $0.apertureMrad = 20 }
        optics("Change Field of View", .changeFieldOfView) { $0.fieldOfViewNM = 6 }
        room.check("Change Defocus", { model.defocusNM }) { lens.steps.nudge(.changeDefocus, in: undo) { $0.model.setDefocus(nm: 40) } }
        room.check("Use Scherzer Defocus", { model.defocusNM }) { lens.steps.perform(.useScherzerDefocus, in: undo) { $0.model.useScherzerDefocus() } }
        room.check("Turn On Frozen Phonons", { model.thermal }) {
            lens.steps.perform(.turnOnFrozenPhonons, in: undo) { $0.model.useThermalVibrations(true, crystal: room.crystal) }
        }
        room.check("Change σ", { model.thermal }) {
            lens.steps.perform(.changeVibration, in: undo) { $0.model.setThermal(HRTEMThermal(sigmas: [14: 0.2], configurations: 10)) }
        }
        room.check("Change Configurations", { model.thermal }) {
            lens.steps.perform(.changeConfigurations, in: undo) { $0.model.setThermal(HRTEMThermal(sigmas: [14: 0.2], configurations: 4)) }
        }
        room.check("Turn Off Frozen Phonons", { model.thermal }) {
            lens.steps.perform(.turnOffFrozenPhonons, in: undo) { $0.model.useThermalVibrations(false, crystal: room.crystal) }
        }
        room.check("Change Place Beside", { model.beside }) {
            lens.steps.perform(.changePlaceBeside, in: undo) { $0.model.setBeside(HRTEMBeside(measured: URL(fileURLWithPath: "/a.dm4"))) }
        }
        func beside(_ title: String, _ name: UndoName, line: UInt = #line, _ edit: (inout HRTEMBeside) -> Void) {
            room.check(title, { model.beside }, line: line) {
                lens.steps.perform(name, in: undo) { lens in
                    var beside = lens.model.beside ?? HRTEMBeside(measured: URL(fileURLWithPath: "/a.dm4"))
                    edit(&beside)
                    lens.model.setBeside(beside)
                }
            }
        }
        beside("Change Place Beside Layout", .changeBesideLayout) { $0.layout = .inset }
        beside("Change Place Beside Rotation", .changeBesideRotation) { $0.rotationDegrees = 12 }
        beside("Change Inset Size", .changeInsetSize) { $0.insetCells.x = 5 }
        beside("Link Measured Image", .linkMeasuredImage) { $0.link = LinkedFile(name: "a.dm4", byteCount: 10, fingerprint: "f") }
        while undo.canUndo { undo.undo() }
        XCTAssertEqual(model.optics, HRTEMOptics())
        XCTAssertEqual(lens.analysis.typedBeamKV, 200)
        XCTAssertNil(model.defocusNM, "Scherzer again, not its number")
    }

    @MainActor func testEveryCBEDAndSTEMSettingIsOneNamedStep() {
        let room = Room(), cbed = room.cbed, stem = room.stem, undo = room.undo
        func typed(_ title: String, _ name: UndoName, line: UInt = #line, _ edit: (inout CBEDSettings) -> Void) {
            room.check(title, { cbed.settings }, line: line) { cbed.steps.perform(name, in: undo) { $0.changeSettings(edit) } }
        }
        func set(_ title: String, _ name: UndoName, line: UInt = #line, _ edit: (inout STEMSettings) -> Void) {
            room.check(title, { stem.settings }, line: line) { stem.steps.perform(name, in: undo) { $0.changeSettings(edit) } }
        }
        room.check("Use Convergent Beam", { cbed.isConvergent }) { cbed.steps.perform(.useConvergentBeam, in: undo) { $0.setConvergent(true) } }
        room.check("Use Parallel Beam", { cbed.isConvergent }) { cbed.steps.perform(.useParallelBeam, in: undo) { $0.setConvergent(false) } }
        typed("Change Semiangle", .changeSemiangle) { $0.semiangleMrad = 3 }
        typed("Change Largest Thickness", .changeLargestThickness) { $0.largestThicknessNM = 40 }
        typed("Change Angular Step", .changeAngularStep) { $0.angularStepMrad = 1 }
        typed("Change Pattern Edge", .changePatternEdge) { $0.edgeMrad = 80 }
        room.check("Fit Discs", { cbed.settings }) { cbed.steps.perform(.fitDiscs, in: undo) { $0.fitDiscs() } }

        set("Change Semiangle", .changeSemiangle) { $0.semiangleMrad = 20 }
        set("Change Defocus", .changeDefocus) { $0.defocusNM = 5 }
        set("Use Scherzer Defocus", .useScherzerDefocus) { $0.defocusNM = nil }
        set("Change Scan Step", .changeScanStep) { $0.scanStepAngstrom = 0.5 }
        set("Change Collection Angle", .changeCollectionAngle) { $0.collectMrad = 250 }
        room.check("Change Detector", { [stem.band.inner, stem.band.outer] }) { stem.steps.perform(.changeDetector, in: undo) { $0.setDetector(.bf) } }
        room.check("Change Detector Band", { [stem.band.inner, stem.band.outer] }) {
            stem.steps.perform(.changeDetectorBand, in: undo) { $0.setBand(STEMBand(inner: 33, outer: 77)) }
        }
        while undo.canUndo { undo.undo() }
        XCTAssertFalse(cbed.isConvergent)
        XCTAssertEqual(cbed.settings, CBEDSettings())
        XCTAssertEqual(stem.settings, STEMSettings())
        XCTAssertEqual(stem.detector, .haadf)
    }

    /// The slider's positions are one step, and a value no microscope has is none.
    @MainActor func testASliderIsOneStepAndARefusedValueNone() {
        let room = Room(), lens = room.lens, undo = room.undo
        undo.beginUndoGrouping()
        for nm in stride(from: 10.0, through: 60, by: 5) { lens.steps.nudge(.changeDefocus, in: undo) { $0.model.setDefocus(nm: nm) } }
        undo.endUndoGrouping()
        undo.undo()
        XCTAssertNil(room.model.defocusNM, "one undo for all of them")
        undo.removeAllActions()
        lens.steps.perform(.changeVoltage, in: undo) { $0.setVoltage(kV: -5) }
        room.cbed.steps.perform(.changePatternEdge, in: undo) { $0.changeSettings { $0.edgeMrad = 9999 } }
        XCTAssertFalse(undo.canUndo)
        XCTAssertEqual(lens.analysis.typedBeamKV, 200)
    }

    /// The voltage typed in the pattern's room and an image opened again are no steps of the microscope: its own steps still run, and leave them.
    @MainActor func testAStepLeavesWhatChangedBesideIt() throws {
        let room = Room(), lens = room.lens, model = room.model
        let link = LinkedFile(name: "a.dm4", byteCount: 10, fingerprint: "f")
        model.setBeside(HRTEMBeside(measured: URL(fileURLWithPath: "/old/a.dm4"), link: link))
        room.act { lens.steps.perform(.changeBesideRotation, in: room.undo) { lens in
            var beside = lens.model.beside
            beside?.rotationDegrees = 12
            lens.model.setBeside(beside)
        } }
        var moved = try XCTUnwrap(model.beside)
        moved.measured = URL(fileURLWithPath: "/new/a.dm4")
        model.setBeside(moved)
        lens.analysis.typedBeamKV = 300
        model.adoptVoltage(kV: 300)

        room.undo.undo()
        XCTAssertEqual(model.beside?.rotationDegrees, 0)
        XCTAssertEqual(model.beside?.measured.path, "/new/a.dm4", "the image is where it was opened last")
        XCTAssertEqual(model.optics.volts, 300_000)
        XCTAssertEqual(lens.analysis.typedBeamKV, 300)
    }

    // MARK: A long run is not lost

    /// Frozen phonons switched off by mistake: the static lattice takes the image, and one undo has every finished configuration again.
    @MainActor func testFrozenPhononsOffAndUndoneHasTheFinishedRunAgain() async throws {
        let room = Room(), model = room.model
        model.setThermal(HRTEMThermal(sigmas: [14: 0.1], configurations: 3))
        await room.simulate()
        let finished = try XCTUnwrap(model.exitWaves), convergence = model.convergence
        XCTAssertEqual(finished.configurations.count, 3)

        room.turnPhonons(on: false)
        await model.updateExitWaves(crystal: room.crystal, zoneAxis: Self.axis)
        XCTAssertNil(model.exitWaves?.thermal, "setup: the static lattice")

        room.undo.undo()
        XCTAssertTrue(room.takeKept())
        XCTAssertEqual(model.exitWaves, finished)
        XCTAssertEqual(model.convergence, convergence)
        XCTAssertTrue(model.thermalRunIsComplete(crystal: room.crystal, zoneAxis: Self.axis))

        // Switched on again by hand instead of an undo, the room's own update shows it.
        room.turnPhonons(on: false)
        await model.updateExitWaves(crystal: room.crystal, zoneAxis: Self.axis)
        room.turnPhonons(on: true)
        await model.updateExitWaves(crystal: room.crystal, zoneAxis: Self.axis)
        XCTAssertEqual(model.exitWaves, finished)
    }

    /// Other vibrations simulated: the undo shows the run before, the redo the newer one.
    @MainActor func testUndoAndRedoGoBetweenTwoFinishedRuns() async throws {
        let room = Room(), model = room.model
        model.setThermal(HRTEMThermal(sigmas: [14: 0.1], configurations: 2))
        await room.simulate()
        let first = try XCTUnwrap(model.exitWaves)
        room.setVibrations(0.2, configurations: 2)
        XCTAssertFalse(room.takeKept(), "nothing is kept for these yet")
        await room.simulate()
        let second = try XCTUnwrap(model.exitWaves)
        XCTAssertNotEqual(first, second)

        room.undo.undo()
        XCTAssertTrue(room.takeKept())
        XCTAssertEqual(model.exitWaves, first)
        room.undo.redo()
        XCTAssertTrue(room.takeKept())
        XCTAssertEqual(model.exitWaves, second)
        XCTAssertFalse(room.takeKept(), "shown already")
    }

    /// An undo that changes what the run going reads ends it, and what it finished stays for Continue; another undo leaves it alone.
    @MainActor func testAnUndoEndsOnlyARunItChanges() async throws {
        let room = Room(), model = room.model, undo = room.undo
        room.setVibrations(0.1, configurations: 3)
        room.act { room.lens.steps.perform(.changeDefocus, in: undo) { $0.model.setDefocus(nm: 30) } }
        let run = Task.immediate { await room.simulate() }
        XCTAssertTrue(model.isSimulating, "setup")
        undo.undo()
        XCTAssertNil(model.defocusNM)
        XCTAssertFalse(room.followUndo(), "the defocus is not the run's")
        undo.undo()
        XCTAssertTrue(room.followUndo(), "its vibrations are gone")
        XCTAssertFalse(room.followUndo(), "said once")
        await run.value
        XCTAssertFalse(model.isSimulating)
    }

    /// A phase, an axis or a voltage undone in the pattern's room ends the run as well, though none of the model's own settings changed.
    @MainActor func testARunOfAnotherAxisIsEnded() async {
        let room = Room(), model = room.model
        model.setThermal(HRTEMThermal(sigmas: [14: 0.1], configurations: 3))
        let run = Task.immediate { await room.simulate() }
        XCTAssertFalse(room.followUndo())
        XCTAssertTrue(room.followUndo(zoneAxis: SIMD3(0, 0, 1)))
        await run.value
        XCTAssertFalse(model.isSimulating)
    }

    /// A change by hand stops the run without a word of Undo; a thickness that builds the same periods leaves it alone when undone.
    @MainActor func testOnlyWhatAnUndoEndedIsSaid() async {
        let room = Room(), model = room.model
        model.setThickness(nm: 10)
        room.act { model.steps.perform(.changeThickness, in: room.undo) { $0.setThickness(nm: 10.1) } }
        model.setThermal(HRTEMThermal(sigmas: [14: 0.1], configurations: 1))
        let first = Task.immediate { await room.simulate() }
        room.undo.undo()
        XCTAssertEqual(model.thicknessNM, 10)
        XCTAssertFalse(room.followUndo(), "10 and 10.1 nm are the same periods")
        model.setThickness(nm: 0.5)
        XCTAssertFalse(room.followUndo(), "stopped by hand")
        await first.value
    }

    /// The run before is on screen as soon as the one an undo ended is over. Red under: the kept run asked for only at the undo, while the
    /// other was still going.
    @MainActor func testTheRunBeforeIsShownWhenTheOneUndoneHasEnded() async throws {
        let room = Room(), model = room.model
        model.setThermal(HRTEMThermal(sigmas: [14: 0.1], configurations: 2))
        await room.simulate()
        let first = try XCTUnwrap(model.exitWaves)
        room.setVibrations(0.2, configurations: 4)
        var landings = 0
        await model.simulate(crystal: room.crystal, zoneAxis: Self.axis, landed: {
            landings += 1
            guard landings == 2 else { return }
            room.undo.undo()
            XCTAssertTrue(room.followUndo())
            XCTAssertFalse(room.takeKept(), "the run is still winding down")
        })
        XCTAssertEqual(landings, 3, "two configurations, then the run before")
        XCTAssertEqual(model.exitWaves, first)
        room.undo.redo()
        XCTAssertTrue(room.takeKept())
        XCTAssertEqual(model.exitWaves?.configurations.count, 2, "for Continue")
        XCTAssertTrue(model.canContinue(crystal: room.crystal, zoneAxis: Self.axis))
    }

    /// Frozen phonons undone while a configuration is being finished: the static lattice stays. Red under: the vibrations not read again after
    /// the convergence, which takes as long as the static lattice's own run.
    @MainActor func testNoConfigurationLandsOverTheStaticLattice() async throws {
        for configurations in [2, 4, 8] {
            let room = Room(), model = room.model
            room.setVibrations(0.1, configurations: configurations)
            var isUndone = false
            // The zone axis is read last just before a configuration lands: there the undo comes.
            var reads = 0
            await model.simulate(crystal: room.crystal, zoneAxis: Self.axis, current: {
                reads += 1
                if reads == 2, !isUndone {
                    isUndone = true
                    room.undo.undo()
                    _ = room.followUndo()
                }
                return (room.crystal, Self.axis)
            })
            XCTAssertTrue(isUndone, "setup")
            XCTAssertNil(model.thermal)
            XCTAssertNil(model.exitWaves?.thermal, "\(configurations) configurations")
        }
    }

    /// More configurations can store fewer planes, and that run starts over (#1235): the finished one is kept and comes back with its number.
    @MainActor func testTheRunOfFewerConfigurationsComesBack() async throws {
        let room = Room(), model = room.model
        model.setThickness(nm: 5)
        model.setThermal(HRTEMThermal(sigmas: [14: 0.1], configurations: 2))
        await room.simulate()
        let first = try XCTUnwrap(model.exitWaves)
        room.act {
            room.lens.steps.perform(.changeConfigurations, in: room.undo) {
                $0.model.setThermal(HRTEMThermal(sigmas: [14: 0.1], configurations: 100))
            }
        }
        XCTAssertFalse(model.canContinue(crystal: room.crystal, zoneAxis: Self.axis), "setup: other planes")
        await model.simulate(crystal: room.crystal, zoneAxis: Self.axis, landed: { model.stop() })
        let more = try XCTUnwrap(model.exitWaves)
        XCTAssertEqual(more.configurations.count, 1)
        room.undo.undo()
        XCTAssertTrue(room.takeKept())
        XCTAssertEqual(model.exitWaves, first)
        XCTAssertFalse(room.takeKept(), "shown already")
        room.undo.redo()
        XCTAssertTrue(room.takeKept())
        XCTAssertEqual(model.exitWaves, more)
    }

    /// Why a run of settings since undone was refused is not said beside the finished run of those before.
    @MainActor func testAFailureGoesWithItsSettings() async throws {
        let room = Room(), model = room.model
        room.setVibrations(0.1, configurations: 1)
        await room.simulate()
        let first = try XCTUnwrap(model.exitWaves)
        room.setVibrations(0.2, configurations: 1)
        let other = CBEDModel(), id = ObjectIdentifier(other)
        XCTAssertTrue(SimulationGate.shared.acquire(id))
        await room.simulate()
        SimulationGate.shared.release(id)
        XCTAssertNotNil(model.computeFailure, "setup: refused")
        XCTAssertFalse(room.followUndo())
        XCTAssertNotNil(model.computeFailure, "its own settings")
        room.undo.undo()
        XCTAssertFalse(room.followUndo())
        XCTAssertNil(model.computeFailure)
        XCTAssertEqual(model.exitWaves, first)
    }

    /// A closed document gives the memory of the run before back, whoever still holds its model.
    @MainActor func testAClosedModelKeepsNoRun() async throws {
        let room = Room(), model = room.model
        room.setVibrations(0.1, configurations: 1)
        await room.simulate()
        room.setVibrations(0.2, configurations: 1)
        await room.simulate()
        room.undo.undo()
        model.close()
        XCTAssertFalse(room.takeKept())

        // Closed while the static lattice, which would put the run beside it, is on its way.
        let other = Room(), held = other.model
        other.setVibrations(0.1, configurations: 1)
        await other.simulate()
        other.turnPhonons(on: false)
        let landing = Task.immediate { await held.updateExitWaves(crystal: other.crystal, zoneAxis: Self.axis) }
        XCTAssertTrue(held.isComputing, "setup")
        held.close()
        await landing.value
        other.undo.undo()
        other.setVibrations(0.1, configurations: 1)
        XCTAssertFalse(other.takeKept())
    }

    /// More configurations that start over, undone while the first of them runs: that run is not the one of the number before.
    /// Red under: it went on, for its result to be put aside.
    @MainActor func testARunOfOtherPlanesIsEnded() async throws {
        let room = Room(), model = room.model
        model.setThickness(nm: 5)
        model.setThermal(HRTEMThermal(sigmas: [14: 0.1], configurations: 2))
        await room.simulate()
        let first = try XCTUnwrap(model.exitWaves)
        room.setVibrations(0.1, configurations: 100)
        let run = Task.immediate { await room.simulate() }
        XCTAssertFalse(room.followUndo(), "its own number")
        room.undo.undo()
        XCTAssertTrue(room.followUndo())
        await run.value
        XCTAssertEqual(model.exitWaves, first)
    }

    /// The number of configurations undone during the run: it ends at the number asked for now.
    @MainActor func testARunEndsAtTheNumberAskedForNow() async throws {
        let room = Room(), model = room.model
        model.setThermal(HRTEMThermal(sigmas: [14: 0.1], configurations: 2))
        room.act {
            room.lens.steps.perform(.changeConfigurations, in: room.undo) {
                $0.model.setThermal(HRTEMThermal(sigmas: [14: 0.1], configurations: 6))
            }
        }
        var landings = 0
        await model.simulate(crystal: room.crystal, zoneAxis: Self.axis, landed: {
            landings += 1
            guard landings == 1 else { return }
            XCTAssertEqual(model.thermalProgress?.configurations, 6, "setup")
            room.undo.undo()
            XCTAssertEqual(model.thermalProgress?.configurations, 2)
        })
        XCTAssertEqual(model.thermal?.configurations, 2, "setup")
        let waves = try XCTUnwrap(model.exitWaves)
        XCTAssertEqual(waves.configurations.count, 2)
        XCTAssertTrue(HRTEMImage.lattice(waves).contains("frozen phonons, 2 configurations"), HRTEMImage.lattice(waves))
        XCTAssertEqual(landings, 3, "drawn again with its number")
        room.undo.redo()
        XCTAssertTrue(model.canContinue(crystal: room.crystal, zoneAxis: Self.axis), "the other four can be added")
    }

    // MARK: CBED

    private static func smallCBED() -> CBEDSettings {
        var settings = CBEDSettings()
        settings.semiangleMrad = 2
        settings.largestThicknessNM = 2
        settings.angularStepMrad = 2
        settings.edgeMrad = 20
        return settings
    }

    @MainActor func testThePatternsBeforeComeBackWithTheirSettings() async throws {
        let room = Room(), model = room.cbed
        let built = try SimulationSpecimen.build(CrystalPresets.silicon, zoneAxis: Self.axis, thicknessNM: 2).get()
        func key() -> CBEDModel.RunKey {
            model.key(source: "Si", zoneAxis: Self.axis, maximumStrain: 0.001, volts: 200_000, semiangleMrad: model.settings.semiangleMrad ?? 2)
        }
        model.changeSettings { $0 = Self.smallCBED() }
        await model.update(key(), built: built, specimen: "Si [1 1 0]")
        let first = try XCTUnwrap(model.pattern, model.failure ?? "")
        room.act { model.steps.perform(.changeSemiangle, in: room.undo) { $0.changeSettings { $0.semiangleMrad = 3 } } }
        await model.update(key(), built: built, specimen: "Si [1 1 0]")
        let second = try XCTUnwrap(model.pattern)
        XCTAssertNotEqual(first, second)

        room.undo.undo()
        XCTAssertTrue(model.takeKept(key()))
        XCTAssertEqual(model.pattern, first)
        XCTAssertTrue(model.isCurrent(key()))
        room.undo.redo()
        XCTAssertTrue(model.takeKept(key()))
        XCTAssertEqual(model.pattern, second)
    }

    /// A run refused for its settings leaves the patterns those of the settings before, which an undo has again without the refusal.
    @MainActor func testARefusedRunLeavesThePatternsTheirSettings() async throws {
        let room = Room(), model = room.cbed
        let built = try SimulationSpecimen.build(CrystalPresets.silicon, zoneAxis: Self.axis, thicknessNM: 2).get()
        func key() -> CBEDModel.RunKey {
            model.key(source: "Si", zoneAxis: Self.axis, maximumStrain: 0.001, volts: 200_000, semiangleMrad: model.settings.semiangleMrad ?? 2)
        }
        model.changeSettings { $0 = Self.smallCBED() }
        await model.update(key(), built: built, specimen: "Si [1 1 0]")
        XCTAssertTrue(model.isCurrent(key()), model.failure ?? "")
        room.act { model.steps.perform(.changeSemiangle, in: room.undo) { $0.changeSettings { $0.semiangleMrad = 19 } } }
        // The first ring the edge must hold is out of its reach now.
        await model.update(key(), built: built, specimen: "Si [1 1 0]", shortestG: 0.5)
        XCTAssertNotNil(model.failure, "setup: refused")
        XCTAssertFalse(model.isCurrent(key()))
        room.undo.undo()
        XCTAssertTrue(model.isCurrent(key()))
        XCTAssertNil(model.failure)

        // Undone before the refusal: it is of settings that are gone.
        room.undo.redo()
        let run = Task.immediate { await model.update(key(), built: built, specimen: "Si [1 1 0]", shortestG: 0.5) }
        XCTAssertTrue(model.isComputing, "setup")
        room.undo.undo()
        await run.value
        XCTAssertNotNil(model.failure, "setup: refused")
        XCTAssertFalse(model.takeKept(key()))
        XCTAssertNil(model.failure)
    }

    /// Two undos while a run goes. Red under: the patterns gone back to waited for the run to land, and it took their place.
    @MainActor func testTwoUndosDuringARunHaveTheFirstPatterns() async throws {
        let room = Room(), model = room.cbed
        let built = try SimulationSpecimen.build(CrystalPresets.silicon, zoneAxis: Self.axis, thicknessNM: 2).get()
        func key() -> CBEDModel.RunKey {
            model.key(source: "Si", zoneAxis: Self.axis, maximumStrain: 0.001, volts: 200_000, semiangleMrad: model.settings.semiangleMrad ?? 2)
        }
        func origin(_ degrees: Double) -> CBEDModel.Origin {
            CBEDModel.Origin(crystal: room.crystal, zoneAxis: Self.axis, beamKV: 200, inPlaneDegrees: degrees, tiltMrad: .zero)
        }
        func set(_ semiangle: Double) {
            room.act { model.steps.perform(.changeSemiangle, in: room.undo) { $0.changeSettings { $0.semiangleMrad = semiangle } } }
        }
        model.changeSettings { $0 = Self.smallCBED() }
        await model.update(key(), built: built, specimen: "Si [1 1 0]", origin: origin(1))
        let first = try XCTUnwrap(model.pattern, model.failure ?? "")
        set(3)
        await model.update(key(), built: built, specimen: "Si [1 1 0]", origin: origin(2))
        XCTAssertEqual(model.origin?.inPlaneDegrees, 2)
        set(4)
        let run = Task.immediate { await model.update(key(), built: built, specimen: "Si [1 1 0]", origin: origin(3)) }
        XCTAssertTrue(model.isComputing, "setup")
        room.undo.undo()
        XCTAssertFalse(model.takeKept(key()), "shown already")
        room.undo.undo()
        XCTAssertTrue(model.takeKept(key()))
        XCTAssertEqual(model.pattern, first)
        await run.value
        model.takeKept(key())
        XCTAssertEqual(model.pattern, first)
        XCTAssertEqual(model.origin?.inPlaneDegrees, 1, "the overlay of its own run")
    }

    // MARK: STEM

    private struct RunTwice: Error {}

    private static func scan(_ settings: STEMSettings) throws -> STEMScan {
        let built = try SimulationSpecimen.build(CrystalPresets.silicon, zoneAxis: axis, thicknessNM: 0.5, lateralSize: HRTEMThermal.lateralSize).get()
        return try STEMImage.prepare(built, settings: settings, csMM: 0, volts: 200_000, thermal: nil, specimen: "Si [1 1 0]", reference: true)
    }

    @MainActor func testTheScanBeforeComesBackWithItsSettings() async throws {
        let room = Room(), model = room.stem
        func key() -> STEMModel.RunKey {
            model.key(source: "Si", zoneAxis: Self.axis, thicknessNM: 0.5, maximumStrain: 0.001, volts: 200_000, csMM: 0, thermal: nil)
        }
        func run() async throws {
            let scan = try Self.scan(model.settings)
            await model.simulate(key(), slice: .zero, isWanted: { true }, prepare: { scan })
        }
        model.changeSettings {
            $0.semiangleMrad = 20
            $0.scanStepAngstrom = 2
            $0.collectMrad = 60
            $0.defocusNM = 0
        }
        try await run()
        XCTAssertEqual(model.scan?.isComplete, true, model.failure ?? "")
        let first = try XCTUnwrap(model.scan).radialProfile().intensities
        room.act { model.steps.perform(.changeSemiangle, in: room.undo) { $0.changeSettings { $0.semiangleMrad = 10 } } }
        try await run()
        let second = try XCTUnwrap(model.scan).radialProfile().intensities
        XCTAssertNotEqual(first, second)

        room.undo.undo()
        XCTAssertTrue(model.takeKept(key()))
        XCTAssertEqual(model.scan?.radialProfile().intensities, first)
        room.undo.redo()
        // Simulate finds the run by itself: nothing is prepared.
        await model.simulate(key(), slice: .zero, isWanted: { true }, prepare: { throw RunTwice() })
        XCTAssertNil(model.failure)
        XCTAssertEqual(model.scan?.radialProfile().intensities, second)

        // Another run is shown than the one drawn: a band that gives no image must not leave the other's.
        XCTAssertFalse(model.isDrawn)
        model.markDrawn()
        XCTAssertTrue(model.isDrawn)
        room.undo.undo()
        XCTAssertTrue(model.takeKept(key()))
        XCTAssertFalse(model.isDrawn)

        // A run that fails after its settings are gone says nothing about these.
        room.act { model.steps.perform(.changeSemiangle, in: room.undo) { $0.changeSettings { $0.semiangleMrad = 12 } } }
        let failing = Task.immediate { await model.simulate(key(), slice: .zero, isWanted: { true }, prepare: { throw RunTwice() }) }
        XCTAssertTrue(model.isRunning, "setup")
        room.undo.undo()
        await failing.value
        XCTAssertNotNil(model.failure, "setup")
        XCTAssertTrue(model.hasKept)
        model.takeKept(key())
        XCTAssertNil(model.failure)
    }
}
