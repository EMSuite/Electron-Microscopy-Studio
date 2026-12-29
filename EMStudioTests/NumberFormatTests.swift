//
//  NumberFormatTests.swift
//  The one number format (`Num`, `UnitDisplay`): a value that rounds to zero is written as zero, with no sign, whatever the sign of what was
//  rounded; the digits are printf's (the CSV's) in the reader's decimal mark, with no exponent and no grouping.
//

import XCTest
import SpectroCore
import SpectroEDX
import TEMCore
@testable import EMStudio
import TEMSession

nonisolated final class NumberFormatTests: XCTestCase {
    private let en = Locale(identifier: "en_US")
    private let de = Locale(identifier: "de_DE")

    /// Red before: "-0.00" for a deviation of exactly zero from the kit (negative zero) and for -0.001 at two places.
    func testNoNegativeZero() {
        XCTAssertEqual(Num.signed(-0.0, 2, locale: en), "0.00")
        XCTAssertEqual(Num.signed(-0.001, 2, locale: en), "0.00")
        XCTAssertEqual(Num.fixed(-0.0, 2, locale: en), "0.00")
        XCTAssertEqual(Num.fixed(-0.004, 2, locale: en), "0.00")
        XCTAssertEqual(Num.signed(-0.0, 2, locale: de), "0,00")
    }

    /// A zero written by significant digits has no sign either: a negative zero (the literal, or a value rounded to zero from below)
    /// reads "0" through `UnitDisplay.number` and through every formatter routed to it. Red before: `%e` kept the sign, so each of
    /// these read "-0" (and the triple "(-0, 0, 0.5)"). No value that is not zero rounds to zero at significant digits, so a small
    /// negative keeps its sign and its digits.
    func testAZeroBySignificantDigitsHasNoSign() {
        XCTAssertEqual(UnitDisplay.number(-0.0, locale: en), "0")
        XCTAssertEqual(UnitDisplay.number(-0.0, digits: 3, locale: de), "0")
        XCTAssertEqual(UnitDisplay.number((-0.4).rounded(), locale: en), "0", "a value rounded to zero from below is a negative zero")
        XCTAssertEqual(Num.sig(-0.0, 4, locale: de), "0")
        XCTAssertEqual(MapsRoomFormat.number(-0.0, locale: en), "0")
        XCTAssertEqual(IndexingTableFormat.number(-0.0, locale: en), "0")
        XCTAssertEqual(UnitDisplay.triple(SIMD3<Double>(-0.0, 0, 0.5), locale: en), "(0, 0, 0.5)")
        XCTAssertEqual(UnitDisplay.number(0, locale: en), "0")
        XCTAssertEqual(UnitDisplay.number(-0.0000123, digits: 3, locale: en), "-0.0000123")
        XCTAssertEqual(UnitDisplay.number(-4.5, locale: de), "-4,5")
    }

    func testSignsAndDecimalsOtherwiseAreUnchanged() {
        XCTAssertEqual(Num.signed(0.5, 1, locale: en), "+0.5")
        XCTAssertEqual(Num.signed(-0.06, 2, locale: en), "-0.06")
        XCTAssertEqual(Num.fixed(2.0366, 3, locale: de), "2,037")
        XCTAssertEqual(Num.fixed(-0.006, 2, locale: en), "-0.01")
        XCTAssertEqual(Num.sig(0.012625, 6, locale: de), "0,012625")
    }

    /// A decimal tie rounds as the binary value does, as the CSV beside it: 0.35 is 0.34999… ("0.3") and 2.675 is 2.67499… ("2.67"), in the
    /// reader's mark. Red before: FormatStyle rounded the shortest spelling, half to even, and read "0.4" and "2.68".
    func testATieRoundsAsTheCSVDoes() {
        XCTAssertEqual(Num.fixed(0.35, 1, locale: en), String(format: "%.1f", 0.35))
        XCTAssertEqual(Num.fixed(0.35, 1, locale: en), "0.3")
        XCTAssertEqual(Num.fixed(0.35, 1, locale: de), "0,3")
        XCTAssertEqual(Num.signed(0.35, 1, locale: en), "+0.3")
        XCTAssertEqual(UnitDisplay.number(2.675, digits: 3, locale: en), "2.67")
        XCTAssertEqual(Num.sig(2.675, 3, locale: de), "2,67")
        XCTAssertEqual(ParticleFormat.number(2.675, locale: en), ParticleFormat.csvNumber(2.675), "the object table and its CSV show one last digit")
    }

    /// The spelling stays as it was: no exponent for a small or a large value, no trailing zeros, no grouping, a dash for no value.
    /// Red under: `%g` itself ("1.23e-05", "1.23e+06"), or the trailing zeros of `%.3e`.
    func testNoExponentNoTrailingZerosNoGrouping() {
        XCTAssertEqual(UnitDisplay.number(0.0000123, digits: 3, locale: en), "0.0000123")
        XCTAssertEqual(UnitDisplay.number(1_234_567, digits: 3, locale: en), "1230000")
        XCTAssertEqual(UnitDisplay.number(9.9996, digits: 4, locale: de), "10", "rounds up across a decade")
        XCTAssertEqual(UnitDisplay.number(-4.5, locale: de), "-4,5")
        XCTAssertEqual(UnitDisplay.number(0, digits: 3, locale: en), "0")
        XCTAssertEqual(UnitDisplay.number(.nan, locale: en), "—")
        XCTAssertEqual(Num.fixed(12_345.678, 1, locale: de), "12345,7")
        XCTAssertEqual(Num.fixed(87.6, 0, locale: de), "88", "no decimal mark at zero places")
        XCTAssertEqual(UnitDisplay.fixed(-0.004, places: 2, locale: de), "0,00")
    }

    /// The numbers inside on-screen sentences take the reader's decimal mark, as the fields beside them do: NLPAR's λ row, an SEM-EDS window's
    /// refusal, the FFT room's accuracy note and the transform panel's ratio. Red before: `%.3f`, `%.4g`, `%.3g` and a literal "0.5" always
    /// wrote a point, so each German line below read "0.123", "1.5 keV", "0.5–3 %" and "1.5 : 1".
    func testOnScreenSentencesTakeTheLocaleDecimalMark() {
        XCTAssertEqual(PatternsProcessingSections.lambdaText(0.12345, locale: de), "0,123")
        XCTAssertEqual(PatternsProcessingSections.lambdaText(0.12345, locale: en), "0.123")
        let axis = EnergyAxis(offset: 0, scale: 0.01, size: 100)
        let above = WindowIntensityError.axis(.sliceBeyondAxis(start: 1.5, stop: 2))
        XCTAssertEqual(SEMEDSLineTable.inAppWords(above, axis: axis, locale: de) as? SEMEDSLineTable.Refusal,
                       SEMEDSLineTable.Refusal("A window starts at 1,5 keV, above the spectrum's end."))
        XCTAssertEqual(SEMEDSLineTable.inAppWords(above, axis: axis, locale: en) as? SEMEDSLineTable.Refusal,
                       SEMEDSLineTable.Refusal("A window starts at 1.5 keV, above the spectrum's end."))
        XCTAssertEqual(FFTRoomFormat.accuracyNote(width: 64, height: 64, locale: de), "With noise, d is good to 1–5 % at 64 px and 0,5–3 % at 128 px.")
        XCTAssertEqual(FFTRoomFormat.accuracyNote(width: 64, height: 64, locale: en), "With noise, d is good to 1–5 % at 64 px and 0.5–3 % at 128 px.")
        // 3 x 2 bins drawn at 3·Δq : 2·1.5Δq, a square box: the file is 1.5 : 1.
        let dq = 0.0390625
        XCTAssertEqual(ExportSnapshot.aspectSentence(width: 3, height: 2, spacingX: dq, spacingY: dq * 1.5, locale: de),
                       " This region is 3 × 2 bins: the file has one pixel per bin, so it is 1,5 : 1 where the room shows it 1 : 1.")
        XCTAssertEqual(ExportSnapshot.aspectSentence(width: 3, height: 2, spacingX: dq, spacingY: dq * 1.5, locale: en),
                       " This region is 3 × 2 bins: the file has one pixel per bin, so it is 1.5 : 1 where the room shows it 1 : 1.")
    }

    /// The agent door asks for a decimal point whatever the Mac's region is, through every `locale` left at its default, and only while it
    /// answers (#1432). Red before: the defaults were the Mac's own region, so an agent on a German Mac read "0,25".
    func testAnAskedLocaleReachesEveryDefaultAndEndsWithTheAnswer() {
        UnitDisplay.$asked.withValue(de) {
            XCTAssertEqual(UnitDisplay.number(0.25), "0,25")
            XCTAssertEqual(Num.fixed(1.5, 2), "1,50")
            UnitDisplay.$asked.withValue(UnitDisplay.point) {
                XCTAssertEqual(UnitDisplay.number(0.25), "0.25")
                XCTAssertEqual(Num.fixed(1.5, 2), "1.50")
                XCTAssertEqual(UnitDisplay.triple(SIMD3(0.5, 0.25, 1)), "(0.5, 0.25, 1)")
            }
            XCTAssertEqual(UnitDisplay.number(0.25), "0,25")
        }
        XCTAssertNil(UnitDisplay.asked)
        XCTAssertEqual(UnitDisplay.reader, .autoupdatingCurrent)
    }

    /// Where λ comes from is written into the CSV and the methods record, so it has a point unless a view asks for the reader's (#1432). Red
    /// before: it took the Mac's region everywhere, "2,7 g/cm³" in a file from a German Mac.
    func testTheSourceOfTheMeanFreePathHasAPointInFiles() {
        let choice = EELSMeanFreePathChoice.iakoubovskii(density: 2.7, convergenceMrad: 0, collectionMrad: 10)
        UnitDisplay.$asked.withValue(de) {
            XCTAssertEqual(EELSRoomFormat.lambdaSource(choice), "Iakoubovskii, 2.7 g/cm³")
            XCTAssertEqual(EELSRoomFormat.lambdaSource(choice, locale: UnitDisplay.reader), "Iakoubovskii, 2,7 g/cm³")
        }
    }

    /// A text on screen takes `UnitDisplay.reader`, never the Mac's region itself, as the default of its `locale`: with the region an agent
    /// would read a comma (#1432). The Image room's five files keep theirs until the iPad's Image room
    /// has landed, which moves some of them to `MarkFormat.swift` and `SetScale.swift`.
    func testNoLocaleDefaultsToTheMacsRegionItself() throws {
        let later: Set = ["ImageRoomTools.swift", "ScaleUndo.swift", "ImageRoomInspector.swift", "ImageRoomMeasure.swift", "LengthReading.swift",
                          "MarkFormat.swift", "SetScale.swift"]
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        var read = 0, found: [String] = []
        for folder in ["Sources", "EMStudio"] {
            let files = FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil)
            for case let file as URL in try XCTUnwrap(files) where file.pathExtension == "swift" && !later.contains(file.lastPathComponent) {
                read += 1
                for (index, line) in try String(contentsOf: file, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false).enumerated()
                where line.contains("Locale = .autoupdatingCurrent") || line.contains("Locale = .current") {
                    found.append("\(file.lastPathComponent):\(index + 1)")
                }
            }
        }
        XCTAssertGreaterThan(read, 100)
        XCTAssertEqual(found, [])
    }
}
