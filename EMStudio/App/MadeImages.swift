//
//  MadeImages.swift
//  Role: the images the app makes from an open one (#1382), in the windows: Align and Sum on a series and its sum in a tab of its own; the
//        Edit section's edits, a file's on a copy in a tab of its own. What such an image is, and why an edit is refused, is `MadeImage`
//        (TEMSession); here is which window shows it.
//
//        A NEW SUM of the same series takes the place of the last one while nothing was done with that one; a sum with edits, marks or
//        measured spots stays, and the new one is "Sum 2 of ...". Without tabs (a test's bare state) the image joins this window's list.
//

import Foundation
import ImagoCore
import TEMCore
import TEMSession

/// An image the app made and what a window needs to show it.
struct MadeDocument: Equatable {
    let made: MadeImage
    let opened: OpenedImage

    static func == (a: Self, b: Self) -> Bool { a.made === b.made }
}

extension AppState {
    /// The series whose frames are being summed: the selected one's, else any other of this window.
    var summingItem: OpenItem? {
        if let item = openItems.selected, item.series?.isRunning == true { return item }
        return openItems.items.first { $0.series?.isRunning == true }
    }

    /// Why Align and Sum is off for `item`; nil when it can run.
    func seriesBlocker(of item: OpenItem) -> String? {
        guard let model = item.series else { return "This file is one image, not a series." }
        return SeriesWords.blocker(frames: model.series.count, width: model.series.width, height: model.series.height, isRunning: model.isRunning,
                                   isCurrent: model.isCurrent)
    }

    /// Align and Sum: the drift, unless it is measured with these settings, then the sum, which opens. Returns when it is shown, or the run
    /// was stopped or failed (`DriftSumModel.failure`, the line above the picture).
    func alignAndSum(_ item: OpenItem) async {
        guard let model = item.series, seriesBlocker(of: item) == nil else { return }
        await model.run()
        guard model.isCurrent else { return }
        await showSum(of: item)
    }

    /// Shows the sum of `item`'s series: brings it forward where it is open, else opens it.
    func showSum(of item: OpenItem) async {
        guard let sum = item.series?.result, !isMaking(from: item) else { return }
        imageRoomTools.makingFrom.insert(item.id)
        defer { imageRoomTools.makingFrom.remove(item.id) }
        let held = sums(of: item)
        if let (state, shown) = held.last(where: { $0.item.made?.sum == sum && !$0.item.hasOldScale(of: item) }) {
            state.bringForward(shown)
            return
        }
        if let (state, shown) = held.last(where: { $0.item.isUntouched }), await state.openItems.replaceSum(on: shown, with: sum, of: item) {
            state.bringForward(shown)
        } else if let made = MadeImage.sum(sum, of: item, name: MadeImage.name(.sum, of: item, taken: madeNames)) {
            await open(made, from: item)
        }
    }

    private func sums(of item: OpenItem) -> [(state: AppState, item: OpenItem)] {
        openMade.filter { $0.item.made?.kind == .sum && $0.item.made?.sourceID == item.id }
    }

    /// Whether the series' sum is open with a scale the series no longer has: Show Sum opens it with the new one.
    func sumHasOldScale(_ item: OpenItem) -> Bool {
        let shown = sums(of: item).filter { $0.item.made?.sum == item.series?.result }
        return !shown.isEmpty && shown.allSatisfy { $0.item.hasOldScale(of: item) }
    }

    /// Whether a sum or a copy of `item` is being made, or waits for its tab.
    func isMaking(from item: OpenItem) -> Bool {
        imageRoomTools.makingFrom.contains(item.id) || windows?.waitingMade.contains { $0.made.sourceID == item.id } == true
    }

    /// Why `edit` cannot be made on `item` now; nil when it can be tried.
    func refusal(of edit: ImageEdit, on item: OpenItem) -> String? {
        if item.made == nil, isMaking(from: item) { return "The copy is still opening. Make the next edit there." }
        if item.stack != nil { return "Sum the series first: an edit is not made on every frame." }
        return item.refusal(of: edit)
    }

    func refusal(of change: EditChange, on item: OpenItem) -> String? {
        guard let edits = item.made?.edits else { return nil }
        let moved: [ImageEdit] = switch change {
        case .undo: Array(edits.edits.suffix(1))
        case .redo: Array(edits.undone.suffix(1))
        case .revert: edits.edits
        }
        return item.refusal(of: moved)
    }

