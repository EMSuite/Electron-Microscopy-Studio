//
//  ImageEditModel.swift
//  Role: an image's edits as a screen drives them, on the Mac and the iPad: the list of edits, Undo, Redo, Revert, and the edited image, made
//        off the main actor. The list changes at once, so a second tap on Turn is never lost; the image follows, and a newer list
//        stops the work of an older one. Undo applies the list without its last edit to the original, so no earlier image is kept. An
//        edit that cannot be made (a crop outside the image) leaves the list again, the ones after it stay, and `failure` says why.
//

import Foundation
import Observation
import TEMCore

@Observable
package final class ImageEditModel {
    /// The image as opened or summed.
    package let original: CalibratedImage
    /// `original` after `shownEdits`.
    package private(set) var image: CalibratedImage
    /// The edits asked for, in order.
    package private(set) var edits: [ImageEdit] = []
    /// The edits `image` shows: `edits`, once `isWorking` ends.
    package private(set) var shownEdits: [ImageEdit] = []
    /// The edits undone, the next to redo last.
    package private(set) var undone: [ImageEdit] = []
    package private(set) var isWorking = false
    /// Why the last edit was not made; nil after one that was.
    package private(set) var failure: String?
    @ObservationIgnored private var running: (number: Int, task: Task<Void, Never>)?
    @ObservationIgnored private var runNumber = 0
    /// The redo list an edit ended, until that edit is made: one that cannot be made gives it back.
    @ObservationIgnored private var heldRedo: [ImageEdit] = []

    package init(_ image: CalibratedImage) {
        original = image
        self.image = image
    }

    package var canUndo: Bool { !edits.isEmpty }
    package var canRedo: Bool { !undone.isEmpty }

    /// Adds an edit. Returns when the image shows it, or a newer change took over.
    package func add(_ edit: ImageEdit) async {
        if !undone.isEmpty { heldRedo = undone }
        undone = []
        edits.append(edit)
        await render()
    }

    package func undo() async {
        guard let last = edits.popLast() else { return }
        heldRedo = []
        undone.append(last)
        await render()
    }

    package func redo() async {
        guard let next = undone.popLast() else { return }
        heldRedo = []
        edits.append(next)
        await render()
    }

    /// Back to the original; every edit can be redone.
    package func revert() async {
        guard canUndo else { return }
        heldRedo = []
        undone += edits.reversed()
        edits = []
        await render()
    }

    /// The document closes: nothing of the work lands any more.
    package func close() {
        running?.task.cancel()
        running = nil
        isWorking = false
    }

    private nonisolated struct Outcome: Sendable {
        var image: CalibratedImage
        /// The edits made, in order.
        var made: [ImageEdit] = []
        var error: (any Error)?
    }

    private func render() async {
        running?.task.cancel()
        runNumber += 1
        let number = runNumber, wanted = edits
        // What is on screen is the start of the new list, or the work starts from the original.
        let goesOn = wanted.starts(with: shownEdits)
        let start = goesOn ? image : original, first = goesOn ? shownEdits.count : 0
        failure = nil
        isWorking = true
        let task = Task { [weak self] in
            let outcome = await offMainActor {
                var outcome = Outcome(image: start)
                for edit in wanted.dropFirst(first) {
                    do {
                        try Task.checkCancellation()
                        outcome.image = try edit.applied(to: outcome.image)
                        outcome.made.append(edit)
                    } catch {
                        outcome.error = error
                        if error is CancellationError { break }
                    }
                }
                return outcome
            }
            guard let self, self.running?.number == number, !(outcome.error is CancellationError) else { return }
            self.image = outcome.image
            self.shownEdits = wanted.prefix(first) + outcome.made
            self.edits = self.shownEdits
            if goesOn, outcome.made.isEmpty { self.undone = self.heldRedo + self.undone }
            self.heldRedo = []
            self.failure = outcome.error.map { ErrorDetail.text($0) }
            self.running = nil
            self.isWorking = false
        }
        running = (number, task)
        await task.value
    }
}
