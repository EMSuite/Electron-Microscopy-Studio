//
//  PadImageModel.swift
//  Role: the iPad Image workspace's state and geometry: one image opened from Files with the Mac app's readers (`ImageFile`), its
//        contrast window, zoom and place, one measured line in the file's calibration, and a pixel size set by hand (Set Scale). The
//        numbers are the shared code's (`LengthReading`, ImagoKit); this file is replaced by the shared model when TEMSession builds for
//        iPadOS.
//  SPDX-License-Identifier: GPL-3.0-only
//

import CoreGraphics
import Foundation
import ImagoCore
import Observation
import TEMBase
import TEMImages

/// A measured line, in image pixels as the Mac app counts them: x right, y down, a pixel's centre at whole numbers.
nonisolated struct PadMeasure: Equatable, Sendable {
    var start: PixelPoint
    var end: PixelPoint

    var lengthInPixels: Double { ImageMeasurement.distance(start, end, x: nil, y: nil).pixels }
}

/// A pixel size set by hand (#1323): a line of `pixels` spans `length` in `unit`, the same on both axes, as the Mac's Set Scale
/// (`HandScale` in TEMCore, which does not build for iPadOS yet).
nonisolated struct PadScale: Equatable, Sendable {
    static let units = ["pm", "nm", "µm", "mm"]

    let pixels: Double
    let length: Double
    let unit: String

    /// Nil unless both numbers are finite and above zero and the unit is one of `units`.
    init?(pixels: Double, length: Double, unit: String) {
        guard pixels.isFinite, length.isFinite, pixels > 0, length > 0, Self.units.contains(unit), (length / pixels).isFinite,
              length / pixels > 0 else { return nil }
        self.pixels = pixels
        self.length = length
        self.unit = unit
    }

    /// `unit` per pixel.
    var perPixel: Double { length / pixels }

    var axis: AxisCalibration { AxisCalibration(scale: perPixel, unit: unit) }

    /// "0.164 µm/px".
    var pixelSizeWords: String { Self.words(axis) }

    static func words(_ axis: AxisCalibration) -> String {
        // A diffraction pattern's in the one unit both apps show for it.
        if let q = UnitDisplay.reciprocalAngstromsPerPixel(axis) { return "\(UnitDisplay.number(q, digits: 4)) Å⁻¹/px" }
        let shown = ScaleBarMath.shown(axis, reference: axis.scale)
        let size = UnitDisplay.pixelSize(shown.scale, unit: shown.unit)
        return "\(size.number) \(size.unit)/px"
    }

    /// The typed length, or nil while the text is not a number: a comma is read in the reader's locale, a point as written.
    static func typedLength(_ text: String, locale: Locale = .autoupdatingCurrent) -> Double? {
        let typed = text.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty else { return nil }
        if typed.contains(","), let value = try? FloatingPointFormatStyle<Double>.number.locale(locale).parseStrategy.parse(typed) {
            return value
        }
        return Double(typed)
    }
}

