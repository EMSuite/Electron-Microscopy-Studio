//
//  RippleScaleQuestionTests.swift
//  The question File > Open asks for a Ripple map without an energy scale (#1403): nothing opens before it is answered, the answer reaches the
//  room, a second Open asks again so that a wrong one can be put right, and the size rule and the file's fingerprint count the `.raw`.
//  Red before: a `.rpl` was refused at every Open.
//

import AppKit
import ShellEDXModel
import SpectroCore
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class RippleScaleQuestionTests: XCTestCase {
    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ripple-question-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    /// A state with a window of its own, which the question needs; no view shows the sheet, the test answers it.
    @MainActor private func state() -> (state: AppState, window: NSWindow) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let state = AppState(launch: LaunchOptions(arguments: []))
        state.sheetWindow = { window }
        return (state, window)
    }

    @MainActor private func asked(_ state: AppState, _ urls: [URL]) async throws -> (question: RippleScaleQuestion, open: Task<Void, Never>?) {
        let open = state.open(urls: urls)
        try await waitUntil("the question") { state.rippleScaleQuestion != nil }
        return (try XCTUnwrap(state.rippleScaleQuestion), open)
    }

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

        let stated = try RipplePlant.write("stated", in: folder, extra: "ev-per-chan\t10\n")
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
        let (state, window) = state()
        defer { withExtendedLifetime(window) {} }
        let first = try await asked(state, [url])
        XCTAssertNil(state.edx.source, "nothing is read before the answer")
        first.question.perChannel = "20"
        first.question.firstChannel = "0"
        first.question.beam = "15"
        first.question.finish(try first.question.scale.get())
        await first.open?.value
        XCTAssertEqual(try XCTUnwrap(state.edx.source).energyAxis.scale, 0.02, accuracy: 1e-12)
        XCTAssertEqual(state.navigation.workspaceArea, .edx)
        XCTAssertNil(state.rippleScaleQuestion)

        let second = try await asked(state, [url])
        XCTAssertEqual(try second.question.scale.get().perChannelEV, 20, "the last answer is filled in")
        second.question.perChannel = "10"
        second.question.finish(try second.question.scale.get())
        await second.open?.value
        XCTAssertEqual(try XCTUnwrap(state.edx.source).energyAxis.scale, 0.01, accuracy: 1e-12)
    }

    /// Don't Open leaves the map closed without an alert, and a file beside it opens. Mutation: the whole batch dropped.
    @MainActor func testDontOpenLeavesTheMapClosed() async throws {
        let folder = try folder()
        let url = try RipplePlant.write("map", in: folder), spectrum = try RipplePlant.writeSpectrum("alone", in: folder)
        let (state, window) = state()
        defer { withExtendedLifetime(window) {} }
        let asked = try await asked(state, [url, spectrum])
        XCTAssertEqual(asked.question.maps, [RippleScaleQuestion.Map(name: "map.rpl", channels: 4)])
        asked.question.finish(nil)
        await asked.open?.value
        XCTAssertEqual(state.edx.source?.metadata.fileName, "alone.msa")
        XCTAssertNil(state.errorMessage)
    }

    /// A state no window shows asks nothing, or its Open would wait for good.
    @MainActor func testWithoutAWindowNothingIsAsked() async throws {
        let url = try RipplePlant.write("map", in: try folder())
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.open(urls: [url])?.value
        XCTAssertNil(state.edx.source)
        XCTAssertNil(state.rippleScaleQuestion)
    }

    /// An answer given for an Open still to come (a tab of its own, the agent door) counts once.
    func testABroughtAnswerCountsOnce() throws {
        let url = try RipplePlant.write("map", in: try folder())
        let scale = RippleOpening.EnergyScale(firstChannelEV: 0, perChannelEV: 10, beamEnergyKeV: 15)
        RippleOpening.remember(scale, for: url)
        XCTAssertFalse(RippleOpening.takeFresh(url))
        RippleOpening.remember(scale, for: url, fresh: true)
        XCTAssertTrue(RippleOpening.takeFresh(url))
        XCTAssertFalse(RippleOpening.takeFresh(url))
        XCTAssertEqual(RippleOpening.answer(for: url), scale)
    }

    // MARK: The fields

    /// A spectrum fills the fields and is named until one is changed; one that does not fit says why and changes nothing.
    @MainActor func testASpectrumFillsTheFields() throws {
        let folder = try folder()
        let question = RippleScaleQuestion(maps: [.init(name: "a.rpl", channels: 4), .init(name: "b.rpl", channels: 3)], filled: nil)
        XCTAssertNil(question.problem, "an empty form is not a mistake")
        XCTAssertNil(question.range)
        question.take(spectrum: try RipplePlant.writeSpectrum("one", in: folder, channels: 5))
        XCTAssertEqual(try question.scale.get(), RippleOpening.EnergyScale(firstChannelEV: -100, perChannelEV: 10, beamEnergyKeV: 15, source: "one.msa"))
        XCTAssertNotNil(question.range)
        question.take(spectrum: try RipplePlant.writeSpectrum("six", in: folder, channels: 6))
        XCTAssertTrue(question.problem?.contains("6 channels") == true, question.problem ?? "nil")
        XCTAssertEqual(try question.scale.get().source, "one.msa")
        question.firstChannel = "0"
        XCTAssertEqual(try question.scale.get().source, RippleOpening.EnergyScale.typedSource)
        question.beam = "x"
        XCTAssertNil(try? question.scale.get())
    }

    /// The last typed scale is filled in for the next map, never as if a spectrum had said it.
    @MainActor func testTheLastScaleIsFilledInAsTyped() throws {
        let suite = "ripple-question-\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertNil(RippleScaleQuestion.last(defaults))
        RippleScaleQuestion.remember(.init(firstChannelEV: -100, perChannelEV: 10, beamEnergyKeV: 15, source: "one.msa"), in: defaults)
        let question = RippleScaleQuestion(maps: [.init(name: "a.rpl", channels: 4)], filled: RippleScaleQuestion.last(defaults))
        XCTAssertEqual(try question.scale.get().source, RippleOpening.EnergyScale.typedSource)
        XCTAssertEqual(try question.scale.get().firstChannelEV, -100)
    }
}
