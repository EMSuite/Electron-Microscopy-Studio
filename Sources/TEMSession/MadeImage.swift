//
//  MadeImage.swift
//  Role: an image the app made from an open one: the sum of a series, or a copy to edit. It is an item of its own in the list, as a
//        simulation's image is, so every room measures and exports it, and the file it came from keeps its pixels, marks and session.
//        This holds what the item is made of (the sum and its frames, the edits with Undo) and makes the item's image off the main actor.
//
//        MARKS stay where they were drawn, so an edit that moves pixels is refused while there are any. A new sum of the same series
//        replaces the pixels only of an item without edits and marks (`isUntouched`); otherwise it becomes a new item.
//

import FormatoCore
import Foundation
import ImagoCore
import Observation
import ShellExport
import TEMCore

@Observable
package final class MadeImage {
    package enum Kind: String { case sum, copy }

    package let kind: Kind
    /// The item it was made from, and that item's file.
    package nonisolated let sourceID: OpenItem.ID
    package nonisolated let sourceURL: URL
    /// The file it was made from, for a methods record; nil for one that no file holds (a demo).
    package private(set) var source: MethodsRecord.Source?
    /// The sum shown, before the edits; nil for a copy.
    package private(set) var sum: DriftSum.Result?
    package private(set) var edits: ImageEditModel
    /// The edits of the image on screen: `edits`, once its canvas is made.
    @ObservationIgnored fileprivate var onScreen: [ImageEdit] = []
    /// What its pixel size was set from by hand before it was made; nil when the file states it.
    package private(set) var handScale: String?
    /// Counts the images on their way to the item: only the newest is shown.
    @ObservationIgnored fileprivate var showing = 0
    /// `gain` of the image shown.
    @ObservationIgnored fileprivate var shownGain = 1.0

    private init(_ kind: Kind, of item: OpenItem, source: MethodsRecord.Source?, sum: DriftSum.Result?, image: CalibratedImage) {
        self.kind = kind
        sourceID = item.id
        // A copy of an image the app made is of that image's file.
        sourceURL = item.made?.sourceURL ?? item.url
        self.source = source
        handScale = Self.handScale(of: item)
        self.sum = sum
        edits = ImageEditModel(image)
        shownGain = gain
    }

    /// How many times brighter adding makes the image than one frame, or one pixel: a contrast range set by hand fits one gain only.
    fileprivate var gain: Double {
        var gain = 1.0
        if let sum, sum.settings.value == .sum { gain = Double(sum.framesAdded.count) }
        for case .bin(let factor, .sum) in edits.shownEdits { gain *= Double(factor * factor) }
        return gain
    }

    /// The sum of `item`'s series, named `name`; nil when `item` holds no image.
    package static func sum(_ result: DriftSum.Result, of item: OpenItem, name: String) -> MadeImage? {
        guard let shown = item.session.image else { return nil }
        let image = calibrated(result, of: item, as: shown, name: name)
        return MadeImage(.sum, of: item, source: source(of: item, shown, frames: result.measurement.frames.count), sum: result, image: image)
    }

    /// A copy of `item`'s image as it is measured now (a scale set by hand included), named `name`; nil when `item` holds none.
    package static func copy(of item: OpenItem, name: String) -> MadeImage? {
        guard let shown = item.session.image else { return nil }
        let image = CalibratedImage(width: shown.width, height: shown.height, stored: shown.stored, x: shown.x, y: shown.y, fileName: name,
                                    source: shown.source, voltage: shown.voltage, notes: notes(shown.notes, of: item))
        return MadeImage(.copy, of: item, source: source(of: item, shown, frames: nil), sum: nil, image: image)
    }

    /// Takes a new sum of the same series, `item`, its image made by `calibrated`.
    fileprivate func take(_ result: DriftSum.Result, _ image: CalibratedImage, of item: OpenItem) {
        edits.close()
        (sum, edits, onScreen) = (result, ImageEditModel(image), [])
        handScale = Self.handScale(of: item)
        // The scale the series is measured with now.
        if let shown = item.session.image { source = Self.source(of: item, shown, frames: result.measurement.frames.count) }
    }

    /// The image is on screen for the first time, with the edits made so far.
    func opens() { (onScreen, shownGain) = (edits.shownEdits, gain) }

    /// Whether the image on screen is still an older one than the edits asked for: places on it are not places in the next.
    fileprivate var isBehind: Bool { edits.isWorking || edits.shownEdits != onScreen }

    private static func handScale(of item: OpenItem) -> String? { item.session.handScale?.sentence ?? item.made?.handScale }

    /// How the image was made, for a methods record: the sum, then the edits.
    package var steps: [MethodsRecord.Step] {
        (handScale.map { [MethodsRecord.Step(name: "Pixel size", method: $0)] } ?? []) + (sum.map(DriftSum.steps) ?? []) + ImageEdit.steps(edits.shownEdits)
    }

    /// A sum with the scale the series is measured with now, which may be set by hand, not the frames' own.
    fileprivate static func calibrated(_ result: DriftSum.Result, of item: OpenItem, as shown: CalibratedImage, name: String) -> CalibratedImage {
        let image = result.image, handNote = notes(shown.notes.filter { isHandNote($0) && !image.notes.contains($0) }, of: item)
        return CalibratedImage(width: image.width, height: image.height, stored: image.stored,
                               x: shown.x?.cropped(from: result.area.col), y: shown.y?.cropped(from: result.area.row),
                               fileName: name, source: image.source, voltage: image.voltage ?? shown.voltage, notes: image.notes + handNote)
    }

    private static func isHandNote(_ note: String) -> Bool { note.hasPrefix("Pixel size set by hand") }

    /// `notes` for an image made from `item`: the line a scale was set from is one on that image, whatever the pixels are binned to since.
    /// Without the file's name, which "Leave out file names" would miss here; the record's source names it.
    private static func notes(_ notes: [String], of item: OpenItem) -> [String] {
        notes.map { isHandNote($0) && item.made == nil ? "\($0), on the image this was made from" : $0 }
    }

    private static func source(of item: OpenItem, _ image: CalibratedImage, frames: Int?) -> MethodsRecord.Source? {
        guard let identity = item.openedIdentity else { return nil }
        var source = ExportMethods.source(ExportSource(image: image, software: ""), byteCount: Int(identity.byteSize),
                                          fingerprint: identity.pixelSHA256, kind: frames == nil ? "image" : "image series")
        if let frames { source.shape.append(frames) }
        return source
    }

    // MARK: - Names

    /// "Sum of a.tif", then "Sum 2 of a.tif" when the first is taken. A file of several images names the one it is of.
    package static func name(_ kind: Kind, of item: OpenItem, taken: Set<String>) -> String {
        let word = kind == .sum ? "Sum" : "Copy"
        let file = item.url.lastPathComponent, part = item.part.map { ", \($0.name)" } ?? ""
        let ending = (file as NSString).pathExtension
        let stem = ending.isEmpty ? file : String(file.dropLast(ending.count + 1))
        // The name is the last part of the item's URL.
        let of = (stem + part + (ending.isEmpty ? "" : "." + ending)).replacingOccurrences(of: "/", with: "-")
        var number = 1
        while true {
            let name = number == 1 ? "\(word) of \(of)" : "\(word) \(number) of \(of)"
            if !taken.contains(name) { return name }
            number += 1
        }
    }
}

