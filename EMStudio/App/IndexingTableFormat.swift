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
    /// How many scan rows of `result` the Results table lists: all that have landed once the run has ended, every twentieth of the scan while it
    /// goes on: the rows are sorted anew each time.
    static func listedRows(of result: IndexingResult, isRunning: Bool) -> Int {
        isRunning ? result.rowsDone - result.rowsDone % max(result.scanRows / 20, 1) : result.rowsDone
    }

    /// The Results table's share of the room's lower part: its ten columns beside the Bands table's seven, all of them whole in a new window.
    static let resultsShare = 0.56

    /// The table's columns for a scan of `scan` points: `titles`, in words for VoiceOver, each as wide as its longest value and its title need.
    @MainActor static func columns(method: IndexingMethod, scoreTitle: String, scan: (rows: Int, columns: Int)) -> [LongTableColumn] {
        titles(method: method, scoreTitle: scoreTitle).map { title in
            let width: EBSDColumnWidth = switch title {
            case "Row": .place(among: scan.rows)
            case "Col": .place(among: scan.columns)
            case "Phase": .resultsPhase
            case "CI": .threeFigures
            case "Fit (°)": .fit
            case "Bands": .bandCount
            case "PQ": .quality
            case "Simulation": .simulation
            case "OSM": .similarity
            default: .fourFigures   // the angles, and a dictionary's score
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
    static func angle(_ v: Double, digits: Int = 1, locale: Locale = .autoupdatingCurrent) -> String {
        UnitDisplay.fixed(v, places: digits, locale: locale)
    }

    /// A Hough point's confidence index: two decimals, as the status line and the run's mean write it.
    static func confidence(_ v: Double, locale: Locale = .autoupdatingCurrent) -> String { angle(v, digits: 2, locale: locale) }

    /// A dictionary's score: three decimals, because the best matches of neighbouring points differ in the third.
    static func fraction(_ v: Double, locale: Locale = .autoupdatingCurrent) -> String { angle(v, digits: 3, locale: locale) }

    /// A value of any size (pattern quality): up to four significant digits.
    static func number(_ v: Double, locale: Locale = .autoupdatingCurrent) -> String { UnitDisplay.number(v, digits: 4, locale: locale) }

    /// A dictionary row's Simulation cell, the dictionary pattern it matched best; `UnitDisplay.noValue` where it matched none.
    static func simulation(_ index: Int) -> String { index >= 0 ? String(index) : UnitDisplay.noValue }

    /// The Bands table's Family cell: the reflector family matched, `UnitDisplay.noValue` for a band matched to none, "invalid" for
    /// one the detector rejected.
    static func bandFamily(_ family: String?, isValid: Bool) -> String { family ?? (isValid ? UnitDisplay.noValue : "invalid") }

    /// The Bands table's Fit ° cell: two decimals, `UnitDisplay.noValue` for a band the fit did not weigh.
    static func bandFit(_ degrees: Double?, locale: Locale = .autoupdatingCurrent) -> String { angle(degrees ?? .nan, digits: 2, locale: locale) }

    /// The Bands table's column titles: the band's rank, ρ and θ, the Radon peak and width, the family matched and the fit.
    static let bandTitles = ["#", "ρ (px)", "θ (°)", "Peak", "Width", "Family", "Fit (°)"]

    // A slot the detector found no band for holds placeholders (a peak of -2000000, θ 180°), not a measurement: dashes.

    /// The Bands table's ρ (px) and θ (°): one decimal, as the Euler angles beside it. The transform steps by about a pixel and by a
    /// degree, and the fit between the steps is good to about a tenth of one.
    static func bandPlace(_ value: Double, of band: IndexedBand, locale: Locale = .autoupdatingCurrent) -> String {
        angle(band.isValid ? value : .nan, locale: locale)
    }

    /// The Bands table's Peak at `places` decimals (`peakPlaces`).
    static func bandPeak(_ band: IndexedBand, places: Int, locale: Locale = .autoupdatingCurrent) -> String {
        angle(band.isValid ? band.peak : .nan, digits: places, locale: locale)
    }

    /// The Bands table's Width, in steps of the transform: two decimals.
    static func bandWidth(_ band: IndexedBand, locale: Locale = .autoupdatingCurrent) -> String {
        angle(band.isValid ? band.width : .nan, digits: 2, locale: locale)
    }

    /// The decimals of the Peak column, the same for every band, so the decimal signs stand under each other ("95.0" over "31.9").
    static func peakPlaces(_ bands: [IndexedBand]) -> Int { places(strongest: bands.filter(\.isValid).map(\.peak).max() ?? 0) }

    /// The decimals that give the strongest peak three figures ("1234", "95.0", "0.950"), at most three.
    static func places(strongest peak: Double) -> Int {
        guard peak.isFinite, peak > 0 else { return 0 }
        return min(max(2 - Int(log10(peak).rounded(.down)), 0), 3)
    }

    /// A band's cells, as the Bands table shows them, in `bandTitles` order; the rank as it is (never grouped).
    static func bandCells(_ band: IndexedBand, peakPlaces places: Int, locale: Locale = .autoupdatingCurrent) -> [String] {
        [String(band.id), bandPlace(band.rho, of: band, locale: locale), bandPlace(band.thetaDegrees, of: band, locale: locale),
         bandPeak(band, places: places, locale: locale), bandWidth(band, locale: locale), bandFamily(band.family, isValid: band.isValid),
         bandFit(band.fitDegrees, locale: locale)]
    }

    /// ⌘C's text for the Bands table: the header line, then `bands` (in the order given: the table's, strongest first), each its cells
    /// joined by tabs (`TSV.line`). `places` are the table's (`peakPlaces` of all its bands). "" for no bands.
    static func bandsCopyText(_ bands: [IndexedBand], peakPlaces places: Int, locale: Locale = .autoupdatingCurrent) -> String {
        guard !bands.isEmpty else { return "" }
        return ([TSV.line(bandTitles)] + bands.map { TSV.line(bandCells($0, peakPlaces: places, locale: locale)) }).joined(separator: "\n")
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
    static func cells(_ row: IndexingResult.Row, method: IndexingMethod, locale: Locale = .autoupdatingCurrent) -> [String] {
        let head = [String(row.row), String(row.column), row.phase, angle(row.phi1, locale: locale), angle(row.capitalPhi, locale: locale),
                    angle(row.phi2, locale: locale)]
        switch method {
        case .hough:
            return head + [confidence(row.confidence, locale: locale), angle(row.fit, digits: 2, locale: locale), String(row.bands),
                           number(row.patternQuality, locale: locale)]
        case .dictionary:
            return head + [fraction(row.confidence, locale: locale), simulation(row.simulationIndex), angle(row.similarity, digits: 2, locale: locale)]
        }
    }

    /// ⌘C's text: the header line, then `rows` (in the order given: the table's), each its cells joined by tabs; a tab or line break in
    /// a cell (a phase's name) becomes a space (`TSV.line`). "" for no rows.
    static func copyText(_ rows: [IndexingResult.Row], method: IndexingMethod, scoreTitle: String, locale: Locale = .autoupdatingCurrent) -> String {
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
