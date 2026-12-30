//
//  PadParticlesTwinTests.swift
//  The iPad's particles against the Mac app: the settings are read back from each particles CSV the iPad app wrote, the Mac app opens the same
//  image by its own open, looks for the particles with them and writes its own CSV, and the two are the same file but for the methods record,
//  which names the app's build and the time. Opt-in: $EMS_PAD_PARTICLES is a folder of CSVs the iPad app wrote (tools/runner), each with
//  Otsu's level; the images they name are found below $MACEM_DATA.
//

import Foundation
import ImagoCore
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class PadParticlesTwinTests: XCTestCase {
    @MainActor private var kept: [OpenItems] = []

    /// Red under: another pixel in the region, another threshold or split, a length in another scale, or an export of its own on iPad.
    @MainActor func testEveryTableOfParticlesTheIPadWroteIsTheMacsOwn() async throws {
        guard let folder = ProcessInfo.processInfo.environment["EMS_PAD_PARTICLES"] else { throw XCTSkip("$EMS_PAD_PARTICLES names no folder") }
        let files = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil).filter { $0.pathExtension == "csv" }
        XCTAssertFalse(files.isEmpty)
        for file in files {
            let pad = try Self.lines(String(contentsOf: file, encoding: .utf8))
            let name = try XCTUnwrap(try XCTUnwrap(pad.first).firstMatch(of: /file: (.+)$/)).output.1
            let source = try XCTUnwrap(["public/zenodo-10609594", "public/dryad-D1SP93", "sem-public/zenodo-7497682-ni-gain", "tem"]
                .map { URL(fileURLWithPath: RealDataFolder.path).appending(path: $0).appending(path: String(name)) }
                .first { FileManager.default.fileExists(atPath: $0.path) }, String(name))
            let items = OpenItems(identify: { FileIdentity(path: $0.path) }, reader: AppState.read(_:))
            kept.append(items)
            items.open(urls: [source])
            await items.settled()
            let item = try XCTUnwrap(items.items.first), image = try XCTUnwrap(item.session.image)
            let settings = try Self.settings(pad.joined(separator: "\n"))
            item.particles.setSettings { $0 = settings }
            await item.particles.analyse(image: image, databarRows: item.databarRowsLeftOut).value
            let report = try XCTUnwrap(item.particles.report, item.particles.failure ?? "")
            let mac = Self.lines(ExportSnapshot.particlesCSV(report, image: image, openItems: items))
            XCTAssertEqual(pad, mac, String(name))
            XCTAssertGreaterThan(mac.count { !$0.hasPrefix("#") }, 5, "particles to compare")
        }
    }

    private static func lines(_ text: String) -> [String] { text.components(separatedBy: "\n").filter { !$0.hasPrefix("# methods") } }

    /// The settings as the CSV's first lines say them. A level set by hand is rounded there, so only Otsu's can be found again.
    private static func settings(_ text: String) throws -> ParticleSettings {
        var settings = ParticleSettings()
        let line = try XCTUnwrap(text.firstMatch(of: /# threshold: (bright|dark) objects, (Otsu|fraction).*smoothing sigma ([0-9.]+) px, connectivity ([0-9]+), minimum area ([0-9]+) px/)).output
        XCTAssertEqual(line.2, "Otsu")
        settings.method = .otsu
        settings.polarity = try XCTUnwrap(ParticleSettings.Polarity(rawValue: String(line.1)))
        settings.sigma = try XCTUnwrap(Double(line.3))
        settings.connectivity = try XCTUnwrap([.four, .eight].first { "\($0.rawValue)" == line.4 })
        settings.minimumArea = try XCTUnwrap(Int(line.5))
        settings.region = text.firstMatch(of: /region analysed x ([0-9]+) y ([0-9]+) ([0-9]+) x ([0-9]+) px/).flatMap { found in
            guard let col = Int(found.output.1), let row = Int(found.output.2), let width = Int(found.output.3), let height = Int(found.output.4) else { return nil }
            return PixelCrop(row: row, col: col, height: height, width: width)
        }
        let distance = text.firstMatch(of: /smallest distance between centres ([0-9]+) px/).flatMap { Int($0.output.1) }
        settings.splitsTouching = distance != nil
        if let distance { settings.minimumCentreDistance = distance }
        settings.leavesOutEdge = text.contains("edge particles left out: yes")
        return settings
    }
}