extension OpenItem {
    /// The file on disk the image is from: for one the app made, the file it was made from.
    package var fileURL: URL { made?.sourceURL ?? url }

    /// A measured drift and which frames were added: the series' own, or the one its sum was made with.
    package nonisolated struct ShownDrift: Sendable {
        package let measurement: DriftSum.Measurement
        package let sum: DriftSum.SumSettings
        /// The settings of the sum made with this drift, for its file; nil when none was made. `sum` may have been changed since.
        package let summed: DriftSum.SumSettings?
        /// The scale the frames were measured with.
        package let x: AxisCalibration?
        package let y: AxisCalibration?
        /// The file of the frames.
        package let fileName: String
    }

    /// The drift the Drift tab, its CSV and the agent door show; nil without one.
    package var shownDrift: ShownDrift? {
        if let sum = made?.sum, let frame = made?.edits.original {
            return ShownDrift(measurement: sum.measurement, sum: sum.settings, summed: sum.settings, x: frame.x, y: frame.y, fileName: made?.sourceURL.lastPathComponent ?? "")
        }
        guard let series, let measurement = series.measurement, let image = session.image else { return nil }
        let summed = series.result.flatMap { $0.measurement == measurement ? $0.settings : nil }
        return ShownDrift(measurement: measurement, sum: series.sumSettings, summed: summed, x: image.x, y: image.y, fileName: image.fileName)
    }

