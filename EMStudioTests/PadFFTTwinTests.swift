//
//  PadFFTTwinTests.swift
//  The iPad's spots against the Mac app: the region is read back from each spots CSV the iPad app wrote, the Mac app opens the same file by
//  its own open, transforms the same region, finds its spots at the same defaults, measures the bins the finger touched beside them and
//  writes its own CSV. The two agree line by line, every number to the last digit. Opt-in: $EMS_PAD_SPOTS is a folder of spots CSVs of runs in
//  which no found spot was removed (tools/runner); the files they name are found below $MACEM_DATA.
//

import Foundation
import ImagoCore
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class PadFFTTwinTests: XCTestCase {
    /// A row without its first column: after a touched spot was removed the iPad's numbers have a gap that the Mac's do not.
    private func row(_ line: String) -> String { line.split(separator: ",", maxSplits: 1).last.map(String.init) ?? line }

    /// Red under: another pixel in the region, a finder at other settings, a touch read as another bin, or an export of its own on iPad.
    @MainActor func testEverySpotTheIPadWroteIsTheMacsOwn() async throws {
        guard let folder = ProcessInfo.processInfo.environment["EMS_PAD_SPOTS"] else { throw XCTSkip("$EMS_PAD_SPOTS names no folder") }
        let files = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil).filter { $0.pathExtension == "csv" }
        XCTAssertFalse(files.isEmpty)
        for file in files {
            let pad = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n").filter { !$0.isEmpty }
            func header(_ key: String) throws -> String { String(try XCTUnwrap(pad.first { $0.hasPrefix("# \(key): ") }, key).dropFirst(key.count + 4)) }
            let name = try header("file")
            let source = try XCTUnwrap(["public/zenodo-10609594", "public/dryad-D1SP93", "sem-public/zenodo-7497682-ni-gain"]
                .map { URL(fileURLWithPath: RealDataFolder.path).appending(path: $0).appending(path: name) }
                .first { FileManager.default.fileExists(atPath: $0.path) }, name)
            let image = try AppState.decode(source).0
            let analysis = FFTAnalysis()
            analysis.show(image, contentVersion: 1)
            // "region 256 x 256 px at (812, 404) (column, row of its top-left pixel)", or "the whole image, …".
            let subject = try header("subject")
            if let at = subject.firstMatch(of: /^region (\d+) x (\d+) px at \((\d+), (\d+)\)/)?.output {
                analysis.setRegion(PixelCrop(row: try XCTUnwrap(Int(at.4)), col: try XCTUnwrap(Int(at.3)), height: try XCTUnwrap(Int(at.2)), width: try XCTUnwrap(Int(at.1))), committed: true)
            } else {
                XCTAssertTrue(subject.hasPrefix("the whole image"), subject)
            }
            try await waitUntil("the transform of \(name)", seconds: 60) { analysis.isSpectrumCurrent }
            await analysis.findSpots().value
            let clicked = pad.filter { !$0.hasPrefix("#") }.dropFirst().compactMap { line -> (row: Int, col: Int)? in
                let cells = line.split(separator: ",")
                guard cells.count == 13, let col = Int(cells[11]), let row = Int(cells[12]) else { return nil }
                return (row, col)
            }
            for bin in clicked { analysis.measureSpot(row: bin.row, col: bin.col) }
            try await waitUntil("the spots of \(name)", seconds: 60) {
                analysis.spots.allSatisfy { if case .measuring = $0.outcome { false } else { true } }
            }
            let snapshot = try XCTUnwrap(ExportSnapshot.spotsSnapshot(image: image, url: source, analysis: analysis, software: try header("software")))
            let written = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).csv")
            try await snapshot.write(to: written)
            let mac = try String(contentsOf: written, encoding: .utf8).components(separatedBy: "\n").filter { !$0.isEmpty }
            // The methods record names the app's build and the time; the numbers are in the other lines.
            XCTAssertEqual(pad.filter { $0.hasPrefix("#") && !$0.hasPrefix("# methods") }, mac.filter { $0.hasPrefix("#") && !$0.hasPrefix("# methods") }, name)
            XCTAssertEqual(pad.filter { !$0.hasPrefix("#") }.map(row), mac.filter { !$0.hasPrefix("#") }.map(row), name)
            XCTAssertEqual(clicked.count, mac.count { !$0.hasPrefix("#") } - 1, "a row of the iPad's file was not read")
        }
    }
}
