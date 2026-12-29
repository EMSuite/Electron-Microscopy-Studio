//
//  ParticlesJourney.swift
//  The Particles section on the demo lattice: Show Objects with the defaults counts the five planted discs; the pointer over a disc names
//  the object in the status line, and the Objects tab under the image lists the discs. ⌘Z and ⇧⌘Z step over a region drawn on the image and
//  over the choice of dark objects, and the five discs are there again without a second run.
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

    @MainActor func testUndoTakesARegionAndAChoiceBackAndTheDiscsReturn() throws {
        let stale = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'The settings changed' OR value BEGINSWITH 'The settings changed'")).firstMatch
        try step("launch with the demo image and show the objects") {
            launch(["--demo-fixture"])
            XCTAssertTrue(app.staticTexts["Demo lattice"].firstMatch.waitForExistence(timeout: 30))
            waitFor("imaging.step.particles", timeout: 30).click()
            showInspector(waitingFor: "particles.polarity")
            waitFor("workspace.primaryAction").click()
            showBottomArea()
            waitValue("particles.counts", timeout: 60) { $0 == "5" }
        }
        try step("draw a region on the image") {
            waitFor("particles.drawRegion").click()
            let pane = waitFor("image.view")
            pane.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.4))
                .press(forDuration: 0.2, thenDragTo: pane.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.6)))
            waitValue("particles.region") { $0.hasPrefix("x ") }
        }
        try step("choose dark objects") {
            let objects = waitFor("particles.polarity")
            (objects.radioButtons["Dark"].exists ? objects.radioButtons["Dark"] : objects.buttons["Dark"]).click()
            editMenuOffers("Undo Choose Dark Objects")
            XCTAssertTrue(stale.waitForExistence(timeout: 10), "nothing says that the settings changed")
        }
        try step("⌘Z twice: the choice, then the whole drag; the five discs are there again") {
            app.typeKey("z", modifierFlags: .command)
            editMenuOffers("Undo Draw Region")
            app.typeKey("z", modifierFlags: .command)
            waitValue("particles.region") { $0 == "Whole image" }
            XCTAssertTrue(stale.waitForNonExistence(timeout: 10), "the discs are those of these settings")
            waitValue("particles.counts") { $0 == "5" }
        }
        try step("⇧⌘Z brings the region back") {
            app.typeKey("z", modifierFlags: [.command, .shift])
            waitValue("particles.region") { $0.hasPrefix("x ") }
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