    /// Whether this sum of `series` has another scale than the series is measured with now.
    package func hasOldScale(of series: OpenItem) -> Bool {
        guard let sum = made?.sum, let own = made?.edits.original, let shown = series.session.image else { return false }
        return own.x != shown.x?.cropped(from: sum.area.col) || own.y != shown.y?.cropped(from: sum.area.row)
    }

    /// Whether an image made earlier can be replaced by a new one: nothing was done with it.
    package var isUntouched: Bool {
        guard let edits = made?.edits else { return false }
        return edits.edits.isEmpty && edits.undone.isEmpty && !edits.isWorking && measurements.handScale == nil && measurements.marks.isEmpty
            && workOnPixels == nil
    }

    /// Why `edit` cannot be made on this image now; nil when it can.
    package func refusal(of edit: ImageEdit) -> String? {
        if case .crop = edit, made?.isBehind == true { return "The last edit is still being made. Crop when it shows." }
        return refusal(of: [edit])
    }

    /// Why these edits cannot be made, taken back or made again now; nil when they can. What was drawn or measured on this image is in its
    /// pixels, and a scale set by hand is a length per pixel. The first edit of a file goes to a copy, which has none of it yet.
    package func refusal(of edits: some Sequence<ImageEdit>) -> String? {
        guard made != nil else { return nil }
        var changes = false, moves = false, bins = false
        for edit in edits {
            changes = true
            moves = moves || edit.movesPixels
            if case .bin = edit { bins = true }
        }
        if moves, !measurements.marks.isEmpty {
            return "Marks are drawn on this image, and this would move the picture under them. Remove the marks first."
        }
        if changes, let workOnPixels { return workOnPixels }
        // The stage's axis is a direction on the picture.
        if moves, diffractionHolder.work != nil { return Self.diffractionWork }
        return bins && measurements.handScale != nil
            ? "The pixel size was set by hand for these pixels, and binning changes them. Choose Use the File's Calibration first, and set the scale again after." : nil
    }

    /// What was measured from the values of the pixels: a smoothing changes it too, where a mark is measured again. The spots the FFT step
    /// found itself on opening are not work, and it finds them again.
    private var workOnPixels: String? {
        if diffraction.isFitting { return "A ring is being fitted on this image. Make the edit when it is done." }
        if fft.work?.spots?.isEmpty == false {
            return "Spots are measured on this image's FFT, and this would change the picture under them. Remove the spots in the FFT step first."
        }
        if !columns.edits.isEmpty {
            return "Atom columns were added or deleted by hand on this image, and this would change the picture under them. "
                + "Undo that, or choose Start Over in the File menu first."
        }
        return diffraction.work == nil ? nil : Self.diffractionWork
    }

    /// What `refusal(of:)` looks at. A refusal shown is out of date once this has changed.
    package struct EditObstacles: Equatable {
        let marks: [ImageMark.ID], handScale: HandScale?, spots: Int, columnEdits: Int, isFitting: Bool, hasDiffractionWork: Bool, hasStage: Bool, isBehind: Bool
    }

