#if os(macOS)
//
//  ScaleUndo.swift
//  Role: Set Scale and Use the File's Calibration as one step each, with Edit > Undo (#1322). The step sets the scale through
//        `OpenItem.setScale` or `useFileCalibration`, writes the status line ("Scale set by hand: 0.164 µm/px") and registers the undo
//        that returns the scale the file had before: the file's own calibration, or an earlier scale set by hand. Redo sets it again.
//        The window's `UndoManager` is handed in by the view, as `MarkUndo` takes it; a nil manager registers nothing (the agent
//        door, a test). The undo holds the item and the app state weakly, and does nothing when the scale is no longer the one it set.
//

import Foundation
import ImagoCore
import TEMCore
import TEMSession

@MainActor
enum ScaleUndo {
    /// Sets `scale` on `item` (nil: the file's calibration again), says so on the status line and registers the undo. The record's
    /// refusal is returned, and then nothing changed and nothing is registered.
    @discardableResult
    static func set(_ scale: HandScale?, on item: OpenItem, appState: AppState, undoManager: UndoManager?) -> SessionLineage.Refusal? {
        let before = item.measurements.handScale
        guard scale != before else { return nil }
        if let refusal = apply(scale, to: item, appState: appState) { return refusal }
        register(in: undoManager, item: item, appState: appState, from: before, to: scale)
        return nil
    }

    /// "Set Scale", or "Use the File's Calibration": the Edit menu's words for the step that went to `scale`.
    nonisolated static func actionName(_ scale: HandScale?) -> String {
        scale == nil ? "Use the File's Calibration" : "Set Scale"
    }

    /// The status line after a step: "Scale set by hand: 0.164 µm/px", or "The file's calibration again: 12.3 pm/px" (": not
    /// calibrated" for a file that states none).
    nonisolated static func line(_ scale: HandScale?, fileX: AxisCalibration?, locale: Locale = .autoupdatingCurrent) -> String {
        if let scale {
            let size = UnitDisplay.pixelSize(scale.perPixel, unit: scale.unit, locale: locale)
            return "Scale set by hand: \(size.number) \(size.unit)/px"
        }
        guard let fileX, fileX.isCalibrated else { return "The file's calibration again: not calibrated" }
        let size = UnitDisplay.pixelSize(fileX.scale, unit: fileX.unit, locale: locale)
        return "The file's calibration again: \(size.number) \(size.unit)/px"
    }

    private static func apply(_ scale: HandScale?, to item: OpenItem, appState: AppState?) -> SessionLineage.Refusal? {
        if let scale {
            if let refusal = item.setScale(scale) { return refusal }
        } else {
            item.useFileCalibration()
        }
        appState?.report(event: line(scale, fileX: item.session.fileX), in: nil)
        return nil
    }

    private static func register(in manager: UndoManager?, item: OpenItem, appState: AppState, from: HandScale?, to: HandScale?) {
        guard let manager else { return }
        manager.registerUndo(withTarget: item) { [weak manager, weak appState] item in
            // The Edit menu calls this on the main thread; the closure type is not actor-isolated, so say so once, here.
            MainActor.assumeIsolated {
                guard let appState, item.measurements.handScale == to, item.session.image != nil,
                      apply(from, to: item, appState: appState) == nil else { return }
                // Registered while the manager is undoing, it becomes the redo (and, while redoing, the undo).
                register(in: manager, item: item, appState: appState, from: to, to: from)
            }
        }
        manager.setActionName(actionName(to))
    }
}
#endif // os(macOS) whole file
