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
    /// Where in `edits` the ones added since the last image start; nil when there are none.
    @ObservationIgnored private var firstNew: Int?
    /// The redo list those edits ended, until one of them is made: when none can be, it comes back.
    @ObservationIgnored private var heldRedo: [ImageEdit] = []

    package init(_ image: CalibratedImage) {
        original = image
        self.image = image
    }

    package var canUndo: Bool { !edits.isEmpty }
    package var canRedo: Bool { !undone.isEmpty }

    /// Adds an edit. Returns when the image shows it, or a newer change took over.
    package func add(_ edit: ImageEdit) async {
        if firstNew == nil { (firstNew, heldRedo) = (edits.count, undone) }
        undone = []
        edits.append(edit)
        await render()
    }

    package func undo() async {
        guard let last = edits.popLast() else { return }
        undone.append(last)
        if edits.count == firstNew { giveRedoBack() }
        await render()
    }

    package func redo() async {
        guard let next = undone.popLast() else { return }
        edits.append(next)
        await render()
    }

    /// Back to the original; every edit can be redone.
    package func revert() async {
        guard canUndo else { return }
        undone += edits.reversed()
        edits = []
        giveRedoBack()
        await render()
    }

    /// Back to `list`, which the image showed before, when the newest edits could not be shown. They cannot be redone.
    package func goBack(to list: [ImageEdit]) async {
        (edits, undone) = (list, [])
        (firstNew, heldRedo) = (nil, [])
        await render()
    }

    private func giveRedoBack() {
        undone = heldRedo + undone
        (firstNew, heldRedo) = (nil, [])
    }

    /// The document closes: nothing of the work lands any more.
    package func close() {
        running?.task.cancel()
        running = nil
        isWorking = false
    }

    private nonisolated struct Outcome: Sendable {
        var image: CalibratedImage
        /// The places in the list of the edits made, in order.
        var made: [Int] = []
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
                for k in first..<wanted.count {
                    do {
                        try Task.checkCancellation()
                        outcome.image = try wanted[k].applied(to: outcome.image)
                        outcome.made.append(k)
                    } catch {
                        outcome.error = error
                        if error is CancellationError { break }
                    }
                }
                return outcome
            }
            guard let self, self.running?.number == number, !(outcome.error is CancellationError) else { return }
            self.image = outcome.image
            self.shownEdits = wanted.prefix(first) + outcome.made.map { wanted[$0] }
            self.edits = self.shownEdits
            if outcome.error != nil, let new = self.firstNew, !outcome.made.contains(where: { $0 >= new }) { self.giveRedoBack() }
            (self.firstNew, self.heldRedo) = (nil, [])
            self.failure = outcome.error.map { ErrorDetail.text($0) }
            self.running = nil
            self.isWorking = false
        }
        running = (number, task)
        await task.value
    }
}
