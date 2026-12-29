//
//  SeriesWords.swift
//  Role: a series' sum in words, on the Mac and the iPad: the line above the picture, what to know before the sum is used, each frame's
//        row, and why a button is off. Pure functions, so a test pins them.
//

import Foundation
import ImagoCore
import TEMCore

package nonisolated enum SeriesWords {
    /// What the section says before a run.
    package static let intro = "Finds how far the specimen drifted from frame to frame, moves the frames back onto each other and adds them. "
        + "The file stays as it is; the sum opens as an image of its own."
    package static let settingsChanged = "The settings changed since this sum was made. Align and sum again."
    package static let oldScale = "The scale of the series changed since its sum was opened. Show Sum opens the sum with the new scale."
    /// The limit no number shows.
    package static let jumpNote = "A jump of about half the picture between two frames can be placed wrong without a warning. "
        + "On a picture of about 128 px or less, a quarter is enough."

    package static let twoStay = "At least two frames stay in the sum."
    /// Beside the edits of an image the app made.
    package static let notSaved = "This image is not saved with the file. Export it to keep it."

    /// Why Align and Sum is off; nil when it can run.
    package static func blocker(frames: Int, width: Int, height: Int, isRunning: Bool, isCurrent: Bool) -> String? {
        if isRunning { return "The frames are being aligned." }
        if frames < 2 { return DriftSum.Refusal.tooFewFrames.errorDescription }
        if min(width, height) < DriftSum.smallestSide { return DriftSum.Refusal.tooSmall.errorDescription }
        return isCurrent ? "The sum is of these settings. Show Sum opens it; change a setting to sum again." : nil
    }

    /// "Measuring the drift", "Adding the frames".
    package static func running(_ stage: DriftSumModel.Stage, again: Bool) -> String {
        switch stage {
        case .measuring: again ? "Measuring again without the frames that match nothing" : "Measuring the drift"
        case .summing: "Adding the frames"
        }
    }

    /// "Sum of 18 of 20 frames · drift up to 12.3 px (2.46 nm)".
    package static func line(_ result: DriftSum.Result, x: AxisCalibration?, y: AxisCalibration?, locale: Locale = UnitDisplay.reader) -> String {
        let all = result.measurement.frames.count, added = result.framesAdded.count
        let frames = added == all ? "\(all) frames" : "\(added) of \(all) frames"
        return "\(result.settings.value == .sum ? "Sum" : "Mean") of \(frames) · drift up to "
            + length(largestDrift(result), x: x, y: y, locale: locale)
    }

    /// The farthest one added frame lies from the first one added, in pixels; frames with no place of their own do not count.
    package static func largestDrift(_ result: DriftSum.Result) -> (x: Double, y: Double) {
        let added = Set(result.framesAdded), frames = result.measurement.frames.filter { added.contains($0.index) && $0.doubt != .noMatch }
        guard let first = frames.first?.drift else { return (0, 0) }
        var farthest = (x: 0.0, y: 0.0), distance = 0.0
        for frame in frames {
            let x = frame.drift.x - first.x, y = frame.drift.y - first.y, d = x * x + y * y
            if d > distance { (farthest, distance) = ((x, y), d) }
        }
        return farthest
    }

    /// "12.3 px (2.46 nm)"; pixels alone without a scale of one unit.
    package static func length(_ v: (x: Double, y: Double), x: AxisCalibration?, y: AxisCalibration?, locale: Locale = UnitDisplay.reader) -> String {
        let pixels = UnitDisplay.fixed((v.x * v.x + v.y * v.y).squareRoot(), places: 1, locale: locale) + " px"
        guard let x, let y, x.isCalibrated, y.isCalibrated, x.unit == y.unit, UnitDisplay.reciprocalAngstromsPerPixel(x) == nil else { return pixels }
        let real = ((v.x * x.scale) * (v.x * x.scale) + (v.y * y.scale) * (v.y * y.scale)).squareRoot()
        let shown = UnitDisplay.pixelSize(real, unit: x.unit, locale: locale)
        return "\(pixels) (\(shown.number) \(shown.unit))"
    }

    /// Whether a frame whose place is doubted is in the sum.
    package static func holdsDoubted(_ result: DriftSum.Result) -> Bool {
        let added = Set(result.framesAdded)
        return result.measurement.doubted.contains { added.contains($0.index) }
    }

    /// What to know before the sum is used: the frames left out, the doubted ones that are in it, and frames that are held loosely.
    package static func warnings(_ result: DriftSum.Result, locale: Locale = UnitDisplay.reader) -> [String] {
        let added = Set(result.framesAdded), frames = result.measurement.frames
        var out: [String] = []
        let leftOut = frames.map(\.index).filter { !added.contains($0) }
        if !leftOut.isEmpty { out.append("\(names(leftOut)) \(leftOut.count == 1 ? "is" : "are") left out.") }
        let doubted = result.measurement.doubted.filter { added.contains($0.index) }
        for doubt in [DriftSum.Doubt.noMatch, .weakMatch, .jumpsOut] {
            let some = doubted.filter { $0.doubt == doubt }.map(\.index)
            if !some.isEmpty { out.append("\(names(some)) \(some.count == 1 ? "is" : "are") in the sum but doubted: \(some.count == 1 ? "it" : "each") \(doubt.words).") }
        }
        let loose = result.measurement.loose.filter { added.contains($0.index) }
        if !loose.isEmpty {
            let who = loose.count == added.count ? "The frames are" : loose.count == 1 ? "\(names(loose.map(\.index))) is" : "\(names(loose.map(\.index))) are"
            let farthest = loose.map(\.spread).max() ?? 0
            let how = farthest.isFinite ? "to about \(UnitDisplay.fixed(farthest, places: 0, locale: locale)) px" : "in one direction not at all"
            out.append("\(who) held only loosely, \(how): broad contrast, one straight edge, or a beam edge that stands still can hold them in "
                + "the wrong place. Check that details in the sum are as sharp as in one frame.")
        }
        return out
    }

    /// "Frame 3", "Frames 3 and 7", "Frames 1, 2, 3, 4, 5, 6 and 9 more"; the indices are from 0.
    package static func names(_ frames: [Int]) -> String {
        let numbers = frames.map { "\($0 + 1)" }
        guard numbers.count > 1 else { return "Frame \(numbers.first ?? "")" }
        let most = 6
        if numbers.count > most + 1 { return "Frames \(numbers.prefix(most).joined(separator: ", ")) and \(numbers.count - most) more" }
        return "Frames \(numbers.dropLast().joined(separator: ", ")) and \(numbers.last ?? "")"
    }

    /// What a frame's row says about its place; empty when nothing speaks against it.
    package static func note(_ frame: DriftSum.Frame, isLoose: Bool) -> String {
        if let doubt = frame.doubt { return "Doubted: \(doubt.words)" }
        return isLoose ? "Held loosely" : ""
    }
}

package nonisolated extension DriftSum.Reference {
    var title: String { self == .earlier ? "All frames before" : "The frame before" }
}