/// Where the picture lies in its pane: fitted at zoom 1, larger above it, moved by `pan` (points).
nonisolated struct PadImageGeometry: Equatable, Sendable {
    let image: CGSize
    let box: CGSize
    let zoom: CGFloat
    let pan: CGSize

    /// Points per image pixel.
    var scale: CGFloat {
        guard image.width > 0, image.height > 0, box.width > 0, box.height > 0 else { return 1 }
        return min(box.width / image.width, box.height / image.height) * zoom
    }

    /// The picture's rectangle in the pane. The picture never leaves the pane: along an axis where it fits it stays centred, and
    /// where it is larger it moves only until its edge meets the pane's (a drag at Fit used to push an edge out of view).
    var frame: CGRect {
        let width = image.width * scale, height = image.height * scale
        let reachX = max(0, (width - box.width) / 2), reachY = max(0, (height - box.height) / 2)
        let x = min(max(pan.width, -reachX), reachX), y = min(max(pan.height, -reachY), reachY)
        return CGRect(x: (box.width - width) / 2 + x, y: (box.height - height) / 2 + y, width: width, height: height)
    }

    /// Where an image position is drawn: a pixel's centre, at whole numbers, half a pixel in from its corner.
    func point(ofPixel pixel: PixelPoint) -> CGPoint {
        CGPoint(x: frame.minX + (pixel.x + 0.5) * scale, y: frame.minY + (pixel.y + 0.5) * scale)
    }

    /// The image position under a point of the pane, held inside the picture (-0.5 to its width - 0.5, as on the Mac).
    func pixel(at point: CGPoint) -> PixelPoint {
        PixelPoint(x: min(max((point.x - frame.minX) / scale, 0), image.width) - 0.5,
                   y: min(max((point.y - frame.minY) / scale, 0), image.height) - 0.5)
    }

    /// The pan that keeps what lies under `point` there at `newZoom`: a pinch opens around the fingers.
    func pan(keeping point: CGPoint, atZoom newZoom: CGFloat) -> CGSize {
        let grown = newZoom / zoom, now = frame
        return CGSize(width: point.x - (point.x - now.minX) * grown - (box.width - now.width * grown) / 2,
                      height: point.y - (point.y - now.minY) * grown - (box.height - now.height * grown) / 2)
    }
}

@Observable
final class PadImageModel {
    static let zoomRange: ClosedRange<CGFloat> = 1...64

    private(set) var image: CalibratedImage?
    /// The image drawn over the contrast window.
    private(set) var picture: CGImage?
    private(set) var name = ""
    /// The databar cut off the picture, nil when it has none, and whether it is shown (and measured) again.
    private(set) var databar: ImageDatabar?
    private(set) var showsDatabar = false
    private(set) var isOpening = false
    /// The finite range of the pixels: what the contrast sliders run over and Full Range shows.
    private(set) var range: ClosedRange<Float>?
    private(set) var window: ClosedRange<Float>?
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var drawing: Task<Void, Never>?
    /// The picture asked for since the running draw began: it is drawn next, so a slider's drag never has two in memory.
    @ObservationIgnored private var isStale = false
    /// Counts the pictures shown: a draw of the one before is thrown away.
    @ObservationIgnored private var shown = 0
    var failure: String?
    /// 1 is the whole picture fitted in the pane.
    private(set) var zoom: CGFloat = 1
    var pan: CGSize = .zero
    var measure: PadMeasure?
    /// The pixel size set by hand; nil while the file's own calibration is in force.
    private(set) var scale: PadScale?

    /// What Undo goes back to, one entry per finished step (a drag, Clear, Set Scale, the databar).
    private struct Step: Equatable {
        var measure: PadMeasure?
        var scale: PadScale?
        var showsDatabar = false
    }
    private var history: [Step] = []
    /// What Redo goes forward to: the steps Undo took back, emptied by the next new step.
    private var undone: [Step] = []
    private var recorded = Step()

    var canUndo: Bool { !history.isEmpty }
    var canRedo: Bool { !undone.isEmpty }

    /// A step ended (a drag was let go, Clear, a scale was set or taken back): Undo returns to the state before it.
    func record() {
        let now = Step(measure: measure, scale: scale, showsDatabar: showsDatabar)
        guard now != recorded else { return }
        history.append(recorded)
        undone = []
        recorded = now
    }

    func undo() {
        guard let last = history.popLast() else { return }
        undone.append(recorded)
        take(last)
    }

    func redo() {
        guard let next = undone.popLast() else { return }
        history.append(recorded)
        take(next)
    }

    private func take(_ step: Step) {
        recorded = step
        putDatabar(step.showsDatabar)
        measure = step.measure
        scale = step.scale
    }

    /// Back to the last finished step: what a drag drew goes when a second finger makes it a pinch.
    func dropUnfinished() { measure = recorded.measure }

