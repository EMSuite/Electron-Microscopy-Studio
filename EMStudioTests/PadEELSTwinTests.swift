//
//  PadEELSTwinTests.swift
//  The iPad's EELS exports against the Mac app: the Mac opens the same file, picks C K, N K and O K, ends the signal window of O K at 570 eV as the
//  play on iPad did, runs, and makes its own tables of the edges, the spectrum and the thickness of every pixel. Text and layout must be equal,
//  each number to one part in a million: the two systems round differently in the last bits. Not for this folder: a region or MLLS.
//  Opt-in: $EMS_PAD_EXPORTS is a folder of CSVs the iPad app wrote (tools/runner), made of 142_STEM SI.dm4 in $MACEM_DATA/eels.
//

import Foundation
import SpectroEELS
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class PadEELSTwinTests: XCTestCase {
    /// Red under: another window, another method or another alignment on iPad.
    @MainActor func testEveryTableTheIPadWroteIsTheMacsOwn() async throws {
        guard let folder = ProcessInfo.processInfo.environment["EMS_PAD_EXPORTS"] else { throw XCTSkip("$EMS_PAD_EXPORTS names no folder") }
        let session = EELSSession(), url = URL(fileURLWithPath: RealDataFolder.path + "/eels/EELS_1/SI data (1)(9)/142_STEM SI.dm4")
        session.bind(try await Task.detached { try EELSOpening.open(url: url) }.value)
        await session.settled()
        for title in ["C K", "N K", "O K"] {
            session.toggleEdge(try XCTUnwrap(session.offeredEdges.first { EELSFitCompute.title($0) == title }, title))
        }
        let oxygen = try XCTUnwrap(session.pickedEdges.last), core = try XCTUnwrap(session.plot?.core), windows = session.windows(for: oxygen)
        session.setWindows(windows.moved(.signalUpper, by: 570 - windows.signal.upperBound, within: core.range), for: oxygen)
        await session.run().value
        await session.settled()
        let own = [" results": try XCTUnwrap(session.resultsCSV, session.failure ?? ""), " spectrum": try XCTUnwrap(session.spectrumCSV),
                   " thickness": try XCTUnwrap(session.diagnosticsCSV)]
        for (tail, mac) in own {
            let file = URL(fileURLWithPath: folder).appendingPathComponent("142_STEM SI\(tail).csv")
            try compare(String(contentsOf: file, encoding: .utf8), mac, file.lastPathComponent)
        }
    }

    private func compare(_ pad: String, _ mac: String, _ name: String) throws {
        // The export writes its methods record above the session's table, on the Mac too.
        let pads = pad.split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.hasPrefix("# methods: ") }, macs = mac.split(separator: "\n", omittingEmptySubsequences: false)
        XCTAssertEqual(pads.count, macs.count, name)
        var numbers = 0, worst = 0.0, unequal: [String] = []
        for (mine, theirs) in zip(pads, macs) where mine != theirs {
            let a = mine.split(separator: ",", omittingEmptySubsequences: false), b = theirs.split(separator: ",", omittingEmptySubsequences: false)
            guard a.count == b.count, !mine.hasPrefix("#") else { unequal.append("\(mine) | \(theirs)"); continue }
            for (x, y) in zip(a, b) where x != y {
                guard let x = Double(x), let y = Double(y) else { unequal.append("\(mine) | \(theirs)"); continue }
                numbers += 1
                worst = max(worst, abs(x - y) / max(abs(x), abs(y)))
            }
        }
        print("PADEELS \(name): \(pads.count) lines, \(numbers) numbers differ, by \(worst) at the most")
        XCTAssertEqual(unequal.prefix(5), [], name)
        XCTAssertLessThan(worst, 1e-6, name)
    }
}
