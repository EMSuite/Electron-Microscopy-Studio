//
//  ParticlesJourney.swift
//  The Particles section on the demo lattice: Show Objects with the defaults counts the five planted discs; the pointer over a disc names
//  the object in the status line, and the Objects tab under the image lists the discs.
//

import XCTest

nonisolated final class ParticlesJourney: Journey {
    @MainActor func testShowObjectsCountsThePlantedFiveDiscs() throws {
        try step("launch with the demo image") {
            launch(["--demo-fixture", "--export-dir", "macTEM-particles-demo-export"])
            XCTAssertTrue(app.staticTexts["Demo lattice"].firstMatch.waitForExistence(timeout: 30))
        }
        try step("show objects") {
            waitFor("imaging.step.particles", timeout: 30).click()
            showInspector(waitingFor: "particles.polarity")
            waitFor("workspace.primaryAction").click()
        }
        try step("five objects are counted") {
            showBottomArea()
            let counted = waitValue("particles.counts", timeout: 60) { !$0.isEmpty }
            XCTAssertEqual(counted, "5", "counted objects")
        }
        try step("the pointer over a disc names the object") {
            // The 70-px disc at (330, 380) of the 512-px square image, which is fitted to the pane and centred in it.
            let pane = waitFor("image.view")
            let side = min(pane.frame.width, pane.frame.height)
            let x = (pane.frame.width - side) / 2 + side * 330 / 512, y = (pane.frame.height - side) / 2 + side * 380 / 512
            pane.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y)).hover()
            waitStatus(containing: ["object"])
        }
        try step("the Objects tab lists them under the image") { waitFor("particles.tableView", timeout: 20) }
        try step("Particles CSV in the export list writes into --export-dir") {
            export("Export Particles CSV…")
            waitStatus(containing: ["Exported", "particles.csv"])
        }
    }

    /// On a comma-locale Mac the line above the picture reads "… median length 0,6… nm", with the decimal mark of the pixel readout beside it.
    @MainActor func testTheSizeLineFollowsACommaLocale() throws {
        try step("launch with the demo image in a German locale") {
            launch(["--demo-fixture", "-AppleLocale", "de_DE"])
            XCTAssertTrue(app.staticTexts["Demo lattice"].firstMatch.waitForExistence(timeout: 30))
        }
        try step("show objects") {
            waitFor("imaging.step.particles", timeout: 30).click()
            showInspector(waitingFor: "particles.polarity")
            waitFor("workspace.primaryAction").click()
            showBottomArea()
            _ = waitValue("particles.counts", timeout: 60) { !$0.isEmpty }
        }
        try step("the size line has a comma") {
            let line = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "median length", "median length")).firstMatch
            XCTAssertTrue(line.waitForExistence(timeout: 20), "no size line")
            let text = line.label.isEmpty ? ((line.value as? String) ?? "") : line.label
            XCTAssertTrue(text.contains(","), text)
            XCTAssertFalse(text.contains("."), text)
        }
    }
}
