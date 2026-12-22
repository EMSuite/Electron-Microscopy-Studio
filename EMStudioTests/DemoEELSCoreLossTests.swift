//
//  DemoEELSCoreLossTests.swift
//  #1088: Help > Open Demo Data > EELS Spectrum Image held only a low loss, so the room's edge fit and its maps could not be shown
//  ("This file holds no core-loss spectrum image to fit"). The demo now carries a core loss with the C, N and O K edges planted
//  (`DemoDocuments.Truth.eelsAmounts`): carbon everywhere, oxygen in a central disc, nitrogen in the top half. Red before: no core loss.
//

import SpectroEELS
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class DemoEELSCoreLossTests: XCTestCase {
    @MainActor func testTheDemoFitsItsPlantedEdgesIntoMapsThatShowWhereEachIs() async throws {
        let demo = try DemoDocuments.eels()
        let core = try XCTUnwrap(demo.coreLoss, "the demo carries a core loss")
        XCTAssertEqual(core.channels, DemoDocuments.Truth.eelsCoreChannels)
        let session = EELSSession()
        await session.bind(demo).value
        await session.settled()
        session.setConvolveLowLoss(false)
        for edge in [CoreLossEdge.carbonK, .nitrogenK, .oxygenK] { session.toggleEdge(edge) }
        await session.fit()?.value
        await session.settled()
        XCTAssertNotNil(session.model, session.failure ?? session.fitRefusal ?? "no fit")

        let side = DemoDocuments.Truth.eelsSide
        func value(_ id: String, x: Int, y: Int) throws -> Double {
            try XCTUnwrap(session.modelTiles.first { $0.id == id }, "\(id) in \(session.modelTiles.map(\.id))").values[y * side + x]
        }
        /// The mean over a 3 x 3 block, so the counts' noise does not decide the test.
        func mean(_ id: String, x: Int, y: Int) throws -> Double {
            var sum = 0.0
            for j in 0..<3 { for i in 0..<3 { sum += try value(id, x: x + i, y: y + j) } }
            return sum / 9
        }
        XCTAssertGreaterThan(try mean("edge-O-K1", x: 7, y: 7), 4 * abs(try mean("edge-O-K1", x: 13, y: 0)), "oxygen in the central disc")
        XCTAssertGreaterThan(try mean("edge-N-K1", x: 7, y: 0), 4 * abs(try mean("edge-N-K1", x: 7, y: 13)), "nitrogen in the top half")
        // The carbon map has structure (#1352): the film is twice as thick over its first columns. Red before: carbon alike everywhere.
        let thick = try mean("edge-C-K1", x: 1, y: 12), thin = try mean("edge-C-K1", x: 12, y: 12)
        XCTAssertEqual(thick / thin, 2, accuracy: 0.2, "the thick film's carbon over the thin one's")
    }

    /// The demo's core loss is counted, not computed (#1352): whole counts that scatter about their neighbours, and a fit whose reduced χ² is
    /// one a microscopist believes. Red before: noise-free counts, χ²/dof 2e-24.
    @MainActor func testTheCoreLossCarriesCountingNoise() async throws {
        let demo = try DemoDocuments.eels()
        let core = try XCTUnwrap(demo.coreLoss)
        XCTAssertEqual(try XCTUnwrap(DemoDocuments.eels().coreLoss).counts, core.counts, "the same counts on every open")
        XCTAssertTrue(core.counts.allSatisfy { $0 >= 0 && $0 == $0.rounded() }, "whole counts")
        // Two pixels of the same planted amounts differ by the noise of two counts: Σ(a − b)² / (a + b) is about one per channel.
        func spectrum(x: Int, y: Int) -> ArraySlice<Double> {
            let start = (y * core.nx + x) * core.channels
            return core.counts[start..<(start + core.channels)]
        }
        let scatter = zip(spectrum(x: 13, y: 14), spectrum(x: 14, y: 14)).map { ($0 - $1) * ($0 - $1) / ($0 + $1) }.reduce(0, +) / Double(core.channels)
        XCTAssertEqual(scatter, 1, accuracy: 0.25, "counting noise")

        let session = EELSSession()
        await session.bind(demo).value
        await session.settled()
        session.toggleEdge(.carbonK)
        await session.run().value
        await session.settled()
        let chi = try XCTUnwrap(session.resultQuality?.reducedChiSquared, session.failure ?? session.fitRefusal ?? "no fit quality")
        XCTAssertGreaterThan(chi, 0.3)
    }

    /// The shipped demo fits at the room's defaults with one Run (walk 2026-11-26). Its low loss is 0.25 eV per channel and its core loss 1 eV, and
    /// exSpy's model refuses a low loss of another dispersion; Convolve stays on by default, so the room fits without the low loss and says why,
    /// rather than sending the pair to the kit to be refused. Red before: Run was refused ("the convolution would shift the edges"), no model.
    @MainActor func testTheDemoFitsAtTheDefaultsWithOneRun() async throws {
        let session = EELSSession()
        await session.bind(try DemoDocuments.eels()).value
        await session.settled()
        XCTAssertTrue(session.convolveLowLoss, "Convolve is on by default")
        let why = try XCTUnwrap(session.convolveBlocker, "the demo's two dispersions differ")
        XCTAssertTrue(why.contains("0.25 eV") && why.contains("1 eV"), why)
        XCTAssertFalse(session.effectiveConvolve)
        session.toggleEdge(.carbonK)
        await session.run().value
        await session.settled()
        XCTAssertNil(session.failure)
        XCTAssertNil(session.fitRefusal)
        XCTAssertNotNil(session.model, "one Run fits the demo at its defaults")
        XCTAssertEqual(session.fitState, .current)
        // A second edge stales the fit; Run fits again.
        session.toggleEdge(.oxygenK)
        XCTAssertTrue(session.canRun)
        await session.run().value
        await session.settled()
        XCTAssertEqual(session.fitState, .current, session.failure ?? "")
    }

    /// The energy axis never prints "-0": the first tick of a window just below zero is +0. Red before: -0.0, read "-0".
    func testTheEnergyAxisHasNoNegativeZero() {
        let ticks = EELSOneAxis.ticks(in: -2.5 ... 20)
        let zero = ticks.first { $0 == 0 }
        XCTAssertEqual(zero?.sign, .plus, "\(ticks)")
        XCTAssertFalse(ticks.map { EELSRoomFormat.sig($0, 5) }.contains("-0"))
    }
}
