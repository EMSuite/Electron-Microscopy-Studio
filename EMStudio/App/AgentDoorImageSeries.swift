//
//  AgentDoorImageSeries.swift
//  Role: the agent door's tools for an image series' drift-corrected sum and for image edits (#1382). `get_series` reads the Series and
//        Alignment sections, the run, the sum's line with its doubts, and the Drift tab's frames or CSV; `set_series` sets the sections and presses
//        Align and Sum, Stop and Show Sum; `edit_image` presses the Edit section's buttons. What an image the app made is made of is in
//        `get_image_room` (`madeImage`).
//
//        ONE SOURCE PER FACT: the line and the doubts are `ResultHeader`'s words (`SeriesWords`), a frame's row is `DriftRow`, the CSV is
//        `ExportSnapshot.driftCSV`, a refusal is the section's own (`ImageRoomTools.editRefusal`).
//

import Foundation
import ShellAgentDoor
import TEMCore
import TEMSession

extension MacTEMAgentDoor {
    static let imageSeriesTools: [AgentTool] = [
        AgentTool(name: "get_series", title: "Image series",
                  summary: "The drift-corrected sum of the image series shown, or the drift behind the sum shown: the settings (in set_series' "
                      + "names), whether it runs and how far, why Align and Sum is off, why the last run failed, the sum's line with what to doubt "
                      + "about it, and each frame's drift in pixels (right and down positive), its match (a correlation, at most 1), its note and "
                      + "whether it is in the sum. Read warnings before using a sum. csv true gives the text Export Drift CSV… writes.",
                  input: .window,
                  parameters: [
                      AgentParameter("first", .integer(1...1_000_000), summary: "The first frame, from 1. Default 1."),
                      AgentParameter("count", .integer(1...10_000), summary: "Frames to give. Default 100."),
                      AgentParameter("csv", .boolean, summary: "The whole CSV instead of the frames."),
                  ]) { call in
            guard let appState = call.window?.state as? AppState else { return notAWindowRefusal }
            guard let item = appState.openItems.selected, item.series != nil || item.made?.sum != nil else { return noSeries }
            if call.arguments["csv"] == "true" {
                guard let drift = item.shownDrift else {
                    return .refusal(status: 404, message: "No drift is measured yet: Align and Sum first (set_series with run true).")
                }
                return .json(["csv": ExportSnapshot.driftCSV(drift, of: item)])
            }
            let first = (call.arguments["first"].flatMap(Int.init) ?? 1) - 1, count = call.arguments["count"].flatMap(Int.init) ?? 100
            return .json(series(appState, item, frames: max(first, 0)..<max(first, 0) + max(count, 0)))
        },
        said(AgentTool(name: "set_series", title: "Image series settings",
                       summary: "The Series and Alignment sections of an image series, only those given: value (sum or mean), area (common: what every "
                           + "frame shows, or whole: the first frame's size), leave_out (frames from 1, \"3, 7\"; empty adds all), "
                           + "leave_out_doubted, reference (earlier: all frames before, or previous: the frame before), second_pass, smoothing (px, only for "
                           + "finding the drift), part_pixels. run true presses Align and Sum (answers at once; get_series says running), and "
                           + "the sum opens as an image in a tab of its own (list_windows); stop true stops it; show_sum true brings the sum forward.",
                       input: .window,
                       parameters: [
                           AgentParameter("value", .choice(DriftSum.SumSettings.Value.allCases.map(\.rawValue)), summary: "Add the counts, or average them."),
                           AgentParameter("area", .choice(DriftSum.SumSettings.Area.allCases.map(\.rawValue)), summary: "The area the sum shows."),
                           AgentParameter("leave_out", .text, summary: "The frames left out of the sum, from 1; an empty text or none leaves none out."),
                           AgentParameter("leave_out_doubted", .boolean, summary: "true leaves every doubted frame out as well."),
                           AgentParameter("reference", .choice(DriftSum.Reference.allCases.map(\.rawValue)), summary: "What a frame is compared with."),
                           AgentParameter("second_pass", .boolean, summary: "Compare every frame once more with the mean of the others."),
                           AgentParameter("smoothing", .number(0...DriftSum.largestSmoothing), summary: "Gaussian sigma for finding the drift, px."),
                           AgentParameter("part_pixels", .boolean, summary: "Shift by parts of a pixel: values between pixels are computed."),
                           AgentParameter("run", .boolean, summary: "Align and Sum, with these settings."),
                           AgentParameter("stop", .boolean, summary: "Stop the run."),
                           AgentParameter("show_sum", .boolean, summary: "Bring the sum of these settings forward."),
                       ], acts: true) { call in
            guard let appState = call.window?.state as? AppState else { return notAWindowRefusal }
            guard let item = appState.openItems.selected, let model = item.series else { return noSeries }
            let a = call.arguments
            if a["stop"] == "true" { model.stop() }
            if let refusal = applySeries(a, model: model) { return refusal }
            if a["run"] == "true" {
                if let blocker = appState.seriesBlocker(of: item) { return .refusal(status: 409, message: blocker) }
                Task { await appState.alignAndSum(item) }
            }
            if a["show_sum"] == "true" {
                guard model.isCurrent else { return .refusal(status: 409, message: "There is no sum of these settings yet: set_series with run true makes it.") }
                Task { await appState.showSum(of: item) }
            }
            return .json(series(appState, item, frames: 0..<100))
        }),
        said(AgentTool(name: "edit_image", title: "Image edit",
                       summary: "The Edit section's buttons on the image shown: edit is " + EditName.allCases.map(\.rawValue).joined(separator: ", ")
                           + ". A file is never changed: its first edit opens a copy in a tab of its own (list_windows), and later edits go to that window. "
                           + "Answers at once: get_image_room says editing until it is made, then lists the edits in made, or says edit_refusal.",
                       input: .window,
                       parameters: [
                           AgentParameter("edit", .choice(EditName.allCases.map(\.rawValue)), summary: "The edit, or undo, redo, revert.", required: true),
                           AgentParameter("x", .integer(0...1_000_000), summary: "crop: the first column kept, from 0."),
                           AgentParameter("y", .integer(0...1_000_000), summary: "crop: the first row kept, from 0."),
                           AgentParameter("width", .integer(1...1_000_000), summary: "crop: columns kept."),
                           AgentParameter("height", .integer(1...1_000_000), summary: "crop: rows kept."),
                           AgentParameter("degrees", .number(-360...360), summary: "turn: counter-clockwise; the empty corners are cut off."),
                           AgentParameter("factor", .integer(2...ImageEdit.largestBin), summary: "bin: pixels a side."),
                           AgentParameter("method", .choice(ImageEdit.BinMethod.allCases.map(\.rawValue)), summary: "bin: add or average. Default sum."),
                           AgentParameter("sigma", .number(0...ImageEdit.largestSigma), summary: "smooth: the Gaussian's sigma, px."),
                       ], acts: true) { call in
            guard let appState = call.window?.state as? AppState else { return notAWindowRefusal }
            guard let item = appState.openItems.selected, item.session.image != nil else {
                return .refusal(status: 404, message: "No image is shown; open one first.")
            }
            guard ImageSections.kind(of: item.url) == .measured else {
                return .refusal(status: 409, message: "This image is computed: change it in the Simulation room. Only a measured image is edited.")
            }
            guard let name = call.arguments["edit"].flatMap(EditName.init(rawValue:)) else {
                return .refusal(status: 400, message: "Name an edit: " + EditName.allCases.map(\.rawValue).joined(separator: ", ") + ".")
            }
            if let change = name.change {
                guard let edits = item.made?.edits, change == .redo ? edits.canRedo : edits.canUndo else {
                    return .refusal(status: 409, message: "There is no edit to \(change.rawValue) on this image.")
                }
                if let refusal = appState.refusal(of: change, on: item) { return .refusal(status: 409, message: refusal) }
                Task { await appState.changeEdits(of: item, change) }
            } else {
                guard let edit = name.edit(call.arguments) else { return .refusal(status: 400, message: name.needs) }
                if let refusal = appState.refusal(of: edit, on: item) { return .refusal(status: 409, message: refusal) }
                Task { await appState.apply(edit, to: item) }
            }
            return .json(["asked": name.rawValue, "opens_a_copy": item.made == nil])
        }),
    ]

