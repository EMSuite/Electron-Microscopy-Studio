//
//  PadExportTwinTests.swift
//  The iPad's profile exports against the Mac app: the ends and the width are read back from each CSV the iPad app wrote, the Mac app opens
//  the same file by its own open, measures the same line and writes its own CSV, and the two agree line by line, every number to the last
//  digit. Opt-in: $EMS_PAD_EXPORTS is a folder of CSVs the iPad app wrote (tools/runner), the files they name are found below $MACEM_DATA.
//

import Foundation
import ImagoCore
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class PadExportTwinTests: XCTestCase {
    @MainActor func testEveryProfileTheIPadWroteIsTheMacsOwn() async throws {
        guard let folder = ProcessInfo.processInfo.environment["EMS_PAD_EXPORTS"] else { throw XCTSkip("$EMS_PAD_EXPORTS names no folder") }
        let files = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil).filter { $0.pathExtension == "csv" }
        XCTAssertFalse(files.isEmpty)
        for file in files {
            let pad = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            func header(_ key: String) throws -> String { String(try XCTUnwrap(pad.first { $0.hasPrefix("# \(key): ") }, key).dropFirst(key.count + 4)) }
            func point(_ key: String) throws -> ImagePoint {
                let numbers = try header(key).matches(of: /[xy]=(-?[0-9.e+-]+)/).compactMap { Double($0.output.1) }
                return ImagePoint(x: try XCTUnwrap(numbers.first), y: try XCTUnwrap(numbers.last))
            }
            let name = try header("file")
            let source = try XCTUnwrap(["public/zenodo-10609594", "public/dryad-D1SP93", "sem-public/zenodo-7497682-ni-gain"]
                .map { URL(fileURLWithPath: RealDataFolder.path).appending(path: $0).appending(path: name) }
                .first { FileManager.default.fileExists(atPath: $0.path) }, name)

            let image = try AppState.decode(source).0
            let measurements = ImageMeasurements()
            let mark = ImageMark(kind: .profile, points: [try point("start"), try point("end")], width: try XCTUnwrap(Int(try header("width").prefix { $0.isNumber })))
            XCTAssertNil(measurements.add(mark, on: image))
            measurements.selection = mark.id
            let snapshot = try XCTUnwrap(ExportSnapshot.profileSnapshot(image: image, url: source, measurements: measurements, software: try header("software")))
            let written = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).csv")
            try await snapshot.write(to: written)
            let mac = try String(contentsOf: written, encoding: .utf8).components(separatedBy: "\n")
            // The methods record names the app's build and the time; the numbers are in the other lines.
            XCTAssertEqual(pad.filter { !$0.hasPrefix("# methods") }, mac.filter { !$0.hasPrefix("# methods") }, name)
            XCTAssertGreaterThan(mac.count { !$0.hasPrefix("#") }, 20)
        }
    }
}
