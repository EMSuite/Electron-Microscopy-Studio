//
//  FigureAndTableReadBackTests.swift
//  What the Image and Diffraction rooms put on disk for the person, each written by the app's own writer into a temporary folder and
//  read back as another program reads it (`WrittenFile`): the figures as PDF, SVG and PNG, the tables of `RoomExportList`, and the
//  methods record. Only the files no other test read back are here: the figures were drawn and written by TEMCore's renderer alone,
//  the tables' texts were compared but never written, and the methods record was never written at all. The save panel itself is
//  walked by `SaveExportJourney`.
//

import DiffractoCore
import FormatoCore
import Foundation
import ImagoCore
import ShellExport
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class FigureAndTableReadBackTests: XCTestCase {

    /// A folder of the test's own, not made yet, removed when the test ends.
    private func scratch() -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FigureAndTableReadBackTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    /// A window whose exports go into `folder` without a panel, with `demo` open in its room.
    @MainActor private func window(_ demo: DemoDocument, exportingInto folder: URL) async throws -> (state: AppState, item: OpenItem, image: CalibratedImage) {
        let state = AppState(launch: LaunchOptions(arguments: ["--export-dir", folder.path]))
        await state.openDemo(demo)?.value
        try await waitUntil("\(demo.title) to open", seconds: 60) { state.openItems.selected?.presentation.canvas != nil }
        state.navigation.workspaceArea = demo.room
        let item = try XCTUnwrap(state.openItems.selected)
        return (state, item, try XCTUnwrap(item.session.image))
    }

    /// The nanowire demo in the Diffraction room, indexed: its spots found, its orientation known.
    @MainActor private func indexedPattern(exportingInto folder: URL) async throws -> (state: AppState, item: OpenItem, image: CalibratedImage) {
        let (state, item, image) = try await window(.spotPattern, exportingInto: folder)
        item.diffraction.bind(image)   // the room's view binds it on screen
        await item.diffraction.index(image: image)?.value
        XCTAssertNotNil(item.diffraction.indexedOrientation, "setup: Index found no orientation")
        return (state, item, image)
    }

    // MARK: Figures

    /// Export Figure… in the Image room as PDF and as SVG: one 90 mm page with the mark's length as text, the picture, and the record
    /// of the file it was made from. Red under: the marks or the options dropped on the way to the vector writer, the PNG's export
    /// kind left in the record, or one format's bytes written under the other's name.
    @MainActor func testTheImageFigureReadsBackAsAPDFAndAsAnSVG() async throws {
        let folder = scratch()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let (state, item, image) = try await window(.semImage, exportingInto: folder)
        let ends = [ImagePoint(x: 100, y: 120), ImagePoint(x: 237, y: 120)]
        XCTAssertNil(item.measurements.add(ImageMark(kind: .distance, points: ends), on: image), "setup: the mark was refused")
        let snapshot = try XCTUnwrap(ExportSnapshot.imageSnapshot(in: state.openItems))
        let label = try XCTUnwrap(snapshot.marks.first?.label)
        XCTAssertTrue(label.contains("137 px"), "setup: the mark reads \(label)")
        let options = ImageExport.Options(scaleBar: true, marks: true)

        let pdfURL = folder.appendingPathComponent("figure.pdf")
        _ = try await snapshot.writeFigure(to: pdfURL, options: options, width: .mm90, format: .pdf)
        let page = try WrittenFile.page(pdfURL)
        XCTAssertEqual(page.widthMM, 90, accuracy: 0.1)
        XCTAssertTrue(page.text.contains("137 px"), page.text)
        XCTAssertEqual(page.record?.exportKind, "image-figure-pdf")
        XCTAssertEqual(page.record?.sources.map(\.fileName), [image.fileName])

        let svgURL = folder.appendingPathComponent("figure.svg")
        _ = try await snapshot.writeFigure(to: svgURL, options: options, width: .mm90, format: .svg)
        let vector = try WrittenFile.vector(svgURL)
        XCTAssertEqual(vector.width, "90mm")
        XCTAssertEqual(vector.pictures, 1, "the image itself")
        XCTAssertTrue(vector.text.contains(label), vector.text)
        XCTAssertEqual(vector.record?.exportKind, "image-figure-svg")
        XCTAssertEqual(vector.record?.sources.map(\.fileName), [image.fileName])
    }

    /// Export Figure… in the Diffraction room as SVG and as PNG (its PDF is read back in `FigureExportTests`): the pattern with its
    /// spot table as text in the SVG, 90 mm at 300 dpi in the PNG, the record in both. Red under: the table or the legend not handed
    /// over, the PNG written at the screen's resolution, or the record left out of either.
    @MainActor func testTheDiffractionFigureReadsBackAsAnSVGAndAsAPNG() async throws {
        let folder = scratch()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let (state, item, image) = try await indexedPattern(exportingInto: folder)
        await item.diffractionView.show(image: image, generation: item.session.generation, analysis: item.diffraction)
        let snapshot = try XCTUnwrap(ExportSnapshot.diffractionFigureSnapshot(of: state))
        XCTAssertFalse(snapshot.table.isEmpty, "setup: Index found spots")

        let svgURL = folder.appendingPathComponent("pattern.svg")
        _ = try await snapshot.write(to: svgURL, format: .svg, width: .mm90, scaleBar: true, labels: true, legend: true, table: true)
        let vector = try WrittenFile.vector(svgURL)
        XCTAssertEqual(vector.width, "90mm")
        XCTAssertEqual(vector.pictures, 1, "the pattern itself")
        XCTAssertTrue(vector.text.contains("d listed (Å)"), vector.text)
        XCTAssertEqual(vector.record?.exportKind, "diffraction-figure-svg")
        XCTAssertEqual(vector.record?.drawn.contains("the spot table"), true, "\(vector.record?.drawn ?? [])")

        let pngURL = folder.appendingPathComponent("pattern.png")
        _ = try await snapshot.write(to: pngURL, format: .png, width: .mm90, scaleBar: true, labels: true, legend: true, table: true)
        let size = try WrittenFile.picture(pngURL)
        XCTAssertEqual(Double(size.width), 90 / 25.4 * 300, accuracy: 2, "90 mm at 300 dpi")
        XCTAssertGreaterThan(size.height, size.width, "a square pattern with its legend and table under it")
        let entries = try FormatoPNG.textEntries(in: Data(contentsOf: pngURL))
        let record = try XCTUnwrap(entries.first { $0.keyword == "Description" }, "\(entries.map(\.keyword))").value
        XCTAssertEqual(try MethodsRecord.decode(record).exportKind, "diffraction-figure-png")
    }

    /// A pattern with a scale and no phase (#1502): its figure has the d of each spot and nothing of the calibration standard, not on the
    /// picture, not in the table and not in the methods. Red before: gold's {220} beside the spot, "Indexing used the listed d-spacings of Au".
    @MainActor func testTheFigureOfAPatternWithoutAPhaseNamesNothing() async throws {
        let folder = scratch()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // A pattern from a file: one made in memory has no source, and its figure no record.
        let (state, item, image) = try await window(.spotPattern, exportingInto: folder)
        item.diffraction.bind(image)
        // The demo opens with its GaAs chosen; a person's pattern has no phase until they choose one.
        item.diffraction.clearCrystal()
        // Its spot at 1.44 Å, which is GaAs {400} (1.413 Å) to 2 % and the standard's {220} (1.442 Å) to 0.1 %.
        item.diffraction.addSpot(image: image, row: 28, column: 39)
        XCTAssertEqual(item.diffraction.readout(image: image).map(\.family), ["{220}"], "setup: the readout compares with the standard")
        await item.diffractionView.show(image: image, generation: item.session.generation, analysis: item.diffraction)
        let snapshot = try XCTUnwrap(ExportSnapshot.diffractionFigureSnapshot(of: state))
        XCTAssertEqual(snapshot.overlay.spots.map(\.family), [nil])

        let url = folder.appendingPathComponent("pattern.svg")
        _ = try await snapshot.write(to: url, format: .svg, width: .mm90, scaleBar: true, labels: true, legend: true, table: true)
        let vector = try WrittenFile.vector(url)
        XCTAssertTrue(vector.text.contains("d 1.4"), vector.text)
        XCTAssertTrue(vector.text.contains("d (Å)"), vector.text)
        XCTAssertFalse(vector.text.contains("{"), vector.text)
        XCTAssertFalse(vector.text.contains("d listed"), vector.text)
        let record = try XCTUnwrap(vector.record)
        XCTAssertFalse(record.steps.contains { $0.name == "Indexing" }, record.paragraph)
        XCTAssertTrue(record.drawn.contains("the d of the rings and of the spots, where there is room"), "\(record.drawn)")
        XCTAssertFalse(record.drawn.contains("the simulated spots"), "\(record.drawn)")

        // Copy Methods Paragraph and the record in a HyperSpy file say no more than the figure, until the person names the specimen.
        let paragraph = try XCTUnwrap(MethodsRecordExport.record(of: state)), signal = try XCTUnwrap(HyperSpyExportPanel.snapshot(of: state)?.record)
        for (name, record) in [("paragraph", paragraph), ("HyperSpy", signal)] {
            XCTAssertFalse(record.steps.contains { $0.name == "Indexing" }, "\(name): \(record.paragraph)")
            XCTAssertFalse(record.paragraph.contains("indexed"), "\(name): \(record.paragraph)")
        }
        item.diffraction.setCrystal(.preset(item.diffraction.standard))
        let named = try XCTUnwrap(MethodsRecordExport.record(of: state))
        XCTAssertTrue(named.steps.contains { $0.name == "Indexing" }, named.paragraph)
        XCTAssertEqual(HyperSpyExportPanel.snapshot(of: state)?.record?.steps, named.steps)
    }

    // MARK: Tables

    /// The Diffraction room's five tables, run from the one Export list on an indexed pattern: each file holds the rows the room lists
    /// and the methods record. Red under: a table written empty or under another table's name, a number rounded on the way to the file,
    /// or the record left out.
    @MainActor func testTheDiffractionTablesReadBackAsTheRoomListsThem() async throws {
        let folder = scratch()
        let (state, item, image) = try await indexedPattern(exportingInto: folder)
        let analysis = item.diffraction
        for export in [RoomExport.readout, .spots, .tiltList, .powderCSV, .powderXY] {
            XCTAssertNil(RoomExportList.blocker(export, in: state), export.id)
            RoomExportList.run(export, appState: state)
            XCTAssertTrue(state.statusText.hasPrefix("Exported "), "\(export.id): \(state.statusText)")
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 5)

        let readout = try WrittenFile.table(folder.appendingPathComponent(DiffractionReadoutExport.baseName(of: image.fileName) + ".csv"))
        let measured = analysis.readout(image: image)
        XCTAssertEqual(readout.columns.joined(separator: ","), DiffractionExport.columns)
        XCTAssertFalse(measured.isEmpty)
        XCTAssertEqual(readout.rows.map { $0.components(separatedBy: ",").prefix(2).joined(separator: " ") },
                       measured.map { "\($0.kind.rawValue) \($0.number)" })
        XCTAssertEqual(readout.record?.exportKind, "diffraction-readout-csv")

        let spots = try WrittenFile.table(folder.appendingPathComponent(DiffractionReadoutExport.spotsBaseName(of: image.fileName) + ".csv"))
        XCTAssertEqual(spots.columns.joined(separator: ","), PatternIndexing.csvColumns)
        XCTAssertEqual(spots.rows.count, analysis.indexSpotRows.count)
        for (line, row) in zip(spots.rows, analysis.indexSpotRows) {
            let cells = line.components(separatedBy: ",")
            guard cells.count >= 5 else { XCTFail("a row cut short: \(line)"); continue }
            XCTAssertEqual(cells[0], "\(row.number)")
            XCTAssertEqual(cells[1], row.hkl.map { "\($0.h) \($0.k) \($0.l)" } ?? "")
            XCTAssertEqual(try XCTUnwrap(Double(cells[4]), line), row.q, accuracy: 1e-8)
        }
        XCTAssertEqual(spots.record?.exportKind, "diffraction-spots-csv")

        let plan = try XCTUnwrap(item.diffractionHolder.plan(analysis: analysis, image: image))
        let tilts = try WrittenFile.table(folder.appendingPathComponent(DiffractionTiltListExport.baseName(of: image.fileName) + ".csv"))
        XCTAssertEqual(tilts.columns, ["zone_axis", "angle_from_beam_deg", "alpha_deg", "beta_deg", "reachable"])
        XCTAssertFalse(plan.rows.isEmpty)
        XCTAssertEqual(tilts.rows.count, plan.rows.count)
        for (line, row) in zip(tilts.rows, plan.rows) {
            XCTAssertTrue(line.hasPrefix(CSVText.quoted(TiltPlanning.zoneText(row.uvw)) + ","), line)
        }
        XCTAssertEqual(tilts.record?.room, "diffraction")

        let powder = DiffractionPowderSection.table(of: item, openItems: state.openItems)
        let peaks = try WrittenFile.table(folder.appendingPathComponent(DiffractionPowderExport.baseName(of: image.fileName) + ".csv"))
        XCTAssertEqual(peaks.columns.prefix(4), ["phase", "hkl", "multiplicity", "d_A"])
        XCTAssertFalse(powder.rows.isEmpty)
        XCTAssertEqual(peaks.rows.count, powder.rows.count)
        for (line, row) in zip(peaks.rows, powder.rows) {
            XCTAssertTrue(line.hasPrefix(CSVText.quoted(row.phase) + "," + CSVText.quoted(row.hkl) + ",\(row.multiplicity),"), line)
        }
        XCTAssertEqual(peaks.record?.exportKind, "powder-csv")

        // The drawn profile is numbers and nothing else: no header line, no record, the positions rising.
        let phase = try XCTUnwrap(powder.phases.first?.name)
        let profile = folder.appendingPathComponent(DiffractionPowderExport.baseName(of: image.fileName, phase: phase) + ".xy")
        let points = try String(contentsOf: profile, encoding: .utf8).split(separator: "\n").map { $0.split(separator: " ").compactMap { Double($0) } }
        XCTAssertGreaterThan(points.count, 100)
        guard points.allSatisfy({ $0.count == 2 }) else { return XCTFail("a line that is not two numbers") }
        XCTAssertTrue(zip(points, points.dropFirst()).allSatisfy { $0[0] < $1[0] }, "the positions rise")
        XCTAssertGreaterThan(points.map { $0[1] }.max() ?? 0, 0, "a peak is drawn")
    }

    /// Export Particles CSV…, run from the Export list after Show Objects: one row for every object found, its label and its area.
    /// Red under: the objects of another report written, or a row lost.
    @MainActor func testTheParticlesReadBackAsTheObjectsFound() async throws {
        let folder = scratch()
        let (state, item, image) = try await window(.lattice, exportingInto: folder)
        state.selectImagingStep(.particles)
        RoomExportList.run(.particles, appState: state)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "no object is shown yet, so nothing is written")
        RoomPrimaryAction.runActive(state)
        try await waitUntil("the objects to be found", seconds: 60) { item.particles.report != nil && !item.particles.isComputing }
        let report = try XCTUnwrap(item.particles.report)
        XCTAssertFalse(report.objects.isEmpty, "setup: the demo's planted discs were not found")

        XCTAssertNil(RoomExportList.blocker(.particles, in: state))
        RoomExportList.run(.particles, appState: state)
        let table = try WrittenFile.table(folder.appendingPathComponent(ExportSnapshot.particlesName(fileName: image.fileName) + ".csv"))
        XCTAssertEqual(table.columns.prefix(5), ["label", "counted", "touches_edge", "small", "area_px"])
        XCTAssertEqual(table.columns.suffix(3), ["length_nm", "width_nm", "area_nm2"], "the demo's axis is in nm")
        let cells = table.rows.map { $0.components(separatedBy: ",") }
        XCTAssertEqual(cells.map(\.first), report.objects.map { "\($0.moments.label)" })
        XCTAssertEqual(cells.map { $0.dropFirst(4).first }, report.objects.map { "\($0.moments.area)" })
    }

    // MARK: The methods record

    /// Export Methods Record…: the JSON on disk decodes to the record the room holds, its file named and its mark a step.
    /// Red under: the record of another export kind written, or a JSON the app's own reader refuses.
    @MainActor func testTheMethodsRecordReadsBackAsTheRoomsRecord() async throws {
        let folder = scratch()
        let (state, item, image) = try await window(.semImage, exportingInto: folder)
        let ends = [ImagePoint(x: 100, y: 120), ImagePoint(x: 237, y: 120)]
        XCTAssertNil(item.measurements.add(ImageMark(kind: .distance, points: ends), on: image), "setup: the mark was refused")
        let held = try XCTUnwrap(MethodsRecordExport.record(of: state))
        XCTAssertFalse(held.steps.isEmpty, "setup: the mark is a step")
        XCTAssertNil(RoomExportList.blocker(.methodsRecord, in: state))

        await MethodsRecordExport.exportRecord(appState: state)?.value
        let name = MethodsRecordExport.defaultName(fileName: image.fileName) + ".json"
        XCTAssertEqual(state.statusText, "Exported \(name)")
        let written = try MethodsRecord.decode(String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8))
        XCTAssertEqual(written, held)
        XCTAssertEqual(written.sources.map(\.fileName), [image.fileName])
    }
}
