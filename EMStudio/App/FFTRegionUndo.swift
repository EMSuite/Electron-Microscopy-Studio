#if os(macOS)
//
//  FFTRegionUndo.swift
//  Role: Edit > Undo for what takes all FFT room spots away at once (#1223, beside `FFTSpotUndo`): a committed region change (an
//        arrow nudge or ⌫ in the image pane, Clear Region, Use Centred Square, a typed field, a drag's end) and Find Spots, which
//        replaces the spots. Dropping the spots of the old transform is right (their bins belong to it); losing them for good on one
//        key press was the defect.
//
//        Undo puts the region back with its spots and asks for its results again (`FFTAnalysis.restore`); redo is the same step the
//        other way. A step after which the file was read again, or the preprocess changed, does nothing and offers no redo.
//

import Foundation
import ImagoCore
import TEMSession

@MainActor
enum FFTRegionUndo {
    /// Commits `crop` as the region and registers the undo that brings back the region before it, with its spots.
    static func commit(_ crop: PixelCrop?, in analysis: FFTAnalysis, undoManager: UndoManager?, actionName: String) {
        let before = analysis.regionStep
        analysis.setRegion(crop, committed: true)
        registerChange(since: before, in: analysis, undoManager: undoManager, actionName: actionName)
    }

    /// Find Spots, registered as one undo once the finder has replaced the spots.
    @discardableResult
    static func findSpots(in analysis: FFTAnalysis, undoManager: UndoManager?) -> Task<Void, Never> {
        let before = analysis.regionStep
        let run = analysis.findSpots()
        return Task { [weak analysis, weak undoManager] in
            await run.value
            guard let analysis else { return }
            registerChange(since: before, in: analysis, undoManager: undoManager, actionName: "Find Spots")
        }
    }

    /// Registers the undo back to `before` when the region or the list of spots differs from it now.
    static func registerChange(since before: FFTAnalysis.RegionStep, in analysis: FFTAnalysis, undoManager: UndoManager?,
                               actionName: String) {
        guard let undoManager, !before.isSame(as: analysis.regionStep) else { return }
        register(before, in: undoManager, actionName: actionName, target: analysis)
    }

    private static func register(_ step: FFTAnalysis.RegionStep, in manager: UndoManager, actionName: String, target: FFTAnalysis) {
        manager.registerUndo(withTarget: target) { [weak manager] analysis in
            // The Edit menu calls this on the main thread; the closure type is not actor-isolated, so say so once, here.
            MainActor.assumeIsolated {
                let now = analysis.regionStep
                guard analysis.restore(step), let manager else { return }
                // Registered while the manager is undoing, it becomes the redo (and, while redoing, the undo).
                register(now, in: manager, actionName: actionName, target: analysis)
            }
        }
        manager.setActionName(actionName)
    }
}
#endif // os(macOS) whole file