    /// Shows the databar and measures it as part of the picture, or leaves it out again. The line moves with its pixels (a databar at the
    /// top moves the picture down) and goes when it lies on a databar left out; a scale set from it stays.
    func setShowsDatabar(_ on: Bool) {
        guard let databar, let image, on != showsDatabar else { return }
        if let line = measure {
            if !on, databar.holds(y: line.start.y, height: image.height) || databar.holds(y: line.end.y, height: image.height) {
                measure = nil
            } else if databar.edge == .top {
                let rows = Double(on ? databar.rows : -databar.rows)
                measure = PadMeasure(start: PixelPoint(x: line.start.x, y: line.start.y + rows), end: PixelPoint(x: line.end.x, y: line.end.y + rows))
            }
        }
        putDatabar(on)
        record()
    }

    private func putDatabar(_ on: Bool) {
        guard let databar, let image, on != showsDatabar else { return }
        self.image = on ? databar.whole(with: image) : databar.scan(of: image)
        showsDatabar = on
        shown += 1
        redraw()
    }

    func clearMeasure() {
        measure = nil
        record()
    }

    /// Set Scale: the measured line spans `length` in `unit`. False, changing nothing, without a line or for a length that is not one.
    @discardableResult
    func setScale(length: Double, unit: String) -> Bool {
        guard let measure, let new = PadScale(pixels: measure.lengthInPixels, length: length, unit: unit) else { return false }
        scale = new
        record()
        return true
    }

    /// Use the File's Calibration: the hand scale goes, and lengths read in the file's units again (pixels when it states none).
    func useFileCalibration() {
        scale = nil
        record()
    }

    /// Opens the image at `url` (a file picked in Files, read inside its security scope, off the main actor). The image on screen stays
    /// until the new one is read, and stays when it cannot be.
    func open(_ url: URL) {
        opening?.cancel()
        isOpening = true
        failure = nil
        opening = Task {
            do {
                let read = try await Self.read(url)
                guard !Task.isCancelled else { return }
                shown += 1
                image = read.image
                databar = read.databar
                showsDatabar = false
                picture = read.picture
                range = read.range
                window = read.window
                name = url.lastPathComponent
                measure = nil
                scale = nil
                history = []
                undone = []
                recorded = Step()
                fit()
            } catch {
                guard !Task.isCancelled else { return }
                failure = ImageFile.words(error, file: url.lastPathComponent)
            }
            isOpening = false
        }
    }

    private nonisolated struct Read: Sendable {
        let image: CalibratedImage
        let databar: ImageDatabar?
        let range: ClosedRange<Float>?
        let window: ClosedRange<Float>?
        let picture: CGImage?
    }

    @concurrent private nonisolated static func read(_ url: URL) async throws -> Read {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let (image, databar) = try ImageFile.open(path: url.path(percentEncoded: false))
        let window = GreyPicture.openingWindow(of: image)
        return Read(image: image, databar: databar, range: GreyPicture.range(of: image), window: window,
                    picture: GreyPicture.make(image, window: window))
    }

    /// Draws the image over `new`; the last window asked for wins. Display only: no length or pixel value reads it.
    func setWindow(_ new: ClosedRange<Float>?) {
        guard image != nil, let new, new != window else { return }
        window = new
        redraw()
    }

    /// One draw at a time, then the latest picture asked for.
    private func redraw() {
        isStale = true
        guard drawing == nil else { return }
        drawing = Task {
            while isStale, let image {
                isStale = false
                let number = shown
                let drawn = await Self.draw(image, window: window)
                if number == shown { picture = drawn }
            }
            drawing = nil
        }
    }

    @concurrent private nonisolated static func draw(_ image: CalibratedImage, window: ClosedRange<Float>?) async -> CGImage? {
        GreyPicture.make(image, window: window)
    }

