//
//  ResultsFormatTests.swift
//  Every sentence and number the Results tray shows (`ResultsFormat`): the groups' names, a row's Value as the
//  owner's room reads it (a mark as `MarkFormat`, a spot as `FFTRoomFormat`), its Source, Record and Method, the spoken row, the line ⌘C copies, the Info fields, the header's count, the states' words and the export's
//  name, message and menu title. Expected strings are literals worked out by hand. Tier 2.
//
//  Mutations sampled (each alone, the named test went red): a metre length shown in metres (the Velox row); the pixel-grid angle
//  shown as physical; "1 results"; the export name keeping the file's extension.
//

import ImagoCore
import XCTest
import TEMCore
import TEMSession
import ImagoFFT
@testable import EMStudio

nonisolated final class ResultsFormatTests: XCTestCase {

    private static let en = Locale(identifier: "en_US")
    private static let nm = AxisCalibration(scale: 0.5, unit: "nm", origin: 0)
    private static let tall = AxisCalibration(scale: 0.8, unit: "nm", origin: 0)
    private static let velox = AxisCalibration(scale: 4.46179e-11, unit: "m", origin: 0)

    private func distance(_ a: ImagePoint, _ b: ImagePoint, x: AxisCalibration?, y: AxisCalibration?, lineage: String? = "s1") -> ResultRow {
        .distance(id: "mark:1", label: "Distance 1", a: a, b: b, x: x, y: y, lineage: lineage)
    }

    private func value(_ row: ResultRow, x: AxisCalibration?, y: AxisCalibration?) -> String {
        ResultsFormat.value(row, x: x, y: y, locale: Self.en)
    }

    private func spotRow(region: ResultRow.Region = .init(col: 0, row: 0, width: 96, height: 64)) -> ResultRow {
        ResultRow(id: "spot:1", product: .spot, label: "Spot 1", entries: [
            .init("d", 0.4, unit: "nm"), .init("q", 2.5, unit: "1/nm"),
            .init("region_col", Double(region.col), unit: "px"), .init("region_row", Double(region.row), unit: "px"),
            .init("region_width", Double(region.width), unit: "px"), .init("region_height", Double(region.height), unit: "px"),
        ])
    }

    // MARK: Groups

    /// The group names, and which room removes a result (there is no ⌫ here). Red under: a group named for the other.
    func testGroupNamesAndOwners() {
        XCTAssertEqual(ResultsFormat.title(.marks), "Marks")
        XCTAssertEqual(ResultsFormat.title(.spots), "FFT Spots")
        XCTAssertEqual(ResultsFormat.owner(.marks), "the Image room")
        XCTAssertEqual(ResultsFormat.owner(.spots), "the FFT room")
    }

    // MARK: The Value column

    /// A distance reads as the Image room's row does: length in the shown unit, then pixels. The oracle is
    /// `MarkFormat.value` itself. Red under: a Velox metre length shown in metres; the pixels dropped; the file's unit used for a
    /// metre axis.
    func testADistanceReadsAsTheImageRoomsRowDoes() {
        // Anisotropic nm pixels: 60 columns of 0.5 and 80 rows of 0.8 nm: sqrt(30² + 64²) = 70.68 nm in 100 px.
        let a = ImagePoint(x: 0, y: 0), b = ImagePoint(x: 60, y: 80)
        XCTAssertEqual(value(distance(a, b, x: Self.nm, y: Self.tall), x: Self.nm, y: Self.tall), "70.7 nm · 100 px")
        // A Velox pixel is in metres: 1000 px of 4.46179e-11 m are 44.6179 nm.
        let far = ImagePoint(x: 1000, y: 0)
        XCTAssertEqual(value(distance(a, far, x: Self.velox, y: Self.velox), x: Self.velox, y: Self.velox), "44.62 nm · 1000 px")
        XCTAssertEqual(value(distance(a, b, x: nil, y: nil), x: nil, y: nil), "100 px")
        // A long one goes on to the next unit as in the row: 19,433 px of 6.54 nm are 127,092 nm.
        let coarse = AxisCalibration(scale: 6.54e-9, unit: "m", origin: 0), across = ImagePoint(x: 19_433, y: 0)
        XCTAssertEqual(value(distance(a, across, x: coarse, y: coarse), x: coarse, y: coarse), "127.1 µm · 19430 px")
        XCTAssertEqual(value(distance(a, across, x: coarse, y: coarse), x: coarse, y: coarse),
                       MarkFormat.value(ImageMark(kind: .distance, points: [a, across]), x: coarse, y: coarse, locale: Self.en))
        for (x, y) in [(Self.nm, Self.tall), (Self.velox, Self.velox), (nil, nil)] as [(AxisCalibration?, AxisCalibration?)] {
            let mark = ImageMark(kind: .distance, points: [a, far])
            XCTAssertEqual(value(distance(a, far, x: x, y: y), x: x, y: y), MarkFormat.value(mark, x: x, y: y, locale: Self.en))
        }
    }

    /// An angle at one decimal, with "(pixel grid)" when it was taken there; a refusal its words, capitalised. Red under: the pixel
    /// grid read as physical; the degree sign dropped.
    func testAnAngleAndItsRefusal() {
        let a = ImagePoint(x: 10, y: 0), v = ImagePoint(x: 0, y: 0), c = ImagePoint(x: 0, y: 10)
        let calibrated = ResultRow.angle(id: "m", label: "Angle 1", a: a, vertex: v, c: c, x: Self.nm, y: Self.nm, lineage: nil)
        let grid = ResultRow.angle(id: "m", label: "Angle 2", a: a, vertex: v, c: c, x: nil, y: nil, lineage: nil)
        XCTAssertEqual(value(calibrated, x: Self.nm, y: Self.nm), "90.0°")
        XCTAssertEqual(value(grid, x: nil, y: nil), "90.0° (pixel grid)")
        let zero = ResultRow.angle(id: "m", label: "Angle 3", a: v, vertex: v, c: c, x: nil, y: nil, lineage: nil)
        XCTAssertEqual(value(zero, x: nil, y: nil), "No angle: an arm has zero length")
    }

    /// A profile as the Image room's row: "Profile · 25 nm", "Profile · 50 px" without a calibration. Red under: the
    /// kind's word dropped; the width shown in place of the length.
    func testAProfileReadsAsTheImageRoomsRowDoes() {
        let a = ImagePoint(x: 0, y: 0), b = ImagePoint(x: 30, y: 40)
        let p = { (x: AxisCalibration?, y: AxisCalibration?) in ResultRow.profile(id: "m", label: "Profile 1", a: a, b: b, width: 5, x: x, y: y, lineage: nil) }
        XCTAssertEqual(value(p(Self.nm, Self.nm), x: Self.nm, y: Self.nm), "Profile · 25 nm")
        XCTAssertEqual(value(p(nil, nil), x: nil, y: nil), "Profile · 50 px")
    }

    /// A spot reads as the FFT room's row: "d 0.4 nm · |q| 2.5 nm⁻¹"; a refused one its reason. Red under: |q| before d; the refusal's
    /// words lost.
    func testASpotReadsAsTheFFTRoomsRowDoes() {
        XCTAssertEqual(value(spotRow(), x: nil, y: nil), FFTRoomFormat.spotValue(d: 0.4, q: 2.5, unit: "nm", locale: Self.en))
        XCTAssertEqual(value(spotRow(), x: nil, y: nil), "d 0.4 nm · |q| 2.5 nm⁻¹")
        let refused = ResultRow.unmeasuredSpot(id: "spot:2", number: 2, clickRow: 64, clickCol: 64,
                                               region: .init(col: 0, row: 0, width: 96, height: 64), reason: ResultRow.reason(.nearDC))
        XCTAssertEqual(value(refused, x: nil, y: nil), "Not measured: the peak nearest the click is within 3 bins of the centre")
    }

    // MARK: Source, Record and the badge

    /// A mark's source, a spot's region (the whole image, or the crop with its corner). Red under: the crop's corner swapped.
    func testSource() {
        let mark = distance(ImagePoint(x: 0, y: 0), ImagePoint(x: 3, y: 4), x: nil, y: nil)
        XCTAssertEqual(ResultsFormat.source(mark, imageWidth: 96, imageHeight: 64), "Image · mark")
        XCTAssertEqual(ResultsFormat.source(spotRow(), imageWidth: 96, imageHeight: 64), "FFT · the whole image")
        XCTAssertEqual(ResultsFormat.source(spotRow(region: .init(col: 16, row: 8, width: 64, height: 64)), imageWidth: 96, imageHeight: 64),
                       "FFT · region 64 × 64 px at (16, 8)")
        XCTAssertEqual(ResultsFormat.source(spotRow(region: .init(col: 0, row: 0, width: 96, height: 64)), imageWidth: 128, imageHeight: 64),
                       "FFT · region 96 × 64 px at (0, 0)", "a crop the size of another image is a crop")
    }

    /// The Record column: the node of a saved mark, else "not recorded" (a spot never claims a node). Red under: "not recorded"
    /// written for a mark that has a node.
    func testRecord() {
        XCTAssertEqual(ResultsFormat.record(distance(ImagePoint(x: 0, y: 0), ImagePoint(x: 3, y: 4), x: nil, y: nil)), "s1")
        XCTAssertEqual(ResultsFormat.record(distance(ImagePoint(x: 0, y: 0), ImagePoint(x: 3, y: 4), x: nil, y: nil, lineage: nil)),
                       "not recorded")
        XCTAssertEqual(ResultsFormat.record(spotRow()), "not recorded")
    }

    /// The Method column names the method; the tooltip stays the producer's sentence. No row is labelled "Unvalidated", whatever
    /// the file's reader notes say. Red under: an "Unvalidated · <note>" label back.
    func testTheBadge() {
        let d = distance(ImagePoint(x: 0, y: 0), ImagePoint(x: 3, y: 4), x: nil, y: nil)
        XCTAssertEqual(ResultsFormat.badge(d), "Closed form")
        XCTAssertEqual(ResultsFormat.badge(spotRow()), "Spot centroid")
        XCTAssertEqual(ResultsFormat.validation(d), "Closed form from the pixel coordinates and the file's scale, to 1e-12 relative; the scale as the file states it")
        XCTAssertEqual(ResultsFormat.validation(spotRow()), "T" + FFTExport.spotsValidation.dropFirst(), "a sentence starts with a capital")
        for text in ["at% needs two elements", "t needs λ", "± is 1σ", "Δq, λ and L", "t/λ of each pixel", ""] { XCTAssertEqual(ResultsFormat.sentence(text), text) }
    }

    // MARK: Spoken, copied, Info

    /// One spoken sentence: the label, the value with "px" as pixels, the badge, the record. Red under: "px" left as letters.
    func testTheSpokenRow() {
        let d = distance(ImagePoint(x: 0, y: 0), ImagePoint(x: 60, y: 80), x: Self.nm, y: Self.tall)
        let v = value(d, x: Self.nm, y: Self.tall)
        XCTAssertEqual(ResultsFormat.spoken(d, value: v, badge: ResultsFormat.badge(d)),
                       "Distance 1, 70.7 nm, 100 pixels, Closed form, recorded as s1")
        XCTAssertEqual(ResultsFormat.spoken(spotRow(), value: "d 0.4 nm · |q| 2.5 nm⁻¹", badge: "Spot centroid"),
                       "Spot 1, d 0.4 nm, |q| 2.5 nm⁻¹, Spot centroid, not recorded")
        XCTAssertEqual(ResultsFormat.spoken(spotRow(), value: "Δq 0.0125 Å⁻¹/px", badge: "Ring calibration"),
                       "Spot 1, Δq 0.0125 inverse ångströms per pixel, Ring calibration, not recorded")
    }

    /// Copy and ⌘C: the tray's four columns, tab-separated, one line per row, in the order given. Red under: the columns reordered; a
    /// separator other than a tab.
    func testTheCopiedLines() {
        let image = CalibratedImage(width: 96, height: 64, pixels: [Float](repeating: 0, count: 96 * 64), x: Self.nm, y: Self.tall,
                                    fileName: "scan.dm4", source: "o", voltage: nil)
        let measured = [distance(ImagePoint(x: 0, y: 0), ImagePoint(x: 60, y: 80), x: Self.nm, y: Self.tall), spotRow()]
        let rows = ResultsTrayRow.rows(measured, image: image, session: [], locale: Self.en)
        XCTAssertEqual(rows.map(\.section), ["Marks", "FFT Spots"])
        XCTAssertEqual(ResultsTrayRow.copyText(rows).components(separatedBy: "\n"), [
            "Distance 1\t70.7 nm · 100 px\t\tImage · mark",
            "Spot 1\td 0.4 nm · |q| 2.5 nm⁻¹\t\tFFT · the whole image",
        ])
        XCTAssertEqual(ResultsTrayRow.copyText([]), "")
    }

    /// The ± column takes the uncertainty out of the value's text, with its unit, part by part. Red under: a unit lost; a part with no
    /// uncertainty dropped; a ± inside words taken apart.
    func testTheUncertaintyHasItsOwnColumn() {
        func check(_ text: String, _ value: String, _ uncertainty: String, line: UInt = #line) {
            let parts = ResultsTrayRow.parts(text)
            XCTAssertEqual(parts.value, value, line: line)
            XCTAssertEqual(parts.uncertainty, uncertainty, line: line)
        }
        check("70.7 nm · 100 px", "70.7 nm · 100 px", "")
        check("12.3 ± 0.4 at% · 10.1 ± 0.3 wt%", "12.3 at% · 10.1 wt%", "0.4 at% · 0.3 wt%")
        check("34.5 at% · I 4.318e7 ± 2.1e5", "34.5 at% · I 4.318e7", "2.1e5")
        check("net 7242 ± 122 counts · at%: no k-factor", "net 7242 counts · at%: no k-factor", "122 counts")
        check("12,3 ± 0,4 at%", "12,3 at%", "0,4 at%")
        check("mean (3 ± 1)", "mean (3 ± 1)", "")
    }

    /// The Info tab's fields: a number with its unit as displayed, a words-only entry its words, an empty one a dash.
    /// Red under: the unit dropped; a nil value shown as 0.
    func testInfoFields() {
        func field(_ entry: ResultRow.Entry) -> (name: String, text: String) { ResultsFormat.field(entry, locale: Self.en) }
        XCTAssertEqual(field(.init("width", 12.5, unit: "px")).text, "12.5 px")
        XCTAssertEqual(field(.init("third", 1.0 / 3.0, unit: "nm")).text, "0.3333 nm")
        XCTAssertEqual(field(.init("angle", 90, unit: "deg", text: "taken on the pixel grid")).text, "90.0° · taken on the pixel grid")
        XCTAssertEqual(field(.init("outcome", nil, text: "not measured")).text, "not measured")
        XCTAssertEqual(field(.init("nothing", nil)).text, "—")
        XCTAssertEqual(field(.init("v", .nan, unit: "px")).text, "—", "a number that is not one has no unit")
        XCTAssertEqual(field(.init("width", 12.5, unit: "px")).name, "Width")
    }

    /// A quantity has the digits its uncertainty supports, as its room shows it, and the row keeps every digit for the CSV. Red before: "282.804 bin",
    /// a t/λ of 0.499984, "73.2949 at%" beside a 1σ of 0.4.
    func testAFieldShowsTheDigitsTheMeasurementKnows() {
        func text(_ name: String, _ value: Double, _ unit: String = "", sigma: Double? = nil, _ locale: Locale = Self.en) -> String {
            let entry = ResultRow.Entry(name, value, unit: unit)
            let row = ResultRow(id: "r", product: .edsComposition, label: "r", entries: [entry] + (sigma.map { [.init(name + "_sigma", $0, unit: unit)] } ?? []))
            XCTAssertEqual(row.entry(name)?.value, value)
            return ResultsFormat.field(entry, in: row, locale: locale).text
        }
        XCTAssertEqual(text("centroid_col", 282.804, "bin"), "282.8 bin")
        XCTAssertEqual(text("t_over_lambda_q1", 0.499984), "0.500")
        XCTAssertEqual(text("at", 73.2949, "at%"), "73.29 at%", "two places without a σ, as in the EDS room")
        XCTAssertEqual(text("at", 0.04, "at%", sigma: .nan), "0.04 at%", "a trace is no zero")
        XCTAssertEqual(ResultsFormat.field(.init("at", 73.2949, unit: "at%"), locale: Self.en).text, "73.3 at%", "one in the EELS room")
        XCTAssertEqual(text("at", 73.2949, "at%", sigma: 0.4183), "73.29 at%")
        XCTAssertEqual(text("at", 73.2949, "at%", sigma: 4.183), "73.3 at%")
        XCTAssertEqual(text("at", 73.2949, "at%", sigma: 0), "73.29 at%")
        XCTAssertEqual(text("at", 0, "at%", sigma: 0.4), "0.00 at%", "a zero has its σ's places too")
        XCTAssertEqual(text("at", 5.1234, "at%", sigma: 0.0996), "5.12 at%", "0.0996 is 0.10, two digits")
        XCTAssertEqual(text("net", 7242.4, "counts", sigma: 121.7), "7242 counts", "never rounded before the decimal mark")
        XCTAssertEqual(text("intensity", 4.31789e7, sigma: 2.0963e5), "4.318e7")
        XCTAssertEqual(text("intensity", 4.31789e7, sigma: 2.0963e5, Locale(identifier: "de_DE")), "4,318e7")
        XCTAssertEqual(text("intensity", 2.04, sigma: 1.03), "2.0")
        XCTAssertEqual(text("intensity", 7242.4, sigma: 121.7), "7242", "never rounded before the decimal mark")
        XCTAssertEqual(text("intensity", 45_678.9, sigma: 1234.5), "45679")
        XCTAssertEqual(text("intensity", 1.871e-4, sigma: 1.7e-5), "1.87e-4")
        XCTAssertEqual(text("delta", 0.31, "%"), "+0.31 %")
        XCTAssertEqual(text("delta", -0.31, "%"), "-0.31 %")
        XCTAssertEqual(text("delta", 0.001, "%"), "0.00 %")
        let bound = ResultRow(id: "b", product: .edsComposition, label: "b", entries: [.init("net", 0, unit: "counts", text: ResultRow.edsAtBound), .init("at", 0, unit: "at%")])
        XCTAssertEqual(ResultsFormat.listed(bound).map(\.name), ["net", "net"], "its value and why, not detected is no 0 at%")
        XCTAssertEqual(text("intensity", 0, sigma: 2.1e-5), "0", "as in Value, no row of zeros")
        XCTAssertEqual(text("i_total", 2_637_954, "counts"), "2637954 counts", "a count stays whole, as in the EELS room's table")
        XCTAssertEqual(text("net", 72_424.4, "counts"), "72424 counts")
        let path = ResultRow.Entry("mean_free_path", 112.34, unit: "nm", text: "Iakoubovskii, 2.27 g/cm³")
        XCTAssertEqual(ResultsFormat.field(path, locale: Locale(identifier: "de_DE")).text, "112,3 nm · Iakoubovskii, 2,27 g/cm³", "one decimal mark")
        XCTAssertEqual(ResultsFormat.field(path, locale: Self.en).text, "112.3 nm · Iakoubovskii, 2.27 g/cm³")
        XCTAssertEqual(text("pixels", 1_048_576, "px"), "1048576 px")
        XCTAssertEqual(text("L_px", 12345.678, "px"), "12346 px")
        XCTAssertEqual(text("L_mm", 1234.56, "mm"), "1234.6 mm")
        XCTAssertEqual(text("at", 0.0021, "at%", sigma: 0.0004), "0.00210 at%")
        let sigma = ResultRow.Entry("at_sigma", 0.4183, unit: "at%")
        let row = ResultRow(id: "r", product: .edsComposition, label: "r", entries: [.init("at", 73.2949, unit: "at%"), sigma])
        XCTAssertEqual(ResultsFormat.field(sigma, in: row, locale: Self.en).text, "0.42 at%")
        XCTAssertEqual(ResultsFormat.field(sigma, in: row, locale: Self.en).name, "Atomic percent, 1σ")
        XCTAssertEqual(ResultsFormat.edsValue(row, locale: Self.en), "73.29 ± 0.42 at%", "Value and the field below it agree")
        let exact = ResultRow(id: "r", product: .edsComposition, label: "r", entries: [.init("at", 73.2949, unit: "at%"), .init("at_sigma", 0, unit: "at%")])
        XCTAssertEqual(ResultsFormat.edsValue(exact, locale: Self.en), "73.29 at%", "a σ of zero is none")
    }

    /// What the pictures of 29 December showed: "0,2351 nm" with "up to 0.3 %" in one row, "not detected" twice, a 1σ away from its value, an I
    /// alone at a line's end, "I -3 ± 1" over "-3,0" and "1,0".
    func testARowSaysEachThingOnceAndInOneWay() {
        let de = Locale(identifier: "de_DE"), neighbour = "another peak above 10 % of the spot's power within 3 bins: d may be off by up to 0.3 %"
        let spot = ResultRow(id: "s", product: .spot, label: "Spot 1", entries: [.init("d", 0.2351449, unit: "nm", text: neighbour), .init("q", 4.252697, unit: "1/nm")])
        let d = ResultsFormat.listed(spot)
        XCTAssertEqual(d.map(\.name), ["d", "d", "q"])
        XCTAssertEqual(ResultsFormat.field(d[0], in: spot, locale: de).text, "0,2351 nm")
        XCTAssertEqual(ResultsFormat.note(d[1], locale: de), "Another peak above 10 % of the spot's power within 3 bins: d may be off by up to 0,3 %")
        XCTAssertEqual(ResultsFormat.note(.init("method", nil, text: "Window 0.5 to 1.25 eV, exSpy 0.3.2, tables v1.5.0, 20.5 mrad."), locale: de),
                       "Method in full: Window 0,5 to 1,25 eV, exSpy 0.3.2, tables v1.5.0, 20,5 mrad.")
        XCTAssertEqual(ResultsFormat.field(.init("region", nil, text: "Grain 1.2"), locale: de).text, "Grain 1.2", "a name")
        let why = "no line of B lies in the fitted range (0.2–20 keV)"
        let noAt = ResultRow(id: "n", product: .edsComposition, label: "B", entries: [.init("net", 900, unit: "counts"), .init("at", nil, unit: "at%", text: why)])
        XCTAssertEqual(ResultsFormat.value(noAt, x: nil, y: nil, locale: de), "net 900 counts · at%: no line of B lies in the fitted range (0,2–20 keV)")
        let refused = ResultRow(id: "r", product: .edsComposition, label: "B", entries: [], refusal: why)
        XCTAssertEqual(ResultsFormat.value(refused, x: nil, y: nil, locale: de), "No line of B lies in the fitted range (0,2–20 keV)")
        XCTAssertEqual(ResultsFormat.value(refused, x: nil, y: nil, locale: Self.en), "No line of B lies in the fitted range (0.2–20 keV)")
        // Value and the field round alike, also half way between two decimals. Red before: "0.524" over "0.523".
        let thick = ResultRow(id: "t", product: .eelsThickness, label: "t", entries: [.init("t_over_lambda", 0.5235)])
        XCTAssertEqual(ResultsFormat.value(thick, x: nil, y: nil, locale: Self.en), "t/λ " + ResultsFormat.field(thick.entries[0], in: thick, locale: Self.en).text)

        let bound = ResultRow(id: "b", product: .edsComposition, label: "Cu", entries: [.init("net", 0, unit: "counts", text: ResultRow.edsAtBound), .init("net_sigma", 12, unit: "counts")])
        let net = ResultsFormat.listed(bound)
        XCTAssertEqual(ResultsFormat.edsValue(bound, locale: de), "not detected")
        XCTAssertEqual(net.map { ResultsFormat.note($0, locale: de) ?? ResultsFormat.field($0, in: bound, locale: de).text },
                       ["0 counts", "12 counts", "Held at 0 by the fit's non-negativity bound; its 1σ is the scale of an upper limit"])
        XCTAssertEqual(bound.entry("net")?.text, ResultRow.edsAtBound, "the CSV keeps the kit's words")

        func edge(_ i: Double, _ s: Double?) -> ResultRow {
            ResultRow(id: "e", product: .eelsEdge, label: "e", entries: [.init("intensity", i), .init("intensity_sigma", s), .init("at", 34.512, unit: "at%"),
                                                                       .init("exponent_r", 3.1), .init("at_sigma", 0.314, unit: "at%")])
        }
        XCTAssertEqual(ResultsFormat.listed(edge(1, 1)).map(\.name), ["intensity", "intensity_sigma", "at", "at_sigma", "exponent_r"])
        XCTAssertEqual(ResultsFormat.unbroken(ResultsFormat.eelsEdgeValue(edge(4.318e7, 2.1e5), locale: Self.en)),
                       "34.51\u{00A0}±\u{00A0}0.31\u{00A0}at% · I\u{00A0}4.318e7\u{00A0}±\u{00A0}2.1e5")
        XCTAssertEqual(ResultsFormat.unbroken("The fit has no answer for this edge, 3 of 5"), "The fit has no answer for this edge, 3 of 5")
        // Value, its fields and the EELS room's cell agree, with the digits σ supports.
        for (i, s, value, sigma) in [(-3, 1, "-3.0", "1.0"), (4.318e7, 2.1e6, "4.32e7", "2.1e6"), (4.318e7, 2.1e2, "4.318e7", "210"), (1234, 56, "1234", "56"),
                                     (4.31789e7, 2.1e2, "4.3179e7", "210"), (0.5, 0.0005, "0.50000", "0.00050"), (12345.678, 0.012, "12345.678", "0.012"),
                                     (12.345678, 0.00012, "12.346", "1.2e-4"), (50, 2e6, "50", "2e6"), (0, 2.1e-5, "0", "2.1e-5"), (0.01, 0.9, "0.01", "0.90")] {
            let row = edge(i, s)
            XCTAssertEqual(ResultsFormat.field(row.entries[0], in: row, locale: Self.en).text, value)
            XCTAssertEqual(ResultsFormat.field(row.entries[1], in: row, locale: Self.en).text, sigma)
            XCTAssertTrue(ResultsFormat.eelsEdgeValue(row, locale: Self.en).hasSuffix("I \(value) ± \(sigma)"), ResultsFormat.eelsEdgeValue(row, locale: Self.en))
        }
        XCTAssertTrue(ResultsFormat.eelsEdgeValue(edge(4.31789e7, 0), locale: Self.en).hasSuffix("I 4.318e7"), "a σ of zero is none")
    }

    /// A file in metres reads in nm in the fields too, as in Value above them. Red before: "0.0000000446179 m".
    func testAFieldHasTheUnitOfTheValueAboveIt() {
        let row = distance(ImagePoint(x: 0, y: 0), ImagePoint(x: 1000, y: 0), x: Self.velox, y: Self.velox)
        func text(_ name: String, _ row: ResultRow) throws -> String {
            ResultsFormat.field(try XCTUnwrap(row.entry(name)), in: row, x: Self.velox, y: Self.velox, locale: Self.en).text
        }
        XCTAssertEqual(try text("length", row), "44.62 nm")
        // The field, Value and the Image room's row have the same digits (#1440). Red before: "5.186 nm" and "199.4 px" in the fields.
        let fine = AxisCalibration(scale: 2.6e-11, unit: "m", origin: 0), b = ImagePoint(x: 199.45, y: 0)
        let short = distance(ImagePoint(x: 0, y: 0), b, x: fine, y: fine)
        func field(_ name: String) throws -> String {
            ResultsFormat.field(try XCTUnwrap(short.entry(name)), in: short, x: fine, y: fine, locale: Self.en).text
        }
        XCTAssertEqual("\(try field("length")) · \(try field("length_px"))", "5.19 nm · 199.4 px")
        XCTAssertEqual(ResultsFormat.value(short, x: fine, y: fine, locale: Self.en), "5.19 nm · 199.4 px")
        // 9 px of 0.25 nm lie half way between 2.2 and 2.3: the row, Value and the field round to the same one.
        let quarter = AxisCalibration(scale: 2.5e-10, unit: "m", origin: 0)
        let half = distance(ImagePoint(x: 0, y: 0), ImagePoint(x: 9, y: 0), x: quarter, y: quarter)
        XCTAssertEqual(ResultsFormat.value(half, x: quarter, y: quarter, locale: Self.en), "2.2 nm · 9 px")
        XCTAssertEqual(ResultsFormat.field(try XCTUnwrap(half.entry("length")), in: half, x: quarter, y: quarter, locale: Self.en).text, "2.2 nm")
        let spot = ResultRow(id: "s", product: .spot, label: "Spot 1", entries: [.init("d", 2.351449e-10, unit: "m"), .init("q", 4.252697e9, unit: "1/m")])
        XCTAssertEqual(try text("d", spot), "0.2351 nm")
        XCTAssertEqual(try text("q", spot), "4.253 nm⁻¹")
        XCTAssertEqual(ResultsFormat.value(spot, x: nil, y: nil, locale: Self.en), "d 0.2351 nm · |q| 4.253 nm⁻¹")
    }

    /// A sentence is a note, which wraps; a value stays a row. Red before: "± is 1σ of the fit, l…atter around the fit)".
    func testASentenceIsANoteAndAValueARow() {
        XCTAssertEqual(ResultsFormat.note(.init("caveat", nil, text: ResultRow.eelsSigmaCaveat)), ResultRow.eelsSigmaCaveat)
        XCTAssertEqual(ResultsFormat.note(.init("method", nil, text: String(repeating: "m", count: 41))), "Method in full: " + String(repeating: "m", count: 41))
        XCTAssertEqual(ResultsFormat.note(.init("below_detection", nil, text: ResultRow.eelsBelowDetection)), "Below" + ResultRow.eelsBelowDetection.dropFirst(5))
        XCTAssertEqual(ResultsFormat.note(.init("at", nil, text: EELSEdgeRow.atomicNeedsTwoQuantified)), EELSEdgeRow.atomicNeedsTwoQuantified)
        XCTAssertNil(ResultsFormat.note(.init("region", nil, text: "Whole map")))
        XCTAssertNil(ResultsFormat.note(.init("d", 0.4, unit: "nm", text: String(repeating: "m", count: 41))), "a number is never only in a note")
    }

    /// The last line says what the reader can do. Red before: "Remove it in the EELS room." under the whole map's thickness, which nothing removes.
    func testOnlyWhatCanBeRemovedSaysSo() {
        func note(_ product: ResultRow.Product, _ id: String) -> String { ResultsFormat.ownerNote(.init(id: id, product: product, label: "r", entries: [])) }
        XCTAssertEqual(note(.distance, "mark:1"), "Remove it in the Image room.")
        XCTAssertEqual(note(.ring, "ring:1"), "Remove it in the Diffraction room.")
        XCTAssertEqual(note(.calibration, "calibration"), "Remove it with Clear in the Diffraction room.")
        XCTAssertEqual(note(.eelsThickness, "eels:thickness:1B"), "Remove it with its region in the EELS room.")
        XCTAssertEqual(note(.eelsEdge, "eels:edge:1B:Fe-L3"), "Remove it with its region in the EELS room.")
        for (product, id) in [(.eelsThickness, "eels:thickness:whole"), (.eelsEdge, "eels:edge:whole:Fe-L3"), (.edsComposition, "eds:Whole map:Fe:Fe-K")] as [(ResultRow.Product, String)] {
            XCTAssertFalse(note(product, id).contains("Remove"), id)
            XCTAssertTrue(note(product, id).contains("replaces it"), id)
        }
    }

    // MARK: The header and the states

    /// "1 result", "12 results"; the header's summary with the hidden count; the session sentence's fallback. Red under: "1 results";
    /// the hidden count shown when nothing is hidden.
    func testCountsAndTheSummary() {
        XCTAssertEqual(ResultsFormat.count(1), "1 result")
        XCTAssertEqual(ResultsFormat.count(0), "0 results")
        XCTAssertEqual(ResultsFormat.count(12), "12 results")
        XCTAssertEqual(ResultsFormat.count(12), "12 results")
        XCTAssertEqual(ResultsFormat.count(1), "1 result")
    }

    /// #1031: the empty state names every room that sends rows here, from the groups' owners, not Image and FFT alone.
    /// Red before: the sentence named only the Image and FFT rooms.
    func testTheEmptyStateNamesEveryRoomThatSendsResults() {
        for group in ResultRow.Group.allCases {
            let room = ResultsFormat.owner(group).replacingOccurrences(of: "the ", with: "").replacingOccurrences(of: " room", with: "")
            XCTAssertTrue(ResultsFormat.emptyDetail.contains(room), "\(room) is not named")
        }
    }

    func testTheStatesWords() {
        XCTAssertEqual(ResultsFormat.emptyTitle, "No results yet")
        XCTAssertEqual(ResultsFormat.emptyDetail, "Measure in the Image, FFT, Diffraction, EDS or EELS room; the numbers appear here.")
    }

    // MARK: Export

    /// The save panel starts as the bare stem plus ".results" (the content type adds ".csv"): "scan.results" for "scan.dm4". Red
    /// under: the file's extension kept ("scan.dm4.results"); ".csv" added by hand.
    func testTheExportName() {
        XCTAssertEqual(ExportSnapshot.resultsName(fileName: "scan.dm4"), "scan.results")
        XCTAssertEqual(ExportSnapshot.resultsName(fileName: "scan.v2.tif"), "scan.v2.results")
        XCTAssertEqual(ExportSnapshot.resultsName(fileName: ""), "image.results")
    }

    func testTheExportWords() {
        XCTAssertEqual(ResultsFormat.exportMessage(rows: 3, groups: [.marks, .spots]),
                       "3 results · Marks and FFT Spots · numbers exact, one line per quantity")
        XCTAssertEqual(ResultsFormat.exportMessage(rows: 1, groups: [.marks]), "1 result · Marks · numbers exact, one line per quantity")
        XCTAssertEqual(ResultsFormat.exportingDoneLine(name: "scan.results.csv", rows: 3), "Exported scan.results.csv — 3 results")
    }
}
