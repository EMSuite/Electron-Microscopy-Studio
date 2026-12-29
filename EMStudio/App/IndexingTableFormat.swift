//
//  IndexingTableFormat.swift
//  Role: the words of the Indexing room's Results and Bands tables (design §3): each cell as the table shows it, and ⌘C's text, the
//        selected rows as TSV (D-SEM-96, #353): one header line with the table's column titles, then one line per row in the table's
//        order, the cells as shown, tab-separated. Numbers in the reader's locale without grouping, as the status line and `UnitDisplay`
//        write them (a spreadsheet in that locale reads them as numbers); the CSV export is the locale-free channel. Pure: no view, no
//        session.
//

import Foundation
import ShellLayout
import TEMCore

nonisolated enum IndexingTableFormat {
    /// How many scan rows of `result` the Results table lists: all that have landed once the run has ended. While it goes on the first as soon as it
    /// has landed, then at every doubling, and from a twentieth of the scan at every twentieth: the rows are sorted anew each time.
    static func listedRows(of result: IndexingResult, isRunning: Bool) -> Int {
        let done = result.rowsDone, step = max(result.scanRows / 20, 1)
        guard isRunning, done > 0 else { return done }
        return done < step ? 1 << (Int.bitWidth - 1 - done.leadingZeroBitCount) : done - done % step
    }

    /// What the Results table says while it lists no row; nil once it does. `landed` are the scan rows the run on screen has indexed, nil without one.
    static func emptyWords(landed: Int?, isRunning: Bool, listed: Int) -> String? {
        guard listed == 0 else { return nil }
        guard let landed else { return "Index fills this table, one row per scan point" }
        if isRunning { return "Indexing has started: the rows appear here as they are indexed" }
        return landed == 0 ? "The run ended before a scan row was indexed" : nil   // else the rows are on their way
    }

    /// The table's columns: `titles`, in words for VoiceOver, each as wide as what it holds.
    @MainActor static func columns(method: IndexingMethod, scoreTitle: String) -> [LongTableColumn] {
        titles(method: method, scoreTitle: scoreTitle).map { title in
            let width = switch title {
            case "Row", "Col", "Bands": LayoutPolicy.ebsdIndexColumn
            case "Phase": LayoutPolicy.ebsdNameColumn
            case "Simulation": LayoutPolicy.ebsdSimulationColumn
            default: LayoutPolicy.ebsdNumberColumn
            }
            let inset = 2 * LayoutPolicy.longTableCellInset
            return LongTableColumn(title: title, spoken: SEMColumnSpeech.spoken(title), minimum: width.min + inset, ideal: width.ideal + inset)
        }
    }

    /// `rows`, in map order, sorted by the column named in `sort`; as they are without one or by a column this run does not have. Equal rows
    /// stay in map order; the points without a value come after the others in rising order.
    static func sorted(_ rows: [IndexingResult.Row], by sort: LongTableSort?, method: IndexingMethod, scoreTitle: String) -> [IndexingResult.Row] {
        guard let sort, titles(method: method, scoreTitle: scoreTitle).contains(sort.title) else { return rows }
        /// The keys are sorted, not the rows: a row is large, and a run lists them anew every twentieth of the scan.
        func by(_ key: (IndexingResult.Row) -> Double) -> [IndexingResult.Row] {
            let keys = rows.map(key)
            return rows.indices.sorted { a, b in keys[a] == keys[b] ? a < b : (keys[a] < keys[b]) == sort.ascending }.map { rows[$0] }
        }
        switch sort.title {
        case "Row": return by { Double($0.row) }
        case "Col": return by { Double($0.column) }
        case "Phase":
            let names = Set(rows.map(\.phase)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            let places = Dictionary(uniqueKeysWithValues: names.enumerated().map { ($1, Double($0)) })
            return by { places[$0.phase] ?? 0 }
        case "φ₁ (°)": return by(\.phi1Key)
        case "Φ (°)": return by(\.capitalPhiKey)
        case "φ₂ (°)": return by(\.phi2Key)
        case "Fit (°)": return by(\.fitKey)
        case "Bands": return by { Double($0.bands) }
        case "PQ": return by(\.patternQualityKey)
        case "Simulation": return by { $0.simulationIndex < 0 ? .infinity : Double($0.simulationIndex) }
        case "OSM": return by(\.similarityKey)
        default: return by { $0.confidence.isFinite ? $0.confidence : .infinity }   // CI, or the dictionary's score under its metric's name
        }
    }

    /// An angle (or any value shown to a fixed number of decimals): "12,3"; `UnitDisplay.noValue` where there is none (NaN).
    static func angle(_ v: Double, digits: Int = 1, locale: Locale = UnitDisplay.reader) -> String {
        UnitDisplay.fixed(v, places: digits, locale: locale)
    }

    /// A fraction (CI, a score): three decimals.
    static func fraction(_ v: Double, locale: Locale = UnitDisplay.reader) -> String { angle(v, digits: 3, locale: locale) }

    /// A value of any size (pattern quality, a Radon peak): up to four significant digits.
    static func number(_ v: Double, locale: Locale = UnitDisplay.reader) -> String { UnitDisplay.number(v, digits: 4, locale: locale) }

    /// A dictionary row's Simulation cell, the dictionary pattern it matched best; `UnitDisplay.noValue` where it matched none.
    static func simulation(_ index: Int) -> String { index >= 0 ? String(index) : UnitDisplay.noValue }

    /// The Bands table's Family cell: the reflector family matched, `UnitDisplay.noValue` for a band matched to none, "invalid" for
    /// one the detector rejected.
    static func bandFamily(_ family: String?, isValid: Bool) -> String { family ?? (isValid ? UnitDisplay.noValue : "invalid") }

    /// The Bands table's Fit ° cell: two decimals, `UnitDisplay.noValue` for a band the fit did not weigh.
    static func bandFit(_ degrees: Double?, locale: Locale = UnitDisplay.reader) -> String { angle(degrees ?? .nan, digits: 2, locale: locale) }

    /// The Bands table's column titles: the band's rank, ρ and θ, the Radon peak and width, the family matched and the fit.
    static let bandTitles = ["#", "ρ (px)", "θ (°)", "Peak", "Width", "Family", "Fit (°)"]

    /// A band's cells, as the Bands table shows them, in `bandTitles` order: the rank as it is (never grouped), ρ and θ to two
    /// decimals, the peak and the width to four significant digits, the family and the fit.
    static func bandCells(_ band: IndexedBand, locale: Locale = UnitDisplay.reader) -> [String] {
        [String(band.id), angle(band.rho, digits: 2, locale: locale), angle(band.thetaDegrees, digits: 2, locale: locale),
         number(band.peak, locale: locale), number(band.width, locale: locale), bandFamily(band.family, isValid: band.isValid),
         bandFit(band.fitDegrees, locale: locale)]
    }

    /// ⌘C's text for the Bands table: the header line, then `bands` (in the order given: the table's, strongest first), each its cells
    /// joined by tabs (`TSV.line`). "" for no bands.
    static func bandsCopyText(_ bands: [IndexedBand], locale: Locale = UnitDisplay.reader) -> String {
        guard !bands.isEmpty else { return "" }
        return ([TSV.line(bandTitles)] + bands.map { TSV.line(bandCells($0, locale: locale)) }).joined(separator: "\n")
    }

    /// The table's column titles: Row, Col, Phase, the Euler angles, then Hough's CI, Fit, Bands, PQ or a dictionary's score (named by
    /// its metric, `scoreTitle`), Simulation, OSM.
    static func titles(method: IndexingMethod, scoreTitle: String) -> [String] {
        let head = ["Row", "Col", "Phase", "φ₁ (°)", "Φ (°)", "φ₂ (°)"]
        switch method {
        case .hough: return head + ["CI", "Fit (°)", "Bands", "PQ"]
        case .dictionary: return head + [scoreTitle, "Simulation", "OSM"]
        }
    }

    /// A row's cells, as the table shows them, in `titles` order.
    static func cells(_ row: IndexingResult.Row, method: IndexingMethod, locale: Locale = UnitDisplay.reader) -> [String] {
        let head = [String(row.row), String(row.column), row.phase, angle(row.phi1, locale: locale), angle(row.capitalPhi, locale: locale),
                    angle(row.phi2, locale: locale)]
        switch method {
        case .hough:
            return head + [fraction(row.confidence, locale: locale), angle(row.fit, digits: 2, locale: locale), String(row.bands),
                           number(row.patternQuality, locale: locale)]
        case .dictionary:
            return head + [fraction(row.confidence, locale: locale), simulation(row.simulationIndex), angle(row.similarity, digits: 2, locale: locale)]
        }
    }

    /// ⌘C's text: the header line, then `rows` (in the order given: the table's), each its cells joined by tabs; a tab or line break in
    /// a cell (a phase's name) becomes a space (`TSV.line`). "" for no rows.
    static func copyText(_ rows: [IndexingResult.Row], method: IndexingMethod, scoreTitle: String, locale: Locale = UnitDisplay.reader) -> String {
        guard !rows.isEmpty else { return "" }
        return ([TSV.line(titles(method: method, scoreTitle: scoreTitle))] + rows.map { TSV.line(cells($0, method: method, locale: locale)) })
            .joined(separator: "\n")
    }

    /// The row a change of the table's selection from `old` to `new` pins: the one row just added (a click, a ⌘-click, ⇧ by one row),
    /// else the only row left selected; nil when the change selects several at once (⌘A, a ⇧-range) or removes rows from several, so
    /// a wide selection for ⌘C leaves the pattern where it is.
    static func pinTarget(old: Set<Int>, new: Set<Int>) -> Int? {
        let added = new.subtracting(old)
        if added.count == 1 { return added.first }
        return added.isEmpty && new.count == 1 ? new.first : nil
    }
}
