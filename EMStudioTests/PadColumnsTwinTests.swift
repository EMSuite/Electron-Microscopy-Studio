//
//  PadColumnsTwinTests.swift
//  The iPad's atom columns against the Mac app: the Mac app opens the same image by its own open, looks for the columns with the settings a new
//  image has, takes the reference from the strain's file, and writes its own three tables. Each is the iPad's file, its numbers to the last bits, but
//  for the methods record, which names the app's build and the time. Opt-in: $EMS_PAD_COLUMNS is a folder with the CSVs the iPad app wrote (tools/runner), nothing
//  changed by hand, and the image they name.
//

import Foundation
import ImagoCore
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class PadColumnsTwinTests: XCTestCase {
    /// Red under: other settings, another direction or reference, a length in another scale, or an export of its own on iPad.
    @MainActor func testEveryTableOfColumnsTheIPadWroteIsTheMacsOwn() async throws {
        guard let path = ProcessInfo.processInfo.environment["EMS_PAD_COLUMNS"] else { throw XCTSkip("$EMS_PAD_COLUMNS names no folder") }
        let folder = URL(fileURLWithPath: path)
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "csv" }
        var compared: Set<ColumnTableFile> = []
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8), pad = Self.lines(text)
            let name = String(try XCTUnwrap(try XCTUnwrap(pad.first).firstMatch(of: /file: (.+)$/)).output.1)
            let table: ColumnTableFile = text.contains("# strain as a fraction") ? .strain : text.contains("# along: step") ? .distances : .columns
            let items = OpenItems(identify: { FileIdentity(path: $0.path) }, reader: AppState.read(_:))
            items.open(urls: [folder.appending(path: name)])
            await items.settled()
            let item = try XCTUnwrap(items.items.first), columns = item.columns
            columns.find()
            await columns.settled()
            XCTAssertNotNil(columns.report, columns.failure ?? "")
            columns.setShow(table == .strain ? .strain : table == .distances ? .distances : .columns)
            if table == .strain { columns.setReference(Self.reference(text)) }
            await columns.settled()
            let mac = Self.lines(try XCTUnwrap(ExportSnapshot.columnsCSV(table, of: item), "\(table)"))
            XCTAssertGreaterThan(mac.count { !$0.hasPrefix("#") }, 100, "columns to compare")
            XCTAssertEqual(pad.count, mac.count, file.lastPathComponent)
            XCTAssertEqual(zip(pad, mac).first { !Self.agree($0, $1) }.map { "\($0)\n\($1)" }, nil, file.lastPathComponent)
            compared.insert(table)
        }
        XCTAssertEqual(compared, Set(ColumnTableFile.allCases), "one file of each table")
    }

    private static func lines(_ text: String) -> [String] { text.components(separatedBy: "\n").filter { !$0.hasPrefix("# methods") } }

    /// The same words, and numbers equal to the last bits: two compilers may order a sum differently.
    private static func agree(_ pad: String, _ mac: String) -> Bool {
        if pad == mac { return true }
        let separators = CharacterSet(charactersIn: ", ")
        let ours = pad.components(separatedBy: separators), theirs = mac.components(separatedBy: separators)
        return ours.count == theirs.count && zip(ours, theirs).allSatisfy { one, other in
            if one == other { return true }
            guard let a = Double(one), let b = Double(other) else { return false }
            return abs(a - b) <= 1e-10 * max(1, abs(b))
        }
    }

    private static func reference(_ text: String) -> PixelCrop? {
        text.firstMatch(of: /# reference: x ([0-9]+), y ([0-9]+) . ([0-9]+) . ([0-9]+) px/).flatMap { found in
            guard let col = Int(found.output.1), let row = Int(found.output.2), let width = Int(found.output.3), let height = Int(found.output.4) else { return nil }
            return PixelCrop(row: row, col: col, height: height, width: width)
        }
    }
}
