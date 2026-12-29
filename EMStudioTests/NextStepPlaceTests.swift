//
//  NextStepPlaceTests.swift
//  The line above the picture keeps its height whatever it says, so the picture under it stays where a person points (#1397).
//  Red before: the line was as high as its words and went while a room was running, and the picture moved by 12 to 78 px.
//

import AppKit
import ShellEDXModel
import ShellLayout
import SpectroEDX
import SwiftUI
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class NextStepPlaceTests: XCTestCase {
    /// The words come and go, the picture under them stays: the demo spectrum image before Quantify, while it is fitted, with its result, and
    /// with a region's, in a wide pane and a narrow one (#1397). Mutation: the line as high as its words.
    @MainActor func testThePictureUnderTheLineStaysWhereItIs() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        state.navigation.workspaceArea = .edx
        await state.edx.bind(DemoDocuments.edx()).value
        await state.edx.settled()
        let stages = [CGFloat(1000), 420].map { LineStage(state: state, width: $0) }
        let resting = stages.map { $0.picture() }
        XCTAssertGreaterThanOrEqual(resting[0].minY, 44, "the line has its place")
        func check(_ moment: String) {
            XCTAssertEqual(stages.map { $0.picture() }, resting, "\(moment): \(state.nextStep?.text ?? "no line")")
        }
        let quantify = state.edx.quantify()
        check("while the spectrum is fitted")
        await quantify?.value
        await state.edx.settled()
        XCTAssertEqual(state.nextStep?.kind, .done, state.nextStep?.text ?? "no line")
        check("with the result")
        state.edx.drawRectangle(PixelRect(x0: 0, y0: 0, x1: 6, y1: 6))
        check("while the region is fitted")
        await state.edx.settled()
        check("with the region's result")
        // The hidden window follows the state: with no document there is no line, and the picture has the whole height.
        state.navigation.workspaceArea = .image
        XCTAssertFalse(state.keepsNextStepPlace)
        XCTAssertEqual(stages.map { $0.picture().minY }, [0, 0], "a room without a verb gives the place back")
    }

    /// The place is there while a run has no line, and not in a step without a verb. Mutation: the place given by the words.
    @MainActor func testTheLinesPlaceGoesWithTheStepAndNotWithTheWords() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        XCTAssertFalse(state.keepsNextStepPlace, "nothing open")
        await state.openDemo(.diffraction)?.value
        state.navigation.workspaceArea = .diffraction
        let item = try XCTUnwrap(state.openItems.selected)
        item.diffraction.bind(try XCTUnwrap(item.session.image))   // the room's view binds it on screen
        state.selectDiffractionPart(.calibrate)
        XCTAssertTrue(state.keepsNextStepPlace)
        // The fit Calibrate starts, called here because the verb starts it one turn later (`PendingEdits.run`).
        let family = try XCTUnwrap(item.diffraction.standardFamilies().first).family
        let view = item.diffractionView
        let fit = item.diffraction.fitRing(image: try XCTUnwrap(item.session.image), inner: view.annulusInner, outer: view.annulusOuter,
                                           calibrateOn: family)
        XCTAssertTrue(item.diffraction.isFitting)
        XCTAssertNil(state.nextStep, "a run has no words here")
        XCTAssertTrue(state.keepsNextStepPlace, "and leaves the place")
        await fit?.value
        XCTAssertFalse(item.diffraction.isFitting)
        XCTAssertTrue(state.keepsNextStepPlace)
        state.navigation.workspaceArea = .image
        state.selectImagingStep(.measure)
        XCTAssertFalse(state.keepsNextStepPlace, "Measure has no verb")
        state.selectImagingStep(.particles)
        XCTAssertTrue(state.keepsNextStepPlace)
    }

    /// An image series in Measure (#1382): the line's place is there before Align and Sum, while it runs, with its result, and over the sum,
    /// whose line has no verb; one image has none. Red before: the line went while the frames were summed, and the picture moved up and back.
    @MainActor func testThePictureStaysWhereItIsWhileASeriesIsSummed() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("NextStepPlaceTests-\(UUID().uuidString).tif")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        try DemoDocuments.writeStackTIFF(to: url, frames: ImageSeriesRoomTests.frames, width: ImageSeriesRoomTests.width,
                                         height: ImageSeriesRoomTests.height, pixel: ImageSeriesRoomTests.pixel)
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.open(urls: [url])?.value
        let item = try XCTUnwrap(state.openItems.selected), series = try XCTUnwrap(item.series)
        state.selectImagingStep(.measure)
        let stage = LineStage(state: state, width: 1000), resting = stage.picture()
        XCTAssertGreaterThanOrEqual(resting.minY, 44, "the line has its place")
        let run = Task { await state.alignAndSum(item) }
        while !series.isRunning, series.result == nil { await Task.yield() }
        XCTAssertTrue(series.isRunning)
        XCTAssertNil(state.nextStep, "a run has no words here")
        XCTAssertTrue(state.keepsNextStepPlace, "and leaves the place")
        XCTAssertEqual(stage.picture(), resting, "while the frames are summed")
        await run.value
        let sum = try XCTUnwrap(state.openItems.selected)
        XCTAssertFalse(sum === item)
        XCTAssertNil(RoomPrimaryAction.current(state)?.title, "a sum has no verb")
        XCTAssertNotNil(state.nextStep)
        XCTAssertEqual(stage.picture(), resting, "over the sum")
        state.openItems.select(item.id)
        XCTAssertNotNil(state.nextStep)
        XCTAssertEqual(stage.picture(), resting, "over the series with its result")
    }
}

/// The line over a picture, in a window that is never shown.
@MainActor private final class LineStage {
    private let probe: NSView
    private let window: NSWindow
    private let host: NSView

    init(state: AppState, width: CGFloat) {
        let size = CGSize(width: width, height: 600)
        // A closure must not read a stored property before every one is set.
        let probe = NSView(frame: .zero)
        self.probe = probe
        host = NSHostingView(rootView: VStack(spacing: 0) {
            NextStepLine()
            LineProbe(view: probe)
        }
        .frame(width: size.width, height: size.height)
        .environment(state))
        window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.frame = CGRect(origin: .zero, size: size)
    }

    func picture() -> CGRect {
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        host.layoutSubtreeIfNeeded()
        return probe.convert(probe.bounds, to: host)
    }
}

private struct LineProbe: NSViewRepresentable {
    let view: NSView

    func makeNSView(context _: Context) -> NSView { view }
    func updateNSView(_: NSView, context _: Context) {}
}
