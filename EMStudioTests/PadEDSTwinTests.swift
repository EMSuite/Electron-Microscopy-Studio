//
//  PadEDSTwinTests.swift
//  The iPad's EDS exports against the Mac app: the Mac opens the same file, finds the elements by its own Auto ID, quantifies the whole map and
//  makes its own table and spectrum, and each is the iPad's file to the last character, but for the number of steps the solver took: the two systems
//  round differently in the last bits, below every number written. Not for this folder: a table of a region, or after a
//  change of the elements or the method. Opt-in: $EMS_PAD_EXPORTS is a folder of CSVs the iPad app wrote (tools/runner); the files they were
//  made of are in $MACEM_DATA/stem-edx.
//

import Foundation
import ShellEDXModel
import SpectroCore
import TEMCore
import XCTest
@testable import EMStudio

nonisolated final class PadEDSTwinTests: XCTestCase {
    /// Red under: another method, another set of elements or another spectrum on iPad.
    @MainActor func testEveryTableAndSpectrumTheIPadWroteIsTheMacsOwn() async throws {
        guard let folder = ProcessInfo.processInfo.environment["EMS_PAD_EXPORTS"] else { throw XCTSkip("$EMS_PAD_EXPORTS names no folder") }
        let tables = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil).filter { $0.pathExtension == "csv" }
        let sources = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: RealDataFolder.path + "/stem-edx"), includingPropertiesForKeys: nil)
        var compared = 0
        for source in sources where source.pathExtension == "emd" {
            let mine = tables.filter { $0.lastPathComponent.hasPrefix(source.deletingPathExtension().lastPathComponent.replacing(" ", with: "_")) }
            guard !mine.isEmpty else { continue }
            let session = EDXSession(host: .macTEM)
            await session.bind(try await Task.detached { try EDXOpening.open(url: source) }.value).value
            await session.settled()
            await session.quantify()?.value
            await session.settled()
            let table = try XCTUnwrap(session.resultsCSV, session.fitFailure ?? ""), spectrum = try XCTUnwrap(session.spectrumCSV)
            for file in mine {
                let pad = try String(contentsOf: file, encoding: .utf8)
                let mac = pad.contains("\nenergy_keV,counts\n") ? spectrum : table
                XCTAssertEqual(pad.replacing(/[0-9]+ iterations/, with: ""), mac.replacing(/[0-9]+ iterations/, with: ""), file.lastPathComponent)
                compared += 1
            }
        }
        XCTAssertGreaterThanOrEqual(compared, 2, "a table and a spectrum in \(folder)")
    }
}
