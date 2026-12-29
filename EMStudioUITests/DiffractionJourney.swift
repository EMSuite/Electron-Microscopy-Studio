//
//  DiffractionJourney.swift
//  The Diffraction room on the planted Au pattern (`DemoDocuments.diffractionPattern`: centre (256, 256), Δq 0.0125 Å⁻¹/px, {111} at R 33.98,
//  {200} at 39.24, {220} as six spots at R 55.48): calibrate on the {111} ring, fit the {200} ring, click a {220} spot, undo and redo both, export the readout, and
//  find the rows in the Results tray. Ends on the {220} d-spacing (planted 1.4419 Å) read from the spot's row.
//  The annulus is dragged on the pane, from points computed from the pane's frame (the image fills it), never absolute. On the way (control
//  placement §5–§7): the Display section's colormap and log switch, R · q · d in the status line, the wheel's zoom badge and the double-click
//  fit, then View > Zoom In and Zoom to Fit from the menu bar (the fit's Stop is the infobar's; the unit tests pin that the header has none).
//  The second journey tilts the shipped silicon simulation: a drag, ten ⌥ arrow keys, and what one ⌘Z leaves. Only the real app shows
//  it: there the undo manager makes its groups from real events, which the unit tests' host never does.
//  The third opens the crystal's Style menu on the same simulation: only the open menu shows whether Polyhedra is dimmed.
//

import XCTest

