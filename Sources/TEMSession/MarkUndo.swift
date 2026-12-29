//
//  MarkUndo.swift
//  Role: Edit > Undo for removing Image room marks (#325, first part: marks): ⌫ on a selected mark, a row's Remove and Remove All. The
//        window's `UndoManager` comes from SwiftUI (`@Environment(\.undoManager)`) and is handed in by the view, as mac4DSTEM's
//        `ReplaceUndo` does; a nil manager registers nothing (a test, a harness). The target is the window's `ImageMeasurements`.
//
//        Undo puts each mark back with its id, kind, points and width, at its place in the list (`ImageMeasurements.restore`); redo removes
//        them again. A mark that is back already, or one that reaches into a databar left out since, is left out, and a note says so; an undo
//        with nothing to do offers no redo. An image that went out of memory keeps its marks but no pixels to read a profile from: the step
//        then waits and is done as soon as the image is read again. Its redo is offered at once, so when the step finds nothing to do after
//        all (the file is another by then), that redo does nothing either.
//

import Foundation
import TEMCore

@MainActor
package enum MarkUndo {
    /// Removes the marks `ids` (in the list's order) and registers the undo that puts them back on the image shown when the undo runs.
    /// The action name says what went: "Remove Distance", "Remove Angle", "Remove Profile", or "Remove All Marks".
    package static func remove(_ ids: [ImageMark.ID], in measurements: ImageMeasurements, session: ImageSession?, undoManager: UndoManager?) {
        let removed = measurements.marks.enumerated().filter { ids.contains($0.element.id) }.map { (index: $0.offset, mark: $0.element) }
        guard !removed.isEmpty else { return }
        if removed.count == measurements.marks.count, removed.count > 1 { measurements.removeAll() } else {
            for entry in removed { measurements.remove(entry.mark.id) }
        }
        guard let session else { return }
        let rows = measurements.rowsMoved
        register(in: undoManager, measurements: measurements, session: session, actionName: actionName(removed.map(\.mark)),
                 undo: { restore(removed, since: rows, in: measurements, on: $0) },
                 redo: { _ in removeAgain(removed, in: measurements) })
    }

    /// Draws `mark` on the picture, with Edit > Undo. The record's refusal is returned, and then nothing changed and nothing is registered.
    @discardableResult
    package static func add(_ mark: ImageMark, in measurements: ImageMeasurements, session: ImageSession, undoManager: UndoManager?) -> SessionLineage.Refusal? {
        guard let image = session.image else { return nil }
        if let refusal = measurements.add(mark, on: image) { return refusal }
        guard let index = measurements.marks.firstIndex(where: { $0.id == mark.id }) else { return nil }
        let added = [(index: index, mark: measurements.marks[index])]
        let rows = measurements.rowsMoved
        register(in: undoManager, measurements: measurements, session: session, actionName: "Add " + mark.kind.rawValue.capitalized,
                 undo: { _ in removeAgain(added, in: measurements) },
                 redo: { restore(added, since: rows, in: measurements, on: $0) })
        return nil
    }

    /// Moves the ends of a mark to those of `mark`, and gives a profile its width, with Edit > Undo. False when the record refused: the
    /// mark is then as it was.
    @discardableResult
    package static func change(to mark: ImageMark, in measurements: ImageMeasurements, session: ImageSession, undoManager: UndoManager?) -> Bool {
        guard let image = session.image, let before = measurements.mark(mark.id), before != mark else { return true }
        guard put(mark, in: measurements, on: image) else { return false }
        guard let after = measurements.mark(mark.id), after != before else { return true }
        let rows = measurements.rowsMoved
        func step(from: ImageMark, to: ImageMark) -> @MainActor (CalibratedImage) -> Bool {
            { image in
                // Not over a later change this undo does not know.
                guard let now = measurements.mark(from.id), let from = measurements.placed(from, since: rows, on: image), isSame(now, from),
                      let to = measurements.placed(to, since: rows, on: image) else { return false }
                return put(to, in: measurements, on: image)
            }
        }
        register(in: undoManager, measurements: measurements, session: session, actionName: "Change " + mark.kind.rawValue.capitalized,
                 undo: step(from: after, to: before), redo: step(from: before, to: after))
        return true
    }

    /// The same mark at the same place, but for the last digits a move there and back costs.
    private static func isSame(_ a: ImageMark, _ b: ImageMark) -> Bool {
        a.kind == b.kind && a.width == b.width && a.points.count == b.points.count
            && zip(a.points, b.points).allSatisfy { abs($0.x - $1.x) < 1e-6 && abs($0.y - $1.y) < 1e-6 }
    }

    /// Every end and the width of `mark`, or none of them.
    private static func put(_ mark: ImageMark, in measurements: ImageMeasurements, on image: CalibratedImage) -> Bool {
        guard let before = measurements.mark(mark.id) else { return false }
        func write(_ wanted: ImageMark) -> Bool {
            var refused = false
            for (index, point) in wanted.points.enumerated() {
                refused = MarkEdits.move(wanted.id, point: index, to: point, on: image, in: measurements) || refused
            }
            return !(MarkEdits.setWidth(wanted.id, wanted.width, on: image, in: measurements) || refused)
        }
        if write(mark) { return true }
        _ = write(before)
        return false
    }

    package nonisolated static func actionName(_ marks: [ImageMark]) -> String {
        guard marks.count == 1, let kind = marks.first?.kind else { return "Remove All Marks" }
        return "Remove " + kind.rawValue.capitalized
    }

    /// Those that fit the picture shown. False when none came back.
    private static func restore(_ removed: [(index: Int, mark: ImageMark)], since rows: Int, in measurements: ImageMeasurements, on image: CalibratedImage) -> Bool {
        let placed = removed.compactMap { entry in measurements.placed(entry.mark, since: rows, on: image).map { (index: entry.index, mark: $0) } }
            .filter { entry in !measurements.marks.contains { $0.id == entry.mark.id } }
        // Said last: a mark that comes back takes the note away.
        defer { measurements.noteNotBroughtBack(removed.count { entry in measurements.placed(entry.mark, since: rows, on: image) == nil }) }
        guard !placed.isEmpty else { return false }
        for entry in placed.sorted(by: { $0.index < $1.index }) {
            guard measurements.restore(entry.mark, at: entry.index, on: image) == nil else { return false }
        }
        return true
    }

    private static func removeAgain(_ removed: [(index: Int, mark: ImageMark)], in measurements: ImageMeasurements) -> Bool {
        let ids = removed.map(\.mark.id).filter { measurements.mark($0) != nil }
        // Also with nothing to take away: the marks a note speaks of are gone for good then.
        measurements.noteNotBroughtBack(0)
        guard !ids.isEmpty else { return false }
        for id in ids { measurements.remove(id) }
        return true
    }

    /// The step holds the session weakly and never the pixels, so a closed file's image is not kept alive by Edit > Undo (#577).
    private static func register(in manager: UndoManager?, measurements: ImageMeasurements, session: ImageSession, actionName: String,
                                 undo: @escaping @MainActor (CalibratedImage) -> Bool, redo: @escaping @MainActor (CalibratedImage) -> Bool) {
        guard let manager else { return }
        manager.registerUndo(withTarget: measurements) { [weak manager, weak session] _ in
            // The Edit menu calls this on the main thread; the closure type is not actor-isolated, so say so once, here.
            MainActor.assumeIsolated {
                // The item's session of now: it gets a fresh one when its image goes out of memory.
                guard let session = measurements.session ?? session else { return }
                let isDone = if let image = session.image { undo(image) } else { measurements.whenRead { _ = undo($0) } }
                guard isDone else { return }
                // Registered while the manager is undoing, it becomes the redo (and, while redoing, the undo).
                register(in: manager, measurements: measurements, session: session, actionName: actionName, undo: redo, redo: undo)
            }
        }
        manager.setActionName(actionName)
    }
}
