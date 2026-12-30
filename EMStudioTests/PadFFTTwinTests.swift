//
//  PadFFTTwinTests.swift
//  The iPad's spots against the Mac app: the region is read back from each spots CSV the iPad app wrote, the Mac app opens the same file by
//  its own open, transforms the same region, finds its spots at the same defaults, measures the bins the finger touched beside them and
//  writes its own CSV. The two agree line by line: words, bins and flags exactly, measured numbers to 1e-7 (`differences`). Opt-in: $EMS_PAD_SPOTS is a folder of spots CSVs of runs in
//  which no found spot was removed (tools/runner); the files they name are found below $MACEM_DATA.
//

import Foundation
import ImagoCore
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class PadFFTTwinTests: XCTestCase {
    /// How far a measured number may lie from the Mac's, relative. Not zero: the transform comes from the system's own library, and the
    /// iPad's is another build of it, the likely reason. Seen on 29 December 2026: three files equal to the last digit, and in a fourth, whose box of 224 px is no
    /// power of two, d off by up to 2.0e-9 and qx by up to 1.2e-8. No screen shows a digit of that size; another pixel in the box or
    /// another bin moves a number far more.
    private static let tolerance = 1e-7

    /// What differs between two rows of spots, by column of `SpotsCSV`. The first column is left out: after a touched spot was removed the
    /// iPad's numbers have a gap that the Mac's do not. qx and qy are held against |q|: on an axis one of them is nearly zero, and a
    /// difference relative to itself says nothing there. Every other column (mask, neighbour, the bin touched) is equal or it differs.
    private static func differences(_ pad: String, _ mac: String) -> [String] {
        let ours = pad.components(separatedBy: ","), theirs = mac.components(separatedBy: ",")
        guard ours.count == 13, theirs.count == 13 else { return pad == mac ? [] : ["\(pad) is not \(mac)"] }
        let measured: Set = [1, 2, 5, 6, 7, 8, 9, 10], components: Set = [7, 8]
        return (1..<13).compactMap { column in
            let a = ours[column], b = theirs[column]
            if a == b { return nil }
            if measured.contains(column), let x = Double(a), let y = Double(b), let q = Double(theirs[6]),
               abs(x - y) <= tolerance * abs(components.contains(column) ? q : y) { return nil }
            return "column \(column + 1): \(a) is not \(b)"
        }
    }

    /// Red under: a tolerance on a bin or a flag, one wide enough for another peak, or one that a spot on an axis breaks.
    func testOnlyAMeasuredNumberMayDifferAndOnlyInItsLastDigits() {
        let mac = "3,2.35,4.25,1,0,0.235,4.25,0.0001,4.25,112.01,140.5,112,141"
        XCTAssertEqual(Self.differences("4,2.350000004,4.25,1,0,0.2350000004,4.25,0.00010001,4.25,112.0100001,140.5,112,141", mac), [])
        for (column, other) in [(2, "2.350001"), (4, "0"), (5, "1"), (6, "0.2350001"), (8, "0.000101"), (10, "112.0101"), (12, "113"), (13, "nan")] {
            var cells = mac.components(separatedBy: ",")
            cells[column - 1] = other
            XCTAssertEqual(Self.differences(cells.joined(separator: ","), mac).count, 1, "column \(column)")
        }
        XCTAssertEqual(Self.differences("3,2.35", mac).count, 1)
    }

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
            let ours = pad.filter { !$0.hasPrefix("#") }, theirs = mac.filter { !$0.hasPrefix("#") }
            XCTAssertEqual(ours.count, theirs.count, name)
            XCTAssertEqual(ours.first, theirs.first, name)
            for (line, macs) in zip(ours, theirs).dropFirst() {
                XCTAssertEqual(Self.differences(line, macs), [], "\(name), spot \(line.prefix { $0 != "," })")
            }
            XCTAssertEqual(clicked.count, mac.count { !$0.hasPrefix("#") } - 1, "a row of the iPad's file was not read")
        }
    }
}