    private static let noSeries = AgentToolOutput.refusal(
        status: 409, message: "The image shown is not a series, nor the sum of one. An image file of several frames is a series.")

    /// What `edit_image` can do.
    private enum EditName: String, CaseIterable {
        case crop, turnLeft = "turn_left", turnRight = "turn_right", flipHorizontal = "flip_horizontal", flipVertical = "flip_vertical", turn, bin, smooth
        case undo, redo, revert

        var change: EditChange? { EditChange(rawValue: rawValue) }

        /// The edit with its numbers; nil when one is missing.
        func edit(_ a: [String: String]) -> ImageEdit? {
            func whole(_ key: String) -> Int? { a[key].flatMap(Int.init) }
            switch self {
            case .crop:
                guard let x = whole("x"), let y = whole("y"), let width = whole("width"), let height = whole("height") else { return nil }
                return .crop(row: y, column: x, height: height, width: width)
            case .turnLeft: return .turnLeft
            case .turnRight: return .turnRight
            case .flipHorizontal: return .flipHorizontal
            case .flipVertical: return .flipVertical
            case .turn: return a["degrees"].flatMap(Double.init).map { .rotate(degrees: $0, corners: .cut) }
            case .bin: return whole("factor").map { .bin(factor: $0, method: a["method"].flatMap(ImageEdit.BinMethod.init(rawValue:)) ?? .sum) }
            case .smooth: return a["sigma"].flatMap(Double.init).map { .smooth(sigma: $0) }
            case .undo, .redo, .revert: return nil
            }
        }

        var needs: String {
            switch self {
            case .crop: "crop needs x, y, width and height in pixels."
            case .turn: "turn needs degrees."
            case .bin: "bin needs factor."
            case .smooth: "smooth needs sigma."
            default: "This edit needs no numbers."
            }
        }
    }

