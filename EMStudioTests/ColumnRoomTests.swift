//
//  ColumnRoomTests.swift
//  The Atom Columns step in the Image room (#1443): its place among the steps, the verb and the line above the picture, the tools beside it,
//  the figure with its colour key, the CSVs, its undo, and the work a file opens with again.
//  Red before: the step was not in the room; the figure of an image had no columns on it.
//

import Foundation
import ImageIO
import ImagoColumns
import ImagoCore
import ShellExport
import ShellLayout
import SwiftUI
import TEMBase
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class ColumnRoomTests: XCTestCase {
    /// A lattice of columns as a DM4 file, 0.0125 nm a pixel.
    private func lattice(stretch: Double = 0) throws -> URL {
        let width = 256, height = 224
        let points = PlantedColumns.points(width: width, height: height, stretch: stretch)
        let pixels = PlantedColumns.pixels(points, width: width, height: height).map { Int16($0) }
        let axis = DM4TestFile.Axis(origin: 0, scale: Float(PlantedColumns.scale), units: "nm")
        let object = DM4TestFile.object(name: "Lattice", dims: [Int32(width), Int32(height)], axes: [axis, axis], pixels: pixels)
        return URL(fileURLWithPath: try DM4TestFile.write(DM4TestFile.file([object]), named: "lattice.dm4", for: self))
    }

    @MainActor private func opened(_ url: URL, store: WorkStore? = nil) async throws -> (state: AppState, item: OpenItem) {
        let state = AppState(launch: LaunchOptions(arguments: []), workStore: store)
        await state.open(urls: [url])?.value
        await state.openItems.settled()
        try await waitUntil("the image and its record") { state.openItems.selected?.presentation.canvas != nil && state.work.restoring.isEmpty }
        state.selectWorkspace(.image)
        state.selectImagingStep(.columns)
        return (state, try XCTUnwrap(state.openItems.selected))
    }

    /// The verb starts the search one turn later (`PendingEdits.run`), so its report is waited for, not only the search.
    @MainActor private func find(_ state: AppState, _ item: OpenItem) async throws {
        XCTAssertNil(item.columns.report, "setup: the first search")
        RoomPrimaryAction.runActive(state)
        try await waitUntil("the columns", seconds: 60) { item.columns.report != nil }
        await item.columns.settled()
    }

    /// Mutation: the verb of another step; a tick for columns of moved settings; the line saying a view before.
    @MainActor func testTheVerbTheLineAndTheTick() async throws {
        let (state, item) = try await opened(try lattice())
        XCTAssertEqual(state.sidebarRoute.wrappedValue, .imagingStep(.columns))
        XCTAssertEqual(state.navigation.workspaceArea, .image)
        XCTAssertTrue(state.keepsNextStepPlace)
        let verb = try XCTUnwrap(RoomPrimaryAction.current(state))
        XCTAssertEqual(verb.title, "Find Columns")
        XCTAssertTrue(verb.isEnabled, verb.help)
        XCTAssertEqual(state.imagingStanding(.columns)?.isDone, false)
        XCTAssertNil(state.columnsLine)

        try await find(state, item)
        let report = try XCTUnwrap(item.columns.report)
        XCTAssertEqual(state.imagingStanding(.columns), ImagingStep.Standing(isDone: true, line: "\(report.columns.count) columns"))
        let line = try XCTUnwrap(state.nextStep)
        XCTAssertEqual(line.kind, .done, line.text)
        XCTAssertEqual(line.text, ColumnFormat.headline(report))
        XCTAssertEqual(state.columnsLine, line.text, "so the table does not say it again")

        item.columns.setShow(.distances)
        await item.columns.settled()
        XCTAssertEqual(state.nextStep?.text, item.columns.words()?.title)
        item.columns.setSettings { $0.fitRadius = 0.3 }
        XCTAssertEqual(state.imagingStanding(.columns)?.isDone, false)
        XCTAssertNil(state.columnsLine, "the line asks for Find Columns again")
    }

    /// The step's tools stand where the measuring tools do and rest them; Set Scale's line comes first. Leaving the step puts them down.
    /// Mutation: the Distance tool still in hand under the columns' tools, so a press drew a line.
    @MainActor func testTheStepsToolsRestTheMeasuringTools() async throws {
        let (state, item) = try await opened(try lattice())
        try await find(state, item)
        state.imageRoomTools.tool = .distance
        XCTAssertTrue(state.columnsTakePresses)
        XCTAssertEqual(state.measuringTool, .pan)
        XCTAssertNotNil(state.columnKeys(item.columns))
        state.imageRoomTools.scaleEntry = ScaleEntry(imageUnit: "nm")
        XCTAssertFalse(state.columnsTakePresses)
        XCTAssertNil(state.columnKeys(item.columns), "⌫ is the line's now, not the selected column's")
        state.imageRoomTools.scaleEntry = nil
        item.columns.setTool(.add)
        XCTAssertEqual(item.columns.tool, .add)
        state.selectImagingStep(.measure)
        XCTAssertEqual(item.columns.tool, .select)
        XCTAssertFalse(state.columnsTakePresses)
        XCTAssertEqual(state.measuringTool, .distance, "as it was")
    }

    /// Mutation: the figure of another step with columns on it; the places a search would start from drawn as a result; the colour key without
    /// its numbers.
    @MainActor func testTheFigureShowsWhatTheStepShows() async throws {
        let (state, item) = try await opened(try lattice(stretch: 0.02))
        XCTAssertNil(ExportSnapshot.imageSnapshot(in: state.openItems, showingColumns: true)?.columns, "nothing found yet")
        try await find(state, item)
        XCTAssertNil(ExportSnapshot.imageSnapshot(in: state.openItems)?.columns, "another step: the image alone")
        let plain = try XCTUnwrap(ExportSnapshot.imageSnapshot(in: state.openItems, showingColumns: true))
        XCTAssertTrue(plain.defaults.offersMarks)
        item.measurements.add(ImageMark(kind: .distance, points: [ImagePoint(x: 20, y: 20), ImagePoint(x: 90, y: 60)]), on: try XCTUnwrap(item.session.image))
        XCTAssertEqual(ExportSnapshot.imageSnapshot(of: item, showingColumns: true)?.marks.count, 1, "the Mac shows both")
        XCTAssertEqual(ExportSnapshot.imageSnapshot(of: item, showingColumns: true, drawsMarks: false)?.marks.count, 0, "the iPad's step does not")
        XCTAssertEqual(plain.columns?.title, "", "marks of one colour need no key")
        XCTAssertEqual(ExportSnapshot.drawn(options: ImageExport.Options(scaleBar: false, marks: true), hasMarks: false, columns: plain.columns).last,
                       "the fitted atom columns")

        item.columns.setShow(.distances)
        item.columns.setDistances(kind: .columnToColumn)
        await item.columns.settled()
        let shown = try XCTUnwrap(ExportSnapshot.imageSnapshot(in: state.openItems, showingColumns: true))
        let figure = try XCTUnwrap(shown.columns)
        XCTAssertEqual(figure.title, "Column to column (nm)")
        XCTAssertEqual(figure.numbers.count, 3)
        XCTAssertTrue(figure.numbers.allSatisfy { !$0.contains(",") }, "a decimal point in a file")
        let steps = try XCTUnwrap(shown.methods?.steps.map(\.name))
        XCTAssertTrue(steps.contains("Atom columns found") && steps.contains("Distances"), "\(steps)")

        let options = ImageExport.Options(scaleBar: true, marks: true)
        let bare = try ImageExport.render(source: shown.source, display: shown.display, marks: [], options: options)
        let drawn = try ImageExport.render(source: shown.source, display: shown.display, marks: [], columns: figure, options: options)
        XCTAssertEqual(drawn.width, 256, "the image's own pixels")
        XCTAssertNotEqual(bare.png, drawn.png)
        let words = try XCTUnwrap(Self.description(drawn.png))
        XCTAssertTrue(words.contains("\"atom_columns\"") && words.contains("Column to column (nm)") && words.contains("\"colour_key\":true"), words)
        XCTAssertFalse(try XCTUnwrap(Self.description(bare.png)).contains("atom_columns"))
        let without = try ImageExport.render(source: shown.source, display: shown.display, marks: [], columns: figure,
                                             options: ImageExport.Options(scaleBar: true, marks: false))
        let image = try ImageExport.render(source: shown.source, display: shown.display, marks: [], options: ImageExport.Options(scaleBar: true, marks: false))
        XCTAssertEqual(without.png, image.png, "Marks off leaves the image as it is")

        let scene = try FigureExport.scene(source: shown.source, display: shown.display, marks: [], columns: figure, options: options, width: .mm90).scene
        let texts = scene.layers.compactMap { layer -> String? in if case .text(let text) = layer { text.string } else { nil } }
        XCTAssertTrue(texts.contains(figure.title) && figure.numbers.allSatisfy(texts.contains), "\(texts)")
        let links = try XCTUnwrap(item.columns.currentDistances).links.count
        let lines = scene.layers.filter { layer in if case .path(let path) = layer { path.fill == nil && path.points.count == 2 } else { false } }
        XCTAssertEqual(lines.count, 2 * links, "each line on its dark edge")
    }

    private static func description(_ png: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let texts = properties[kCGImagePropertyPNGDictionary] as? [CFString: Any] else { return nil }
        return texts[kCGImagePropertyPNGDescription] as? String
    }

    /// Mutation: a CSV offered before its view was measured; the strain's file with the columns' name.
    @MainActor func testTheTablesAreWrittenOnceTheyAreThere() async throws {
        let (state, item) = try await opened(try lattice())
        XCTAssertNotNil(RoomExportList.blocker(.columns(.columns), in: state))
        try await find(state, item)
        XCTAssertNil(RoomExportList.blocker(.columns(.columns), in: state))
        XCTAssertNotNil(RoomExportList.blocker(.columns(.distances), in: state))
        item.columns.setShow(.distances)
        await item.columns.settled()
        XCTAssertNil(RoomExportList.blocker(.columns(.distances), in: state))
        let csv = try XCTUnwrap(ExportSnapshot.columnsCSV(.columns, of: item))
        let report = try XCTUnwrap(item.columns.report)
        XCTAssertGreaterThan(csv.split(separator: "\n").count, report.columns.count)
        XCTAssertEqual(ColumnTableFile.distances.baseName(of: "lattice.dm4"), "lattice column distances")
        XCTAssertNil(ExportSnapshot.columnsCSV(.strain, of: item))
    }

    /// The columns come back with the file, with the column deleted by hand still gone. Mutation: the step left out of the file's work.
    @MainActor func testAFileOpensWithItsColumns() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("columns-work-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let store = WorkStore(folder: folder), url = try lattice()
        let (first, item) = try await opened(url, store: store)
        item.columns.setSettings { $0.fitRadius = 0.35 }
        try await find(first, item)
        item.columns.delete(4)
        await item.columns.settled()
        let count = try XCTUnwrap(item.columns.report).columns.count
        XCTAssertNotNil(item.work?.columns)
        first.openItems.close(item.id)

        let (_, back) = try await opened(url, store: store)
        try await waitUntil("the columns are back", seconds: 30) { back.columns.report?.columns.count == count && !back.columns.isComputing }
        XCTAssertEqual(back.columns.settings.fitRadius, 0.35)
        XCTAssertEqual(back.columns.edits.count, 1)
        back.startOver()
        XCTAssertNil(back.work?.columns)
        XCTAssertNil(back.columns.report)
    }

    /// The window has one undo for all its files and steps: what it brings back is seen. Mutation: `StepModel` without the columns.
    @MainActor func testAnUndoBringsTheStepInFront() async throws {
        let (state, item) = try await opened(try lattice())
        try await find(state, item)
        let count = try XCTUnwrap(item.columns.report).columns.count
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        item.columns.delete(4, undoIn: undo)
        undo.endUndoGrouping()
        await item.columns.settled()
        XCTAssertEqual(item.columns.report?.columns.count, count - 1)

        await state.open(urls: [DemoDocuments.latticeURL])?.value
        state.selectWorkspace(.fft)
        XCTAssertNotEqual(state.openItems.selected?.id, item.id)
        undo.undo()
        XCTAssertEqual(state.openItems.selected?.id, item.id)
        XCTAssertEqual(state.imagingStep, .columns)
        await item.columns.settled()
        XCTAssertEqual(item.columns.report?.columns.count, count)

        XCTAssertTrue(undo.canRedo)
        state.openItems.close(item.id)
        XCTAssertFalse(undo.canRedo, "a closed file leaves no step")
    }
}
