//
//  ResultsFormat.swift
//  Role: every sentence and number the Results tray shows of a file's measurements: the
//        group names, a row's Value, Source, Record and badge, the header count, the Info fields, the spoken row, and
//        the export's words. Pure, `nonisolated`, so a test pins each as `MarkFormat` does.
//
//        THE TRAY AUTHORS NO CLAIM OF TRUST: the Info tab's Method is `ResultRow.Product.badge` (the method's name) and its tooltip is
//        `ResultRow.Product.validation` (the producer's constant); no trust label is added. Values are the owners' Doubles brought
//        to the same text the owner's room shows (a mark as `MarkFormat`, a spot as `FFTRoomFormat`); the file's Doubles are in
//        the CSV.
//

import ImagoCore
import ImagoFFT
import Foundation
import ShellControls
import TEMCore
import TEMSession

nonisolated enum ResultsFormat {

    // MARK: Groups

    static func title(_ group: ResultRow.Group) -> String {
        switch group {
        case .marks: "Marks"
        case .spots: "FFT Spots"
        case .calibration: "Calibration"
        case .rings: "Rings and spots"
        case .eds: "EDS composition"
        case .eelsThickness: "EELS thickness"
        case .eelsEdges: "EELS edges"
        }
    }

    /// Where a group's rows are made and removed: the row says so, as there is no ⌫ here.
    static func owner(_ group: ResultRow.Group) -> String {
        switch group {
        case .marks: "the Image room"
        case .spots: "the FFT room"
        case .calibration, .rings: "the Diffraction room"
        case .eds: "the EDS room"
        case .eelsThickness, .eelsEdges: "the EELS room"
        }
    }

    // MARK: A row

    /// The Value column: a mark as the Image room's row reads (`MarkFormat.value`), a spot as the FFT room's (`FFTRoomFormat`),
    /// a refusal its words. `x`, `y`: the FILE's axes, which decide the unit a metre length is shown in.
    static func value(_ row: ResultRow, x: AxisCalibration?, y: AxisCalibration?, locale: Locale = UnitDisplay.reader) -> String {
        if let refusal = row.refusal { return words(refusal.prefix(1).uppercased() + refusal.dropFirst(), locale: locale) }
        switch row.product {
        case .distance:
            guard let pixels = row.entry("length_px")?.value else { return "—" }
            let px = "\(MarkFormat.lengthNumber(pixels, pixels: pixels, locale: locale)) px"
            guard let length = row.entry("length"), let physical = length.value else { return px }
            let shown = lengthShown(physical, unit: length.unit, x: x, y: y)
            return "\(MarkFormat.lengthNumber(shown.value, pixels: pixels, locale: locale)) \(shown.unit) · \(px)"
        case .angle:
            guard let angle = row.entry("angle"), let degrees = angle.value else { return "—" }
            let text = UnitDisplay.fixed(degrees, places: 1, locale: locale)
            return angle.text.hasSuffix("pixel grid") ? "\(text)° (pixel grid)" : "\(text)°"
        case .profile:
            guard let pixels = row.entry("length_px")?.value else { return "—" }
            guard let length = row.entry("length"), let physical = length.value else {
                return "Profile · \(MarkFormat.lengthNumber(pixels, pixels: pixels, locale: locale)) px"
            }
            let shown = lengthShown(physical, unit: length.unit, x: x, y: y)
            return "Profile · \(MarkFormat.lengthNumber(shown.value, pixels: pixels, locale: locale)) \(shown.unit)"
        case .spot:
            guard let d = row.entry("d"), let dv = d.value, let q = row.entry("q")?.value else { return "—" }
            return FFTRoomFormat.spotValue(d: dv, q: q, unit: d.unit, locale: locale)
        case .calibration:
            guard let dq = row.entry("delta_q")?.value else { return "—" }
            return "Δq \(UnitDisplay.number(dq, digits: 5, locale: locale)) Å⁻¹/px"
        case .ring:
            guard let d = row.entry("d")?.value else { return "—" }
            let family = row.entry("family")?.text ?? ""
            return "d \(UnitDisplay.number(d, digits: 5, locale: locale)) Å\(family.isEmpty ? "" : " · \(family)")"
        case .edsComposition:
            return edsValue(row, locale: locale)
        case .eelsThickness:
            return eelsThicknessValue(row, locale: locale)
        case .eelsEdge:
            return eelsEdgeValue(row, locale: locale)
        }
    }

    /// An EELS thickness row as the EELS room's thickness line reads it (`EELSRoomFormat.thicknessLine`): "t/λ 0.523 (IQR 0.481–0.571) · t 62.8 nm"
    /// over the whole map, "t/λ 0.512" for a drawn region's summed spectrum; a t the room cannot give says it needs λ, never a number.
    static func eelsThicknessValue(_ row: ResultRow, locale: Locale = UnitDisplay.reader) -> String {
        guard let t = row.entry("t_over_lambda")?.value else { return "—" }
        var text = "t/λ \(EELSRoomFormat.fixed(t, 3, locale: locale))"
        if let q1 = row.entry("t_over_lambda_q1")?.value, let q3 = row.entry("t_over_lambda_q3")?.value {
            text += " (IQR \(EELSRoomFormat.fixed(q1, 3, locale: locale))–\(EELSRoomFormat.fixed(q3, 3, locale: locale)))"
        }
        if let thickness = row.entry("thickness") {
            text += " · " + (thickness.value.map { "t \(EELSRoomFormat.sig($0, 3, locale: locale)) nm" } ?? thickness.text)
        }
        return text
    }

    /// An EELS edge row: "34.50 ± 0.31 at% · 30.10 ± 0.28 wt% · I 4.318e7 ± 2.1e5" when the fit gave a composition (the room's cells), else I
    /// and why there is no at%; an edge at or under 3σ reads "below detection" in place of its at%, never a bare number.
    static func eelsEdgeValue(_ row: ResultRow, locale: Locale = UnitDisplay.reader) -> String {
        let intensity = row.entry("intensity")?.value.map { i in
            let shown = EELSRoomFormat.intensity(i, row.entry("intensity_sigma")?.value, locale: locale)
            return "I " + shown.value + (shown.sigma.map { " ± " + $0 } ?? "")
        }
        if let detection = row.entry("below_detection") {
            let words = detection.text == EELSEdgeRow.notDetectedWords ? "not detected" : "below detection"
            return ([intensity].compactMap { $0 } + [words]).joined(separator: " · ")
        }
        var parts: [String] = []
        for name in ["at", "wt"] {
            guard let value = row.entry(name)?.value else { continue }
            parts.append("\(EELSRoomFormat.percent(value, row.entry(name + "_sigma")?.value, locale: locale)) \(name)%")
        }
        if let intensity { parts.append(intensity) }
        if row.entry("at")?.value == nil, let why = row.entry("at")?.text, !why.isEmpty { parts.append("at%: \(words(why, locale: locale))") }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    /// An EDS row: "12.34 ± 0.42 at% · 10.12 ± 0.31 wt%" when the fit gave a composition, else its net counts and why there is no at%,
    /// "net 7242 ± 122 counts · at%: <the fit's reason>"; a row held at the fit's bound reads "not detected", never a number (why: `heldAtBound`).
    static func edsValue(_ row: ResultRow, locale: Locale = UnitDisplay.reader) -> String {
        if let net = row.entry("net"), net.text == ResultRow.edsAtBound { return "not detected" }
        func measured(_ name: String) -> String? {
            guard let entry = row.entry(name), let value = entry.value else { return nil }
            let sigma = row.entry(name + "_sigma").flatMap { sigma in
                sigma.value.flatMap { $0 == 0 || !$0.isFinite ? nil : " ± " + number($0, digits(sigma, in: row), locale: locale) }
            }
            return number(value, digits(entry, in: row), locale: locale) + (sigma ?? "")
        }
        let parts = ["at", "wt"].compactMap { name in measured(name).map { "\($0) \(name)%" } }
        if !parts.isEmpty { return parts.joined(separator: " · ") }
        guard let net = measured("net") else { return "—" }
        let why = words(row.entry("at")?.text ?? "", locale: locale)
        return "net \(net) counts" + (why.isEmpty ? "" : " · at%: \(why)")
    }

    /// A length in the file's unit as the Image room shows it: a metre axis in nm, µm or mm (`MarkFormat.shown`), any other unit
    /// as `UnitWords` spells it, and a long one in the next larger unit (`MarkFormat.long`).
    static func lengthShown(_ value: Double, unit: String, x: AxisCalibration?, y: AxisCalibration?) -> (value: Double, unit: String) {
        let axes = MarkFormat.shown(x: x, y: y)
        let shown = axes.unit == nil ? value : value * axes.factor, long = MarkFormat.long(shown, unit: axes.unit ?? unit)
        return (shown * long.factor, UnitWords(long.unit).label)
    }

    /// The From column: where the measurement was made.
    static func source(_ row: ResultRow, imageWidth: Int, imageHeight: Int) -> String {
        switch row.group {
        case .marks:
            return "Image · mark"
        case .spots:
            guard let width = row.entry("region_width")?.value, let height = row.entry("region_height")?.value,
                  let col = row.entry("region_col")?.value, let top = row.entry("region_row")?.value else { return "FFT" }
            if Int(width) == imageWidth, Int(height) == imageHeight, col == 0, top == 0 { return "FFT · the whole image" }
            return "FFT · region \(Int(width)) × \(Int(height)) px at (\(Int(col)), \(Int(top)))"
        case .calibration, .rings:
            return "Diffraction"
        case .eds:
            return "EDS · \(row.entry("region")?.text ?? "")"
        case .eelsThickness, .eelsEdges:
            return "EELS · \(row.entry("region")?.text ?? "")"
        }
    }

    /// The Info tab's Record: the mark's node in the session record, else "not recorded" (spots are not recorded until the
    /// Diffraction design's nodes exist; the room never implies they were saved).
    static func record(_ row: ResultRow) -> String { row.lineage ?? "not recorded" }

    /// The Method: the method's name, the same for every file.
    static func badge(_ row: ResultRow) -> String { row.product.badge }

    /// The Info field under it: the producer's own sentence, without the path of the check in the repository, which the CSV keeps.
    static func validation(_ row: ResultRow) -> String { sentence(row.product.validation.replacing(" (tools/parity/profile-parity)", with: "")) }

    /// `text` with a capital where it starts with a word: "the spot centroid" but not "at%", "d", "t/λ" or "±".
    static func sentence(_ text: String) -> String {
        let first = text.prefix { !$0.isWhitespace }
        guard first.count > 1, first.allSatisfy({ $0.isLetter || $0 == "-" }) else { return text }
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// The Info tab's last line: where the row goes away. A mark, a spot and a ring are removed where they were made, a drawn EELS region's rows
    /// with the region, a scale with the room's Clear; what a room computed for the whole map is only replaced.
    static func ownerNote(_ row: ResultRow) -> String {
        let room = owner(row.group)
        switch row.group {
        case .marks, .spots, .rings: return "Remove it in \(room)."
        case .calibration: return "Remove it with Clear in \(room)."
        case .eelsThickness where !row.id.contains(":whole"), .eelsEdges where !row.id.contains(":whole"): return "Remove it with its region in \(room)."
        case .eds, .eelsThickness, .eelsEdges: return "Computed in \(room); the next result there replaces it."
        }
    }

    /// One sentence for VoiceOver: "Distance 1, 12.4 nm, 50 pixels, <badge>, recorded as s7".
    static func spoken(_ row: ResultRow, value: String, badge: String) -> String {
        let words = value.replacing(" · ", with: ", ").replacing(" px", with: " pixels").replacing("Å⁻¹/px", with: UnitWords("Å⁻¹/px").spoken)
        return "\(row.label), \(FFTRoomFormat.spoken(words)), \(badge.replacing(" · ", with: " ")), \(row.lineage.map { "recorded as \($0)" } ?? "not recorded")"
    }

    // MARK: Info

    /// A quantity's name as the rooms write it, for the name the CSV has. The CSV keeps its own (`ResultRow.Entry.name`).
    static let fieldTitles: [String: String] = [
        // Marks: the points in the image's pixels.
        "length": "Length", "length_px": "Length in pixels", "width": "Width", "angle": "Angle",
        "x1": "x₁", "y1": "y₁", "x2": "x₂", "y2": "y₂", "x3": "x₃", "y3": "y₃",
        // FFT spots.
        "centroid_col": "Peak column", "centroid_row": "Peak row", "click_col": "Clicked column", "click_row": "Clicked row",
        "region_col": "Region left", "region_row": "Region top", "region_width": "Region width", "region_height": "Region height",
        // Diffraction.
        "qx": "qx", "qy": "qy", "standard": "Standard", "d_listed": "Listed d", "delta_q": "Δq", "wavelength": "Wavelength", "L_px": "Camera length in pixels",
        "L_mm": "Camera length", "fit_vs_file": "Δq against the file", "family": "Family", "delta": "Δd/d", "odds": "Odds", "verdict": "Verdict",
        "crystal": "Crystal",
        // EDS and EELS.
        "net": "Net counts", "net_sigma": "Net counts, 1σ", "at": "Atomic percent", "at_sigma": "Atomic percent, 1σ", "wt": "Weight percent",
        "wt_sigma": "Weight percent, 1σ",
        "line": "Line", "line_note": "Line note", "caveat": "Note", "region": "Region", "method": "Method in full",
        "t_over_lambda": "t/λ", "t_over_lambda_q1": "t/λ, lower quartile", "t_over_lambda_q3": "t/λ, upper quartile",
        "pixels": "Pixels", "pixels_total": "Pixels in all", "thickness": "Thickness", "mean_free_path": "Mean free path λ", "angular_correction": "Angular correction",
        "unavailable": "Without t/λ", "i_total": "I total", "onset": "Onset", "intensity": "I", "intensity_sigma": "I, 1σ",
        "areal_density": "Areal density", "exponent_r": "Exponent r", "below_detection": "Detection", "exponent_at_bound": "Exponent limit",
        "edge": "Edge",
    ]

    /// How far a quantity is shown.
    enum Digits: Equatable {
        case places(Int)
        /// Significant digits; a very large or small number as the EELS room writes it, "4.318e7".
        case scientific(Int)
        case significant(Int)
    }

    /// The digits of each quantity whose uncertainty is not in the row: as many as its room shows, for the method knows no more. A peak in a
    /// spectrum is good to about a tenth of a bin. Any other quantity has four significant digits, a whole number all of its own.
    /// The CSV has every digit.
    static let fieldDigits: [String: Digits] = [
        "angle": .places(1), "x1": .places(1), "y1": .places(1), "x2": .places(1), "y2": .places(1), "x3": .places(1), "y3": .places(1),
        "centroid_col": .places(1), "centroid_row": .places(1),
        "L_px": .places(0), "L_mm": .places(1), "R": .places(2), "delta": .places(2), "fit_vs_file": .places(2), "d": .significant(5), "q": .significant(5), "d_listed": .significant(5),
        "delta_q": .significant(5), "wavelength": .significant(5), "at": .places(1), "wt": .places(1), "t_over_lambda": .places(3),
        "t_over_lambda_q1": .places(3), "t_over_lambda_q3": .places(3), "thickness": .significant(3), "intensity": .scientific(4),
        "intensity_sigma": .scientific(2), "i_total": .places(0), "net": .places(0), "areal_density": .scientific(3), "exponent_r": .significant(3), "onset": .significant(5),
    ]

    /// The digits of `entry` in `row`: with a 1σ beside it, σ to two significant digits and the value to the same decimal place, at most
    /// six (an EELS intensity: `EELSRoomFormat.intensity`); an FFT spot's four, as in the FFT room (its d is good to some 0.3 %); else `fieldDigits`.
    static func digits(_ entry: ResultRow.Entry, in row: ResultRow?) -> Digits {
        let quantity = entry.name.hasSuffix("_sigma") ? String(entry.name.dropLast(6)) : entry.name
        if let value = entry.value, value.isFinite, let sigma = row?.entry(quantity + "_sigma")?.value, sigma.isFinite, sigma > 0 {
            // At most three for an EELS percentage, as `EELSRoomFormat.percent`.
            return .places(max(0, min(EELSRoomFormat.sigmaPlaces(sigma), row?.product == .eelsEdge ? 3 : 6)))
        }
        if row?.product == .spot, ["d", "q", "qx", "qy"].contains(entry.name) { return .significant(4) }
        // The EDS room's two places without a σ; `fieldDigits` has the EELS room's one.
        if row?.product == .edsComposition, ["at", "wt"].contains(entry.name) { return .places(2) }
        return fieldDigits[entry.name] ?? (entry.value.map { $0 == $0.rounded() } == true ? .places(0) : .significant(4))
    }

    static func number(_ value: Double, _ digits: Digits, locale: Locale) -> String {
        guard value.isFinite else { return UnitDisplay.noValue }
        return switch digits {
        case .places(let n): UnitDisplay.fixed(value, places: n, locale: locale)
        case .scientific(let n): EELSRoomFormat.scientific(value, n, locale: locale)
        case .significant(let n): UnitDisplay.number(value, digits: n, locale: locale)
        }
    }

    /// An entry's number in the unit its room shows it in: a file in metres has its lengths in nm or µm and its spots in nm and nm⁻¹, as in Value above.
    static func shown(_ value: Double, of entry: ResultRow.Entry, in row: ResultRow?, x: AxisCalibration?, y: AxisCalibration?) -> (value: Double, unit: String) {
        if entry.name == "length" { return lengthShown(value, unit: entry.unit, x: x, y: y) }
        if row?.product == .spot, let length = row?.entry("d")?.unit {
            if entry.name == "d" { let shown = FFTUnits.length(value, unit: length); return (shown.value, UnitWords(shown.label).label) }
            if ["q", "qx", "qy"].contains(entry.name) { let shown = FFTUnits.reciprocal(value, realUnit: length); return (shown.value, UnitWords(shown.label).label) }
        }
        // EMSuiteUI has no word for an inverse area; the EELS maps write it this way.
        return (value, entry.unit == "1/nm²" ? "nm⁻²" : UnitWords(entry.unit).label)
    }

    /// Why an element reads "not detected": the kit's words for a row at the bound (`ResultRow.edsAtBound`, which the files keep), said once.
    static let heldAtBound = "held at 0 by the fit's non-negativity bound; its 1σ is the scale of an upper limit"

    /// The entries the inspector lists, in its order: each 1σ under its value, a sentence beside a value as an entry of its own (a note under it), and
    /// no at%, wt% or their σ of an edge or element that is not detected or below detection, whose words stand in their place: never a bare 0.
    /// The CSV keeps the row as it is.
    static func listed(_ row: ResultRow) -> [ResultRow.Entry] {
        let undetected = row.entry("below_detection") != nil || row.entry("net")?.text == ResultRow.edsAtBound
        var out: [ResultRow.Entry] = []
        for entry in row.entries where !(undetected && ["at", "wt", "at_sigma", "wt_sigma"].contains(entry.name)) {
            if entry.name.hasSuffix("_sigma"), let value = out.firstIndex(where: { $0.name + "_sigma" == entry.name }) {
                out.insert(entry, at: value + 1)
            } else if entry.value != nil, entry.text.count > noteLength {
                out.append(.init(entry.name, entry.value, unit: entry.unit))
                out.append(.init(entry.name, nil, text: entry.text == ResultRow.edsAtBound ? heldAtBound : entry.text))
            } else {
                out.append(entry)
            }
        }
        return out
    }

    /// A text longer than this is a note over the section's whole width, not a value at its right edge.
    private static let noteLength = 40

    /// An entry's words; a name keeps its point.
    private static func words(_ entry: ResultRow.Entry, locale: Locale) -> String {
        ["region", "standard", "crystal", "line", "edge", "family"].contains(entry.name) ? entry.text : words(entry.text, locale: locale)
    }

    /// `text` with the reader's decimal mark: a row's words have a point, for the CSV that shares them. A version ("v1.5.0") stays.
    private static func words(_ text: String, locale: Locale) -> String {
        guard let mark = locale.decimalSeparator, mark != "." else { return text }
        return text.replacing(/\w+(?:\.\w+)+/) { found -> String in
            let token = String(found.output)
            return token.wholeMatch(of: /\d+\.\d+(?:e\d*)?/) == nil ? token : token.replacing(".", with: mark)
        }
    }

    /// The Value field's text for a narrow column: a measurement keeps its symbol, its ± and its unit on one line ("I 4.318e7 ± 2.1e5"), and breaks
    /// only between two measurements; a sentence breaks anywhere.
    static func unbroken(_ value: String) -> String {
        value.components(separatedBy: " · ").map { part in
            part.count <= 30 && part.contains(where: \.isNumber) ? part.replacing(" ", with: "\u{00A0}") : part
        }.joined(separator: " · ")
    }

    /// One entry of a row as a field: its name in words and "value unit", with the digits the measurement supports (`digits`). `x`, `y`: the
    /// file's axes, which decide the unit of a length as in `value`.
    static func field(_ entry: ResultRow.Entry, in row: ResultRow? = nil, x: AxisCalibration? = nil, y: AxisCalibration? = nil,
                      locale: Locale = UnitDisplay.reader) -> (name: String, text: String) {
        var text = entry.value.map { value -> String in
            let value = shown(value, of: entry, in: row, x: x, y: y).value
            // A line's length as the Image room's row and Value above have it.
            if ["length", "length_px"].contains(entry.name), let pixels = row?.entry("length_px")?.value {
                return MarkFormat.lengthNumber(value, pixels: pixels, locale: locale)
            }
            return number(value, digits(entry, in: row), locale: locale)
        } ?? ""
        if entry.value != nil, ["intensity", "intensity_sigma"].contains(entry.name), let i = row?.entry("intensity")?.value {
            let shown = EELSRoomFormat.intensity(i, row?.entry("intensity_sigma")?.value, locale: locale)
            text = entry.name == "intensity" ? shown.value : shown.sigma ?? text
        }
        // A difference has its sign, one that rounds to zero has none, as in the Diffraction room.
        if ["delta", "fit_vs_file"].contains(entry.name), let value = entry.value, value > 0, text.contains(where: { $0 >= "1" && $0 <= "9" }) { text = "+" + text }
        if let value = entry.value, value.isFinite, !entry.unit.isEmpty {
            let unit = shown(value, of: entry, in: row, x: x, y: y).unit
            text += unit == "°" || unit.isEmpty ? unit : " \(unit)"
        }
        let words = words(entry, locale: locale)
        if !words.isEmpty { text += text.isEmpty ? words : " · \(words)" }
        return (fieldTitles[entry.name] ?? CodeNames.words(entry.name), text.isEmpty ? "—" : text)
    }

    /// A field that is a sentence, for a note over the section's whole width: "Method in full: …", a caveat or a reason without a title,
    /// which it names itself. Nil for a value.
    static func note(_ entry: ResultRow.Entry, locale: Locale = UnitDisplay.reader) -> String? {
        guard entry.value == nil, entry.text.count > noteLength else { return nil }
        let words = words(entry, locale: locale)
        let untitled = ["caveat", "below_detection", "exponent_at_bound", "at", "wt", "d", "net"].contains(entry.name)
        return untitled ? sentence(words) : "\(fieldTitles[entry.name] ?? CodeNames.words(entry.name)): \(words)"
    }

    // MARK: The header and the states

    static func count(_ n: Int) -> String { n == 1 ? "1 result" : "\(n) results" }

    static let emptyTitle = "No results yet"
    /// Every room that sends rows here, from the groups' own owners (`owner`), in the groups' order (#1031): "Measure in the Image,
    /// FFT, Diffraction, EDS or EELS room; the numbers appear here."
    static let emptyDetail: String = {
        var rooms: [String] = []
        for group in ResultRow.Group.allCases {
            let room = owner(group).replacingOccurrences(of: "the ", with: "").replacingOccurrences(of: " room", with: "")
            if !rooms.contains(room) { rooms.append(room) }
        }
        let named = rooms.count > 1 ? rooms.dropLast().joined(separator: ", ") + " or " + rooms[rooms.count - 1] : rooms.joined()
        return "Measure in the \(named) room; the numbers appear here."
    }()

    // MARK: Export

    static func exportMessage(_ rows: [ResultRow]) -> String {
        exportMessage(rows: rows.count, groups: ResultRow.Group.allCases.filter { group in rows.contains { $0.group == group } })
    }

    static func exportMessage(rows: Int, groups: [ResultRow.Group]) -> String {
        "\(count(rows)) · \(groups.map(title).joined(separator: " and ")) · numbers exact, one line per quantity"
    }

    static func exportingDoneLine(name: String, rows: Int) -> String { "Exported \(name) — \(count(rows))" }
}
