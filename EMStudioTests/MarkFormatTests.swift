//
//  MarkFormatTests.swift
//  Pins what a mark's value READS as in the Measure section (`MarkFormat`): a distance in the shown
//  unit with its pixel length beside it, an angle with its plane named when it is the pixel grid, a profile with its
//  length, "—" for an angle that has no arm, the reader's decimal mark, the profile chart's positions in the same unit,
//  and what VoiceOver is told. The numbers themselves are TEMCore's (gated against the closed form and scikit-image);
//  this is only their spelling, so every expected string is a literal worked out from the closed form (the comment on
//  each test gives the arithmetic), never read back from the formatter.
//
//  Registered mutations, each named by the test meant to turn it red (applied to a scratch copy of the formatter,
//  compiled bare with `swift test`, 2026-10-13; the lane's log is in the report, not the repo):
//   - the metre axis not converted (shown() returns the file's axes): testAVeloxMetreAxisReadsInNanometres,
//     testAMetrePixelPairAcrossAUnitBoundaryShareOneUnit, testProfilePositionsAreChartedInTheShownUnit
//   - pixels and physical swapped: testACalibratedDistanceNamesBothLengths
//   - the plane label dropped: testAnAngleOnThePixelGridSaysSo
//   - a length with digits its pixels do not support, or a rule of its own for a profile: testALengthHasTheDigitsItsPixelsSupport
//   - the degenerate angle as 0: testAnAngleWithoutAnArmReadsAsADash
//   - the locale ignored: testTheReadersDecimalMarkIsUsed
//   - a unit per axis (DisplaySampling.perPixel), or the smaller pixel as the pair's reference:
//     testAMetrePixelPairAcrossAUnitBoundaryShareOneUnit
//   - a metre axis dropped to pixels (no physical plane): testAnAngleInMetresIsPhysicalToo
//   - the kind not spoken: testVoiceOverIsToldPixelsAndTheKind
//   - the chart's positions unscaled: testProfilePositionsAreChartedInTheShownUnit
//   - "px" spoken as letters: testVoiceOverIsToldPixelsAndTheKind
//

import ImagoCore
import XCTest
import TEMCore
import TEMSession
@testable import EMStudio

