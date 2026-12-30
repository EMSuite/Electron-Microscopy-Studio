//
//  ExportedTablesTests.swift
//  The tables a person exports hold the numbers the tables on screen show (plan row 3.5): each file's cells, read back and written as the
//  screen writes them in German, are the screen's own cells. The files and what the screen showed (`shown.tsv`) go to the folder
//  $EMS_EXPORTED_FILES when it is set, for `tools/lib/check_exports.py`, which reads them as a script would, without any of the app's code:
//
//      TEST_RUNNER_EMS_EXPORTED_FILES=/tmp/exports xcodebuild test ... -only-testing:EMStudioTests/ExportedTablesTests
//      python3 tools/lib/check_exports.py /tmp/exports --shown /tmp/exports/shown.tsv
//

import DiffractoCore
import DiffractoGeometry
import Foundation
import TEMBase
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class ExportedTablesTests: XCTestCase {
    private static let german = Locale(identifier: "de_DE")

    /// One column: its name in the file, the texts on screen row by row, and how the screen writes a number of that column.
    private struct Column {
        let name: String
        let shown: [String]
        let written: (Double) -> String
    }

    /// The cells of one line, a quoted one (`"{333}, {511}"`) kept whole; no planted cell holds a quotation mark.
    private func cells(_ line: Substring) -> [String] {
        line.split(separator: "\"", omittingEmptySubsequences: false).enumerated().reduce(into: [""]) { out, part in
            let pieces = part.offset.isMultiple(of: 2) ? part.element.split(separator: ",", omittingEmptySubsequences: false) : [part.element]
            out[out.count - 1] += pieces[0]
            out += pieces.dropFirst().map(String.init)
        }
    }

    /// Reads `text` back and compares it with the screen, then hands both to the folder.
    private func check(_ text: String, as file: String, _ columns: [Column]) throws {
        let lines = text.split(separator: "\n").filter { !$0.hasPrefix("#") }.map(cells)
        let names = try XCTUnwrap(lines.first)
        for column in columns {
            let at = try XCTUnwrap(names.firstIndex(of: column.name), "\(file): \(column.name)")
            let read = lines.dropFirst().map { cells in Double(cells[at]).map(column.written) ?? UnitDisplay.noValue }
            XCTAssertEqual(read, column.shown, "\(file): \(column.name)")
            XCTAssertTrue(column.shown.contains { $0 != UnitDisplay.noValue }, "\(file): \(column.name) shows no number")
        }
        guard let path = ProcessInfo.processInfo.environment["EMS_EXPORTED_FILES"] else { return }
        let folder = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: folder.appending(path: file))
        let list = folder.appending(path: "shown.tsv")
        let others = ((try? String(contentsOf: list, encoding: .utf8)) ?? "").split(separator: "\n").filter { !$0.hasPrefix("\(file)\t") }
        let own = columns.flatMap { column in column.shown.filter { $0 != UnitDisplay.noValue }.map { "\(file)\t\(column.name)\t\($0)" } }
        try Data(((others.map(String.init) + own).joined(separator: "\n") + "\n").utf8).write(to: list)
    }

    private func phases() throws -> [PowderPhase] {
        try ["Al", "Au"].map { name in
            let crystal = try XCTUnwrap(StandardCrystals.all.first { $0.name == name })
            return PowderPhase(name: crystal.name, structure: crystal.structure)
        }
    }

    // MARK: - The Diffraction room

    func testTheReadoutsNumbersAreTheTables() throws {
        let rows = [
            DiffractionReadoutRow(id: UUID(), kind: .ring, number: 1, radiusPx: 84.7163, q: 0.4276512, d: 2.338354, family: "{111}", dListed: 2.338009,
                                  deltaPercent: 0.014756, oddsText: "1 in 40", verdict: "indexed", validation: "", isCalibrating: true),
            DiffractionReadoutRow(id: UUID(), kind: .spot, number: 2, radiusPx: 1234.5678, q: 6.17e-5, d: nil, family: nil, dListed: nil,
                                  deltaPercent: -1.2345, oddsText: nil, verdict: "not indexed", validation: ""),
        ]
        let header = DiffractionExportHeader(fileName: "rings.dm4", centreRow: 511.5, centreColumn: 512.25, centreSource: "typed", calibration: "typed",
                                             deltaQ: 0.005048, wavelengthAngstroms: 0.0250793, lengthPixels: nil, lengthMM: 500, fitVersusFilePercent: nil,
                                             crystal: "Al", crystalSHA256: nil, kMax: 1.5, tolerancePercent: 1)
        typealias Format = DiffractionReadoutFormat
        func shown(_ column: Format.Column) -> [String] { rows.map { Format.cell(column, $0, locale: Self.german) } }
        try check(DiffractionExport.text(rows: rows, header: header), as: "readout.csv", [
            Column(name: "R_px", shown: shown(.radius)) { Num.fixed($0, 2, locale: Self.german) },
            Column(name: "q_per_A", shown: shown(.q)) { Num.fixed($0, 5, locale: Self.german) },
            Column(name: "d_A", shown: shown(.d)) { Num.fixed($0, 4, locale: Self.german) },
            Column(name: "d_listed_A", shown: shown(.dListed)) { Num.fixed($0, 4, locale: Self.german) },
            Column(name: "delta_percent", shown: shown(.delta)) { Num.signed($0, 2, locale: Self.german) },
        ])
    }

    func testTheSpotsNumbersAreTheTables() throws {
        let rows = [
            PatternIndexing.SpotRow(id: UUID(), number: 1, hkl: MillerIndex(2, 0, 0), radiusPx: 39.23299, radiusMM: 6.149462, q: 0.4904125, d: 2.0391,
                                    dExpected: 2.0247, deltaPercent: 0.7112, phase: "Au"),
            PatternIndexing.SpotRow(id: UUID(), number: 2, hkl: nil, radiusPx: 101.5, q: 1.26875, d: 0.7881773, dExpected: nil, deltaPercent: nil, phase: ""),
        ]
        typealias Format = DiffractionSpotFormat
        func shown(_ column: Format.Column) -> [String] { rows.map { Format.cell(column, $0, locale: Self.german) } }
        try check(PatternIndexing.csv(rows: rows, fileName: "spots.dm4", line: "Au [0 0 1]", centre: (row: 511.5, column: 512)), as: "spots.csv", [
            Column(name: "R_px", shown: shown(.radius)) { Num.fixed($0, 2, locale: Self.german) },
            Column(name: "R_mm", shown: shown(.radiusMM)) { Num.fixed($0, 3, locale: Self.german) },
            Column(name: "q_per_A", shown: shown(.q)) { Num.fixed($0, 5, locale: Self.german) },
            Column(name: "d_A", shown: shown(.d)) { Num.fixed($0, 4, locale: Self.german) },
            Column(name: "d_expected_A", shown: shown(.dExpected)) { Num.fixed($0, 4, locale: Self.german) },
            Column(name: "delta_percent", shown: shown(.delta)) { Num.signed($0, 2, locale: Self.german) },
        ])
    }

    func testThePowderPeaksNumbersAreTheTables() throws {
        var rings = PowderSettings()
        rings.kind = .rings
        for (file, settings, column, digits) in [("powder xray.csv", PowderSettings(), "two_theta_deg", 2), ("powder rings.csv", rings, "q_per_A", 3)] {
            let table = PowderTable.make(phases: try phases(), settings: settings)
            XCTAssertFalse(table.rows.isEmpty)
            typealias Format = DiffractionPowderPeakFormat
            func shown(_ column: Format.Column) -> [String] { table.rows.map { Format.cell(column, $0, table: table, locale: Self.german) } }
            try check(table.csv(), as: file, [
                Column(name: "d_A", shown: shown(.d)) { Num.fixed($0, 3, locale: Self.german) },
                Column(name: column, shown: shown(.position)) { Num.fixed($0, digits, locale: Self.german) },
                Column(name: "intensity", shown: shown(.intensity)) { Num.fixed($0, 0, locale: Self.german) },
            ])
        }
    }

    func testTheTiltListsNumbersAreTheMaps() throws {
        let orientation = try CrystalOrientation(zoneAxis: SIMD3(0, 0, 1), cell: CrystalPresets.aluminum.cell)
        var holder = HolderSettings()
        holder.axisAngleDeg = 23.5
        let plan = TiltPlanning.plan(phase: "Al", structure: CrystalPresets.aluminum, orientation: orientation, holder: holder, wavelengthAngstroms: 0.0250793)
        try check(plan.csv(), as: "tilt list.csv", [
            Column(name: "angle_from_beam_deg", shown: plan.rows.map { Num.fixed($0.angleFromBeamDeg, 1, locale: Self.german) }) { Num.fixed($0, 1, locale: Self.german) },
        ])
    }

    // MARK: - The lines a file quotes

    /// The simulations' lines have a point unless a view asks for the reader's mark (#1286): on a Mac with a point both read alike, so the default is
    /// read from the source, and so is the locale of each number in the line. Red before: every default was the reader's locale.
    func testALineAFileQuotesHasAPointUnlessAskedOtherwise() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        func source(_ path: String) throws -> String { try String(contentsOf: root.appending(path: path), encoding: .utf8) }
        // A number written, or a part of the line that takes a locale, with what is in its parentheses.
        let call = #/(?:UnitDisplay\.(?:number|fixed|pixelSize)|sigmaText|methodPart|lattice)\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\)/#
        for (path, names) in [("Simulation/HRTEMImage.swift", ["methodLine", "staleVoltageNote", "lattice", "image"]), ("Simulation/HRTEMTransfer.swift", ["tableDescription"]), ("Simulation/HRTEMThermal.swift", ["sigmaText"]),
                              ("Simulation/HRTEMBeside.swift", ["sameScaleLine", "composite"]), ("Simulation/STEMImage.swift", ["methodLine"]),
                              ("Simulation/CBEDPattern.swift", ["methodLine"]), ("Simulation/CBEDTilt.swift", ["methodPart"]),
                              ("Simulation/DynamicalSpots.swift", ["methodLine"]), ("Diffraction/CBEDThickness.swift", ["methodLine"])] {
            let text = try source("Sources/TEMCore/" + path)
            for name in names {
                let start = try XCTUnwrap(text.range(of: "func \(name)("), "\(path): \(name)")
                // The function ends at the brace that stands as far in as its first line.
                let line = text[..<start.lowerBound].split(separator: "\n", omittingEmptySubsequences: false).last ?? ""
                let end = try XCTUnwrap(text.range(of: "\n\(line.prefix { $0 == " " })}\n", range: start.upperBound..<text.endIndex), "\(path): \(name)")
                let body = text[start.lowerBound..<end.lowerBound]
                // These three write into a file only and take no locale.
                if !["image", "tableDescription", "composite"].contains(name) {
                    XCTAssertTrue(body.prefix { $0 != "{" }.contains("locale: Locale = UnitDisplay.point"), "\(path): \(name)")
                }
                XCTAssertFalse(body.contains("autoupdatingCurrent"), "\(path): \(name)")
                for number in body.matches(of: call) where !number.output.contains("locale:") {
                    XCTFail("\(path): \(name) writes \(number.output) in the reader's locale")
                }
            }
        }
        let table = try source("EMStudio/UI/SimulationHRTEMTable.swift")
        XCTAssertTrue(table.contains("grid(made, locale: UnitDisplay.point)"), "the table's PNG")
    }

    // MARK: - The Image room

    func testTheParticlesNumbersAreTheTables() throws {
        let report = try ParticleCompute.analyse(pixels: ParticleTests.planted(), width: ParticleTests.width, height: ParticleTests.height, settings: ParticleSettings())
        let scale = ParticleScale(perPixel: 0.2537, unit: "nm")
        let rows = report.objects.map { ParticleRow($0, scale: scale) }
        XCTAssertFalse(rows.isEmpty)
        func number(_ value: Double) -> String { ParticleFormat.number(value, locale: Self.german) }
        try check(ParticleFormat.csv(report, scale: scale, fileName: "grid.dm4"), as: "particles.csv", [
            Column(name: "length_nm", shown: rows.map { number($0.length) }, written: number),
            Column(name: "width_nm", shown: rows.map { number($0.width) }, written: number),
            Column(name: "area_nm2", shown: rows.map { number($0.area) }, written: number),
            Column(name: "angle_deg", shown: rows.map { ParticleTableFormat.angle($0, locale: Self.german) }) { Num.fixed($0, 1, locale: Self.german) },
        ])
    }
}
