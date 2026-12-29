//
//  STEMDrawSamplingTests.swift
//  EMStudioTests
//
//  A simulated STEM scan is drawn smooth; a recorded image and every other document keep one block per pixel.
//

import Foundation
import ShellMetal
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class STEMDrawSamplingTests: XCTestCase {
    /// Red before: every image was drawn nearest, so the Nyquist-step scan read as a checkerboard.
    @MainActor func testOnlyASimulatedSTEMScanIsDrawnSmooth() {
        let simulation = URL(fileURLWithPath: "/macTEM-demo/Simulation 1")
        XCTAssertTrue(ImagePane.drawSampling(of: DemoDocuments.stemURL(of: simulation), isUnfinished: false) == .linear)
        XCTAssertTrue(ImagePane.drawSampling(of: DemoDocuments.stemURL(of: simulation), isUnfinished: true) == .nearest, "positions still to come: blocks")
        XCTAssertTrue(ImagePane.drawSampling(of: simulation, isUnfinished: false) == .nearest)
        XCTAssertTrue(ImagePane.drawSampling(of: URL(fileURLWithPath: "/macTEM-demo/HRTEM of Simulation 1"), isUnfinished: false) == .nearest)
        XCTAssertTrue(ImagePane.drawSampling(of: URL(fileURLWithPath: "/Users/someone/recorded STEM of gold.dm4"), isUnfinished: false) == .nearest)
    }

    /// The Image room's view passes it on.
    func testTheImagePanePassesItToTheView() throws {
        let pane = try FFTRoomWiringTests.squeezedUI("ImagePane.swift")
        XCTAssertTrue(pane.contains("let drawSampling: MetalImageView.Sampling = ImagePane.drawSampling(of: item.url, isUnfinished: STEMImage.isUnfinished(image))"))
        XCTAssertTrue(pane.contains("sampling: drawSampling"))
    }
}
