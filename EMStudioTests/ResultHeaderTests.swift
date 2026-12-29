//
//  ResultHeaderTests.swift
//  The words of a finished step's line (#1348): the numbers the step was run for, what they cover, and every warning on screen.
//  Red before: "The composition is computed and follows every change.", "Every stage is current." and a "1 note" behind a click.
//

import DiffractoCore
import DiffractoOrientation
import Foundation
import ImagoCore
import ShellLayout
import ShellEDXModel
import SpectroEDX
import SpectroEELS
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class ResultHeaderTests: XCTestCase {
    private static let en = Locale(identifier: "en_US")

    private typealias Element = ResultHeader.Element

    /// The largest first, each with its 1σ at two digits, an element without an at% left out. Mutation: the file's order; a missing at% as 0.
    func testACompositionInOneLine() {
        let alloy = [Element(symbol: "O", atomicPercent: 21.74, sigma: 0.31), Element(symbol: "Al", atomicPercent: 48.06, sigma: 9.7),
                     Element(symbol: "Cu", atomicPercent: 30.2), Element(symbol: "C", atomicPercent: nil)]
        XCTAssertEqual(ResultHeader.composition(alloy, locale: Self.en), "Al 48.1 ± 9.7 · Cu 30.2 · O 21.74 ± 0.31 at%")
        let six = [("A", 40.0), ("B", 30), ("C", 15), ("D", 10), ("E", 3), ("F", 2)].map { Element(symbol: $0.0, atomicPercent: $0.1) }
        XCTAssertEqual(ResultHeader.composition(six, locale: Self.en), "A 40.0 · B 30.0 · C 15.0 · D 10.0 at% and 2 more")
        XCTAssertNil(ResultHeader.composition([Element(symbol: "Al", atomicPercent: nil)], locale: Self.en))
        XCTAssertNil(ResultHeader.composition([], locale: Self.en))
    }

    /// An element the EDS fit holds at 0 is named as not detected and never as 0 at%. Mutation: "Fe 0.0 ± 0.4".
    func testAnElementHeldAtZeroIsNotDetected() {
        let fit = [Element(symbol: "Al", atomicPercent: 60, sigma: 1), Element(symbol: "Fe", atomicPercent: 0, sigma: 0.4, isDetected: false),
                   Element(symbol: "Cu", atomicPercent: 40, sigma: 1), Element(symbol: "Ni", atomicPercent: 0, sigma: 0.2, isDetected: false),
                   Element(symbol: "U", atomicPercent: nil, failure: "no line of U lies in the fitted range")]
        XCTAssertEqual(ResultHeader.composition(fit, locale: Self.en), "Al 60.0 ± 1.0 · Cu 40.0 ± 1.0 at%")
        XCTAssertEqual(ResultHeader.eds(refusal: nil, caveat: nil, absorption: .off, elements: fit, warnings: []),
                       ["Fe, Ni not detected", "U: no line of U lies in the fitted range"])
        // The at%'s refusal is often that same reason: said once. Red before: twice.
        XCTAssertEqual(ResultHeader.eds(refusal: "U: no line of U lies in the fitted range", caveat: nil, absorption: .off, elements: fit, warnings: []),
                       ["at% not computed: U: no line of U lies in the fitted range", "Fe, Ni not detected"])
    }

    private static func edge(_ title: String, _ at: Double?, intensity: Double? = 1000, std: Double? = 1, fitOnly: Bool = false,
                             notDetected: Bool = false, unavailable: String? = nil) -> EELSEdgeRow {
        EELSEdgeRow(id: title, title: title, onsetEV: 100, intensity: intensity, arealDensityPerNM2: nil, atomicPercent: at, weightPercent: nil,
                    exponent: nil, unavailable: unavailable, intensityStd: std, atomicUnavailable: nil, exponentAtBound: false, fitOnly: fitOnly,
                    notDetected: notDetected)
    }

    /// An edge fit without a number has no tick and says why; one that found nothing says that. Red before: "Every stage is current." with a tick
    /// on a region whose fit was refused, "The edges are fitted." where no edge had a number.
    func testAnEELSFitWithoutANumberIsNoResult() {
        func line(_ rows: [EELSEdgeRow], refusal: String? = nil) -> NextStep {
            ResultHeader.edges(rows, refusal: refusal, notes: ["n"], of: "Region 1", locale: Self.en)
        }
        let why = "Fe L: signal window holds 1 channels, needs 2."
        XCTAssertEqual(line([], refusal: why),
                       NextStep(kind: .blocked, text: "The edges could not be fitted here. " + why, subject: "Region 1", warnings: ["n"]))
        XCTAssertEqual(line([Self.edge("O K", nil, intensity: nil, std: nil, unavailable: "no counts")]).kind, .blocked)
        let nothing = line([Self.edge("O K", nil, intensity: 2, std: 1), Self.edge("N K", 0, notDetected: true)])
        XCTAssertEqual(nothing.kind, .done); XCTAssertEqual(nothing.text, "No picked edge is detected here.")
        XCTAssertEqual(line([Self.edge("O K", nil)]).text, "The edges are fitted.", "one element has no at%")
        XCTAssertEqual(line([Self.edge("O K", 60), Self.edge("N K", 40)]), .done("O 60.0 · N 40.0 at%", of: "Region 1", warnings: ["n"]))
    }

    /// Two edges of an element are one element, and an edge the fit only models or did not see is none.
    func testAnEELSElementIsNamedOnce() {
        let elements = ResultHeader.elements([Self.edge("Ti L3", 40), Self.edge("Ti K", 40), Self.edge("O K", 60), Self.edge("C K", nil, fitOnly: true),
                                              Self.edge("N K", 0, notDetected: true)])
        XCTAssertEqual(elements.map(\.symbol), ["Ti", "O"])
        XCTAssertEqual(ResultHeader.composition(elements, locale: Self.en), "O 60.0 · Ti 40.0 at%")
    }

    /// Why there is no at% comes first, then the fit's own warnings; a caveat and an absorption that was not applied only beside an at%.
    /// Mutation: the absorption left out, which shifts the at% with nothing said.
    func testTheEDSWarningsAreAllThere() {
        XCTAssertEqual(ResultHeader.eds(refusal: "one element", caveat: "assumes", absorption: .refused("no thickness"), elements: [],
                                        warnings: ["w"]),
                       ["at% not computed: one element", "w"])
        XCTAssertEqual(ResultHeader.eds(refusal: nil, caveat: "assumes the listed elements only", absorption: .refused("no thickness"), elements: [],
                                        warnings: ["w"]),
                       ["at%: assumes the listed elements only", "Absorption is not corrected: no thickness", "w"])
        XCTAssertEqual(ResultHeader.eds(refusal: nil, caveat: nil, absorption: .applied("4 segments"), elements: [], warnings: []), [])
        XCTAssertEqual(ResultHeader.sentence("at% not computed: one element"), "at% not computed: one element")
        XCTAssertEqual(ResultHeader.sentence("the spots are off"), "The spots are off")
    }

    /// A long warning is its first clause, or its first words, until Show All; a short one is whole. Mutation: 400 characters above the picture.
    func testALongWarningIsShort() {
        XCTAssertEqual(ResultHeader.short("the axis is typed (not refined); check it"), "the axis is typed (not refined); check it")
        let long = "a weak line next to Al Kα reads low by about 300 counts (" + String(repeating: "measured on synthetic data, ", count: 8) + ")"
        XCTAssertEqual(ResultHeader.short(long), "a weak line next to Al Kα reads low by about 300 counts…")
        // A list cut short never reads as the whole one. Red before: "unlisted: Cu", with Fe and Ni behind Show All.
        let caveat = "at%: assumes the listed elements only; unlisted: Cu (net 1200), Fe (net 900), Ni (net 400), and their lines take counts from the listed ones"
        XCTAssertEqual(ResultHeader.short(caveat), "at%: assumes the listed elements only…")
        let unbroken = String(repeating: "word ", count: 60)
        XCTAssertEqual(ResultHeader.short(unbroken), String(repeating: "word ", count: 23) + "word…", "no clause to end at: whole words")
        XCTAssertLessThanOrEqual(ResultHeader.short(unbroken + "(late)").count, 121, "a clause that ends late is no short one")
    }

    /// A long region name leaves the numbers their room. Mutation: the name whole in a menu that does not shrink.
    func testALongRegionNameIsCutInTheMenu() {
        XCTAssertEqual(ResultHeader.subjectName("Region 1"), "Region 1")
        XCTAssertEqual(ResultHeader.subjectName(String(repeating: "a", count: 28)).count, 28)
        XCTAssertEqual(ResultHeader.subjectName(String(repeating: "a", count: 40)), String(repeating: "a", count: 27) + "…")
    }

    /// The count with the sizes; with none counted, why. Red before: "0 counted" beside a tick.
    func testParticlesSayTheirSizes() {
        var summary = ParticleSummary()
        summary.total = 15; summary.edge = 15
        let nm = ParticleScale(perPixel: 0.5, unit: "nm")
        XCTAssertEqual(ResultHeader.particles(summary, scale: nm, locale: Self.en),
                       "No object is counted: the edge cuts all 15, so no size is given.")
        summary.edge = 0; summary.counted = 15
        summary.medianLengthPx = 20; summary.meanLengthPx = 24; summary.meanWidthPx = 10
        XCTAssertEqual(ResultHeader.particles(summary, scale: nm, locale: Self.en),
                       "15 counted · " + ParticleFormat.sizes(summary, scale: nm, locale: Self.en))
        XCTAssertTrue(ResultHeader.particles(summary, scale: nm, locale: Self.en).contains("mean length"))
        XCTAssertNil(ParticleFormat.uncalibratedNote(nm))
        XCTAssertNotNil(ParticleFormat.uncalibratedNote(ParticleScale(perPixel: 1, unit: "px")))
    }

    /// What was searched, and the render's note only while no region leaves the labels out. Mutation: the note staying once a region is drawn.
    func testWhatTheParticlesCover() throws {
        func report(region: PixelCrop? = nil, databar: Int = 0) throws -> ParticleReport {
            var settings = ParticleSettings()
            settings.region = region
            return try ParticleCompute.analyse(pixels: ParticleTests.planted(), width: ParticleTests.width, height: ParticleTests.height,
                                               settings: settings, databarRows: databar)
        }
        let region = PixelCrop(row: 8, col: 8, height: 70, width: 82)
        XCTAssertEqual(ResultHeader.covers(try report()), "Whole image")
        XCTAssertEqual(ResultHeader.covers(try report(databar: 12)), "Image without databar")
        XCTAssertEqual(ResultHeader.covers(try report(region: region, databar: 12)), "Region")
        let nm = ParticleScale(perPixel: 0.5, unit: "nm"), render = [TIFFImageReader.Note.render]
        XCTAssertEqual(ResultHeader.particleWarnings(try report(), scale: nm, notes: render).count, 1)
        XCTAssertEqual(ResultHeader.particleWarnings(try report(region: region), scale: nm, notes: render), [])
        let pixels = ParticleScale(perPixel: 1, unit: "px")
        XCTAssertEqual(ResultHeader.particleWarnings(try report(), scale: pixels, notes: []).count, 1, "sizes in pixels")
    }

    /// Phases as shares of the indexed points, said so, never of the whole scan; past the third a count; one phase needs none.
    func testPhaseSharesInPercent() {
        func phase(_ name: String) -> CrystalPhase {
            CrystalPhase(name: name, spaceGroup: 225, pointGroup: "m-3m", lattice: [3.6, 3.6, 3.6, 90, 90, 90])
        }
        let two = [(id: 0, phase: phase("Austenite")), (id: 1, phase: phase("Ferrite"))]
        XCTAssertEqual(ResultHeader.shares(two, counts: [0: 25, 1: 75, PhaseList.notIndexedID: 100], locale: Self.en),
                       "Ferrite 75.0 %, Austenite 25.0 % of indexed points")
        XCTAssertNil(ResultHeader.shares(two, counts: [1: 75], locale: Self.en))
        let five = ["A", "B", "C", "D", "E"].enumerated().map { (id: $0.offset, phase: phase($0.element)) }
        XCTAssertEqual(ResultHeader.shares(five, counts: [0: 40, 1: 30, 2: 15, 3: 10, 4: 5], locale: Self.en),
                       "A 40.0 %, B 30.0 %, C 15.0 % of indexed points and 2 more phases")
        XCTAssertEqual(ResultHeader.notIndexed([0: 10, PhaseList.notIndexedID: 1]), "1 point not indexed")
        XCTAssertNil(ResultHeader.notIndexed([0: 10]))
    }

    /// Index's verdict as a sentence before what to check. Mutation: "poor" alone, with nothing on why.
    func testIndexSaysWhyItDoubts() {
        func outcome(_ verdict: PatternIndexing.Verdict, scale: Double = 1, offset: Double? = nil) -> PatternIndexing.Outcome {
            PatternIndexing.Outcome(phase: "Al", verdict: verdict, spots: [], explained: 22, indexed: 24,
                                    orientation: CrystalOrientation.identityForTests, alternatives: [], zoneAxis: SIMD3(0, 0, 1),
                                    zoneAxisAngle: 0, scale: scale, misfitPercent: 0.071, centreOffset: offset)
        }
        XCTAssertEqual(ResultHeader.index(outcome(.found), locale: Self.en), [])
        XCTAssertEqual(ResultHeader.indexFit(outcome(.found), locale: Self.en), "22 of 24 spots explained · misfit 0.07 %")
        XCTAssertEqual(ResultHeader.index(outcome(.tied(count: 2)), locale: Self.en), ["tied: 2 orientations explain the pattern equally"])
        XCTAssertEqual(ResultHeader.index(outcome(.scaleAtLimit, scale: 1.03), locale: Self.en),
                       ["scale at its limit (+3.0 %): check the calibration"])
        XCTAssertEqual(ResultHeader.index(outcome(.poor, offset: 1.24), locale: Self.en).count, 2)
        XCTAssertEqual(ResultHeader.index(outcome(.notFound("No pair matches.")), locale: Self.en), ["No pair matches."])
    }

    /// An answer only a looser match gives says so in the line above the picture, and in a word on the pattern (#1393). A stretch is in
    /// `DiffractionIndexTests`, on a measured one.
    func testIndexSaysWhatItsAnswerNeeds() {
        func outcome(_ verdict: PatternIndexing.Verdict) -> PatternIndexing.Outcome {
            PatternIndexing.Outcome(phase: "MgO", verdict: verdict, spots: [], explained: 15, indexed: 23,
                                    orientation: CrystalOrientation.identityForTests, alternatives: [], zoneAxis: SIMD3(0, 0, 1),
                                    zoneAxisAngle: 0, scale: 1, misfitPercent: 0.5, needsRoom: true)
        }
        XCTAssertEqual(ResultHeader.index(outcome(.possible), locale: Self.en),
                       ["possible: a wrong crystal can fit this well too; confirm it with a second pattern", "the spots fit only loosely"])
        XCTAssertEqual(PatternIndexing.shortHeader(outcome(.possible)), "MgO [001] · possible")
        XCTAssertEqual(ResultHeader.index(outcome(.tied(count: 2)), locale: Self.en),
                       ["tied: 2 orientations explain the pattern equally", "the spots fit only loosely"])
        XCTAssertEqual(ResultHeader.index(outcome(.unsure(count: 2)), locale: Self.en),
                       ["unsure between 2 orientations: a looser match explains more spots with another one than the strict match", "the spots fit only loosely"])
        XCTAssertEqual(ResultHeader.index(outcome(.tied(count: 7)), locale: Self.en).first, "tied: 7 orientations (5 listed) explain the pattern equally",
                       "as many as a person can step through")
        XCTAssertEqual(PatternIndexing.shortHeader(outcome(.unsure(count: 2))), "MgO [001] · unsure: 2 orientations")
    }

    /// A pattern that was left out is said, and nothing when none was.
    func testLeftOutPatternsAreSaid() {
        XCTAssertEqual(ResultHeader.leftOut([]), [])
        XCTAssertEqual(ResultHeader.leftOut([EBSDPosition(row: 3, column: 7)]), ["1 pattern not usable (row 3, column 7)"])
    }

    /// The line drawn: the warnings are text, not hover help, and a region's numbers can be switched. Mutation: `.help(warning)`.
    func testTheWarningsAreDrawnInWords() throws {
        let line = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("EMStudio/UI/NextStepLine.swift"), encoding: .utf8)
        XCTAssertTrue(line.contains("Text(ResultHeader.sentence(warning))"))
        XCTAssertFalse(line.contains(".help("))
        XCTAssertTrue(line.contains(".popover(isPresented: $showsAll, arrowEdge: .bottom) { all }"), "all of them open beside the line, over the picture")
        XCTAssertTrue(line.contains("appState.selectNextStepSubject($0)"))
    }

    /// EDS: a region's line has no numbers until its own fit lands, and the whole map's come back with the menu. Mutation: the whole map's at%
    /// under the region's name while it is fitted; the line gone, and the picture jumping, during each fit.
    @MainActor func testTheEDSLineFollowsTheRegion() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        state.navigation.workspaceArea = .edx
        await state.edx.bind(DemoDocuments.edx()).value
        await state.edx.settled()
        await state.edx.quantify()?.value
        await state.edx.settled()
        let whole = try XCTUnwrap(state.nextStep)
        XCTAssertEqual(whole.kind, .done)
        XCTAssertEqual(whole.subject, "Whole map")
        XCTAssertTrue(whole.text.contains(" at%") && whole.text.contains(" ± "), whole.text)
        XCTAssertEqual(state.nextStepSubjects, [], "no region: nothing to switch")

        state.edx.drawRectangle(PixelRect(x0: 0, y0: 0, x1: 6, y1: 6))
        let running = try XCTUnwrap(state.nextStep)
        XCTAssertEqual(running.kind, .running)
        XCTAssertFalse(running.text.contains("at%"), running.text)
        await state.edx.settled()
        let region = try XCTUnwrap(state.nextStep), pin = try XCTUnwrap(state.edx.selectedPin)
        XCTAssertEqual(region.kind, .done, region.text)
        XCTAssertEqual(region.subject, pin.name)
        XCTAssertEqual(state.nextStepSubjects.map(\.id), [nil, pin.id])
        XCTAssertEqual(state.nextStepSubjectID, pin.id)

        state.selectNextStepSubject(nil)
        await state.edx.settled()
        XCTAssertEqual(state.nextStep?.subject, "Whole map")
        XCTAssertEqual(state.nextStep?.text, whole.text)
        XCTAssertNil(state.nextStepSubjectID)
    }

    /// EELS: the line never shows a region's numbers from before the last change. Mutation: the old rows read while the region is made again.
    @MainActor func testTheEELSLineWaitsForTheRegionsOwnFit() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        state.navigation.workspaceArea = .eels
        await state.eels.bind(try EELSRegionSpectraTests.loaded()).value
        await state.eels.settled()
        state.eels.toggleEdge(.nitrogenK)
        state.eels.toggleEdge(.oxygenK)
        RoomPrimaryAction.runActive(state)
        try await waitUntil("Run to finish", seconds: 60) { !state.isEELSRoomBusy && !state.eels.canRun }
        await state.eels.settled()
        XCTAssertEqual(state.nextStep?.kind, .done, state.nextStep?.text ?? "no line")
        XCTAssertEqual(state.nextStep?.subject, "Whole map")

        let pin = try XCTUnwrap(state.eels.drawRegion(.rectangle(PixelRect(x0: 0, y0: 0, x1: 1, y1: 2))))
        XCTAssertEqual(state.nextStep, NextStep(kind: .running, text: "Fitting the region…", subject: pin.name))
        await state.eels.settled()
        XCTAssertEqual(state.nextStep?.kind, .done, state.nextStep?.text ?? "no line")
        XCTAssertEqual(state.nextStep?.subject, pin.name)

        // The map fitted again: the region's rows are the old fit's until they are made again.
        state.eels.setFitModel(.mlls)
        XCTAssertNotEqual(state.nextStep?.kind, .done, "the fit is stale")
        await state.eels.fit()?.value
        XCTAssertFalse(state.nextStep?.kind == .done && !state.eels.pinRowsFitCurrent)
        await state.eels.settled()
        state.selectNextStepSubject(nil)
        XCTAssertEqual(state.eels.selectedRegionName, "Whole map")
    }

    /// While Auto ID looks for the elements the line says so. Red before: "Pick at least one element to quantify." during the search.
    @MainActor func testTheEDSLineSaysThatAutoIDRuns() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        state.navigation.workspaceArea = .edx
        await state.edx.bind(DemoDocuments.edx()).value
        await state.edx.settled()
        XCTAssertNil(state.edx.fit, "nothing is fitted before Quantify")
        let run = try XCTUnwrap(state.edx.runAutoID(explicit: true), "the demo states its beam energy")
        XCTAssertEqual(state.nextStep, .running("Looking for the elements in the spectrum…", of: "Whole map"))
        await run.value
        await state.edx.settled()
        XCTAssertEqual(state.nextStep?.kind, .todo, state.nextStep?.text ?? "no line")
    }

    /// A file with a low loss alone has its thickness as the result, for the whole map and a region, and the pixels without one below. Red before:
    /// "The low loss is processed. This file holds no core loss to fit."
    @MainActor func testAFileWithOnlyALowLossSaysItsThickness() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        state.navigation.workspaceArea = .eels
        await state.eels.bind(try EELSRoomTests.loaded(unavailablePixel: 11)).value
        state.eels.setThreshold(.fixed(2.5))
        await state.eels.settled()
        if state.eels.canRun { await state.eels.run().value }
        await state.eels.settled()
        XCTAssertFalse(state.eels.canRun, "every stage is current")
        let whole = try XCTUnwrap(state.nextStep(locale: Self.en))
        XCTAssertEqual(whole.kind, .done); XCTAssertEqual(whole.subject, "Whole map")
        // The planted t/λ of pixels 0 to 10 is 0.5 + 0.25 k: median 1.75.
        XCTAssertTrue(whole.text.hasPrefix("t/λ 1.750 (IQR "), whole.text)
        XCTAssertTrue(whole.text.hasSuffix("This file holds no core loss to fit."), whole.text)
        XCTAssertEqual(whole.warnings.count, 1); XCTAssertTrue(whole.warnings[0].hasPrefix("1 of 12 px have no t/λ: "), whole.warnings[0])

        let pin = try XCTUnwrap(state.eels.drawRegion(.rectangle(PixelRect(x0: 0, y0: 0, x1: 2, y1: 1))))
        XCTAssertFalse(state.nextStep(locale: Self.en)?.text.contains("1.750") ?? false, "not the whole map's number under the region's name")
        // Red before: "The low loss is processed." with a tick while the region's number was still being made.
        XCTAssertNotEqual(state.nextStep(locale: Self.en)?.kind, .done, "no tick before the number is there")
        XCTAssertEqual(ResultHeader.eelsThickness(nil, of: pin.name).kind, .running)
        await state.eels.settled()
        // The number stays with a region renamed. Red before: the line lost it until the region was selected again.
        let settled = state.nextStep(locale: Self.en)?.text
        state.eels.renamePin(pin.id, to: "Grain")
        XCTAssertEqual(state.nextStep(locale: Self.en)?.text, settled)
        XCTAssertEqual(state.nextStep(locale: Self.en)?.subject, "Grain")
        state.eels.renamePin(pin.id, to: pin.name)
        let region = try XCTUnwrap(state.nextStep(locale: Self.en))
        XCTAssertEqual(region.subject, pin.name)
        XCTAssertTrue(region.text.hasPrefix("t/λ 0.625 (IQR "), region.text)
        XCTAssertEqual(region.warnings, [])

        // The one pixel without counts: no number, so no tick, and the count says it. Red before: a tick beside "t/λ not available".
        XCTAssertNotNil(state.eels.drawRegion(.rectangle(PixelRect(x0: 3, y0: 2, x1: 4, y1: 3))))
        await state.eels.settled()
        let empty = try XCTUnwrap(state.nextStep(locale: Self.en))
        XCTAssertEqual(empty.kind, .blocked, empty.text)
        XCTAssertEqual(empty.warnings, ["1 of 1 px have no t/λ"])
    }

    /// The found particles' sizes are in the line while Particles has its result, and in the objects' table otherwise. Red before: in Measure no
    /// sentence said why the sizes are in pixels.
    @MainActor func testTheSizesAreInTheLineOrInTheTable() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.openDemo(.lattice)?.value
        try await waitUntil("the image to open", seconds: 30) { state.openItems.selected?.presentation.canvas != nil }
        state.selectWorkspace(.image)
        state.selectImagingStep(.particles)
        XCTAssertFalse(state.lineSaysParticleSizes, "nothing counted yet")
        let item = try XCTUnwrap(state.openItems.selected)
        RoomPrimaryAction.runActive(state)
        try await waitUntil("the objects to be counted", seconds: 60) { item.particles.report != nil && !item.particles.isComputing }
        XCTAssertTrue(state.lineSaysParticleSizes)
        state.selectImagingStep(.measure)
        XCTAssertFalse(state.lineSaysParticleSizes)
    }

    /// A room without regions has nothing to switch.
    @MainActor func testNoRegionsNoSwitch() {
        let state = AppState(launch: LaunchOptions(arguments: []))
        for room in [WorkspaceArea.edx, .eels, .maps] {
            state.navigation.workspaceArea = room
            XCTAssertEqual(state.nextStepSubjects, [])
        }
    }
}