nonisolated final class MarkFormatTests: XCTestCase {
    private static let posix = Locale(identifier: "en_US_POSIX")
    private static let german = Locale(identifier: "de_DE")
    private static let micro = "\u{00B5}"   // U+00B5, the micro sign DisplaySampling writes in "µm"

    private static func axis(_ scale: Double, _ units: String) -> AxisCalibration { AxisCalibration(scale: scale, unit: units, origin: 0) }

    private static func mark(_ kind: ImageMark.Kind, _ points: [(Double, Double)]) -> ImageMark {
        ImageMark(kind: kind, points: points.map { ImagePoint(x: $0.0, y: $0.1) })
    }

    private func value(_ mark: ImageMark, _ x: AxisCalibration?, _ y: AxisCalibration?, locale: Locale = posix) -> String {
        MarkFormat.value(mark, x: x, y: y, locale: locale)
    }

    // MARK: Distance

    /// Pixels 0.5 × 0.8 nm, a segment of 6 columns by 5 rows: (3, 4) nm, so exactly 5 nm, and √61 = 7.8102 px.
    func testACalibratedDistanceNamesBothLengths() {
        let distance = Self.mark(.distance, [(0, 0), (6, 5)])
        XCTAssertEqual(value(distance, Self.axis(0.5, "nm"), Self.axis(0.8, "nm")), "5 nm · 7.8 px")
    }

    /// The Ceta TIFF's pixel (4.46179e-11 m, the shell drive): 1000 columns are 44.6179 nm, shown at 4 digits. A file's "m"
    /// is never printed; an SEM-sized pixel (2e-6 m) reads in µm: 500 px of 2 µm is 1000 µm.
    func testAVeloxMetreAxisReadsInNanometres() {
        let ceta = Self.axis(4.46179e-11, "m")
        XCTAssertEqual(value(Self.mark(.distance, [(0, 0), (1000, 0)]), ceta, ceta), "44.62 nm · 1000 px")
        let sem = Self.axis(2e-6, "m")
        XCTAssertEqual(value(Self.mark(.distance, [(0, 0), (300, 400)]), sem, sem),
                       "1000 \(Self.micro)m · 500 px")
    }

    /// A pair whose pixels sit either side of a unit boundary (0.9 and 1.1 µm: nm for one, µm for the other if each axis
    /// chose for itself) shares one unit — the larger pixel's — and keeps its physical length; per-axis units would make
    /// `ImageMeasurement` answer in pixels alone.
    func testAMetrePixelPairAcrossAUnitBoundaryShareOneUnit() {
        let distance = Self.mark(.distance, [(0, 0), (1, 1)])
        XCTAssertEqual(value(distance, Self.axis(9e-7, "m"), Self.axis(1.1e-6, "m")),
                       "1.4 \(Self.micro)m · 1.4 px")
    }

    func testAnUncalibratedDistanceIsPixelsOnly() {
        let distance = Self.mark(.distance, [(0, 0), (12.3, 45.6)])
        XCTAssertEqual(value(distance, nil, nil), "47.2 px")
        XCTAssertEqual(value(distance, Self.axis(0.5, "nm"), nil), "47.2 px", "one axis calibrated is not a length")
    }

    /// At most four significant digits and no decimal finer than a twentieth of a pixel, the same for a distance and a profile (#1440): in pixels of
    /// 26 pm a length reads "5.19 nm" and "3.06 nm". Red before: "5.185 nm" beside a profile's "3.06 nm"; "7.965 px".
    func testALengthHasTheDigitsItsPixelsSupport() {
        let fine = Self.axis(0.026, "nm"), inMetres = Self.axis(2.6e-11, "m")
        for scale in [fine, inMetres] {
            XCTAssertEqual(value(Self.mark(.distance, [(0, 0), (199.42, 0)]), scale, scale), "5.18 nm · 199.4 px")
            XCTAssertEqual(value(Self.mark(.distance, [(0, 0), (199.45, 0)]), scale, scale), "5.19 nm · 199.4 px")
            XCTAssertEqual(value(Self.mark(.profile, [(0, 0), (117.7, 0)]), scale, scale), "Profile · 3.06 nm")
        }
        // (length, pixels, digits): pixels of 1, 0.1, 10, 200, 0.11 and 0.21; a whole unit is kept, and four digits at most, two at least.
        let cases: [(Double, Double, Int)] = [(47.23, 47.23, 3), (4.723, 47.23, 3), (472.3, 47.23, 3), (9446, 47.23, 4), (2.354, 21.4, 3), (4.494, 21.4, 2), (55, 4, 2), (1234.56, 1234.56, 4),
                                              (0.262, 10, 2), (2.1, 1, 2), (1.4, 1.4, 2), (0.3, 3, 2), (0, 0, 4), (.infinity, 1, 4)]
        for (length, pixels, digits) in cases {
            XCTAssertEqual(MarkFormat.lengthDigits(length, pixels: pixels), digits, "\(length) over \(pixels) px")
        }

        let nm = Self.axis(1, "nm")
        XCTAssertEqual(value(Self.mark(.distance, [(0, 0), (123.456, 0)]), nm, nm), "123.5 nm · 123.5 px")
        XCTAssertEqual(value(Self.mark(.profile, [(0, 0), (123.456, 0)]), nm, nm), "Profile · 123.5 nm")
        XCTAssertEqual(value(Self.mark(.profile, [(0, 0), (123.456, 0)]), nil, nil), "Profile · 123.5 px")
    }

    /// A line of 19,433 px on pixels of 6.54 nm is 127,091.82 nm: with four digits "127100 nm", beside a scale bar of 20 µm (the first play on iPad).
    /// Five figures go on to the next unit, four stay, whatever the file's unit; the chart, its summary and a position on it follow the row.
    func testALongLengthReadsInTheNextUnit() throws {
        for (scale, unit) in [(6.54, "nm"), (6.54e-9, "m")] {
            let axis = Self.axis(scale, unit)
            func line(_ kind: ImageMark.Kind, _ px: Double) -> ImageMark { Self.mark(kind, [(0, 0), (px, 0)]) }
            XCTAssertEqual(MarkFormat.short(line(.distance, 19_433), x: axis, y: axis, locale: Self.posix), "127.1 \(Self.micro)m")
            XCTAssertEqual(value(line(.profile, 19_433), axis, axis), "Profile · 127.1 \(Self.micro)m")
            // 1000 px are 6540 nm; 1529 px are 9999.66 nm, which four digits round to 10,000.
            XCTAssertEqual(MarkFormat.short(line(.distance, 1000), x: axis, y: axis, locale: Self.posix), "6540 nm")
            XCTAssertEqual(MarkFormat.short(line(.distance, 1529), x: axis, y: axis, locale: Self.posix), "10 \(Self.micro)m")

            let profile = LineProfile(samples: [0, 1], positions: [0, 19_433 * scale], unit: unit, isPhysical: true, width: 1)
            let shown = MarkFormat.chartPositions(profile, x: axis, y: axis)
            XCTAssertEqual(shown.unit, "\(Self.micro)m")
            XCTAssertEqual(try XCTUnwrap(shown.positions.last), 127.09182, accuracy: 1e-9)
            XCTAssertEqual(MarkFormat.profileSummary(profile, of: line(.profile, 19_433), x: axis, y: axis, locale: Self.posix),
                           "2 samples over 127.1 \(Self.micro)m; lowest 0, highest 1")
            // 100 px along it: 0.654 µm, to a twentieth of a pixel.
            XCTAssertEqual(MarkFormat.position(0.654, along: line(.profile, 19_433), x: axis, y: axis, locale: Self.posix), "0.654")
        }
        let um = Self.axis(3, "\(Self.micro)m"), angstrom = Self.axis(2, "A")
        XCTAssertEqual(MarkFormat.short(Self.mark(.distance, [(0, 0), (4000, 0)]), x: um, y: um, locale: Self.posix), "12 mm")
        XCTAssertEqual(MarkFormat.short(Self.mark(.distance, [(0, 0), (6000, 0)]), x: angstrom, y: angstrom, locale: Self.posix), "1200 nm")
        XCTAssertEqual(MarkFormat.short(Self.mark(.distance, [(0, 0), (19_433, 0)]), x: nil, y: nil, locale: Self.posix), "19430 px")
    }

    // MARK: Angle

    /// A = (10, 0), vertex (0, 0), C = (10, 10) on pixels 1 × 2 nm: arms (10, 0) and (10, 20) nm, atan2(200, 100) =
    /// 63.43°; on the pixel grid the same marks are 45°, and say so.
    func testAnAngleOnThePixelGridSaysSo() {
        let angle = Self.mark(.angle, [(10, 0), (0, 0), (10, 10)])
        XCTAssertEqual(value(angle, Self.axis(1, "nm"), Self.axis(2, "nm")), "63.4°")
        XCTAssertEqual(value(angle, nil, nil), "45.0° (pixel grid)")
        // On the picture the bare number, its doubt as a sentence of its own.
        XCTAssertEqual(MarkFormat.short(angle, x: nil, y: nil, locale: Locale(identifier: "en_US")), "45.0°")
        XCTAssertEqual(MarkFormat.angleDoubt(angle, x: nil, y: nil), "Not calibrated: square pixels assumed")
        XCTAssertEqual(MarkFormat.alone(angle, x: nil, y: nil, locale: Locale(identifier: "en_US")), "45.0° (pixel grid)", "a list or a copy keeps the doubt")
        XCTAssertEqual(MarkFormat.angleDoubt(angle, x: Self.axis(1, "nm"), y: Self.axis(1, "s")), "No common unit: square pixels assumed")
        XCTAssertNil(MarkFormat.angleDoubt(angle, x: Self.axis(1, "nm"), y: Self.axis(1, "nm")))
        // Two units: no physical plane to take it in.
        XCTAssertEqual(value(angle, Self.axis(1, "nm"), Self.axis(1, "\(Self.micro)m")), "45.0° (pixel grid)")
    }

    func testAnAngleInMetresIsPhysicalToo() {
        let angle = Self.mark(.angle, [(10, 0), (0, 0), (10, 10)])
        XCTAssertEqual(value(angle, Self.axis(1e-10, "m"), Self.axis(2e-10, "m")), "63.4°")
    }

    /// An arm of zero length (the vertex dropped on an end) has no angle: "—", never 0°.
    func testAnAngleWithoutAnArmReadsAsADash() {
        let nm = Self.axis(1, "nm")
        XCTAssertEqual(value(Self.mark(.angle, [(5, 5), (5, 5), (9, 9)]), nm, nm), "—")
        XCTAssertEqual(value(Self.mark(.angle, [(9, 9), (5, 5), (5, 5)]), nil, nil), "—")
    }

    // MARK: The reader

    /// de_DE writes a decimal comma, in every kind; the unit and the pixel grid note stay words.
    func testTheReadersDecimalMarkIsUsed() {
        let nm = Self.axis(0.5, "nm"), nmY = Self.axis(0.8, "nm")
        // Δ = (6.2, 5) px: (3.1, 4.0) nm = 5.0606 nm, 7.9649 px.
        XCTAssertEqual(value(Self.mark(.distance, [(0, 0), (6.2, 5)]), nm, nmY, locale: Self.german),
                       "5,1 nm · 8 px")
        XCTAssertEqual(value(Self.mark(.profile, [(0, 0), (6.2, 5)]), nm, nmY, locale: Self.german),
                       "Profile · 5,1 nm")
        let angle = Self.mark(.angle, [(10, 0), (0, 0), (10, 10)])
        XCTAssertEqual(value(angle, Self.axis(1, "nm"), Self.axis(2, "nm"), locale: Self.german), "63,4°")
        XCTAssertEqual(value(angle, nil, nil, locale: Self.german), "45,0° (pixel grid)")
    }

    // MARK: The chart and VoiceOver

    private static func ramp(width: Int = 11, height: Int = 3, x: AxisCalibration?, y: AxisCalibration?) -> CalibratedImage {
        CalibratedImage(width: width, height: height,
                        pixels: (0..<(width * height)).map { Float($0 % width) },
                        x: x, y: y, fileName: "ramp.tif", source: "TIFF", voltage: nil)
    }

    /// A profile of 10 columns on a 4.46179e-11 m pixel is 0.446179 nm long; it is charted in nm, as the list reads it.
    func testProfilePositionsAreChartedInTheShownUnit() throws {
        let from = ImagePoint(x: 0, y: 1), to = ImagePoint(x: 10, y: 1)
        let ceta = Self.axis(4.46179e-11, "m")
        let metres = Self.ramp(x: ceta, y: ceta)
        let profile = LineProfile.sample(metres, from: from, to: to, width: 1)
        let shown = MarkFormat.chartPositions(profile, x: metres.x, y: metres.y)
        XCTAssertEqual(shown.unit, "nm")
        XCTAssertEqual(shown.positions.count, 11)
        XCTAssertEqual(try XCTUnwrap(shown.positions.last), 0.446179, accuracy: 0.446179 * 1e-12)
        XCTAssertEqual(shown.positions.first, 0)

        // A unit the file writes in nm, or as "A", is only spelled: no factor.
        let angstrom = Self.ramp(x: Self.axis(0.2, "A"), y: Self.axis(0.2, "A"))
        let inAngstrom = MarkFormat.chartPositions(LineProfile.sample(angstrom, from: from, to: to, width: 1),
                                                   x: angstrom.x, y: angstrom.y)
        XCTAssertEqual(inAngstrom.unit, "Å")
        XCTAssertEqual(try XCTUnwrap(inAngstrom.positions.last), 2, accuracy: 1e-12)

        let plain = Self.ramp(x: nil, y: nil)
        let inPixels = MarkFormat.chartPositions(LineProfile.sample(plain, from: from, to: to, width: 1),
                                                 x: plain.x, y: plain.y)
        XCTAssertEqual(inPixels.unit, "px")
        XCTAssertEqual(try XCTUnwrap(inPixels.positions.last), 10, accuracy: 1e-12)
    }

    func testTheProfileSummaryCountsLengthAndExtremes() {
        let plain = Self.ramp(x: nil, y: nil)
        let profile = LineProfile.sample(plain, from: ImagePoint(x: 0, y: 1), to: ImagePoint(x: 4, y: 1), width: 1)
        let along = Self.mark(.profile, [(0, 1), (4, 1)])
        let summary = MarkFormat.profileSummary(profile, of: along, x: nil, y: nil, locale: Self.posix)
        XCTAssertEqual(summary, "5 samples over 4 pixels; lowest 0, highest 4")
        // A line with a non-finite end has no samples (TEMCore's answer): "No samples", never a crash on min/max.
        let empty = LineProfile.sample(plain, from: ImagePoint(x: .nan, y: 0), to: ImagePoint(x: 4, y: 0), width: 1)
        XCTAssertTrue(empty.samples.isEmpty)
        XCTAssertEqual(MarkFormat.profileSummary(empty, of: along, x: nil, y: nil, locale: Self.posix), "No samples")
    }

    /// The summary and a position read on the chart have the row's digits, also where the pixels are not square. Red before: "123" in the
    /// summary (three digits whatever the pixels); "5.186 nm" beside the iPad's chart for a row of "5.19 nm".
    func testAChartsLengthsHaveTheRowsDigits() {
        for (px, sx, sy, text) in [(123.456, 1.0, 1.0, "123.5"), (199.45, 0.026, 0.026, "5.19"), (10.2, 0.201, 0.2011, "2.1"), (10.2, 0.199, 0.21, "2.03")] {
            let x = Self.axis(sx, "nm"), y = Self.axis(sy, "nm"), mark = Self.mark(.profile, [(0, 0), (px, 0)])
            let line = LineProfile(samples: [0, 1], positions: [0, px * sx], unit: "nm", isPhysical: true, width: 1)
            XCTAssertEqual(value(mark, x, y), "Profile · \(text) nm")
            XCTAssertEqual(MarkFormat.profileSummary(line, of: mark, x: x, y: y, locale: Self.posix), "2 samples over \(text) nm; lowest 0, highest 1")
            XCTAssertEqual(MarkFormat.position(px * sx, along: mark, x: x, y: y, locale: Self.posix), text)
        }
        // Whole pixels of a file in metres often lie half way between two decimals, and the chart brings the measured length to nm where the row
        // measures in nm. Red before: 9 px of 2.5e-10 m, "2.2" in the row and "2.3" in the summary and the Results tray.
        for scale in [2.5e-10, 2.5e-11, 5e-11, 1.25e-10] {
            let axis = Self.axis(scale, "m")
            for px in 1...400 {
                let mark = Self.mark(.profile, [(0, 0), (Double(px), 0)])
                let line = LineProfile(samples: [0, 1], positions: [0, Double(px) * scale], unit: "m", isPhysical: true, width: 1)
                let summary = MarkFormat.profileSummary(line, of: mark, x: axis, y: axis, locale: Self.posix)
                XCTAssertEqual("Profile · " + (summary.components(separatedBy: "over ").last?.components(separatedBy: ";").first ?? ""), value(mark, axis, axis))
            }
        }
        let plain = Self.mark(.profile, [(0, 0), (30, 40)])
        XCTAssertEqual(MarkFormat.position(12.34567, along: plain, x: nil, y: nil, locale: Self.posix), "12.3")
        XCTAssertEqual(MarkFormat.position(0, along: plain, x: nil, y: nil, locale: Self.posix), "0")
    }

    /// The row's spoken form names the kind (a profile's own text already does), reads "px" as "pixels" and the separator
    /// as a pause.
    func testVoiceOverIsToldPixelsAndTheKind() {
        let nm = Self.axis(0.5, "nm"), nmY = Self.axis(0.8, "nm")
        func spoken(_ mark: ImageMark, _ x: AxisCalibration?, _ y: AxisCalibration?) -> String {
            MarkFormat.spoken(mark, x: x, y: y, locale: Self.posix)
        }
        XCTAssertEqual(spoken(Self.mark(.distance, [(0, 0), (6, 5)]), nm, nmY), "Distance, 5 nm, 7.8 pixels")
        XCTAssertEqual(spoken(Self.mark(.distance, [(0, 0), (12.3, 45.6)]), nil, nil), "Distance, 47.2 pixels")
        XCTAssertEqual(spoken(Self.mark(.angle, [(10, 0), (0, 0), (10, 10)]), nil, nil), "Angle, 45.0° (pixel grid)")
        XCTAssertEqual(spoken(Self.mark(.profile, [(0, 0), (12.3, 45.6)]), nil, nil), "Profile, 47.2 pixels")
    }
}
