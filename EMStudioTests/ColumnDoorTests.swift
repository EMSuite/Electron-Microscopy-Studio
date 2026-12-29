//
//  ColumnDoorTests.swift
//  What agents read of the Atom Columns step and do with it: the owner's own numbers and sentences, and refused calls that change nothing.
//

import Foundation
import ImagoColumns
import ImagoCore
import TEMBase
import TEMCore
import TEMSession
import XCTest

nonisolated final class ColumnDoorTests: XCTestCase {
    @MainActor private func model() -> ColumnAnalysis {
        let model = ColumnAnalysis(), image = PlantedColumns.image()
        model.image = { image }
        return model
    }

    @MainActor private func call(_ model: ColumnAnalysis, _ a: [String: String]) async -> ColumnDoor.Refusal? {
        let refusal = ColumnDoor.apply(a, to: model, width: 256, height: 224)
        await model.settled()
        return refusal
    }

    /// The answer as an agent gets it: through JSON, which traps on a value it cannot write.
    private func sent(_ answer: [String: Any]) throws -> [String: Any] {
        XCTAssertTrue(JSONSerialization.isValidJSONObject(answer))
        let data = try JSONSerialization.data(withJSONObject: answer)
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @MainActor func testBeforeASearchTheStepSaysWhatItWouldStartFrom() async throws {
        let model = model()
        let untouched = try sent(ColumnDoor.state(model, notes: []))
        XCTAssertTrue(untouched["result"] is NSNull)
        XCTAssertTrue(untouched["separation_px"] is NSNull, "the image was not read yet")
        let refusal = await call(model, ["polarity": "bright"])
        XCTAssertNil(refusal)
        let read = try sent(ColumnDoor.state(model, notes: []))
        XCTAssertEqual(read["separation_px"] as? Int, model.separation)
        XCTAssertEqual(read["separation_from_image"] as? Bool, true)
        XCTAssertEqual(read["start_points"] as? Int, model.preview?.points.count)
        XCTAssertEqual((ColumnDoor.table([:], of: model, fileName: "a.tif")).refusal?.status, 404)
    }

    @MainActor func testASearchThroughTheDoorGivesTheStepsOwnNumbers() async throws {
        let model = model()
        XCTAssertNil(ColumnDoor.apply(["find": "true", "fit_radius": "0.35"], to: model, width: 256, height: 224))
        XCTAssertEqual(try sent(ColumnDoor.state(model, notes: []))["computing"] as? Bool, true, "it answers at once")
        await model.settled()
        let report = try XCTUnwrap(model.report)
        XCTAssertEqual(report.settings.fitRadius, 0.35)
        let result = try XCTUnwrap(try sent(ColumnDoor.state(model, notes: []))["result"] as? [String: Any])
        XCTAssertEqual(result["columns"] as? Int, report.columns.count)
        XCTAssertEqual(result["sound"] as? Bool, true)
        XCTAssertEqual(result["headline"] as? String, ColumnFormat.headline(report))
        let directions = try XCTUnwrap(result["directions"] as? [[String: Any]])
        XCTAssertEqual(directions.count, report.directions.count)
        XCTAssertEqual(try XCTUnwrap(directions.first?["step"] as? Double), report.directions[0].length * report.scale.perPixel, accuracy: 1e-12)

        let page = try sent(ColumnDoor.table(["first": "3", "count": "2"], of: model, fileName: "a.tif").get())
        XCTAssertEqual(page["rows"] as? Int, report.columns.count)
        XCTAssertEqual((page["columns"] as? [[String: Any]])?.compactMap { $0["number"] as? Int }, report.columns[2...3].map(\.id))
        let third = try XCTUnwrap((page["columns"] as? [[String: Any]])?.first), size = try XCTUnwrap(page["pixel_size"] as? Double)
        XCTAssertEqual(try XCTUnwrap(third["x_px"] as? Double), report.columns[2].column.x, accuracy: 1e-9, "what add takes")
        XCTAssertEqual(try XCTUnwrap(third["x"] as? Double), report.columns[2].column.x * size, accuracy: 1e-9)
        let csv = try ColumnDoor.table(["csv": "columns"], of: model, fileName: "a.tif").get()
        XCTAssertEqual(csv["csv"] as? String, ColumnFormat.csv(report, fileName: "a.tif"))
        let past = try ColumnDoor.table(["first": "10000000"], of: model, fileName: "a.tif").get()
        XCTAssertEqual((past["columns"] as? [[String: Any]])?.count, 0)
    }

    @MainActor func testDistancesAndStrainAreShownAndRead() async throws {
        let model = model()
        _ = await call(model, ["find": "true"])
        XCTAssertEqual(ColumnDoor.table(["csv": "strain"], of: model, fileName: "a.tif").refusal?.status, 409)
        var refusal = await call(model, ["show": "distances", "distances": "column_to_column", "direction": "2"])
        XCTAssertNil(refusal)
        let distances = try XCTUnwrap(model.distances)
        XCTAssertEqual(distances.kind, .columnToColumn)
        XCTAssertEqual(distances.direction, 1)
        let report = try XCTUnwrap(model.report)
        var result = try XCTUnwrap(try sent(ColumnDoor.state(model, notes: []))["result"] as? [String: Any])
        let told = try XCTUnwrap(result["distances"] as? [String: Any])
        XCTAssertEqual(told["kind"] as? String, "column_to_column")
        XCTAssertEqual(told["direction"] as? Int, 2)
        XCTAssertEqual(try XCTUnwrap(told["mean"] as? Double), distances.mean * report.scale.perPixel, accuracy: 1e-12)

        refusal = await call(model, ["show": "strain", "strain": "exx", "reference": "10 20 100 90"])
        XCTAssertNil(refusal)
        let strain = try XCTUnwrap(model.strain)
        XCTAssertEqual(strain.reference, PixelCrop(row: 20, col: 10, height: 90, width: 100))
        result = try XCTUnwrap(try sent(ColumnDoor.state(model, notes: []))["result"] as? [String: Any])
        let map = try XCTUnwrap(result["strain"] as? [String: Any])
        XCTAssertEqual(map["reference"] as? [String: Int], ["x": 10, "y": 20, "width": 100, "height": 90])
        XCTAssertEqual((map["rotation"] as? [String: Any])?["unit"] as? String, "°")
        let csv = try ColumnDoor.table(["csv": "strain"], of: model, fileName: "a.tif").get()
        XCTAssertEqual(csv["csv"] as? String, ColumnFormat.csv(strain, in: report, fileName: "a.tif"))
        refusal = await call(model, ["whole_image": "true"])
        XCTAssertNil(refusal)
        XCTAssertNil(try XCTUnwrap(model.strain).reference)
        // Real differences are in it now: it is not what one column is uncertain by.
        result = try XCTUnwrap(try sent(ColumnDoor.state(model, notes: []))["result"] as? [String: Any])
        let exx = try XCTUnwrap((result["strain"] as? [String: Any])?["exx"] as? [String: Any])
        XCTAssertNil(exx["one_uncertainty"])
        XCTAssertNotNil(exx["spread_with_real_differences"] as? Double)
    }

    /// An agent that reads at once gets nothing of what it just left: no old strain as the new one, no old start points.
    @MainActor func testNothingOldIsGivenAsNew() async throws {
        let model = model()
        _ = await call(model, ["polarity": "bright"])
        XCTAssertNil(ColumnDoor.apply(["polarity": "dark"], to: model, width: 256, height: 224))
        var read = try sent(ColumnDoor.state(model, notes: []))
        XCTAssertEqual(read["computing"] as? Bool, true)
        for key in ["start_points", "separation_px", "weakest", "line"] { XCTAssertTrue(read[key] is NSNull, key) }
        _ = await call(model, ["polarity": "bright", "find": "true"])
        _ = await call(model, ["show": "strain"])
        for change in [["reference": "0 0 100 224"], ["direction": "2"], ["whole_image": "true"]] {
            XCTAssertNil(ColumnDoor.apply(change, to: model, width: 256, height: 224))
            read = try sent(ColumnDoor.state(model, notes: []))
            XCTAssertEqual(read["computing"] as? Bool, true, "\(change)")
            XCTAssertTrue(read["line"] is NSNull)
            XCTAssertTrue((read["result"] as? [String: Any])?["strain"] is NSNull)
            XCTAssertEqual(ColumnDoor.table(["csv": "strain"], of: model, fileName: "a.tif").refusal?.status, 409)
            await model.settled()
            read = try sent(ColumnDoor.state(model, notes: []))
            XCTAssertEqual(read["computing"] as? Bool, false)
            let strain = try XCTUnwrap((read["result"] as? [String: Any])?["strain"] as? [String: Any])
            XCTAssertEqual(strain["direction"] as? Int, model.direction + 1)
            XCTAssertNotNil(ColumnDoor.table(["csv": "strain"], of: model, fileName: "a.tif").table)
        }
        // Changed while the strain is not shown: the map kept is of the old reference.
        _ = await call(model, ["show": "columns"])
        _ = await call(model, ["reference": "0 0 100 224"])
        XCTAssertNotNil(model.strain)
        read = try sent(ColumnDoor.state(model, notes: []))
        XCTAssertTrue((read["result"] as? [String: Any])?["strain"] is NSNull)
        XCTAssertEqual(ColumnDoor.table(["csv": "strain"], of: model, fileName: "a.tif").refusal?.status, 409)
    }

    /// Until a change by hand is made, the table that still has the old columns says so.
    @MainActor func testATableDuringAChangeIsNotCurrent() async throws {
        let model = model()
        _ = await call(model, ["find": "true"])
        _ = await call(model, ["show": "strain"])
        let id = try XCTUnwrap(model.report?.columns.dropFirst(40).first?.id)
        XCTAssertNil(ColumnDoor.apply(["delete": "\(id)"], to: model, width: 256, height: 224))
        for a in [[:], ["csv": "columns"], ["csv": "strain"]] {
            XCTAssertEqual(try ColumnDoor.table(a, of: model, fileName: "a.tif").get()["current"] as? Bool, false, "\(a)")
        }
        await model.settled()
        let page = try ColumnDoor.table(["count": "10000"], of: model, fileName: "a.tif").get()
        XCTAssertEqual(page["current"] as? Bool, true)
        XCTAssertFalse(try XCTUnwrap(page["columns"] as? [[String: Any]]).contains { $0["number"] as? Int == id })
        // The same search again is on its way, and may still fail or change.
        XCTAssertNil(ColumnDoor.apply(["find": "true"], to: model, width: 256, height: 224))
        XCTAssertEqual(try ColumnDoor.table([:], of: model, fileName: "a.tif").get()["current"] as? Bool, false)
        await model.settled()
    }

    /// A search that fails leaves the start points to choose a better distance by.
    @MainActor func testAFailedSearchStillSaysWhereItStarted() async throws {
        let model = model()
        _ = await call(model, ["separation_px": "200", "find": "true"])
        let read = try sent(ColumnDoor.state(model, notes: []))
        XCTAssertEqual(read["computing"] as? Bool, false)
        XCTAssertNotNil(read["failure"] as? String)
        XCTAssertNotNil(read["start_points"] as? Int)
        XCTAssertNotNil(read["weakest"] as? Double)
    }

    /// The reason a table is missing is that table's, not another's.
    @MainActor func testAMissingTableSaysItsOwnReason() async throws {
        let model = model()
        _ = await call(model, ["find": "true", "show": "strain", "reference": "0 0 3 3"])
        XCTAssertEqual(ColumnDoor.table(["csv": "strain"], of: model, fileName: "a.tif").refusal?.message, try XCTUnwrap(model.viewFailure))
        XCTAssertNotEqual(ColumnDoor.table(["csv": "distances"], of: model, fileName: "a.tif").refusal?.message, model.viewFailure)
        XCTAssertEqual(try sent(ColumnDoor.state(model, notes: []))["computing"] as? Bool, false, "it is not to be waited for")
    }

    /// Several things in one call: the settings, both changes by hand and the search, none lost.
    @MainActor func testOneCallCanDoSeveralThings() async throws {
        let model = model()
        _ = await call(model, ["find": "true"])
        let report = try XCTUnwrap(model.report), one = try XCTUnwrap(report.columns.dropFirst(40).first), other = report.columns[60]
        _ = await call(model, ["delete": "\(other.id)"])
        let refusal = await call(model, ["delete": "\(one.id)", "add": "\(other.column.x) \(other.column.y)", "fit_radius": "0.35", "find": "true"])
        XCTAssertNil(refusal)
        let new = try XCTUnwrap(model.report)
        XCTAssertEqual(new.settings.fitRadius, 0.35)
        XCTAssertTrue(model.isCurrent)
        XCTAssertEqual(new.columns.count, report.columns.count - 1)
        func isThere(_ column: AtomColumn) -> Bool { new.columns.contains { hypot($0.column.x - column.x, $0.column.y - column.y) < 1 } }
        XCTAssertFalse(isThere(one.column))
        XCTAssertTrue(isThere(other.column))
    }

    @MainActor func testWithoutPixelsNothingIsSearched() {
        let model = ColumnAnalysis()
        XCTAssertEqual(ColumnDoor.apply(["find": "true", "fit_radius": "0.3"], to: model, width: 256, height: 224)?.status, 409)
        XCTAssertEqual(model.settings, ColumnSettings())
    }

    @MainActor func testAColumnIsDeletedAndAddedAgain() async throws {
        let model = model()
        _ = await call(model, ["find": "true"])
        let report = try XCTUnwrap(model.report), one = try XCTUnwrap(report.columns.dropFirst(40).first)
        _ = await call(model, ["delete": "\(one.id)"])
        XCTAssertNil(model.report?.column(one.id))
        let refusal = await call(model, ["add": "\(one.column.x + 1), \(one.column.y)"])
        XCTAssertNil(refusal)
        XCTAssertEqual(model.report?.columns.count, report.columns.count)
        let last = try XCTUnwrap(model.report?.columns.last)
        XCTAssertTrue(last.isAdded)
        XCTAssertEqual(last.column.x, one.column.x, accuracy: 0.05)
        _ = await call(model, ["select": "\(last.id)"])
        XCTAssertEqual(try sent(ColumnDoor.state(model, notes: []))["selected"] as? Int, last.id)
        _ = await call(model, ["select": "0"])
        XCTAssertNil(model.selected)
    }

    @MainActor func testARefusedCallChangesNothing() async throws {
        let model = model()
        let untouched = model.settings
        for a in [["select": "1"], ["delete": "1"], ["add": "20 20"], ["direction": "1"]] {
            let refusal = await call(model, a.merging(["fit_radius": "0.3", "show": "strain"]) { a, _ in a })
            XCTAssertEqual(refusal?.status, 409, "\(a): no columns yet")
        }
        XCTAssertEqual(model.settings, untouched)
        XCTAssertEqual(model.show, .columns)
        _ = await call(model, ["find": "true"])
        let settings = model.settings, count = model.report?.columns.count
        let wrong: [([String: String], Int)] = [
            (["find": "true", "stop": "true"], 400), (["separation_px": "8", "separation_from_image": "true"], 400),
            (["reference": "1 2 3"], 400), (["reference": "0 0 256 224"], 400), (["reference": "900 900 20 20"], 400), (["reference": "1.5 2 30 30"], 400),
            (["reference": "9e30 2 30 30"], 400), (["add": "20"], 400), (["add": "20 900"], 400), (["add": "nan 20"], 400),
            (["select": "99999"], 404), (["delete": "0"], 404), (["direction": "99"], 404), (["direction": "0"], 404),
        ]
        for (a, status) in wrong {
            let refusal = await call(model, a.merging(["fit_radius": "0.3", "show": "strain"]) { a, _ in a })
            XCTAssertEqual(refusal?.status, status, "\(a)")
        }
        XCTAssertEqual(model.settings, settings)
        XCTAssertEqual(model.report?.columns.count, count)
        XCTAssertEqual(model.show, .columns)
        XCTAssertNil(model.reference)
    }
}

private extension Result where Failure == ColumnDoor.Refusal {
    nonisolated var refusal: ColumnDoor.Refusal? { if case .failure(let refusal) = self { refusal } else { nil } }
    nonisolated var table: Success? { try? get() }
}
