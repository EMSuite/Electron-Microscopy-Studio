//
//  DriftExport.swift
//  Role: a drift-corrected sum in words: the measured drift as a CSV (one row a frame, for a plot of the stage's drift) and the steps of
//        the methods record that an exported sum or edited image carries (`ExportMethods` embeds it).
//

import FormatoCore
import Foundation
import ImagoAlignment
import ImagoCore
import ShellExport
import TEMBase

package nonisolated extension DriftSum {
    /// What the shifts are compared with, for the CSV's header.
    static let validation = "the highest correlation over the pixels both cover, near the peak of scikit-image 0.26.0 "
        + "phase_cross_correlation(normalization=None), on frames without the camera's bad pixels and spikes, smoothed; "
        + "the drift of planted and of real series found again (docs/parity.md)"

    /// The drift of every frame: frame from 1, the way the specimen went since the first frame (right and down are positive) in pixels and in
    /// the file's unit, the match with the other frames, how far the frame can go before it matches clearly less, why it is doubted or that it is loose, and whether it is in the sum.
    /// `sum`: of the sum made with this drift; nil when there is none, and then no frame is said to be in one.
    static func csv(_ measurement: Measurement, sum: SumSettings?, source: ExportSource) -> String {
        let axes = [source.x, source.y].map { $0.flatMap { $0.isCalibrated ? $0 : nil } }
        var lines = ["\(AppName.writer) drift of an image series", "software: \(source.software)", "file: \(source.fileName)",
                     "reference: \(measurement.settings.reference.words)",
                     "second pass against the mean of the other frames: \(measurement.settings.refines ? "yes" : "no")",
                     "smoothing: \(CSVText.number(measurement.settings.smoothing)) px",
                     "compared on: \(measurement.block == 1 ? "single pixels" : "means of \(measurement.block) × \(measurement.block) pixels")",
                     "validation: \(validation)"]
        if sum == nil { lines.append("sum: none was made with this drift, so in_sum is empty") }
        lines += source.notes.filter { !$0.hasPrefix("frame ") }.map { "reader note: \($0)" }
        let units = axes.map { $0?.unit ?? "" }
        var columns = ["frame", "drift_x_px", "drift_y_px"]
        if axes.contains(where: { $0 != nil }) {
            lines.append("unit of drift_x and drift_y: \(units[0].isEmpty ? "none" : units[0]), \(units[1].isEmpty ? "none" : units[1])")
            columns += ["drift_x", "drift_y"]
        }
        columns += ["match", "held_within_px", "doubt", "in_sum"]
        let loose = Set(measurement.loose.map(\.index))
        let rows = measurement.frames.map { frame -> String in
            let drift = [frame.drift.x, frame.drift.y]
            var cells = ["\(frame.index + 1)"] + drift.map(CSVText.number)
            if columns.contains("drift_x") { cells += zip(drift, axes).map { v, a in a.map { CSVText.number(v * $0.scale) } ?? "" } }
            cells += [frame.match.map(CSVText.number) ?? "", frame.spread.isFinite ? CSVText.number(frame.spread) : "not held", CSVText.quoted(frame.doubt?.words ?? (loose.contains(frame.index) ? DriftSum.looseWords : "")), sum.map { $0.leftOut.contains(frame.index) ? "no" : "yes" } ?? ""]
            return cells.joined(separator: ",")
        }
        return (lines.map { "# " + CSVText.headerValue($0) } + [columns.joined(separator: ",")] + rows).joined(separator: "\n") + "\n"
    }

    /// What a frame says that is held by broad contrast, or by an edge along one direction, only.
    static let looseWords = "held loosely: it matches nearly as well some pixels away"

    /// The measurement a sum was made with, and the sum, as two steps of a methods record.
    static func steps(_ result: Result) -> [MethodsRecord.Step] {
        let measurement = result.measurement, settings = measurement.settings
        let added = Set(result.framesAdded), leftOut = measurement.frames.map(\.index).filter { !added.contains($0) }
        let doubted = measurement.doubted.map(\.index).filter(added.contains), loose = measurement.loose.map(\.index).filter(added.contains)
        func names(_ name: String, _ frames: [Int]) -> [MethodsRecord.Quantity] {
            frames.isEmpty ? [] : [.init(name: name, value: .text(frames.map { "\($0 + 1)" }.joined(separator: ", ")))]
        }
        return [
            MethodsRecord.Step(
                name: "Drift measurement",
                method: "the camera's bad pixels and spikes replaced by their 3 × 3 median, the highest correlation of the smoothed frames over the pixels both cover, looked for from the last frame's place and from the peak of their cross-correlation, against \(settings.reference.words)"
                    + (settings.refines ? ", then against the mean of the other aligned frames" : ""),
                reference: MethodsRecord.Software(name: "scikit-image", version: "0.26.0"),
                settings: [.init(name: "smoothing", value: .number(settings.smoothing), units: "px"),
                           .init(name: "side of the averaged blocks", value: .number(Double(measurement.block)), units: "px"),
                           .init(name: "largest drift", value: .number(ExportMethods.significant(measurement.largestDrift, digits: 4)), units: "px")]),
            MethodsRecord.Step(
                name: result.settings.value == .sum ? "Sum" : "Mean",
                method: "the frames moved by "
                    + (result.settings.step == .wholePixels ? "whole pixels, no value interpolated" : "parts of a pixel, linear between pixels")
                    + (result.settings.area == .common ? ", over the area in all of them"
                       : ", over the first frame's area, a pixel some frames miss scaled to their full number"),
                settings: [.init(name: "frames", value: .number(Double(result.framesAdded.count)))]
                    + names("frames left out", leftOut) + names("doubted frames in it", doubted)
                    + names("frames held loosely", loose)),
        ]
    }
}

package nonisolated extension DriftSum.Reference {
    var words: String { self == .earlier ? "the mean of the frames before it" : "the frame before it" }
}

package nonisolated extension DriftSum.Doubt {
    /// Why, for the frame's row and the CSV.
    var words: String {
        switch self {
        case .noMatch: "matches the other frames no better than noise, or shows too little of what they show; its place is not measured"
        case .weakMatch: "matches the other frames far less than most frames do"
        case .jumpsOut: "jumps away for this frame alone"
        }
    }
}

package nonisolated extension ImageEdit {
    /// The edits as steps of a methods record, in their order.
    static func steps(_ edits: [ImageEdit]) -> [MethodsRecord.Step] { edits.map { MethodsRecord.Step(name: $0.title, method: $0.method, reference: $0.reference) } }

    private var method: String {
        switch self {
        case .crop, .turnLeft, .turnRight, .turnAround, .flipHorizontal, .flipVertical: "pixels moved, no value changed"
        case .rotate(let degrees, _) where degrees.remainder(dividingBy: 90) == 0: "pixels moved, no value changed"
        case .rotate: "linear between pixels, about the image's centre"
        case .bin(let factor, let method): "each \(factor) × \(factor) block \(method == .sum ? "added" : "averaged")"
        case .smooth: "Gaussian filter, the edge pixels repeated outside the image"
        }
    }

    private var reference: MethodsRecord.Software? {
        switch self {
        case .rotate(let degrees, _) where degrees.remainder(dividingBy: 90) == 0: nil
        case .rotate, .smooth: MethodsRecord.Software(name: "SciPy", version: "1.18.1")
        case .bin(_, .sum): MethodsRecord.Software(name: "HyperSpy", version: "2.5.0")
        default: nil
        }
    }
}
