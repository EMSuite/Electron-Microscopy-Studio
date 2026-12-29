//
//  InspectorSwitchRowTests.swift
//  An on/off in an inspector row is a switch (#1040, control-placement §3: "An on/off is a switch in a row; a checkbox only inside a
//  list"), its label hidden and the same noun as the row's, which VoiceOver reads; the row says no "Show". The STEM detector chart's
//  log axis reads powers of ten ("10⁻⁷"), never Charts' "1,0E-7".
//  Red before: the HRTEM section drew `Aperture  ☐ Objective aperture`, the Thermal Vibrations section `Frozen phonons  ☐ Frozen
//  phonons`, the Diffraction inspector's switches said "Show simulated spots" beside a row "Overlay"; no `DecadeAxis`.
//

import ShellControls
import XCTest
@testable import EMStudio

nonisolated final class InspectorSwitchRowTests: XCTestCase {

    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    /// Each `InspectorRow("…") { Toggle("…", …` in `path`: the row's title, the toggle's title and the toggle's modifier lines.
    private func switchRows(_ path: String) throws -> [(row: String, toggle: String, modifiers: String)] {
        let text = try source(path)
        let pattern = #"InspectorRow\("([^"\\]+)"\)\s*\{\s*Toggle\("([^"]*)",[^\n]*\n((?:[^\n]*\n){0,3})"#
        let regex = try NSRegularExpression(pattern: pattern)
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
            func group(_ i: Int) -> String { Range(match.range(at: i), in: text).map { String(text[$0]) } ?? "" }
            return (group(1), group(2), group(3))
        }
    }

    func testEveryOnOffRowIsASwitchNamedAsItsRow() throws {
        let files = ["EMStudio/UI/SimulationHRTEMSection.swift", "EMStudio/UI/SimulationThermalSection.swift",
                     "EMStudio/UI/DiffractionRoomInspector.swift", "EMStudio/UI/DiffractionPowderSection.swift",
                     "EMStudio/UI/DiffractionPrecipitateSection.swift"]
        var seen: [String] = []
        for file in files {
            for row in try switchRows(file) {
                seen.append(row.row)
                XCTAssertTrue(row.modifiers.contains(".toggleStyle(.switch).labelsHidden()"), "\(file): \(row.row) is not a switch")
                XCTAssertEqual(row.toggle, row.row, "\(file): the switch's label is the row's noun")
                XCTAssertFalse(row.row.hasPrefix("Show"), "\(file): \(row.row)")
            }
        }
        for noun in ["Objective aperture", "Frozen phonons", "Atom columns", "Fit scale", "Unit cell", "Simulated spots",
                     "Double diffraction", "Mark overlaps", "Variants"] {
            XCTAssertTrue(seen.contains(noun), "\(noun) is a switch row")
        }
    }

    /// `hkl labels` is no on/off since #1045 but a pop-up of three (Strongest · All · None), so it is not a switch row.
    func testTheHKLLabelsRowIsAPopUp() throws {
        XCTAssertFalse(try switchRows("EMStudio/UI/DiffractionRoomInspector.swift").contains { $0.row == "hkl labels" })
        XCTAssertTrue(try source("EMStudio/UI/DiffractionRoomInspector.swift").contains(#"Picker("hkl labels""#))
    }

    /// The STEM detector's chart numbers its intensity in powers of ten, never "1,0E-7" (#1040), and eight decades at every other one.
    func testTheDetectorChartsAxisReadsPowersOfTen() throws {
        XCTAssertTrue(try source("EMStudio/UI/SimulationSTEMSection.swift").contains(#"PlotAxis.log("Intensity", profile.intensities, about: 4)"#))
        XCTAssertEqual(PlotAxis.log("Intensity", [3e-8, 0.5], about: 4).ticks.map(\.label), ["10⁻⁸", "10⁻⁶", "10⁻⁴", "10⁻²", "10⁰"])
        XCTAssertEqual(PlotAxis.log("Intensity", [2e-3, 0.5], about: 4).ticks.map(\.label), ["10⁻³", "10⁻²", "10⁻¹", "10⁰"])
    }
}
