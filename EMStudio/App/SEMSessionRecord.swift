#if os(macOS)
//
//  SEMSessionRecord.swift
//  Role: what the window's SEM session did that no room keeps (D-SEM-104): every file the Patterns, Indexing and Maps rooms wrote,
//        with its bytes when it is a picture, and each room's Output lines with the moment each was logged. The rooms keep only their
//        current state and the last export's bytes; the Results room's session rows and the session report read the rest here
//        (`SEMSessionLedger`). Window-wide and not saved, as the rooms' sessions are; composed by `AppState`, which tells it of every
//        export (the room states' `onWritten`) and every line (the sessions' `onEvent`).
//
//        Nothing is recomputed from it: a line is the room's own words, an export the bytes the room wrote.
//

import Foundation
import Observation
import TEMCore

@Observable
final class SEMSessionRecord {
    /// The rooms whose lines are kept.
    enum Room: String, CaseIterable {
        case patterns, indexing, maps
    }

    /// Every file a SEM room wrote this session, in the order written.
    private(set) var exports: [SEMExportedFile] = []
    /// Each room's Output lines, in the order logged.
    private(set) var lines: [Room: [SEMLogLine]] = [:]

    /// The longest side of a picture the record keeps: more than the report draws at a column's width (about 1950 px at 300 dpi for an A4
    /// column is printed sharp at 1600), and a 19433 × 19320 export kept at its own size would cost GBs for the session's life (#619).
    nonisolated static let figureSide = 1600

    /// A room wrote a file: it is in the record at once. A picture is kept at most `figureSide` on its longest side, with its own size
    /// noted; the smaller copy is made off the main actor, a map's PNG having to be decoded whole for it (#1289), and takes the
    /// picture's place when it is ready. The task ends then; nil for a file with no picture.
    @discardableResult
    func wrote(_ file: SEMExportedFile) -> Task<Void, Never>? {
        exports.append(file)
        guard let png = file.png else { return nil }
        // Files are only ever appended, so the place is this file's for good.
        let place = exports.count - 1
        return Task { [weak self] in
            guard let copy = await Self.smallerCopy(of: png), let self else { return }
            exports[place].png = copy.png
            exports[place].pixelWidth = copy.pixelWidth
            exports[place].pixelHeight = copy.pixelHeight
        }
    }

    /// `png` at most `figureSide` on its longest side, with the size it was written at; nil when it already fits.
    @concurrent private nonisolated static func smallerCopy(of png: Data) async -> SEMReportFigure? {
        guard let written = SEMReportFigure(png: png, caption: "", file: nil),
              let smaller = MacTEMAgentDoor.smaller(png, side: figureSide) else { return nil }
        return SEMReportFigure(png: smaller, pixelWidth: written.pixelWidth, pixelHeight: written.pixelHeight, caption: "", file: nil)
    }

    /// A room logged `text` (an empty line and the "…ing" lines of a run in flight are not kept: the line that ends the run says it).
    func note(_ text: String, in room: Room, at time: Date = Date()) {
        guard !text.isEmpty, !text.hasSuffix("\u{2026}") else { return }
        lines[room, default: []].append(SEMLogLine(time: time, text: text))
    }

    /// The room's lines, in order.
    func lines(of room: Room) -> [SEMLogLine] { lines[room] ?? [] }

    /// The room's lines since the last one that starts with `prefix` (that line included), or all of them when none does: the lines
    /// of the dataset open now, from its "Opened …" line.
    func lines(of room: Room, sinceLastStartingWith prefix: String) -> [SEMLogLine] {
        let all = lines(of: room)
        guard let start = all.lastIndex(where: { $0.text.hasPrefix(prefix) }) else { return all }
        return Array(all[start...])
    }

    /// The last line of the room that starts with `prefix`.
    func lastLine(of room: Room, startingWith prefix: String) -> SEMLogLine? {
        lines(of: room).last { $0.text.hasPrefix(prefix) }
    }
}
#endif // os(macOS) whole file