    /// Auto: half a percent of the pixels left out at each end, so that one hot pixel does not darken the rest.
    func setAutoWindow() {
        guard let image else { return }
        setWindow(GreyPicture.autoWindow(of: image) ?? range)
    }

    func fit() {
        zoom = 1
        pan = .zero
    }

    func setZoom(_ value: CGFloat) {
        zoom = min(max(value, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        if zoom == 1 { pan = .zero }
    }

    var zoomWords: String {
        zoom == 1 ? "Fit" : "\(Self.number(Double(zoom), digits: 1))×"
    }

    /// The axes lengths are read in: the scale set by hand, else the file's own.
    var axes: (x: AxisCalibration?, y: AxisCalibration?) {
        scale.map { ($0.axis, $0.axis) } ?? (image?.x, image?.y)
    }

    /// "Length 12.43 nm · 50.02 px" as the Mac's Image room writes a distance; empty with no line.
    var lengthWords: String {
        guard let measure else { return "" }
        let axes = axes
        return "Length " + LengthReading.words(from: measure.start, to: measure.end, x: axes.x, y: axes.y)
    }

    /// "from x 10, y 20 to x 300, y 40": the line's ends, for VoiceOver and to repeat a measurement elsewhere.
    var lineWords: String {
        guard let measure else { return "" }
        func at(_ p: PixelPoint) -> String { "x \(UnitDisplay.fixed(p.x, places: 2)), y \(UnitDisplay.fixed(p.y, places: 2))" }
        return "from \(at(measure.start)) to \(at(measure.end))"
    }

    /// "0.164 µm/px", with "by hand" when it was typed, or "Not calibrated".
    var calibrationWords: String {
        guard let axis = axes.x, axis.isCalibrated else { return "Not calibrated" }
        if scale != nil { return PadScale.words(axis) + " by hand" }
        return PadScale.words(axis) + (image?.notes.contains(TIAImageReader.unitsAssumedNote) == true ? " assumed" : "")
    }

    /// What has to be said about the picture beside its numbers: the reader's own notes, as the Mac shows them, and rows left out of it.
    var notes: [String] {
        guard let image else { return [] }
        let left = databar.map { showsDatabar ? "databar shown and measured" : "databar left out (\($0.rows) rows)" }
        return image.notes + [left].compactMap(\.self)
    }

    /// "2560 × 1920 px · Not calibrated": the picture's size and its calibration, always shown. The zoom stands beside its buttons.
    var pictureWords: String {
        guard let image else { return "" }
        return "\(image.width) × \(image.height) px · \(calibrationWords)"
    }

    /// What VoiceOver reads for the picture: the length when there is one, then the picture's line and the zoom.
    var readout: String {
        [lengthWords, lineWords, pictureWords, zoomWords].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// The scale bar at `pointsPerPixel` screen points an image pixel: its length in points and its words. Nil without a calibration, and on
    /// a picture an acquisition program exported, which may have a bar of its own in its pixels (the Mac's rule), until a scale is typed.
    func scaleBar(pointsPerPixel: CGFloat) -> (points: CGFloat, words: String)? {
        guard let image, let x = axes.x, x.isCalibrated, pointsPerPixel > 0 else { return nil }
        if scale == nil, image.notes.contains(TIFFImageReader.Note.render) { return nil }
        let sampling = ScaleBarMath.sampling(x: x, y: axes.y, width: image.width, height: image.height, unitLabel: UnitDisplay.label)
        let perPoint = sampling.perPixel / Double(pointsPerPixel)
        let length = ScaleBarMath.nice125(perPoint * 130)
        let shown = ScaleBarMath.ladder(length, unit: sampling.unit)
        return (length / perPoint, "\(ScaleBarMath.format(shown.value)) \(shown.unit)")
    }

    static func number(_ value: Double, digits: Int) -> String {
        UnitDisplay.fixed(value, places: digits)
    }
}
