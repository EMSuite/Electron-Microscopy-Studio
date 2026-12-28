//
//  ScaleUndo.swift
//  Role: Set Scale and Use the File's Calibration as one step each, with Edit > Undo (#1322). The step sets the scale through
//        `OpenItem.setScale` or `useFileCalibration`, says so (`say`: "Scale set by hand: 0.164 µm/px") and registers the undo
//        that returns the scale the file had before: the file's own calibration, or an earlier scale set by hand. Redo sets it again.
//        The window's `UndoManager` is handed in by the view, as `MarkUndo` takes it; a nil manager registers nothing (the agent
//        door, a test). The undo does nothing when the scale is no longer the one it set.
//

import Foundation
import ImagoCore
import TEMBase
import TEMCore

@MainActor
package enum ScaleUndo {
    /// Sets `scale` on `item` (nil: the file's calibration again), says so and registers the undo. The record's
    /// refusal is returned, and then nothing changed and nothing is registered.
    @discardableResult
    package static func set(_ scale: HandScale?, on item: OpenItem, undoManager: UndoManager?, say: @escaping @MainActor (String) -> Void) -> SessionLineage.Refusal? {
        let before = item.measurements.handScale
        guard scale != before else { return nil }
        if let refusal = apply(scale, to: item, say: say) { return refusal }
        register(in: undoManager, item: item, from: before, to: scale, say: say)
        return nil
    }

    /// "Set Scale", or "Use the File's Calibration": the Edit menu's words for the step that went to `scale`.
    package nonisolated static func actionName(_ scale: HandScale?) -> String {
        scale == nil ? "Use the File's Calibration" : "Set Scale"
    }

    /// The status line after a step: "Scale set by hand: 0.164 µm/px", or "The file's calibration again: 12.3 pm/px" (": not
    /// calibrated" for a file that states none).
    package nonisolated static func line(_ scale: HandScale?, fileX: AxisCalibration?, locale: Locale = .autoupdatingCurrent) -> String {
        if let scale {
            let size = UnitDisplay.pixelSize(scale.perPixel, unit: scale.unit, locale: locale)
            return "Scale set by hand: \(size.number) \(size.unit)/px"
        }
        guard let fileX, fileX.isCalibrated else { return "The file's calibration again: not calibrated" }
        let size = UnitDisplay.pixelSize(fileX.scale, unit: fileX.unit, locale: locale)
        return "The file's calibration again: \(size.number) \(size.unit)/px"
    }

    private static func apply(_ scale: HandScale?, to item: OpenItem, say: (String) -> Void) -> SessionLineage.Refusal? {
        if let scale {
            if let refusal = item.setScale(scale) { return refusal }
        } else {
            item.useFileCalibration()
        }
        say(line(scale, fileX: item.session.fileX))
        return nil
    }

    private static func register(in manager: UndoManager?, item: OpenItem, from: HandScale?, to: HandScale?,
                                 say: @escaping @MainActor (String) -> Void) {
        guard let manager else { return }
        manager.registerUndo(withTarget: item) { [weak manager] item in
            // The Edit menu calls this on the main thread; the closure type is not actor-isolated, so say so once, here.
            MainActor.assumeIsolated {
                @MainActor func step() -> Bool { item.measurements.handScale == to && apply(from, to: item, say: say) == nil }
                if item.session.image == nil {
                    // Out of memory: the step is done as soon as the image is read again.
                    item.measurements.whenRead { _ in _ = step() }
                } else if !step() {
                    return
                }
                // Registered while the manager is undoing, it becomes the redo (and, while redoing, the undo).
                register(in: manager, item: item, from: to, to: from, say: say)
            }
        }
        manager.setActionName(actionName(to))
    }
}