    private static let seriesSettings: Set<String> = ["value", "area", "leave_out", "leave_out_doubted", "reference", "second_pass", "smoothing",
                                                      "part_pixels"]

    /// The settings given, all or none.
    private static func applySeries(_ a: [String: String], model: DriftSumModel) -> AgentToolOutput? {
        // As on screen, where the sections are off while the frames are aligned.
        guard !model.isRunning || Set(a.keys).isDisjoint(with: seriesSettings) else {
            return .refusal(status: 409, message: "The frames are being aligned. Stop first (stop true), or wait until running is false.")
        }
        var sum = model.sumSettings, measure = model.measureSettings
        if let value = a["value"].flatMap(DriftSum.SumSettings.Value.init(rawValue:)) { sum.value = value }
        if let area = a["area"].flatMap(DriftSum.SumSettings.Area.init(rawValue:)) { sum.area = area }
        if let part = a["part_pixels"] { sum.step = part == "true" ? .partPixels : .wholePixels }
        if let text = a["leave_out"] {
            let words = text.lowercased() == "none" ? [] : text.split { $0 == "," || $0.isWhitespace }
            let frames = words.compactMap { Int($0) }
            guard frames.count == words.count, frames.allSatisfy({ (1...model.series.count).contains($0) }) else {
                return .refusal(status: 400, message: "leave_out takes frames from 1 to \(model.series.count), for example \"3, 7\".")
            }
            sum.leftOut = Set(frames.map { $0 - 1 })
        }
        if a["leave_out_doubted"] == "true" { sum.leftOut.formUnion(model.doubted.map(\.index)) }
        if let reference = a["reference"].flatMap(DriftSum.Reference.init(rawValue:)) { measure.reference = reference }
        if let second = a["second_pass"] { measure.refines = second == "true" }
        if let smoothing = a["smoothing"].flatMap(Double.init) { measure.smoothing = smoothing }
        guard model.changeSum({ $0 = sum }) else { return .refusal(status: 409, message: SeriesWords.twoStay) }
        guard model.changeMeasure({ $0 = measure }) else {
            return .refusal(status: 400, message: DriftSum.Refusal.smoothing.errorDescription ?? "The smoothing is out of its range.")
        }
        return nil
    }

    // MARK: Answers

    private static func series(_ appState: AppState, _ item: OpenItem, frames: Range<Int>) -> [String: Any] {
        let model = item.series, result = item.made?.sum ?? model?.result
        let sum = item.made?.sum?.settings ?? model?.sumSettings ?? .init()
        let measure = item.made?.sum?.measurement.settings ?? model?.measureSettings ?? .init()
        let drift = item.shownDrift, point = UnitDisplay.point
        var answer: [String: Any] = [
            "file_name": item.url.lastPathComponent, "is_the_sum": model == nil,
            "frame_count": model?.series.count ?? drift?.measurement.frames.count ?? 0,
            "value": sum.value.rawValue, "area": sum.area.rawValue, "part_pixels": sum.step == .partPixels,
            "left_out": sum.leftOut.sorted().map { $0 + 1 },
            "reference": measure.reference.rawValue, "second_pass": measure.refines, "smoothing": AgentJSON.number(measure.smoothing),
            "running": model?.isRunning ?? false,
            "stage": AgentJSON.orNull(model.flatMap { model in model.stage.map { SeriesWords.running($0, again: model.isMeasuringAgain) } }),
            "progress": AgentJSON.number(model?.isRunning == true ? model?.progress : nil),
            "current": model?.isCurrent ?? true,
            "run_blocked": AgentJSON.orNull(model == nil ? nil : appState.seriesBlocker(of: item)),
            "failure": AgentJSON.orNull(model?.failure),
            "doubted": (drift?.measurement.doubted ?? []).map { $0.index + 1 },
        ]
        if let result {
            answer["sum"] = [
                "line": SeriesWords.line(result, x: drift?.x, y: drift?.y, locale: point),
                "warnings": SeriesWords.warnings(result, locale: point), "limit": SeriesWords.jumpNote,
                "frames_added": result.framesAdded.count, "width": result.image.width, "height": result.image.height,
            ] as [String: Any]
        } else {
            answer["sum"] = NSNull()
        }
        answer["frames"] = (drift.map { DriftRow.rows($0, locale: point) } ?? []).dropFirst(frames.lowerBound).prefix(frames.count).map { row in
            ["frame": row.id + 1, "right": AgentJSON.number(row.right), "down": AgentJSON.number(row.down), "drift": row.distance,
             "match": AgentJSON.number(row.match), "note": row.note, "in_the_sum": row.isAdded] as [String: Any]
        }
        return answer
    }

    /// What an image the app made is made of; nil for a file's image.
    static func madeImage(_ item: OpenItem) -> [String: Any]? {
        item.made.map { made in
            ["kind": made.kind.rawValue, "from": made.sourceURL.lastPathComponent, "edits": made.edits.edits.map(\.title),
             "can_undo": made.edits.canUndo, "can_redo": made.edits.canRedo]
        }
    }
}