    /// Keeps why an edit of `item` was not made, for the Edit section; nil after one that was.
    func refuse(_ sentence: String?, on item: OpenItem) {
        imageRoomTools.editRefusal = sentence.map {
            ImageRoomTools.EditRefusal(itemID: item.id, sentence: $0, obstacles: item.editObstacles, isMaking: isMaking(from: item),
                                       hasCrop: imageRoomTools.crop.region != nil)
        }
    }

    /// Why the last edit asked for on `item` was not made; nil once something it may have been refused for has changed, in any room.
    func editRefusal(on item: OpenItem) -> String? {
        guard let last = imageRoomTools.editRefusal, last.itemID == item.id, last.obstacles == item.editObstacles,
              last.isMaking == isMaking(from: item), last.hasCrop == (imageRoomTools.crop.region != nil) else { return nil }
        return last.sentence
    }

    /// Makes `edit`: on an image the app made in place, on a file's image as the first edit of a copy, which opens. What was not made says
    /// why in the Edit section (`editRefusal(on:)`).
    func apply(_ edit: ImageEdit, to item: OpenItem) async {
        await editing(item) { await self.made(edit, on: item) }
    }

    private func editing(_ item: OpenItem, _ work: () async -> String?) async {
        imageRoomTools.editsRunning += 1
        refuse(nil, on: item)
        let refusal = await work()
        imageRoomTools.editsRunning -= 1
        if let refusal { refuse(refusal, on: item) }
    }

    private func made(_ edit: ImageEdit, on item: OpenItem) async -> String? {
        if let refusal = refusal(of: edit, on: item) { return refusal }
        if item.made != nil {
            imageRoomTools.crop.end()
            return await openItems.edit(item) { await $0.add(edit) }
        }
        imageRoomTools.makingFrom.insert(item.id)
        defer { imageRoomTools.makingFrom.remove(item.id) }
        guard let made = MadeImage.copy(of: item, name: MadeImage.name(.copy, of: item, taken: madeNames)) else { return "The image is still opening." }
        await made.edits.add(edit)
        if let failure = made.edits.failure { return failure }
        await open(made, from: item)
        return nil
    }

    /// A change of the edits already made on `item`: Undo, Redo, Revert.
    func changeEdits(of item: OpenItem, _ change: EditChange) async {
        guard item.made != nil else { return }
        await editing(item) {
            if let refusal = refusal(of: change, on: item) { return refusal }
            imageRoomTools.crop.end()
            return await openItems.edit(item) {
                switch change {
                case .undo: await $0.undo()
                case .redo: await $0.redo()
                case .revert: await $0.revert()
                }
            }
        }
    }

    /// Shows an image the app made in this window, in the Image room.
    @discardableResult
    func show(_ document: MadeDocument) -> OpenItem {
        let item = openItems.open(document.made, document.opened)
        selectWorkspace(.image)
        report(event: "Opened \(item.url.lastPathComponent)", in: nil)
        return item
    }

    private func open(_ made: MadeImage, from item: OpenItem) async {
        let image = made.edits.image, hadWindow = windows != nil
        let opened = await OpenedImage.made(image, url: DemoDocuments.madeURL(made.edits.original.fileName), metadata: item.session.metadata)
        // The window closed meanwhile: there is nobody to show it to.
        guard !hadWindow || windows != nil else { return }
        let document = MadeDocument(made: made, opened: opened)
        if windows?.openMadeInTab(document, from: self) != true { show(document) }
    }

    private func bringForward(_ item: OpenItem) {
        openItems.select(item.id)
        selectWorkspace(.image)
        showWindow?()
    }

    /// The images the app made that are open, in every window.
    private var openMade: [(state: AppState, item: OpenItem)] {
        ([self] + (windows?.onScreen.filter { $0 !== self } ?? [])).flatMap { state in
            state.openItems.items.filter { $0.made != nil }.map { (state, $0) }
        }
    }

    private var madeNames: Set<String> { Set(openMade.map { $0.item.url.lastPathComponent } + (windows?.waitingMade.map { $0.opened.url.lastPathComponent } ?? [])) }
}

/// What the Edit section's three buttons do to the edits made.
enum EditChange: String, CaseIterable { case undo, redo, revert }

extension ExportSnapshot {
    /// The drift of a series as a CSV, a row a frame.
    static func driftCSV(_ drift: OpenItem.ShownDrift, of item: OpenItem) -> String {
        let image = item.session.imageOrBlank
        let frames = CalibratedImage(width: image.width, height: image.height, stored: image.stored, x: drift.x, y: drift.y, fileName: drift.fileName,
                                     source: image.source, voltage: image.voltage, notes: image.notes)
        return DriftSum.csv(drift.measurement, sum: drift.summed, source: ExportSource(image: frames, software: provenance()))
    }
}
