//
//  RippleScaleQuestionTests.swift
//  The question File > Open asks for a Ripple map without an energy scale (#1403): nothing opens before it is answered, once for all maps of an
//  Open, the answer reaches the room, a second Open asks again so that a wrong one can be put right, and the size rule, the file's fingerprint
//  and its kept work count the `.raw` and the scale. Red before: a `.rpl` was refused at every Open.
//

import Foundation
import ShellEDXModel
import SpectroCore
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class RippleScaleQuestionTests: XCTestCase {
    private var lastScale: Data?

    /// The question keeps its last answer in the app's own defaults: they are put back as they were.
    override func setUp() {
        lastScale = UserDefaults.standard.data(forKey: RippleScaleQuestion.lastKey)
        UserDefaults.standard.removeObject(forKey: RippleScaleQuestion.lastKey)
    }

    override func tearDown() { UserDefaults.standard.set(lastScale, forKey: RippleScaleQuestion.lastKey) }

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ripple-question-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    /// A state among windows that open tabs, as in the app; no view shows the sheet, the test answers it.
    @MainActor private func state(_ store: WorkStore? = nil) -> (state: AppState, windows: AppWindows) {
        let windows = AppWindows()
        windows.openWindow = {}
        let state = AppState(launch: LaunchOptions(arguments: []), workStore: store)
        windows.enroll(state)
        return (state, windows)
    }

    @MainActor private func asked(_ state: AppState, _ urls: [URL]) async throws -> (question: RippleScaleQuestion, open: Task<Void, Never>?) {
        let open = state.open(urls: urls)
        try await waitUntil("the question") { state.rippleScaleQuestion != nil }
        return (try XCTUnwrap(state.rippleScaleQuestion), open)
    }

    @MainActor private func type(_ perChannel: String, _ firstChannel: String, _ beam: String, in question: RippleScaleQuestion) throws {
        question.perChannel = perChannel
        question.firstChannel = firstChannel
        question.beam = beam
        question.finish(try question.answer.get())
    }

    @MainActor private func perChannel(_ state: AppState) throws -> Double { try XCTUnwrap(state.edx.source).energyAxis.scale }

    // MARK: The routing

    /// Mutation: the map routed to the room without its scale; the counts' bytes taken from the header file; two maps with one fingerprint.
    func testTheRoutingAsksAndCountsTheRawFile() throws {
        let folder = try folder()
        let alone = try RipplePlant.write("alone", in: folder)
        let asks = FileRouting.inventory(path: alone.path)
        XCTAssertTrue(asks.asksForEnergyScale)
        XCTAssertNil(asks.refusal)
        XCTAssertNil(asks.landing, "nothing opens until the question is answered")
        XCTAssertEqual(asks.scan, FileInventory.Scan(width: 3, height: 2))
        XCTAssertEqual(RoomSizeRule.readBytes(path: alone.path), 24)
        XCTAssertNotNil(RoomSizeRule.refusal(fileName: "alone.rpl", inventory: asks, storedBytes: 8 << 30, memory: 16 << 30), "too large is said before asking")

        let stated = try RipplePlant.write("stated", in: folder, extra: "ev-per-chan\t10\nbeam-energy\t15\n")
        XCTAssertTrue(FileRouting.inventory(path: stated.path).edsSpectrumImage)
        XCTAssertFalse(FileRouting.inventory(path: stated.path).asksForEnergyScale)

        let other = try RipplePlant.write("other", in: folder) { p, _ in p }
        XCTAssertNotEqual(try LinkedFile.fingerprint(ofFileAt: alone).fingerprint, try LinkedFile.fingerprint(ofFileAt: other).fingerprint)
        XCTAssertEqual(LinkedFile.byteCount(ofFileAt: alone), try LinkedFile.fingerprint(ofFileAt: alone).byteCount)

        try FileManager.default.removeItem(at: folder.appendingPathComponent("other.raw"))
        XCTAssertTrue(FileRouting.inventory(path: other.path).refusal?.contains("other.raw") == true)
    }

    // MARK: The Open

    /// The answer opens the map on it; the next Open asks again with the answer filled in, and another answer moves the axis. Mutation: the
    /// first answer kept for good, or the room keeping the map it holds.
    @MainActor func testTheAnswerOpensTheMapAndASecondOpenPutsItRight() async throws {
        let url = try RipplePlant.write("map", in: try folder())
        let (state, windows) = state()
        defer { withExtendedLifetime(windows) {} }
        let first = try await asked(state, [url])
        XCTAssertNil(state.edx.source, "nothing is read before the answer")
        XCTAssertNil(first.question.hint)
        try type("20", "0", "15", in: first.question)
        await first.open?.value
        XCTAssertEqual(try perChannel(state), 0.02, accuracy: 1e-12)
        XCTAssertEqual(state.navigation.workspaceArea, .edx)
        XCTAssertNil(state.rippleScaleQuestion)
        XCTAssertEqual(state.opensInFlight, 0)

        let second = try await asked(state, [url])
        XCTAssertEqual(try second.question.answer.get().scale?.perChannelEV, 20, "the last answer is filled in")
        XCTAssertNil(second.question.hint, "it is this map's own")
        try type("10", "0", "15", in: second.question)
        await second.open?.value
        XCTAssertEqual(try perChannel(state), 0.01, accuracy: 1e-12)
    }

    /// Two maps in one Open: one question, the first map here and the second in a tab that asks nothing. Red before: this window and the tab
    /// asked at the same time, and the Open never ended.
    @MainActor func testTwoMapsAreAskedAboutOnce() async throws {
        let folder = try folder()
        let a = try RipplePlant.write("a", in: folder), b = try RipplePlant.write("b", in: folder)
        let (state, windows) = state()
        var tabs = 0
        windows.openWindow = { tabs += 1 }
        let asked = try await asked(state, [a, b])
        XCTAssertEqual(asked.question.maps.map(\.name), ["a.rpl", "b.rpl"])
        try type("10", "0", "15", in: asked.question)
        await asked.open?.value
        XCTAssertEqual(state.edx.source?.metadata.fileName, "a.rpl")
        XCTAssertEqual(tabs, 1)
        XCTAssertNil(state.errorMessage)
        let second = AppState(launch: LaunchOptions(arguments: []))
        windows.enroll(second)
        await second.open(urls: try XCTUnwrap(windows.takeWaitingURLs()))?.value
        XCTAssertNil(second.rippleScaleQuestion)
        XCTAssertEqual(second.edx.source?.metadata.fileName, "b.rpl")
        XCTAssertEqual(try perChannel(second), 0.01, accuracy: 1e-12)
    }

    /// Maps opened on different scales before are asked about one after the other, each with its own, as is one that lacks only its beam energy.
    /// Red before: the first map's scale stood filled in for all of them, without a word.
    @MainActor func testOneMapsScaleIsNotOfferedForAnother() async throws {
        let folder = try folder()
        var urls: [URL] = []
        for (name, perChannel) in [("ten", 10.0), ("five", 5.0)] {
            let url = try RipplePlant.write(name, in: folder)
            let scale = RippleOpening.EnergyScale(firstChannelEV: 0, perChannelEV: perChannel, beamEnergyKeV: 15)
            RippleOpening.remember(RippleOpening.Answer(scale: scale, beamEnergyKeV: 15), for: url)
            RippleOpening.takeFresh(url)
            urls.append(url)
        }
        urls.append(try RipplePlant.write("beam", in: folder, extra: "ev-per-chan\t20\n"))
        let (state, windows) = state()
        defer { withExtendedLifetime(windows) {} }
        let open = state.open(urls: urls)
        for (name, perChannel) in [("ten", "10"), ("five", "5"), ("beam", "")] {
            try await waitUntil("the question about \(name)") { state.rippleScaleQuestion?.maps.map(\.name) == ["\(name).rpl"] }
            let question = try XCTUnwrap(state.rippleScaleQuestion)
            XCTAssertEqual(question.asksForEnergies, name != "beam")
            if name == "beam" { question.beam = "15" } else { XCTAssertEqual(question.perChannel, perChannel) }
            question.finish(try question.answer.get())
        }
        await open?.value
        XCTAssertEqual(urls.map { RippleOpening.scaleInUse($0)?.perChannelEV }, [10, 5, 20])
        XCTAssertEqual(try perChannel(state), 0.01, accuracy: 1e-12)
    }

    /// A second Open while the question is up waits for it, and then asks its own; the first map still opens in this window. Mutation: the
    /// second question put in place of the first, or the window counted as taken by the Open that waits.
    @MainActor func testASecondQuestionWaitsForTheFirst() async throws {
        let folder = try folder()
        let a = try RipplePlant.write("a", in: folder), b = try RipplePlant.write("b", in: folder)
        let (state, windows) = state()
        defer { withExtendedLifetime(windows) {} }
        var tabs = 0
        windows.openWindow = { tabs += 1 }
        let first = try await asked(state, [a])
        let open = state.open(urls: [b])
        try await waitUntil("the second Open to wait") { state.rippleAsks == 2 }
        XCTAssertTrue(state.rippleScaleQuestion === first.question)
        try type("10", "0", "15", in: first.question)
        try await waitUntil("the second question") { state.rippleScaleQuestion.map { $0 !== first.question } ?? false }
        XCTAssertEqual(state.rippleScaleQuestion?.maps.map(\.name), ["b.rpl"])
        state.rippleScaleQuestion?.finish(nil)
        await first.open?.value
        await open?.value
        XCTAssertEqual(state.edx.source?.metadata.fileName, "a.rpl")
        XCTAssertEqual(tabs, 0)
        XCTAssertNil(state.rippleScaleQuestion)
        XCTAssertEqual(state.opensInFlight, 0)
    }

    /// Don't Open leaves the map closed without a message, and a file beside it opens. Mutation: the whole batch dropped.
    @MainActor func testDontOpenLeavesTheMapClosed() async throws {
        let folder = try folder()
        let url = try RipplePlant.write("map", in: folder), spectrum = try RipplePlant.writeSpectrum("alone", in: folder)
        let (state, windows) = state()
        defer { withExtendedLifetime(windows) {} }
        let asked = try await asked(state, [url, spectrum])
        XCTAssertEqual(asked.question.maps, [RippleScaleQuestion.Map(name: "map.rpl", channels: 4)])
        asked.question.finish(nil)
        await asked.open?.value
        XCTAssertEqual(state.edx.source?.metadata.fileName, "alone.msa")
        XCTAssertNil(state.errorMessage)
    }

    /// The window closes under the question: the Open ends, and a second that waited asks nothing. Mutation: the question left waiting, or the
    /// next one put up where nobody sees it.
    @MainActor func testAClosedWindowEndsTheOpen() async throws {
        let folder = try folder()
        let (state, windows) = state()
        let asked = try await asked(state, [try RipplePlant.write("map", in: folder)])
        let second = state.open(urls: [try RipplePlant.write("second", in: folder)])
        try await waitUntil("the second Open to wait") { state.rippleAsks == 2 }
        windows.windowWillClose(state)
        await second?.value
        await asked.open?.value
        XCTAssertNil(state.edx.source)
        XCTAssertNil(state.rippleScaleQuestion)
        XCTAssertEqual(state.opensInFlight, 0)
    }

    /// A state no window shows asks nothing, or its Open would wait for good: the map is named with what to do.
    @MainActor func testWithoutAWindowTheMapIsRefusedInWords() async throws {
        let url = try RipplePlant.write("map", in: try folder())
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.open(urls: [url])?.value
        XCTAssertNil(state.edx.source)
        XCTAssertNil(state.rippleScaleQuestion)
        XCTAssertEqual(state.errorMessage, RippleOpening.notAnswered(name: "map.rpl"))
    }

    /// A spectrum saved beside the map after a typed answer is the scale of the next Open. Red before: the room kept the map on the typed one.
    @MainActor func testASpectrumSavedLaterIsTaken() async throws {
        let folder = try folder()
        let url = try RipplePlant.write("map", in: folder)
        let (state, windows) = state()
        defer { withExtendedLifetime(windows) {} }
        let asked = try await asked(state, [url])
        try type("20", "0", "15", in: asked.question)
        await asked.open?.value
        try RipplePlant.writeSpectrum("map", in: folder)
        await state.open(urls: [url])?.value
        XCTAssertNil(state.rippleScaleQuestion)
        XCTAssertEqual(try perChannel(state), 0.01, accuracy: 1e-12)
        XCTAssertEqual(state.edx.source?.metadata.instrument, "Ripple file, energy scale from map.msa (SEM)")
    }

    /// The work done on one scale does not come back on another, and is there again on its own. Red before: elements found on a wrong scale, and an
    /// SEM's "no composition", came back on the right one.
    func testTheWorkBelongsToItsScale() throws {
        let url = try RipplePlant.write("map", in: try folder())
        func key(_ perChannel: Double, _ beam: Double) throws -> WorkKey {
            let scale = RippleOpening.EnergyScale(firstChannelEV: 0, perChannelEV: perChannel, beamEnergyKeV: beam)
            RippleOpening.remember(RippleOpening.Answer(scale: scale, beamEnergyKeV: beam), for: url)
            return try WorkKey(ofFileAt: url)
        }
        let first = try key(20, 15)
        XCTAssertNotEqual(first, try key(10, 15))
        XCTAssertNotEqual(first, try key(20, 200))
        XCTAssertEqual(first, try key(20, 15))
    }

    /// An answer given for the Open to come counts once.
    func testAnAnswerCountsForOneOpen() throws {
        let url = try RipplePlant.write("map", in: try folder())
        XCTAssertFalse(RippleOpening.hasFresh(url))
        let answer = RippleOpening.Answer(scale: RippleOpening.EnergyScale(firstChannelEV: 0, perChannelEV: 10, beamEnergyKeV: 15), beamEnergyKeV: 15)
        RippleOpening.remember(answer, for: url)
        XCTAssertTrue(RippleOpening.hasFresh(url))
        XCTAssertTrue(RippleOpening.takeFresh(url))
        XCTAssertFalse(RippleOpening.takeFresh(url))
        XCTAssertEqual(RippleOpening.answer(for: url), answer)
    }

    // MARK: The fields

    /// A spectrum fills the fields and is named until one is changed; one that does not fit says why and changes nothing.
    @MainActor func testASpectrumFillsTheFields() throws {
        let folder = try folder()
        let question = RippleScaleQuestion(maps: [.init(name: "a.rpl", channels: 4), .init(name: "b.rpl", channels: 3)])
        XCTAssertNil(question.problem, "an empty form is not a mistake")
        XCTAssertNil(question.range)
        question.take(spectrum: try RipplePlant.writeSpectrum("one", in: folder, channels: 5))
        XCTAssertEqual(try question.answer.get().scale,
                       RippleOpening.EnergyScale(firstChannelEV: -100, perChannelEV: 10, beamEnergyKeV: 15, source: "one.msa"))
        XCTAssertNotNil(question.range)
        question.take(spectrum: try RipplePlant.writeSpectrum("six", in: folder, channels: 6))
        XCTAssertTrue(question.problem?.contains("6 channels") == true, question.problem ?? "nil")
        XCTAssertEqual(try question.answer.get().scale?.source, "one.msa")
        question.firstChannel = "0"
        XCTAssertNil(question.problem, "the refused spectrum is no longer the matter")
        XCTAssertEqual(try question.answer.get().scale?.source, RippleOpening.EnergyScale.typedSource)
        question.beam = "x"
        XCTAssertNil(try? question.answer.get())
    }

    /// Maps that state their energies are asked about for the beam alone.
    @MainActor func testTheBeamAloneIsAsked() throws {
        let question = RippleScaleQuestion(maps: [.init(name: "a.rpl", channels: 4)], asksForEnergies: false)
        XCTAssertNil(question.problem)
        question.beam = "0"
        XCTAssertNotNil(question.problem)
        question.beam = "200"
        XCTAssertEqual(try question.answer.get(), RippleOpening.Answer(scale: nil, beamEnergyKeV: 200))
        XCTAssertNil(question.range)
    }

    /// The last scale is filled in for the next map, never as if a spectrum had said it.
    @MainActor func testTheLastScaleIsFilledInAsTyped() throws {
        XCTAssertNil(RippleScaleQuestion.last())
        RippleScaleQuestion.remember(.init(firstChannelEV: -100, perChannelEV: 10, beamEnergyKeV: 15, source: "one.msa"))
        let question = RippleScaleQuestion(maps: [.init(name: "a.rpl", channels: 4)], filled: .lastMap(try XCTUnwrap(RippleScaleQuestion.last())))
        XCTAssertNotNil(question.hint)
        XCTAssertEqual(try question.answer.get().scale?.source, RippleOpening.EnergyScale.typedSource)
        XCTAssertEqual(try question.answer.get().scale?.firstChannelEV, -100)
    }
}
