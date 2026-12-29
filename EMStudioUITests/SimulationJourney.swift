//
//  SimulationJourney.swift
//  Undo in the shipped silicon simulation (#1408), with real keys in the real app: a thickness typed in Crystal and undone from another step,
//  and frozen phonons switched off by mistake, whose finished configurations one ⌘Z brings back without a run.
//

import XCTest

nonisolated final class SimulationJourney: Journey {
    @MainActor private func type(_ text: String, into id: String) throws {
        let field = waitFor(id, timeout: 20)
        try requireFrontmost()
        field.click()
        app.typeKey("a", modifierFlags: .command)
        field.typeText(text + "\r")
    }

    @MainActor private func open() throws {
        launch()
        try openDemoData("Silicon Simulation (CIF)")
        bringToFront(room: "diffraction", in: "diffraction", timeout: 10)
        waitFor("diffraction.pane", timeout: 60)
        waitFor("simulation.step.crystal").click()
        showInspector(waitingFor: "simulation.specimen.thickness")
    }

    @MainActor func testAThicknessIsUndoneFromAnotherStep() throws {
        var before = ""
        try step("open the silicon simulation on its crystal") {
            try open()
            before = waitValue("simulation.specimen.thickness") { !$0.isEmpty }
        }
        try step("type a thickness of 3 nm") {
            try type("3", into: "simulation.specimen.thickness")
            waitValue("simulation.specimen.thickness") { Journey.number($0) == 3 }
        }
        try step("in the Diffraction step ⌘Z goes back to Crystal, where the thickness before stands") {
            waitFor("simulation.step.diffraction").click()
            waitGone("simulation.specimen.thickness")
            editMenuOffers("Undo Change Thickness")
            app.typeKey("z", modifierFlags: .command)
            waitValue("simulation.specimen.thickness", timeout: 20) { $0 == before }
        }
        try step("⇧⌘Z has 3 nm again") {
            app.typeKey("z", modifierFlags: [.command, .shift])
            waitValue("simulation.specimen.thickness") { Journey.number($0) == 3 }
        }
    }

    @MainActor func testFrozenPhononsOffAndUndoneShowTheFinishedRun() throws {
        try step("open the silicon simulation, half a nanometre thick") {
            try open()
            try type("0.5", into: "simulation.specimen.thickness")
            waitValue("simulation.specimen.thickness") { Journey.number($0) == 0.5 }
        }
        try step("average two configurations in the HRTEM step") {
            waitFor("simulation.step.hrtem").click()
            showInspector(waitingFor: "simulation.thermal.frozenPhonons")
            waitFor("simulation.thermal.frozenPhonons").click()
            try type("2", into: "simulation.thermal.configurations")
            waitFor("simulation.thermal.simulate").click()
            waitFor("simulation.thermal.convergence", timeout: 120)
        }
        try step("switch frozen phonons off: the static lattice") {
            waitFor("simulation.thermal.frozenPhonons").click()
            waitGone("simulation.thermal.convergence")
            // The static lattice's own run, a few hundredths of a second here, is over before the Edit menu below is read.
            waitValue("simulation.step.hrtem") { $0 == "Follows the settings" }
        }
        try step("one ⌘Z shows the finished run again") {
            editMenuOffers("Undo Turn Off Frozen Phonons")
            app.typeKey("z", modifierFlags: .command)
            waitFor("simulation.thermal.convergence", timeout: 20)
            waitValue("simulation.step.hrtem") { $0 == "Done, Simulated" }
        }
    }
}
