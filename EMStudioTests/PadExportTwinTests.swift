//
//  PadExportTwinTests.swift
//  The iPad's CSV exports against the Mac app: the marks, the pixel size set by hand and the databar's switch are read back from each file the
//  iPad app wrote, the Mac app opens the same image by its own open, measures the same marks and writes its own CSV, and the two agree line
//  by line, every number to the last digit. Not for this folder: tables with FFT spots, frames of a stack, files without the image's name. Opt-in: $EMS_PAD_EXPORTS is a folder of CSVs the iPad app wrote (tools/runner), profiles and
//  tables of all measurements; the images they name are found below $MACEM_DATA.
//

import Foundation
import ImagoCore
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class PadExportTwinTests: XCTestCase {
    @MainActor private var kept: [OpenItems] = []

    /// Red under: another pixel at a line's end, another width or scale, samples of the display window, or an export of its own on iPad.
    @MainActor func testEveryProfileTheIPadWroteIsTheMacsOwn() async throws {
        for (pad, name) in try exports(ofResults: false) {
            func point(_ key: String) throws -> ImagePoint {
                let numbers = try header(key, in: pad).matches(of: /[xy]=(-?[0-9.e+-]+)/).compactMap { Double($0.output.1) }
                return ImagePoint(x: try XCTUnwrap(numbers.first), y: try XCTUnwrap(numbers.last))
            }
            let item = try await opened(as: pad)
            let mark = ImageMark(kind: .profile, points: [try point("start"), try point("end")],
                                 width: try XCTUnwrap(Int(try header("width", in: pad).prefix { $0.isNumber })))
            XCTAssertNil(item.measurements.add(mark, on: try XCTUnwrap(item.session.image)))
            item.measurements.selection = mark.id
            let snapshot = try XCTUnwrap(ExportSnapshot.profileSnapshot(of: item, software: try header("software", in: pad)))
            let written = try folderOfThisTest().appendingPathComponent("profile.csv")
            try await snapshot.write(to: written)
            let mac = try lines(of: written)
            XCTAssertEqual(comparable(pad), comparable(mac), name)
            XCTAssertGreaterThan(mac.count { !$0.hasPrefix("#") }, 20)
        }
    }

    /// Red under: a mark left out or named another way, a length in another scale, or an export of its own on iPad.
    @MainActor func testEveryTableOfMeasurementsTheIPadWroteIsTheMacsOwn() async throws {
        for (pad, name) in try exports(ofResults: true) {
            let item = try await opened(as: pad)
            let image = try XCTUnwrap(item.session.image)
            // group,id,label,quantity,value,…: no comma stands in a mark's first five cells.
            var ids: [String] = [], cells: [String: [String: Double]] = [:]
            for line in pad.filter({ $0.hasPrefix("marks,") }) {
                let row = line.components(separatedBy: ",")
                if cells[row[1]] == nil { ids.append(row[1]) }
                cells[row[1], default: [:]][row[3]] = Double(row[4])
            }
            XCTAssertFalse(ids.isEmpty, name)
            for id in ids {
                let row = try XCTUnwrap(cells[id])
                let points = (1...3).compactMap { n in row["x\(n)"].flatMap { x in row["y\(n)"].map { ImagePoint(x: x, y: $0) } } }
                let kind: ImageMark.Kind = points.count == 3 ? .angle : row["width"] == nil ? .distance : .profile
                let uuid = try XCTUnwrap(UUID(uuidString: String(id.dropFirst("mark:".count))), id)
                XCTAssertNil(item.measurements.add(ImageMark(id: uuid, kind: kind, points: points, width: Int(row["width"] ?? 1)), on: image))
            }
            let snapshot = try XCTUnwrap(ExportSnapshot.resultsSnapshot(of: item, software: try header("software", in: pad)))
            let written = try folderOfThisTest().appendingPathComponent("results.csv")
            try await snapshot.write(to: written)
            XCTAssertEqual(comparable(pad), comparable(try lines(of: written)), name)
        }
    }

    // MARK: What the iPad wrote

    private func exports(ofResults isResults: Bool) throws -> [(lines: [String], name: String)] {
        guard let folder = ProcessInfo.processInfo.environment["EMS_PAD_EXPORTS"] else { throw XCTSkip("$EMS_PAD_EXPORTS names no folder") }
        let files = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "csv" }
            .map { (lines: try lines(of: $0), name: $0.lastPathComponent) }
            .filter { file in file.lines.contains { $0.hasPrefix(isResults ? "# session: " : "# start: ") } }
        XCTAssertFalse(files.isEmpty, "no \(isResults ? "table of measurements" : "profile") in \(folder)")
        return files
    }

    private func lines(of file: URL) throws -> [String] { try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n") }

    private func header(_ key: String, in lines: [String]) throws -> String {
        String(try XCTUnwrap(lines.first { $0.hasPrefix("# \(key): ") }, key).dropFirst(key.count + 4))
    }

    /// Without the methods record, which names the app's build and the time, and with one sentence for every scale set by hand: it rounds the
    /// line it came from, so the scale itself is taken from the header, where it is exact.
    /// A table's last cell goes too: a mark's node is numbered in the order of the steps, Set Scale's and those undone among them.
    private func comparable(_ lines: [String]) -> [String] {
        lines.filter { !$0.hasPrefix("# methods") }.map { $0.hasPrefix("marks,") ? String($0[..<($0.lastIndex(of: ",") ?? $0.endIndex)]) : $0 }.map { $0.replacing(/set by hand from a line of .+? px = .+? [pnµm]m\b/, with: "set by hand") }
    }

    /// The image the file names, opened by the Mac app, with the databar and the scale it was measured with on iPad.
    @MainActor private func opened(as pad: [String]) async throws -> OpenItem {
        let name = try header("file", in: pad)
        let source = try XCTUnwrap(["public/zenodo-10609594", "public/dryad-D1SP93", "sem-public/zenodo-7497682-ni-gain"]
            .map { URL(fileURLWithPath: RealDataFolder.path).appending(path: $0).appending(path: name) }
            .first { FileManager.default.fileExists(atPath: $0.path) }, name)
        let items = OpenItems(identify: { FileIdentity(path: $0.path) }, reader: AppState.read(_:))
        kept.append(items)
        items.open(urls: [source])
        await items.settled()
        let item = try XCTUnwrap(items.items.first)
        let height = try XCTUnwrap(Int(try header("image", in: pad).split(separator: " ")[2]))
        if height != item.session.image?.height { await item.setKeepsDatabar(true)?.value }
        XCTAssertEqual(item.session.image?.height, height, name)
        if pad.contains(where: { $0.contains("set by hand from a line of") }) {
            let scale = try header("x scale", in: pad).split(separator: " ")
            XCTAssertNil(item.setScale(try XCTUnwrap(HandScale(pixels: 1, length: try XCTUnwrap(Double(scale[0])), unit: String(scale[1])))))
        }
        return item
    }
}
