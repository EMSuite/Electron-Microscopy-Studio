//
//  AgentDoorColumns.swift
//  Role: what the agent door reads of the Atom Columns step and does with it, for both systems: `get_atom_columns` and `set_atom_columns` are these
//        functions with a window in front. A setting goes through the owner's own setters, as the section's controls do; a sentence is the one on
//        screen; a CSV is the one the export writes. Every check comes before any change, so a refused call changes nothing.
//

import Foundation
import ImagoColumns
import ImagoCore
import TEMBase
import TEMCore

package nonisolated enum ColumnDoor {
    /// Why a call was not done, with the HTTP status the door answers.
    package struct Refusal: Error, Equatable, Sendable {
        package let status: Int
        package let message: String
    }

    /// The parts of the step a table or a CSV can be asked of.
    package enum Table: String, CaseIterable, Sendable { case columns, distances, strain }
    package enum Order: String, CaseIterable, Sendable { case number, nearest, width }
    package static let longestPage = 10_000

    private static func number(_ value: Double?) -> Any { value.flatMap { $0.isFinite ? $0 : nil } ?? NSNull() }
    private static func orNull(_ value: Any?) -> Any { value ?? NSNull() }
    private static func words(_ value: (title: String, detail: String)?) -> Any {
        value.map { $0.detail.isEmpty ? $0.title : "\($0.title). \($0.detail)" } ?? NSNull()
    }

    private static func box(_ region: PixelCrop?) -> Any {
        region.map { ["x": $0.col, "y": $0.row, "width": $0.width, "height": $0.height] } ?? NSNull()
    }

    // MARK: Reading

    /// The columns are those of the settings and the changes by hand as they are now, and nothing is on its way that would change them.
    @MainActor private static func isCurrent(_ analysis: ColumnAnalysis) -> Bool {
        analysis.isCurrent && !analysis.isComputing && analysis.report?.edits == analysis.edits
    }

    /// The step as it stands. Lengths are in `unit`, those named `_px` and every box in pixels. What is still to come is null and `computing` true:
    /// nothing here is of settings left meanwhile but the columns found with them and their `line`; then `result` says `current` false. `notes` are the image's own.
    @MainActor package static func state(_ analysis: ColumnAnalysis, notes: [String]) -> [String: Any] {
        let s = analysis.settings
        let search = analysis.currentPreview?.search ?? (analysis.isCurrent ? analysis.report?.search : nil)
        let isWaiting = analysis.isMeasuring || analysis.report == nil && analysis.currentPreview == nil
        var answer: [String: Any] = [
            "polarity": s.polarity.rawValue,
            "separation_px": orNull(s.separation ?? search?.separation), "separation_from_image": s.separation == nil,
            "weakest": number(s.weakest ?? search?.relativeThreshold), "weakest_from_image": s.weakest == nil,
            "level_background": s.levelsBackground, "fit_radius": number(s.fitRadius),
            "show": analysis.show.rawValue, "distances": distanceNames[analysis.distanceKind] ?? "", "direction": analysis.direction + 1,
            "strain": analysis.component.rawValue, "reference": box(analysis.reference),
            "computing": analysis.isComputing || analysis.isPreparing || analysis.isMeasuring, "failure": orNull(analysis.failure), "change_failure": orNull(analysis.changeFailure),
            "view_failure": orNull(analysis.viewFailure), "selected": orNull(analysis.selected),
            "start_points": orNull(analysis.currentPreview?.points.count),
            "line": isWaiting ? NSNull() : words(analysis.words()),
            "result": NSNull(),
        ]
        guard let report = analysis.report else { return answer }
        let scale = report.scale
        func length(_ pixels: Double?) -> Any { number(pixels.map { $0 * scale.perPixel }) }
        func uncertainty(_ pixels: Double?) -> Any { length(pixels.map { max($0, ColumnFormat.leastUncertainty) }) }
        var result: [String: Any] = [
            "current": isCurrent(analysis), "sound": ColumnFormat.isSound(report), "warnings": ColumnFormat.warnings(report, notes: notes),
            "unit": scale.unit, "pixel_size": number(scale.perPixel), "columns": report.columns.count, "failed_fits": report.failedFits, "changes_by_hand": report.edits.count,
            "separation_px": report.search.separation,
            "position_uncertainty": uncertainty(report.scatter?.position), "headline": ColumnFormat.headline(report),
            "directions": report.directions.enumerated().map { index, d in
                ["number": index + 1, "step": length(d.length), "angle_degrees": number(ColumnFormat.angle(d))]
            },
            "distances": NSNull(), "strain": NSNull(),
        ]
        if let d = analysis.currentDistances {
            result["distances"] = [
                "kind": distanceNames[d.kind] ?? "", "direction": d.direction + 1, "count": d.links.count, "left_out": d.omitted,
                "mean": length(d.mean), "deviation": length(d.deviation), "one_uncertainty": uncertainty(report.uncertainty(of: d.kind, direction: d.direction)),
                "line": words(ColumnFormat.distances(d, in: report)),
            ] as [String: Any]
        }
        if let map = analysis.currentStrain {
            // As on screen and in the CSV: x to the right, y down, a rotation clockwise.
            var parts: [String: Any] = [
                "reference": box(map.reference), "reference_columns": map.referenceCount, "count": map.values.count, "direction": map.direction + 1,
            ]
            // Only in a reference that is unstrained is the spread a column's own uncertainty.
            let spread = map.reference == nil ? "spread_with_real_differences" : "one_uncertainty"
            for component in ColumnStrainMap.Component.allCases {
                parts[component.rawValue] = [
                    "unit": ColumnFormat.unit(component), spread: number(map.scatter(component).map { $0 * ColumnFormat.factor(component) }),
                    "line": words(ColumnFormat.strain(map, component)),
                ]
            }
            result["strain"] = parts
        }
        answer["result"] = result
        return answer
    }

    private static let distanceNames: [ColumnDistances.Kind: String] = [.rowToRow: "row_to_row", .columnToColumn: "column_to_column"]
    package static var distanceChoices: [String] { ColumnDistances.Kind.allCases.compactMap { distanceNames[$0] } }

    /// `get_atom_columns` with a table asked: a page of the columns, or the CSV of the columns, the distances or the strain.
    @MainActor package static func table(_ a: [String: String], of analysis: ColumnAnalysis, fileName: String) -> Result<[String: Any], Refusal> {
        guard let report = analysis.report else {
            return .failure(Refusal(status: 404, message: "No columns yet: Find Columns first (set_atom_columns with find true)."))
        }
        if let kind = a["csv"] {
            switch Table(rawValue: kind) {
            case .columns: return .success(["csv": ColumnFormat.csv(report, fileName: fileName), "current": isCurrent(analysis)])
            case .distances:
                guard let distances = analysis.currentDistances else { return .failure(missing(.distances, analysis)) }
                return .success(["csv": ColumnFormat.csv(distances, in: report, fileName: fileName), "current": isCurrent(analysis)])
            case .strain:
                guard let strain = analysis.currentStrain else { return .failure(missing(.strain, analysis)) }
                return .success(["csv": ColumnFormat.csv(strain, in: report, fileName: fileName), "current": isCurrent(analysis)])
            case nil: return .failure(Refusal(status: 400, message: "csv is columns, distances or strain."))
            }
        }
        let rows = switch a["sort"].flatMap(Order.init) ?? .number {
        case .number: analysis.rows
        case .nearest: ColumnRow.sorted(analysis.rows, by: \.nearestOrder, descending: false)
        case .width: ColumnRow.sorted(analysis.rows, by: \.majorOrder, descending: true)
        }
        let first = max(a["first"].flatMap(Int.init) ?? 1, 1), count = min(max(a["count"].flatMap(Int.init) ?? 100, 1), longestPage)
        let places = Dictionary(report.columns.map { ($0.id, $0.column) }) { first, _ in first }
        return .success([
            "unit": report.scale.unit, "pixel_size": number(report.scale.perPixel), "rows": rows.count, "first": first, "current": isCurrent(analysis),
            "columns": rows.dropFirst(first - 1).prefix(count).map { row in
                ["number": row.id, "x": number(row.x), "y": number(row.y), "x_px": number(places[row.id]?.x), "y_px": number(places[row.id]?.y),
                 "larger_width": number(row.major), "smaller_width": number(row.minor),
                 "nearest": number(row.nearest), "note": row.note] as [String: Any]
            },
        ])
    }

    /// Why there is no table of the distances or the strain asked for now.
    @MainActor private static func missing(_ what: ColumnAnalysis.Show, _ analysis: ColumnAnalysis) -> Refusal {
        let name = what.rawValue
        if analysis.show != what { return Refusal(status: 409, message: "Show the \(name) first: set_atom_columns with show \(name).") }
        return Refusal(status: 409, message: analysis.viewFailure ?? "That table is still being made. Ask again when get_atom_columns says computing false.")
    }

    // MARK: Acting

    /// `set_atom_columns`: the settings, Find Columns or Stop, what is shown, and one change by hand. Nil when it was done. A search answers later:
    /// `state` says computing until then.
    @MainActor package static func apply(_ a: [String: String], to analysis: ColumnAnalysis, width: Int, height: Int, undoIn manager: UndoManager? = nil) -> Refusal? {
        func on(_ key: String) -> Bool { a[key] == "true" }
        func whole(_ key: String) -> Int? { a[key].flatMap(Int.init) }
        // Every check first.
        if on("find"), on("stop") { return Refusal(status: 400, message: "find and stop do not go together.") }
        let pairs = [("separation_px", "separation_from_image"), ("weakest", "weakest_from_image"), ("reference", "whole_image")]
        for (value, automatic) in pairs where a[value] != nil && on(automatic) {
            return Refusal(status: 400, message: "\(value) and \(automatic) do not go together.")
        }
        if on("find") || a["add"] != nil, analysis.image() == nil { return Refusal(status: 409, message: "The image's pixels are not there yet.") }
        var region: PixelCrop?
        if let words = a["reference"] {
            guard let box = numbers(words, count: 4), let crop = crop(box) else {
                return Refusal(status: 400, message: "reference takes \"x y width height\" in image pixels.")
            }
            guard let clamped = ParticleRegion.clamped(crop, width: width, height: height) else {
                return Refusal(status: 400, message: "That reference is off the image or covers all of it; whole_image takes all of it.")
            }
            region = clamped
        }
        var place: (x: Double, y: Double)?
        if let words = a["add"] {
            guard let point = numbers(words, count: 2), point[0] >= -0.5, point[1] >= -0.5, point[0] <= Double(width) - 0.5, point[1] <= Double(height) - 0.5 else {
                return Refusal(status: 400, message: "add takes \"x y\" in image pixels, on the image.")
            }
            place = (point[0], point[1])
        }
        let needed = ["select", "delete", "add", "direction"].first { a[$0] != nil && !(($0 == "select") && whole("select") == 0) }
        if let needed, analysis.report == nil { return Refusal(status: 409, message: "No columns yet, so there is nothing for \(needed): Find Columns first.") }
        for key in ["select", "delete"] {
            if let id = whole(key), !(key == "select" && id == 0), analysis.report?.column(id) == nil {
                return Refusal(status: 404, message: "There is no column \(id).")
            }
        }
        if let direction = whole("direction"), let count = analysis.report?.directions.count, !(1...max(count, 1)).contains(direction) || count == 0 {
            return Refusal(status: 404, message: count == 0 ? "The columns repeat in no direction." : "The columns have directions 1 to \(count).")
        }

        if on("stop") { analysis.stop() }
        analysis.setSettings { s in
            if let v = a["polarity"].flatMap(ColumnSettings.Polarity.init) { s.polarity = v }
            if let v = whole("separation_px") { s.separation = v }
            if on("separation_from_image") { s.separation = nil }
            if let v = a["weakest"].flatMap(Double.init) { s.weakest = v }
            if on("weakest_from_image") { s.weakest = nil }
            if let v = a["level_background"] { s.levelsBackground = v == "true" }
            if let v = a["fit_radius"].flatMap(Double.init) { s.fitRadius = v }
        }
        if region != nil || on("whole_image") { analysis.setReference(region) }
        let kind = a["distances"].flatMap { name in distanceNames.first { $0.value == name }?.key }
        if kind != nil || a["direction"] != nil { analysis.setDistances(kind: kind, direction: whole("direction").map { $0 - 1 }) }
        if let component = a["strain"].flatMap(ColumnStrainMap.Component.init) { analysis.setStrain(component) }
        if let show = a["show"].flatMap(ColumnAnalysis.Show.init) { analysis.setShow(show) }
        if let id = whole("select") { analysis.select(id == 0 ? nil : id) }
        if let id = whole("delete") { analysis.delete(id, undoIn: manager) }
        if let place { analysis.add(x: place.x, y: place.y, undoIn: manager) }
        // Also beside a search, which keeps its start points to itself: where it fails, they are what a better distance is chosen by.
        if on("find") { analysis.find() }
        analysis.updatePreview()
        return nil
    }

    /// Exactly `count` finite numbers, parted by spaces or commas.
    private static func numbers(_ words: String, count: Int) -> [Double]? {
        let parts = words.split { $0 == "," || $0 == " " }, values = parts.compactMap { Double($0) }.filter(\.isFinite)
        return parts.count == count && values.count == count ? values : nil
    }

    private static func crop(_ v: [Double]) -> PixelCrop? {
        let whole = v.compactMap { Int(exactly: $0) }
        guard whole.count == 4, whole[2] > 0, whole[3] > 0 else { return nil }
        return PixelCrop(row: whole[1], col: whole[0], height: whole[3], width: whole[2])
    }
}
