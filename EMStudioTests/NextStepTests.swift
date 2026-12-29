//
//  NextStepTests.swift
//  The line above the picture (#1347): the verb to press and what it does, or why it cannot run, in the button's own words; then the
//  result and the step after. Each file keeps its own Diffraction part.
//  Red before: no line; what a verb does and why it is off were the button's hover help.
//

import Foundation
import ShellLayout
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class NextStepTests: XCTestCase {
    /// Mutation: a blocked verb announced as the next thing to press.
    func testTheLineOfAVerb() {
        XCTAssertEqual(NextStep.line(verb: "Index", isEnabled: true, help: "Find the spots"),
                       NextStep(kind: .todo, text: "Next: Index. Find the spots"))
        XCTAssertEqual(NextStep.line(verb: "Index", isEnabled: true, help: ""), NextStep(kind: .todo, text: "Next: Index"))
        XCTAssertEqual(NextStep.line(verb: "Index", isEnabled: false, help: "Add a phase first."),
                       NextStep(kind: .blocked, text: "Add a phase first."))
        XCTAssertEqual(NextStep.Destination.diffraction(.thickness).title, "Thickness")
        XCTAssertEqual(NextStep.Destination.room(.indexing).title, "Indexing")
    }

    /// An answer Index doubts does not send the person on (#1375). Red before: "poor" had the tick's symbol and a button to Thickness.
    func testADoubtfulIndexIsNotAGoAhead() {
        XCTAssertFalse(NextStep.isDoubtful(.found))
        XCTAssertFalse(NextStep.isDoubtful(.tied(count: 2)))
        XCTAssertTrue(NextStep.isDoubtful(.poor))
        XCTAssertTrue(NextStep.isDoubtful(.possible), "only more room gives it (#1393)")
        XCTAssertTrue(NextStep.isDoubtful(.unsure(count: 2)))
        XCTAssertTrue(NextStep.isDoubtful(.oneRow))
        XCTAssertTrue(NextStep.isDoubtful(.notFound("too few spots")))
    }

    /// Indexing with no phase: the line says why, as the button's help does; nothing open: no line. Mutation: a line of its own words.
    @MainActor func testABlockedVerbSaysWhyOnScreen() throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        state.selectWorkspace(.indexing)
        XCTAssertNil(state.nextStep, "nothing open")
        var demo = try DemoDocuments.ebsd()
        demo.dataset.map = nil
        state.ebsd.bind(demo)
        let verb = try XCTUnwrap(RoomPrimaryAction.current(state))
        XCTAssertFalse(verb.isEnabled)
        XCTAssertEqual(state.nextStep, NextStep(kind: .blocked, text: verb.help))
    }

    /// The demo pattern: Calibrate is the next thing until the ring gave the scale, then the scale is said and Index is one press away.
    /// Mutation: the line staying on Calibrate; the button going nowhere.
    @MainActor func testAPatternFromCalibrateToIndex() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.openDemo(.diffraction)?.value
        state.navigation.workspaceArea = .diffraction
        let item = try XCTUnwrap(state.openItems.selected)
        item.diffraction.bind(try XCTUnwrap(item.session.image))   // the room's view binds it on screen
        state.selectDiffractionPart(.calibrate)
        if state.diffractionStanding(.calibrate)?.isDone == false {
            XCTAssertEqual(state.nextStep?.kind, .todo)
            XCTAssertEqual(state.nextStep?.text.hasPrefix("Next: Calibrate. "), true)
        }
        RoomPrimaryAction.runActive(state)
        try await waitUntil("Calibrate to set the scale", seconds: 60) {
            item.diffraction.ringCalibrationExists && !item.diffraction.isFitting
        }
        let done = try XCTUnwrap(state.nextStep)
        XCTAssertEqual(done.kind, .done)
        XCTAssertTrue(done.text.hasPrefix("Calibrate: "), done.text)
        XCTAssertEqual(done.next, .diffraction(.index))
        state.go(to: .diffraction(.index))
        XCTAssertEqual(state.diffractionPart, .index)
        XCTAssertEqual(state.nextStep?.kind == .done, false, "nothing is indexed yet")
    }

    /// Index found nothing: the line says so, with no tick and no step after. A crystal refused since then: the line says why the verb is
    /// off. Red before: "not found" stayed on the line while the CIF's refusal was only the button's hover help.
    @MainActor func testAnIndexWithoutAnAnswerSaysWhatIsWrongNow() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.openDemo(.diffraction)?.value
        state.navigation.workspaceArea = .diffraction
        let item = try XCTUnwrap(state.openItems.selected), image = try XCTUnwrap(item.session.image)
        let analysis = item.diffraction
        analysis.bind(image)   // the room's view binds it on screen
        state.selectDiffractionPart(.index)
        analysis.setCrystal(.preset(try XCTUnwrap(StandardCrystals.named("Al"))))
        XCTAssertNil(analysis.indexBlocker(image: image))
        // One spot marked is too few to index.
        let centre = try XCTUnwrap(analysis.centre)
        analysis.addSpot(image: image, row: centre.row + 30, column: centre.column + 30)
        XCTAssertNotNil(analysis.spots.first?.row)
        await analysis.index(image: image)?.value
        guard case .notFound? = analysis.indexOutcome?.verdict else {
            return XCTFail("\(String(describing: analysis.indexOutcome?.verdict))")
        }
        let step = try XCTUnwrap(state.nextStep)
        XCTAssertEqual(step.kind, .blocked)
        XCTAssertNil(step.next)
        XCTAssertTrue(step.text.hasPrefix("Index: "), step.text)

        analysis.crystalRefused("The CIF names no atoms.")
        XCTAssertEqual(state.nextStep, NextStep(kind: .blocked, text: "The CIF names no atoms."))
    }

    /// Imaging: Measure has no verb and no line; Particles names its verb, and once counted says the count and the sizes (#1348) with no
    /// next step.
    /// Mutation: a line in Measure; FFT offered after Particles as if it followed.
    @MainActor func testImagingSaysTheVerbThenTheCount() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.openDemo(.lattice)?.value
        try await waitUntil("the image to open", seconds: 30) { state.openItems.selected?.presentation.canvas != nil }
        state.selectWorkspace(.image)
        let item = try XCTUnwrap(state.openItems.selected)
        state.selectImagingStep(.measure)
        XCTAssertNil(state.nextStep)
        state.selectImagingStep(.particles)
        let verb = try XCTUnwrap(RoomPrimaryAction.current(state))
        XCTAssertEqual(state.nextStep, NextStep.line(verb: try XCTUnwrap(verb.title), isEnabled: verb.isEnabled, help: verb.help))
        RoomPrimaryAction.runActive(state)
        try await waitUntil("the objects to be counted", seconds: 60) { item.particles.report != nil && !item.particles.isComputing }
        let report = try XCTUnwrap(item.particles.report), image = try XCTUnwrap(item.session.image)
        let done = try XCTUnwrap(state.nextStep)
        XCTAssertEqual(done.kind, .done)
        XCTAssertEqual(done.text, ResultHeader.particles(report.summary, scale: ParticleCompute.scale(of: image)))
        XCTAssertTrue(done.text.hasPrefix("\(report.summary.counted) counted"), done.text)
        XCTAssertEqual(done.subject, "Whole image")
        XCTAssertNil(done.next)

        // None counted is no result: the line says why, once, and the table does not say it again. Red before: a tick beside "0 counted".
        item.particles.setSettings { $0.minimumArea = image.width * image.height + 1 }
        RoomPrimaryAction.runActive(state)
        try await waitUntil("the objects to be counted again", seconds: 60) { item.particles.isCurrent && !item.particles.isComputing }
        let none = try XCTUnwrap(item.particles.report)
        XCTAssertEqual(none.summary.counted, 0)
        let line = try XCTUnwrap(state.nextStep)
        XCTAssertEqual(line.kind, .blocked, line.text)
        XCTAssertEqual(line.text, ParticleFormat.sizes(none.summary, scale: ParticleCompute.scale(of: image)))
        XCTAssertFalse(line.warnings.contains(line.text), "said once")
        XCTAssertTrue(state.lineSaysParticleSizes)
    }

    /// A file keeps its own part, and a file never seen opens on its own first one. Mutation: one part for the whole window.
    @MainActor func testEachFileKeepsItsPart() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.openDemo(.diffraction)?.value
        state.navigation.workspaceArea = .diffraction
        let first = try XCTUnwrap(state.openItems.selected)
        state.selectDiffractionPart(.powder)
        XCTAssertEqual(state.navigation.diffractionParts[first.id], .powder)
        await state.openDemo(.lattice)?.value
        try await waitUntil("the second file to open", seconds: 30) {
            state.openItems.selected?.id != first.id && state.openItems.selected?.session.image != nil
        }
        state.navigation.workspaceArea = .diffraction
        state.settleDiffractionPart(restored: .powder)
        let facts = try XCTUnwrap(state.diffractionPartFacts)
        XCTAssertEqual(state.diffractionPart, DiffractionPart.opening(facts), "the last file's part is not this one's")
    }
}
