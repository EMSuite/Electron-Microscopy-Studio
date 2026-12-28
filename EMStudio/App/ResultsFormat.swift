//
//  ResultsFormat.swift
//  Role: every sentence and number the Results tray shows of a file's measurements: the
//        group names, a row's Value, Source, Record and badge, the header count, the Info fields, the spoken row, and
//        the export's name and words. Pure, `nonisolated`, so a test pins each as `MarkFormat` does.
//
//        THE TRAY AUTHORS NO CLAIM OF TRUST: the Info tab's Method is `ResultRow.Product.badge` (the method's name) and its tooltip is
//        `ResultRow.Product.validation` (the producer's constant); no trust label is added. Values are the owners' Doubles brought
//        to the same text the owner's room shows (a mark as `MarkFormat`, a spot as `FFTRoomFormat`); the file's Doubles are in
//        the CSV.
//

import ImagoCore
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
    static func value(_ row: ResultRow, x: AxisCalibration?, y: AxisCalibration?, locale: Locale = .autoupdatingCurrent) -> String {
        if let refusal = row.refusal { return refusal.prefix(1).uppercased() + refusal.dropFirst() }
        switch row.product {
        case .distance:
            guard let pixels = row.entry("length_px")?.value else { return "—" }
            let px = "\(UnitDisplay.number(pixels, digits: 4, locale: locale)) px"
            guard let length = row.entry("length"), let physical = length.value else { return px }
            let shown = lengthShown(physical, unit: length.unit, x: x, y: y)
            return "\(UnitDisplay.number(shown.value, digits: 4, locale: locale)) \(shown.unit) · \(px)"
        case .angle:
            guard let angle = row.entry("angle"), let degrees = angle.value else { return "—" }
            let text = UnitDisplay.fixed(degrees, places: 1, locale: locale)
            return angle.text.hasSuffix("pixel grid") ? "\(text)° (pixel grid)" : "\(text)°"
        case .profile:
            guard let pixels = row.entry("length_px")?.value else { return "—" }
            guard let length = row.entry("length"), let physical = length.value else {
                return "Profile · \(UnitDisplay.number(pixels, digits: 3, locale: locale)) px"
            }
            let shown = lengthShown(physical, unit: length.unit, x: x, y: y)
            return "Profile · \(UnitDisplay.number(shown.value, digits: 3, locale: locale)) \(shown.unit)"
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
    static func eelsThicknessValue(_ row: ResultRow, locale: Locale = .autoupdatingCurrent) -> String {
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

    /// An EELS edge row: "34.5 at% · 30.1 wt% · I 4.318e7 ± 2.1e5" when the fit gave a composition (the room's at% and I cells), else I and why
    /// there is no at%; an edge at or under 3σ reads "below detection" in place of its at%, never a bare number.
    static func eelsEdgeValue(_ row: ResultRow, locale: Locale = .autoupdatingCurrent) -> String {
        var intensity: String?
        if let i = row.entry("intensity")?.value {
            intensity = "I " + EELSRoomFormat.scientific(i, 4, locale: locale)
                + (row.entry("intensity_sigma")?.value.map { " ± " + EELSRoomFormat.scientific($0, 2, locale: locale) } ?? "")
        }
        if row.entry("below_detection") != nil { return ([intensity].compactMap { $0 } + ["below detection"]).joined(separator: " · ") }
        var parts: [String] = []
        if let at = row.entry("at")?.value { parts.append("\(EELSRoomFormat.fixed(at, 1, locale: locale)) at%") }
        if let wt = row.entry("wt")?.value { parts.append("\(EELSRoomFormat.fixed(wt, 1, locale: locale)) wt%") }
        if let intensity { parts.append(intensity) }
        if row.entry("at")?.value == nil, let why = row.entry("at")?.text, !why.isEmpty { parts.append("at%: \(why)") }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    /// An EDS row: "12.3 ± 0.4 at% · 10.1 ± 0.3 wt%" when the fit gave a composition, else its net counts and why there is no at%,
    /// "net 7242 ± 122 counts · at%: <the fit's reason>"; a row held at the fit's bound says so in the kit's words, never as a number.
    static func edsValue(_ row: ResultRow, locale: Locale = .autoupdatingCurrent) -> String {
        if let net = row.entry("net"), net.text == ResultRow.edsAtBound { return "Not detected: " + net.text }
        func percent(_ name: String) -> String? {
            guard let value = row.entry(name)?.value else { return nil }
            let sigma = row.entry(name + "_sigma")?.value.map { " ± \(UnitDisplay.number($0, digits: 2, locale: locale))" } ?? ""
            return "\(UnitDisplay.number(value, digits: 3, locale: locale))\(sigma) \(name)%"
        }
        let parts = [percent("at"), percent("wt")].compactMap { $0 }
        if !parts.isEmpty { return parts.joined(separator: " · ") }
        guard let net = row.entry("net")?.value else { return "—" }
        let sigma = row.entry("net_sigma")?.value.map { " ± \(UnitDisplay.number($0, digits: 3, locale: locale))" } ?? ""
        let why = row.entry("at")?.text ?? ""
        return "net \(UnitDisplay.number(net, digits: 4, locale: locale))\(sigma) counts" + (why.isEmpty ? "" : " · at%: \(why)")
    }

    /// A length in the file's unit as the Image room shows it: a metre axis in nm, µm or mm (`MarkFormat.shown`), any other unit
    /// as `UnitWords` spells it.
    static func lengthShown(_ value: Double, unit: String, x: AxisCalibration?, y: AxisCalibration?) -> (value: Double, unit: String) {
        let axes = MarkFormat.shown(x: x, y: y)
        if let shownUnit = axes.unit { return (value * axes.factor, UnitWords(shownUnit).label) }
        return (value, UnitWords(unit).label)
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

    /// The Info field under it: the producer's own sentence.
    static func validation(_ row: ResultRow) -> String { row.product.validation }

    /// One sentence for VoiceOver: "Distance 1, 12.43 nm, 50.02 pixels, <badge>, recorded as s7".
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
        "qx": "qx", "qy": "qy", "standard": "Standard", "d_listed": "d Listed", "delta_q": "Δq", "wavelength": "Wavelength", "L_px": "Camera length in pixels",
        "L_mm": "Camera length", "fit_vs_file": "Δq against the file", "family": "Family", "delta": "Δd/d", "odds": "Odds", "verdict": "Verdict",
        "crystal": "Crystal",
        // EDS and EELS.
        "net": "Net counts", "net_sigma": "Net counts, 1σ", "at": "at%", "at_sigma": "at%, 1σ", "wt": "wt%", "wt_sigma": "wt%, 1σ",
        "line": "Line", "line_note": "Line note", "caveat": "Note", "region": "Region", "method": "Method in full",
        "t_over_lambda": "t/λ", "t_over_lambda_q1": "t/λ, lower quartile", "t_over_lambda_q3": "t/λ, upper quartile",
        "pixels": "Pixels", "pixels_total": "Pixels in all", "thickness": "Thickness", "mean_free_path": "Mean free path λ",
        "unavailable": "Without t/λ", "i_total": "I total", "onset": "Onset", "intensity": "I", "intensity_sigma": "I, 1σ",
        "areal_density": "Areal density", "exponent_r": "Exponent r", "below_detection": "Detection", "exponent_at_bound": "Exponent limit",
        "edge": "Edge",
    ]

    /// One entry of a row as a field: its name in words and "value unit", up to 6 significant digits.
    static func field(_ entry: ResultRow.Entry, locale: Locale = .autoupdatingCurrent) -> (name: String, text: String) {
        var text = entry.value.map { UnitDisplay.number($0, digits: 6, locale: locale) } ?? ""
        if let value = entry.value, value.isFinite, !entry.unit.isEmpty {
            // EMSuiteUI has no word for an inverse area; the EELS maps write it this way.
            let unit = entry.unit == "1/nm²" ? "nm⁻²" : UnitWords(entry.unit).label
            text += unit == "°" || unit.isEmpty ? unit : " \(unit)"
        }
        if !entry.text.isEmpty { text += text.isEmpty ? entry.text : " · \(entry.text)" }
        return (fieldTitles[entry.name] ?? CodeNames.words(entry.name), text.isEmpty ? "—" : text)
    }

    // MARK: The header and the states

    static func count(_ n: Int) -> String { n == 1 ? "1 result" : "\(n) results" }

    /// The results CSV's session line: the Image room's state line (what is saved), or this when there is no mark to save.
    static func session(firstLine: String?) -> String { firstLine ?? "No marks in this file's session record." }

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

    /// The name the save panel starts as: "scan.results" (the panel's content type adds ".csv"). Never an extension.
    static func exportName(fileName: String) -> String { "\(ExportSnapshot.stem(of: fileName)).results" }

    static func exportMessage(rows: Int, groups: [ResultRow.Group]) -> String {
        "\(count(rows)) · \(groups.map(title).joined(separator: " and ")) · numbers exact, one line per quantity"
    }

    static func exportingDoneLine(name: String, rows: Int) -> String { "Exported \(name) — \(count(rows))" }
}
