//
//  JointSteps.swift
//  Role: changes in several lists of settings that one agent call makes, as one undo (#1408). Each list keeps its own step, and the steps share a
//        group of the undo manager, so Edit > Undo names one thing and takes all of it back.
//

import Foundation
import ShellUndo

package final class JointSteps {
    private let name: UndoName
    private let manager: UndoManager?
    private var groupedByEvent: Bool?

    private init(_ name: UndoName, in manager: UndoManager?) {
        self.name = name
        self.manager = manager
    }

    /// Runs `body`, which makes its changes with `change`, and closes the undo after it.
    package static func perform(_ name: UndoName, in manager: UndoManager?, _ body: (JointSteps) -> Void) {
        let steps = JointSteps(name, in: manager)
        body(steps)
        steps.close()
    }

    /// Makes one list's changes; `read` gives the settings its recorder watches.
    package func change<Target, Change>(_ target: Target, _ recorder: UndoRecorder<Target, Change>, read: (Target) -> Change.State, _ body: (Target) -> Void) {
        recorder.endDrag()
        guard let before = recorder.snapshot() else { return }
        let state = read(target)
        body(target)
        // The manager keeps an empty group as an undo that does nothing, so the group waits for the first change.
        guard let manager, Change(from: read(target), to: state) != nil else { return }
        open(manager)
        recorder.register(name, since: before, in: manager)
    }

    private func open(_ manager: UndoManager) {
        guard groupedByEvent == nil else { return }
        groupedByEvent = manager.groupsByEvent
        // As the recorder does for one step: with it on, the manager would open its event's group around this one.
        if manager.groupingLevel == 0 { manager.groupsByEvent = false }
        manager.beginUndoGrouping()
    }

    private func close() {
        guard let manager, let groupedByEvent else { return }
        manager.endUndoGrouping()
        manager.groupsByEvent = groupedByEvent
    }
}