    package var editObstacles: EditObstacles {
        EditObstacles(marks: measurements.marks.map(\.id), handScale: measurements.handScale, spots: fft.work?.spots?.count ?? 0,
                      columnEdits: columns.edits.count, isFitting: diffraction.isFitting, hasDiffractionWork: diffraction.work != nil, hasStage: diffractionHolder.work != nil,
                      isBehind: made?.isBehind ?? false)
    }

    private static let diffractionWork = "The Diffraction room has work on this image, and this would change the picture under it. "
        + "Choose Start Over in the File menu first."
}

extension OpenItems {
    /// Changes the edits of an image the app made (Undo, Redo and Revert too) and shows what comes of it. Returns when the item shows it,
    /// or a newer change took over, with why it was not made; nil when it was.
    @discardableResult
    package func edit(_ item: OpenItem, _ change: (ImageEditModel) async -> Void) async -> String? {
        guard let made = item.made else { return nil }
        await change(made.edits)
        guard item.made === made, !made.edits.isWorking else { return nil }
        let failure = made.edits.failure
        guard made.edits.shownEdits != made.onScreen else { return failure }
        return await showEdits(of: item, made) ?? failure
    }

    private func showEdits(of item: OpenItem, _ made: MadeImage) async -> String? {
        made.showing += 1
        let number = made.showing, edits = made.edits.shownEdits
        let opened = await OpenedImage.made(made.edits.image, url: item.url, metadata: item.session.metadata)
        guard item.made === made, made.showing == number else { return nil }
        let same = zip(edits, made.onScreen).prefix { $0 == $1 }.count
        let moved = Array(made.onScreen.dropFirst(same) + edits.dropFirst(same))
        // A mark drawn while the image was being made is on the picture before.
        if let refusal = item.refusal(of: moved) {
            await made.edits.goBack(to: made.onScreen)
            return refusal
        }
        made.onScreen = edits
        show(opened, on: item, made, moved: moved.contains(where: \.movesPixels))
        return nil
    }

    /// Puts a new sum of `series` in the place of the one `item` shows. False, and nothing changed, when something was done with that one.
    package func replaceSum(on item: OpenItem, with result: DriftSum.Result, of series: OpenItem) async -> Bool {
        guard let made = item.made, item.isUntouched, let shown = series.session.image else { return false }
        made.showing += 1
        let number = made.showing
        let image = MadeImage.calibrated(result, of: series, as: shown, name: made.edits.original.fileName)
        let opened = await OpenedImage.made(image, url: item.url, metadata: item.session.metadata)
        guard item.made === made, made.showing == number, item.isUntouched else { return false }
        made.take(result, image, of: series)
        show(opened, on: item, made, moved: true)
        return true
    }

    private func show(_ opened: OpenedImage, on item: OpenItem, _ made: MadeImage, moved: Bool) {
        // Regions are places in the picture before.
        if moved {
            item.fft.setRegion(nil, committed: true)
            item.particles.setRegion(nil)
        }
        // Nor is a ring fit or a Find Spots still running, or a step of Edit > Undo in the Particles view, the FFT or the Diffraction room, of this picture.
        item.forgetSteps()
        showComputed(item, opened)
        if moved, let image = item.session.image { item.diffraction.pictureMoved(to: image) }
        onPictureChanged?(item, moved)
        if made.gain != made.shownGain {
            made.shownGain = made.gain
            // A full range that was asked for fits every brightness.
            item.presentation.releaseRange()
        }
    }
}

extension OpenedImage {
    /// What the list needs to show an image the app made: its canvas and thumbnail, off the main actor. No bookmark: these pixels are the
    /// only copy, so the item never goes cold.
    @concurrent package nonisolated static func made(_ image: CalibratedImage, url: URL, metadata: AcquisitionMetadata) async -> OpenedImage {
        let canvas = CanvasPixels.make(image: image)
        return OpenedImage(image: image, canvas: canvas, metadata: metadata, url: url,
                           thumbnail: canvas.thumbnail(maxSide: Thumbnail.defaultMaxSide), bookmark: nil)
    }
}
