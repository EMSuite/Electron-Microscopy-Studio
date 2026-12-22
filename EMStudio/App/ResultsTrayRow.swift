//
//  ResultsTrayRow.swift
//  Role: one row of the Results tray (#1313): a finished measurement of the selected file (`ResultRow`) or an SEM result of the window
//        (`SEMSessionRow`) as the tray's four columns, Measurement, Value, ± and From; the collapsed line's words; and what Copy writes.
//        Pure, so a test pins each. The numbers are the owners' text (`ResultsFormat.value`); the ± column is the uncertainty that text
//        already states, taken out of it.
//

import Foundation
import ShellLayout
import TEMCore
import TEMSession

nonisolated struct ResultsTrayRow: Identifiable, Equatable, Sendable {
    let id: String
    /// The table's section: what kind of result it is.
    let section: String
    let label: String
    let value: String
    /// The uncertainty, with its unit; empty where the result states none.
    let uncertainty: String
    /// The room or step that made it.
    let from: String
    /// The row in words, for VoiceOver.
    let spoken: String

    /// The rows of the file's measurements, by group, then the window's SEM results, by kind. `image` is nil for a spectrum image with no
    /// picture, whose rows have no length on one.
    static func rows(_ results: [ResultRow], image: CalibratedImage?, session: [SEMSessionRow],
                     locale: Locale = .autoupdatingCurrent) -> [ResultsTrayRow] {
        let measured = ResultRow.Group.allCases.flatMap { group in
            results.filter { $0.group == group }.map { ResultsTrayRow($0, image: image, locale: locale) }
        }
        let made = SEMSessionRow.Kind.allCases.flatMap { kind in session.filter { $0.kind == kind }.map { ResultsTrayRow($0) } }
        return measured + made
    }

    private init(_ row: ResultRow, image: CalibratedImage?, locale: Locale) {
        let text = ResultsFormat.value(row, x: image?.x, y: image?.y, locale: locale)
        let parts = Self.parts(text)
        self.init(id: row.id, section: ResultsFormat.title(row.group), label: row.label, value: parts.value,
                  uncertainty: parts.uncertainty, from: ResultsFormat.source(row, imageWidth: image?.width ?? 0, imageHeight: image?.height ?? 0),
                  spoken: ResultsFormat.spoken(row, value: text, badge: ResultsFormat.badge(row)))
    }

    private init(_ row: SEMSessionRow) {
        let parts = Self.parts(row.value)
        self.init(id: row.id, section: row.kind.title, label: row.label, value: parts.value, uncertainty: parts.uncertainty,
                  from: row.source, spoken: "\(row.label), \(row.value)")
    }

    init(id: String, section: String, label: String, value: String, uncertainty: String, from: String, spoken: String) {
        self.id = id
        self.section = section
        self.label = label
        self.value = value
        self.uncertainty = uncertainty
        self.from = from
        self.spoken = spoken
    }

    /// "12.3 ± 0.4 at% · 10.1 ± 0.3 wt%" as "12.3 at% · 10.1 wt%" and "0.4 at% · 0.3 wt%". A part with no single plain ± number stays whole.
    static func parts(_ text: String) -> (value: String, uncertainty: String) {
        guard text.contains(" ± ") else { return (text, "") }
        var values: [String] = [], uncertainties: [String] = []
        for part in text.components(separatedBy: " · ") {
            let halves = part.components(separatedBy: " ± ")
            guard halves.count == 2, let number = halves[1].split(separator: " ", maxSplits: 1).first,
                  number.allSatisfy({ $0.isNumber || ".,'’e+-−\u{00A0}\u{202F}".contains($0) }) else {
                values.append(part)
                continue
            }
            let unit = halves[1].dropFirst(number.count)
            values.append("\(halves[0])\(unit)")
            uncertainties.append("\(number)\(unit)")
        }
        return (values.joined(separator: " · "), uncertainties.joined(separator: " · "))
    }

    /// What Copy and ⌘C write: the four columns, tab-separated, one line per row (`TSV.line` keeps a file's name in its column).
    static func copyText(_ rows: [ResultsTrayRow]) -> String {
        rows.map { TSV.line([$0.label, $0.value, $0.uncertainty, $0.from]) }.joined(separator: "\n")
    }

    /// The collapsed line: "Results", "Results 3 · Angle 1 58.3°".
    static func line(count: Int, newest: ResultsTrayRow?) -> String {
        guard count > 0 else { return "Results" }
        return "Results \(count)" + (newest.map { " · \($0.label) \($0.value)" } ?? "")
    }
}

/// The table's rows under one heading.
nonisolated struct ResultsTraySection: Identifiable, Equatable, Sendable {
    let title: String
    let rows: [ResultsTrayRow]

    var id: String { title }

    /// The rows by section, in their order.
    static func sections(_ rows: [ResultsTrayRow]) -> [ResultsTraySection] {
        var titles: [String] = []
        for row in rows where !titles.contains(row.section) { titles.append(row.section) }
        return titles.map { title in ResultsTraySection(title: title, rows: rows.filter { $0.section == title }) }
    }
}

extension AppState {
    /// Every result the tray lists: the selected file's measurements, the EDS and EELS rooms' numbers for it, and the SEM session's.
    var resultsTrayRows: [ResultsTrayRow] {
        let measured = trayMeasurements
        return ResultsTrayRow.rows(measured.rows, image: measured.image, session: SEMSessionLedger.rows(of: self))
    }

    /// Whether the bottom area is open on `pane`: on the tab the shell shows, which is Output while the room has no tab of the selection's
    /// (a Diffraction table selected, the Image room on screen).
    func showsProcessPane(_ pane: ProcessPaneID) -> Bool {
        navigation.panels.showProcessArea
            && ProcessAreaLayout.shownTab(selected: navigation.panels.selectedProcessPane, in: resultsTray.tabs) == pane
    }

    /// View > Show Results (⌘5) and Show Output (⌃⌘L): open the bottom area on that tab, or shut it when that tab is in front.
    func toggleProcessPane(_ pane: ProcessPaneID) {
        if showsProcessPane(pane) {
            navigation.panels.showProcessArea = false
        } else {
            navigation.panels.selectProcessPane(pane)
        }
    }
}
