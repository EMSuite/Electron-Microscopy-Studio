//
//  ScreenWordsTests.swift
//  One way to say a unit and a stored name (suite item 2.27): the app's unit label is EMSuiteUI's (`UnitWords`), a result's fields have names in
//  words while the CSV keeps its own, and no text the app writes holds a name from the code (`CodeNameCheck`). Only words change: the numbers
//  of a field and a label are pinned beside them.
//

import Foundation
import ImagoCore
import ShellControls
import TEMCore
import XCTest
@testable import EMStudio

nonisolated final class ScreenWordsTests: XCTestCase {
    private static let en = Locale(identifier: "en_US")
    private static let de = Locale(identifier: "de_DE")
    private static let root = URL(filePath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()

    // MARK: Units

    /// The models' `UnitDisplay` cannot import EMSuiteUI's views, so it has a table of its own: both write one label. Red before: "um" and
    /// "micron" stood as written beside "µm".
    func testTheAppsUnitLabelIsTheSharedOne() {
        for unit in ["nm", "nanometer", "A", "Å", "angstrom", "pm", "um", "\u{03BC}m", "µm", "micron", "mm", "m", "metre", "1/nm", "nm^-1", "nm⁻¹", "1/A", "A^-1", "Å⁻¹",
                     "px", "pixels", "[pix]", "mrad", "eV", "at%", "counts", "bin", ""] {
            XCTAssertEqual(UnitDisplay.label(unit), UnitWords(unit).label, unit)
        }
        XCTAssertEqual(["um", "micron", "µm"].map(UnitDisplay.label), ["µm", "µm", "µm"])
        XCTAssertEqual(UnitDisplay.label(nil), "")
    }

    /// A micrometre scale bar says the same length whichever way the file spells the unit.
    func testTheSpellingOfAUnitChangesNoNumber() throws {
        func plan(_ unit: String) throws -> ScaleBarPlan {
            let axis = AxisCalibration(scale: 0.0125, unit: unit, origin: 0)
            return try XCTUnwrap(ImageExport.scaleBarPlan(x: axis, y: axis, width: 1024, height: 1024))
        }
        XCTAssertEqual(try plan("um"), try plan("µm"))
        XCTAssertEqual(try plan("micron"), try plan("µm"))
        XCTAssertEqual(try plan("um").perPixel, 0.0125)
    }

    func testAUnitIsSpokenOneWay() {
        for (unit, words) in ["nm": "nanometres", "µm": "micrometres", "Å⁻¹": "inverse ångströms", "pm": "picometres", "px": "pixels", "°": "degrees", "wt%": "wt%"] {
            XCTAssertEqual(SEMColumnSpeech.spokenUnit(unit), words)
        }
        let axis = AxisCalibration(scale: 0.045, unit: "nm", origin: 0)
        XCTAssertTrue(OpenItemRowFormat.accessibilityLabel(name: "scan.dm4", width: 8, height: 8, x: axis).hasSuffix("picometres per pixel"))
    }

    // MARK: A result's fields

    /// Every name a result's entry has in the CSV has one in words. Red before: "t_over_lambda_q1" and "centroid_col" as row titles.
    func testEveryFieldOfAResultHasItsNameInWords() throws {
        let text = try String(contentsOf: Self.root.appending(path: "Sources/TEMCore/Data/ResultRow.swift"), encoding: .utf8)
        let names = Set(text.matches(of: /Entry\("([A-Za-z_0-9]+)"/).map { String($0.1) })
        XCTAssertGreaterThan(names.count, 40)
        for name in names.union((1...3).flatMap { ["x\($0)", "y\($0)"] }) {
            let title = ResultsFormat.field(.init(name, 1), locale: Self.en).name
            XCTAssertTrue(ResultsFormat.fieldTitles[name] != nil || name.count == 1, "\(name) has no title")
            XCTAssertEqual(CodeNameCheck.findings(in: title, locale: Self.en), [], title)
            XCTAssertFalse(title.contains("_"), title)
        }
        XCTAssertEqual(ResultsFormat.field(.init("new_quantity_nm", 1), locale: Self.en).name, "New quantity (nm)", "a name added later is no code name either")
    }

    /// The number of a field is the one it always was, in the reader's decimal mark; its unit is spelled as in the rooms.
    func testAFieldKeepsItsNumber() {
        for (unit, label) in ["nm": " nm", "px": " px", "deg": "°", "1/Å": " Å⁻¹", "1/Å/px": " Å⁻¹/px", "at%": " at%", "": ""] {
            for value in [0.0125, 12.43, 1.0 / 3, 4.318e7, -2.5] {
                for locale in [Self.en, Self.de] {
                    XCTAssertEqual(ResultsFormat.field(.init("v", value, unit: unit), locale: locale).text, UnitDisplay.number(value, digits: 6, locale: locale) + label)
                }
            }
        }
        XCTAssertEqual(ResultsFormat.field(.init("delta_q", 0.0125, unit: "1/Å/px"), locale: Self.de).text, "0,0125 Å⁻¹/px")
    }

    // MARK: The app's texts

    /// Every sentence in the app and its models, but for what is written into files and what programs read (the agent door, scripts, CSV and JSON).
    /// The known ones are quoted settings of kikuchipy and PyEBSDIndex in the Indexing room, whose thread puts the package's name to them; none may be added.
    func testNoSentenceHoldsANameFromTheCode() throws {
        let known = ["IndexingRoomInspector.swift: angTol", "IndexingRoomInspector.swift: keep_n", "IndexingRoomInspector.swift: nband_earlyexit",
                     "IndexingRoomInspector.swift: rhoMaskFrac"]
        let forPrograms = ["AgentDoor", "AgentFolder", "AbTEMScript", "Export", "CSV", "ParticleCompute", "LaunchOptions", "PatternPipeline", "IndexingResult",
                           "OrientationSimilarityMap", "DictionaryIndexing", "EELSDeconvolve", "MapsRoomState", "SessionLineage"]
        var seen = 0
        var findings: Set<String> = []
        for folder in ["EMStudio", "Sources"] {
            for case let file as URL in try XCTUnwrap(FileManager.default.enumerator(at: Self.root.appending(path: folder), includingPropertiesForKeys: nil))
            where file.pathExtension == "swift" && !forPrograms.contains(where: file.lastPathComponent.contains) {
                for sentence in Self.literals(in: Array(try String(contentsOf: file, encoding: .utf8).utf8)) where Self.isSentence(sentence) {
                    seen += 1
                    for finding in CodeNameCheck.findings(in: sentence, locale: Self.en) where finding.kind == .codeName || finding.kind == .term {
                        findings.insert("\(file.lastPathComponent): \(finding.found)")
                    }
                }
            }
        }
        XCTAssertGreaterThan(seen, 2000, "the sentences are found at all")
        XCTAssertEqual(findings.sorted(), known)
    }

    func testTheScanReadsLiterals() {
        let source = #"let a = "one \(f("two x")) three" // "no"\n"# + "\nx(\"say \\\"hi\\\" now\")"
        XCTAssertEqual(Self.literals(in: Array(source.utf8)), ["two x", "one \u{FFFC} three", "say \"hi\" now"])
        XCTAssertTrue(Self.isSentence("the kit refused"))
        XCTAssertFalse(Self.isSentence("eels.regionTable.\u{FFFC}.pixels"))
    }

    /// Two words with a space between them; an identifier with an interpolation is none.
    private static func isSentence(_ text: String) -> Bool { text.split(separator: " ").count { $0.contains(where: \.isLetter) } > 1 }

    /// The string literals of a Swift source, an interpolation as U+FFFC and the literals inside it on their own; comments and `"""` blocks are skipped.
    private static func literals(in source: [UInt8]) -> [String] {
        let quote = UInt8(ascii: "\""), backslash = UInt8(ascii: "\\"), newline = UInt8(ascii: "\n"), slash = UInt8(ascii: "/")
        var found: [String] = [], at = 0
        func starts(_ bytes: String) -> Bool { source[at...].starts(with: bytes.utf8) }
        func skip(past bytes: String) {
            while at < source.count, !starts(bytes) { at += 1 }
            at = min(at + bytes.utf8.count, source.count)
        }
        /// Reads on from behind the opening quote.
        func literal() {
            var text: [UInt8] = []
            while at < source.count, source[at] != quote, source[at] != newline {
                guard source[at] == backslash, at + 1 < source.count else { text.append(source[at]); at += 1; continue }
                at += 2
                guard source[at - 1] == UInt8(ascii: "(") else { text.append(source[at - 1]); continue }
                text += Array("\u{FFFC}".utf8)
                var depth = 1
                while at < source.count, depth > 0 {
                    let byte = source[at]
                    at += 1
                    if byte == quote { literal() }
                    if byte == UInt8(ascii: "(") { depth += 1 }
                    if byte == UInt8(ascii: ")") { depth -= 1 }
                }
            }
            at += 1
            found.append(String(decoding: text, as: UTF8.self))
        }
        while at < source.count {
            if source[at] == slash, starts("//") {
                skip(past: "\n")
            } else if source[at] == slash, starts("/*") {
                skip(past: "*/")
            } else if source[at] == quote, starts("\"\"\"") {
                at += 3
                skip(past: "\"\"\"")
            } else {
                at += 1
                if source[at - 1] == quote { literal() }
            }
        }
        return found
    }
}
