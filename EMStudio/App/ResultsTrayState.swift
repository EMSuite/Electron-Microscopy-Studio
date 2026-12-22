//
//  ResultsTrayState.swift
//  Role: the Results tray's own state (#1313): the selected rows, the result that arrived last (the collapsed line names it), and the
//        report sheet's choices. Window-wide and not saved; composed by `AppState` as `ImageRoomTools` is. The tray has no data of its
//        own: the rows are `ResultsLedger`'s and `SEMSessionLedger`'s, derived from the owners on every read, and this holds only ids
//        (`ResultRow.id`, `SEMSessionRow.id`, stable while a result stands).
//
//        A FILE SWITCH resets the selection (`follow`); a row that has gone (a mark removed, a spot cleared) simply no longer matches.
//        A NEW RESULT opens nothing: it only becomes the newest.
//

import Foundation
import Observation
import ShellLayout
import TEMCore

@Observable
final class ResultsTrayState {
    /// The tray's tab in the bottom area, registered in every room.
    nonisolated static let paneID = ProcessPaneID("results")

    /// The bottom area's tabs in the room shown, as the window registered them last.
    var tabs: [ProcessPaneID] = [ResultsTrayState.paneID, .output]
    /// The selected rows' ids (a Table's own selection; ⌘C and Copy take them).
    var selection: Set<ResultsTrayRow.ID> = []
    /// The result that arrived last; nil until there is one.
    private(set) var newestID: ResultsTrayRow.ID?
    /// The file the selection belongs to.
    @ObservationIgnored private(set) var fileID: UUID?
    /// The results listed at the last look; nil before the first look at a file.
    @ObservationIgnored private var known: Set<ResultsTrayRow.ID>?

    // MARK: The report (D-SEM-103)

    /// Whether the report sheet is up.
    var showsReport = false
    /// Export was pressed in the sheet: the save panel waits until the sheet has gone, a window having one sheet at a time.
    @ObservationIgnored var exportsReportAfterSheet = false
    /// The sheet's choices (design export-and-reports §4): the sections kept, the format, the title (empty: the default from the first
    /// file read), and whether the report names the person (off: a report names no one unless asked).
    var reportSections = Set(SEMSessionReport.Section.allCases)
    var reportFormat = SEMSessionReport.Format.pdf
    var reportTitle = ""
    var reportNamesAuthor = false

    func includes(_ section: SEMSessionReport.Section) -> Bool { reportSections.contains(section) }

    func setIncludes(_ section: SEMSessionReport.Section, _ on: Bool) {
        if on { reportSections.insert(section) } else { reportSections.remove(section) }
    }

    /// The report's options for `rows`: the typed title, or the default one.
    func reportOptions(_ rows: [SEMSessionRow]) -> SEMSessionReport.Options {
        let typed = reportTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return SEMSessionReport.Options(title: typed.isEmpty ? SEMSessionReport.defaultTitle(rows) : typed, sections: reportSections,
                                        format: reportFormat)
    }

    // MARK: Following the results

    /// The window lists `ids` for file `file`, in table order. Another file than before clears the selection and starts afresh with its
    /// last row; in the same file a result not listed before is the newest.
    func follow(_ ids: [ResultsTrayRow.ID], of file: UUID?) {
        if file != fileID {
            fileID = file
            selection = []
            known = nil
        }
        if let known {
            if let added = ids.last(where: { !known.contains($0) }) { newestID = added }
        } else {
            newestID = ids.last
        }
        known = Set(ids)
    }

    /// The newest result still listed: the one that arrived last, else the last row.
    func newest(in rows: [ResultsTrayRow]) -> ResultsTrayRow? { rows.first { $0.id == newestID } ?? rows.last }

    /// The one selected row's id: what the Info tab describes; nil when none or several are selected.
    var selectedID: ResultsTrayRow.ID? { selection.count == 1 ? selection.first : nil }

    /// What Copy takes: the selected rows that are still there, else every row, in table order.
    func copied(_ rows: [ResultsTrayRow]) -> [ResultsTrayRow] {
        let selected = rows.filter { selection.contains($0.id) }
        return selected.isEmpty ? rows : selected
    }
}