nonisolated final class DiffractionJourney: Journey {
    private static let side = 512.0

    /// The half-side (px) the pane shows about the centre: it opens on the pattern's own extent, so a pixel offset maps to the box by it.
    @MainActor private func halfSide() -> Double {
        let value = waitValue("diffraction.view", timeout: 30) { (Journey.number($0) ?? 0) > 0 }
        return Journey.number(value) ?? Self.side / 2
    }

    /// A point of the pattern at (dx, dy) pixels from the centre, as a normalised offset on the pane (the pane is the image's box, and the
    /// view is centred on the pattern's centre and shows ±`halfSide` pixels of the image's ±256).
    @MainActor private func at(_ dx: Double, _ dy: Double = 0) -> XCUICoordinate {
        let k = (Self.side / 2) / halfSide()      // box points per image point, over the image box
        return waitFor("diffraction.pane").coordinate(withNormalizedOffset: CGVector(dx: 0.5 + dx * k / Self.side, dy: 0.5 + dy * k / Self.side))
    }

    /// The d (Å) a readout row shows, read from its accessibility value (a number in the reader's locale: `Journey.number`).
    @MainActor private func d(of tag: String) -> Double {
        let value = waitValue("diffraction.row.\(tag).d", timeout: 60) { !$0.isEmpty }
        return Journey.number(value) ?? .nan
    }

    @MainActor func testCalibrateOnTheGoldRingThenIndexTheNextRingAndASpot() throws {
        try step("launch with the demo pattern") {
            launch(["--demo-diffraction-fixture", "--export-dir", "macTEM-ui-export"])
            waitFor("diffraction.pane", timeout: 60)
            // The file brings a scale, so the room opens on Index (`DiffractionPart.opening`).
            waitFor("diffraction.part.calibrate", timeout: 20).click()
            showInspector(waitingFor: "diffraction.calibrate")
        }
        try step("the pane opens on the pattern, not on the whole frame") {
            let half = halfSide()
            XCTAssertLessThan(half, 128, "the rings reach 70 px; the view must not show the whole 512 px frame: ±\(half)")
            XCTAssertGreaterThan(half, 70, "and must include them")
        }
        try step("the file's axis is the scale until a ring sets one") {
            let scale = waitValue("diffraction.scale") { !$0.isEmpty }
            XCTAssertEqual(Journey.number(scale) ?? .nan, 0.0125 * 1.01, accuracy: 1e-5, "scale: \(scale)")
        }
        try step("Display: the colormap and the log switch") {
            showInspector(waitingFor: "diffraction.colormap")
            waitValue("diffraction.colormap") { $0.localizedCaseInsensitiveContains("gray") }
            element("diffraction.colormap").click()
            app.menuItems["Viridis"].firstMatch.click()
            waitValue("diffraction.colormap") { $0.localizedCaseInsensitiveContains("viridis") }
            // A switch's value is a number (1 on), as StackJourney reads it.
            let log = waitFor("diffraction.log")
            // Below the histogram the switch can sit at the window's bottom edge, where a click lands outside it: scroll the inspector
            // until the switch is well inside the window (whichever way the wheel's sign runs).
            let window = app.windows.firstMatch.frame
            for dy in [-120.0, -120, -120, 120, 120, 120, 120, 120, 120] where log.frame.maxY > window.maxY - 40 {
                waitFor("diffraction.colormap").scroll(byDeltaX: 0, deltaY: dy)
            }
            XCTAssertLessThan(log.frame.maxY, window.maxY - 40, "the log switch is not inside the window: \(log.frame) in \(window)")
            XCTAssertEqual(log.value as? Int, 1, "the pattern opens in log")
            log.click()
            let off = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in log.value as? Int == 0 }, object: nil)
            XCTAssertEqual(XCTWaiter().wait(for: [off], timeout: 10), .completed, "the log switch never turned off")
            log.click()
            let on = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in log.value as? Int == 1 }, object: nil)
            XCTAssertEqual(XCTWaiter().wait(for: [on], timeout: 10), .completed, "the log switch never turned back on")
        }
        try step("hovering the pattern puts R, q and d in the status line") {
            at(45).hover()
            waitStatus(containing: ["R ", "q ", "d "])
        }
        try step("the wheel zooms about the centre, a double-click fits again") {
            wheelZoom("diffraction.pane", until: "diffraction.zoomBadge")
            waitFor("diffraction.pane").doubleClick()
            waitGone("diffraction.zoomBadge")
        }
        try step("View > Zoom In zooms the pattern, Zoom to Fit fits it again") {
            try chooseViewCommand("Zoom In")
            waitFor("diffraction.zoomBadge")
            try chooseViewCommand("Zoom to Fit")
            waitGone("diffraction.zoomBadge")
        }
        try step("drag an annulus on the {111} ring and calibrate") {
            at(30).click(forDuration: 0.1, thenDragTo: at(36.5))
            waitFor("diffraction.calibrate").click()
            let scale = waitValue("diffraction.scale", timeout: 120) { (Journey.number($0) ?? 1) < 0.01255 }
            XCTAssertEqual(Journey.number(scale) ?? .nan, 0.0125, accuracy: 0.0125 * 0.01, "fitted scale: \(scale)")
        }
        try step("the Readout is in the bottom area, which a person opens") { showBottomArea() }
        try step("drag an annulus on the {200} ring") {
            at(37.5).click(forDuration: 0.1, thenDragTo: at(41.5))
        }
        try step("fit the {200} ring") {
            waitFor("diffraction.fitRing").click()
            let family = waitValue("diffraction.row.ring2.family", timeout: 120) { !$0.isEmpty }
            XCTAssertEqual(family, "{200}")
            XCTAssertEqual(d(of: "ring2"), 2.0391, accuracy: 4e-3)
        }
        try step("click a spot on the {220} ring") {
            waitFor("diffraction.tool.spot").click()
            let r = 55.48 * 0.5.squareRoot()
            at(r, r).click()
            let family = waitValue("diffraction.row.spot1.family", timeout: 60) { !$0.isEmpty }
            XCTAssertEqual(family, "{220}")
            XCTAssertEqual(d(of: "spot1"), 1.4419, accuracy: 3e-3)
        }
        try step("⌘Z takes the spot and then the {200} ring back, ⇧⌘Z brings both again, and the Edit menu names them") {
            editMenuOffers("Undo Add Spot")
            app.typeKey("z", modifierFlags: .command)
            waitGone("diffraction.row.spot1.family")
            // The ring landed after its click, and is a step all the same.
            editMenuOffers("Undo Fit Ring")
            app.typeKey("z", modifierFlags: .command)
            waitGone("diffraction.row.ring2.family")
            let scale = waitValue("diffraction.scale") { !$0.isEmpty }
            XCTAssertLessThan(Journey.number(scale) ?? 1, 0.01255, "the {111} ring and its scale stay: \(scale)")
            app.typeKey("z", modifierFlags: [.command, .shift])
            XCTAssertEqual(d(of: "ring2"), 2.0391, accuracy: 4e-3)
            app.typeKey("z", modifierFlags: [.command, .shift])
            XCTAssertEqual(d(of: "spot1"), 1.4419, accuracy: 3e-3)
        }
        try step("export the readout") {
            export("Export Readout CSV…")
            let bar = waitFor("status.bar", timeout: 30)
            let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS[c] 'exported' OR value CONTAINS[c] 'exported'"), object: bar)
            XCTAssertEqual(XCTWaiter().wait(for: [done], timeout: 30), .completed, "status bar: \(bar.label)")
        }
        try step("the Results tray lists the calibration, the rings and the spot") {
            showResults()
            let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'results.row.'"))
            XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 30), "the table has no rows")
            XCTAssertGreaterThanOrEqual(rows.count, 4, "calibration, two rings and a spot")
        }
    }

    /// The degrees in the header's "Si · 5.0° from [001] · set by hand": how far the simulated spots stand from the zone axis, 0 on it.
    private nonisolated static func tilt(in line: String) -> Double {
        guard let part = line.components(separatedBy: " · ").first(where: { $0.contains("°") }) else { return 0 }
        return Journey.number(String(part.prefix { $0 != "°" })) ?? .nan
    }

    @MainActor private func tilt(where check: @escaping (Double) -> Bool = { _ in true }) -> Double {
        Self.tilt(in: waitValue("diffraction.simulation.place", timeout: 20) { !$0.isEmpty && check(Self.tilt(in: $0)) })
    }

    @MainActor func testOneUndoTakesTenArrowKeysBackAndLeavesTheDragBeforeThem() throws {
        try step("launch with no file and open the silicon simulation") {
            launch()
            try openDemoData("Silicon Simulation (CIF)")
            bringToFront(room: "diffraction", in: "diffraction", timeout: 10)
            waitFor("diffraction.pane", timeout: 60)
            XCTAssertEqual(tilt(), 0, "the spots open on the zone axis")
        }
        var dragged = 0.0, pressed = 0.0
        try step("drag the simulated spots 100 points along the columns: about 5°") {
            waitFor("diffraction.tool.tilt").click()
            try requireFrontmost()
            let from = waitFor("diffraction.pane").coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.4))
            from.click(forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: 100, dy: 0)))
            dragged = tilt { $0 > 1 }
            XCTAssertEqual(dragged, 5, accuracy: 1)
        }
        try step("ten ⌥→ keys tilt them 1° further") {
            // In one go: `typeKey` waits for the app after each key, 2.5 s on GitHub's Mac, and keys a second or more apart are steps of
            // their own.
            let start = ProcessInfo.processInfo.systemUptime
            XCUIElement.perform(withKeyModifiers: .option) {
                app.typeText(String(repeating: XCUIKeyboardKey.rightArrow.rawValue, count: 10))
            }
            pressed = ProcessInfo.processInfo.systemUptime - start
            XCTAssertEqual(tilt { $0 > dragged + 0.85 }, dragged + 1, accuracy: 0.11)
        }
        try step("one ⌘Z takes all ten back and leaves the drag, the next takes the drag") {
            app.typeKey("z", modifierFlags: .command)
            XCTAssertEqual(tilt { $0 < dragged + 0.85 }, dragged, accuracy: 0.01,
                           "one ⌘Z stands at the end of the drag (the ten keys took \(pressed) s)")
            app.typeKey("z", modifierFlags: .command)
            XCTAssertEqual(tilt { $0 < 1 }, 0, "the second ⌘Z stands on the zone axis")
        }
        try step("two ⇧⌘Z bring both back") {
            app.typeKey("z", modifierFlags: [.command, .shift])
            XCTAssertEqual(tilt { $0 > 1 }, dragged, accuracy: 0.01)
            app.typeKey("z", modifierFlags: [.command, .shift])
            XCTAssertEqual(tilt { $0 > dragged + 0.85 }, dragged + 1, accuracy: 0.11)
        }
    }

    /// The slab of a simulation has no polyhedra (`DiffractionCrystalScenes.noPolyhedra`), so the menu offers the other two styles.
    @MainActor func testTheStyleMenuDimsPolyhedraWhereTheCrystalHasNone() throws {
        try step("launch with no file and open the silicon simulation") {
            launch()
            try openDemoData("Silicon Simulation (CIF)")
            bringToFront(room: "diffraction", in: "diffraction", timeout: 10)
            waitFor("diffraction.pane", timeout: 60)
            _ = tilt()      // the simulated spots are there, so the crystal is drawn
        }
        try step("Crystal View is behind More Settings") {
            showInspector(waitingFor: "diffraction.moreSettings")
            let more = waitFor("diffraction.moreSettings")
            // The window remembers whether they are open.
            if ![more.label, more.title].contains("Fewer Settings") { more.click() }
            let style = element("diffraction.crystal.style")
            let window = app.windows.firstMatch.frame
            for dy in [-120.0, -120, -120, 120, 120, 120, 120, 120, 120] where !style.exists || style.frame.maxY > window.maxY - 40 {
                more.scroll(byDeltaX: 0, deltaY: dy)
            }
            waitFor("diffraction.crystal.style")
            XCTAssertLessThan(style.frame.maxY, window.maxY - 40, "the Style menu is not inside the window: \(style.frame) in \(window)")
        }
        try step("the open menu offers two styles and dims Polyhedra") {
            try requireFrontmost()
            element("diffraction.crystal.style").click()
            let polyhedra = app.menuItems["Polyhedra"].firstMatch
            XCTAssertTrue(polyhedra.waitForExistence(timeout: 10), "no Polyhedra in the Style menu")
            XCTAssertFalse(polyhedra.isEnabled, "Polyhedra can be chosen for a slab, which has none")
            XCTAssertTrue(app.menuItems["Ball and Stick"].firstMatch.isEnabled, "Ball and Stick is dimmed")
            let filling = app.menuItems["Space Filling"].firstMatch
            XCTAssertTrue(filling.isEnabled, "Space Filling is dimmed")
            filling.click()
            waitValue("diffraction.crystal.style") { $0.contains("Space Filling") }
        }
    }
}
