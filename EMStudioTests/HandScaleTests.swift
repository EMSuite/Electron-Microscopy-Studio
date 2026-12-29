//
//  HandScaleTests.swift
//  Set Scale (#1317): a line of known length gives an image its pixel size. The arithmetic, the record's node and its way back, the
//  session's image measured with the scale while the file's own axes are kept, the marks restated in the new unit, and a restored
//  sidecar that brings the scale back. Red before: an uncalibrated image had no way to a calibration; every distance stayed in pixels.
//

import Foundation
import FormatoCore
import ImagoCore
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class HandScaleTests: XCTestCase {

    private static let point = Locale(identifier: "en_US_POSIX")

    /// 64 × 48 pixels with no calibration, as a TIFF without one opens.
    private static func image(x: AxisCalibration? = nil, y: AxisCalibration? = nil) -> CalibratedImage {
        CalibratedImage(width: 64, height: 48, pixels: (0..<(64 * 48)).map { Float($0 % 7) }, x: x, y: y,
                        fileName: "ni.tif", source: "TIFF", voltage: nil)
    }

    private static func line(_ pixels: Double) -> ImageMark {
        ImageMark(kind: .distance, points: [ImagePoint(x: 2, y: 10), ImagePoint(x: 2 + pixels, y: 10)])
    }

    /// Mutation: pixels over length, or a unit outside the four - red.
    func testALineOfKnownLengthGivesThePixelSize() throws {
        let scale = try XCTUnwrap(HandScale(pixels: 741, length: 100, unit: "µm"))
        XCTAssertEqual(scale.perPixel, 100.0 / 741, accuracy: 1e-15)
        XCTAssertEqual(scale.axis.unit, "µm")
        XCTAssertEqual(scale.axis.scale, 100.0 / 741, accuracy: 1e-15)
        XCTAssertTrue(scale.axis.isCalibrated)
        XCTAssertEqual(scale.sentence, "Pixel size set by hand from a line of 741 px = 100 µm")
        XCTAssertEqual(HandScale.pixels(from: ImagePoint(x: 1, y: 1), to: ImagePoint(x: 4, y: 5)), 5, accuracy: 1e-12)
        XCTAssertNil(HandScale(pixels: 0, length: 100, unit: "nm"), "a line of no length")
        XCTAssertNil(HandScale(pixels: 10, length: 0, unit: "nm"))
        XCTAssertNil(HandScale(pixels: 10, length: -1, unit: "nm"))
        XCTAssertNil(HandScale(pixels: .nan, length: 1, unit: "nm"))
        XCTAssertNil(HandScale(pixels: 10, length: 1, unit: "furlong"))
    }

    /// The node holds the two numbers and the unit, and reads back the same scale; the last live node of the object is the scale.
    func testTheNodeReadsBackTheScale() throws {
        let first = try XCTUnwrap(HandScale(pixels: 50, length: 10, unit: "nm"))
        let second = try XCTUnwrap(HandScale(pixels: 741.25, length: 100, unit: "µm"))
        var lineage = SessionLineage()
        try lineage.add(kind: HandScale.nodeKind, parameters: first.parameters(object: "other"), results: first.results, recorded: 1)
        let id = try lineage.add(kind: HandScale.nodeKind, parameters: second.parameters(object: "TIFF"), results: second.results, recorded: 2)
        try lineage.add(kind: "distance", parameters: ["object": "TIFF"], recorded: 3)
        let found = try XCTUnwrap(HandScale.latest(in: lineage, object: "TIFF"))
        XCTAssertEqual(found.id, id)
        XCTAssertEqual(found.scale, second)
        XCTAssertEqual(HandScale.latest(in: lineage, object: "other")?.scale, first)
        XCTAssertNil(HandScale.latest(in: lineage, object: "none"))
        let decoded = try SessionLineage.decode(try lineage.jsonString())
        XCTAssertEqual(HandScale.latest(in: decoded, object: "TIFF")?.scale, second, "the scale survives the sidecar's JSON")
    }

    /// The session's image takes the scale on both axes and says so in its notes; the file's own axes stay beside it, and Use the
    /// File's Calibration puts them back. Mutation: the file's axes overwritten, or the note left behind - red.
    @MainActor func testTheSessionMeasuresWithTheScaleAndKeepsTheFilesAxes() throws {
        let fileX = AxisCalibration(scale: 2, unit: "nm", origin: 3)
        let session = ImageSession()
        let token = session.beginOpen()
        XCTAssertTrue(session.finishOpen(token, image: Self.image(x: fileX, y: fileX), url: URL(fileURLWithPath: "/tmp/ni.tif"),
                                         metadata: AcquisitionMetadata(), sem: nil))
        let before = session.generation
        let scale = try XCTUnwrap(HandScale(pixels: 20, length: 5, unit: "µm"))
        session.setHandScale(scale)
        let scaled = try XCTUnwrap(session.image)
        XCTAssertEqual(scaled.x, scale.axis)
        XCTAssertEqual(scaled.y, scale.axis)
        XCTAssertEqual(scaled.notes, [scale.sentence])
        XCTAssertEqual(session.fileX, fileX)
        XCTAssertEqual(session.fileY, fileX)
        XCTAssertEqual(session.handScale, scale)
        XCTAssertNotEqual(session.generation, before, "every length drawn from the image changed")
        session.setHandScale(nil)
        XCTAssertEqual(session.image, Self.image(x: fileX, y: fileX))
        XCTAssertNil(session.handScale)
    }

    /// A distance drawn in pixels is restated in the new unit, on screen and in its record; the lineage holds one scale node however
    /// often the scale is set, and none after Use the File's Calibration. Mutation: `restate` dropped (the node keeps no length), or a
    /// second node left behind - red.
    @MainActor func testMarksAreRestatedAndTheRecordHoldsOneScale() throws {
        let image = Self.image()
        let measurements = ImageMeasurements()
        XCTAssertNil(measurements.add(Self.line(40), on: image))
        let mark = try XCTUnwrap(measurements.marks.first)
        XCTAssertEqual(MarkFormat.value(mark, x: image.x, y: image.y, locale: Self.point), "40 px")

        let scale = try XCTUnwrap(HandScale(pixels: 40, length: 100, unit: "µm"))
        XCTAssertNil(measurements.setScale(scale, object: image.source))
        let scaled = image.withHandScale(scale)
        measurements.restate(on: scaled)
        XCTAssertEqual(measurements.handScale, scale)
        XCTAssertTrue(measurements.isDirty)
        XCTAssertTrue(MarkFormat.value(mark, x: scaled.x, y: scaled.y, locale: Self.point).hasPrefix("100 µm"), "the mark reads in µm")
        let node = try XCTUnwrap(measurements.nodeID(of: mark.id).flatMap(measurements.lineage.node(id:)))
        XCTAssertEqual(node.results["unit"], "µm")
        XCTAssertEqual(node.results["length"].flatMap(SessionLineage.coordinate(from:)) ?? 0, 100, accuracy: 1e-9)

        let again = try XCTUnwrap(HandScale(pixels: 40, length: 50, unit: "nm"))
        XCTAssertNil(measurements.setScale(again, object: image.source))
        XCTAssertEqual(measurements.lineage.liveNodes.filter { $0.kind == HandScale.nodeKind }.count, 1)
        XCTAssertEqual(HandScale.latest(in: measurements.lineage, object: image.source)?.scale, again)

        measurements.clearScale()
        measurements.restate(on: image)
        XCTAssertNil(measurements.handScale)
        XCTAssertTrue(measurements.lineage.nodes.filter { $0.kind == HandScale.nodeKind }.isEmpty)
        XCTAssertNil(measurements.nodeID(of: mark.id).flatMap(measurements.lineage.node(id:))?.results["unit"], "back in pixels")
    }

    /// Reopening the file restores the scale: the sidecar's lineage carries the node, the restore compares the marks with the hand
    /// scale (no calibration note against a file that states none), and the owner that adopts it holds the scale.
    @MainActor func testARestoredSidecarBringsTheScaleBack() throws {
        let image = Self.image()
        let saved = ImageMeasurements()
        let scale = try XCTUnwrap(HandScale(pixels: 40, length: 100, unit: "µm"))
        XCTAssertNil(saved.add(Self.line(40), on: image))
        XCTAssertNil(saved.setScale(scale, object: image.source))
        saved.restate(on: image.withHandScale(scale))

        let identity = SessionSourceIdentity.of(image, fileByteSize: 1234)
        let contents = SessionSidecarFile.Contents(schema: 1, minReader: 1, source: try identity.jsonString(),
                                                   lineage: try saved.lineage.jsonString())
        let restored = try SessionRestore.restore(contents, opened: identity, x: image.x, y: image.y)
        XCTAssertFalse(restored.calibrationDiffers, "the marks were measured with the scale the restore brings back")
        XCTAssertEqual(restored.marks.count, 1)

        let opened = ImageMeasurements()
        try opened.restore(restored, opened: identity, on: image)
        XCTAssertEqual(opened.handScale, scale)
        XCTAssertFalse(opened.isDirty)
        opened.clearScale()
        XCTAssertNil(HandScale.latest(in: opened.lineage, object: image.source), "Use the File's Calibration removes it from the record")
        XCTAssertTrue(opened.isDirty)
    }

    /// A session file the person picks gives the image its hand scale too, as an open does, and a particle report made with the old
    /// scale goes. Red before: the marks came back, the image kept the file's scale. Mutation: the scale not taken, or the report kept.
    @MainActor func testAChosenSessionFileScalesTheImage() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("chosen-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("discs.tif")
        try DatabarPicture.tiff(DatabarPicture.scan()).write(to: url)
        let items = OpenItems(identify: { FileIdentity(path: $0.path) }, reader: AppState.read(_:))
        items.open(urls: [url])
        await items.settled()
        let item = try XCTUnwrap(items.items.first)
        let scale = try XCTUnwrap(HandScale(pixels: 100, length: 50, unit: "µm"))
        XCTAssertNil(item.setScale(scale))
        item.measurements.add(Self.line(40), on: try XCTUnwrap(item.session.image))
        let sidecar = try SessionSidecarFile.sidecarURL(forSource: url)
        _ = try await SessionSaving.save(item, to: .url(sidecar))
        // Out of the open's sight, as a file the app may not read is.
        let away = folder.appendingPathComponent("away.h5")
        try FileManager.default.moveItem(at: sidecar, to: away)
        let later = OpenItems(identify: { FileIdentity(path: $0.path) }, reader: AppState.read(_:))
        later.open(urls: [url])
        await later.settled()
        let again = try XCTUnwrap(later.items.first)
        XCTAssertNil(again.session.handScale)
        await again.particles.analyse(image: try XCTUnwrap(again.session.image)).value
        XCTAssertNotNil(again.particles.report)
        try FileManager.default.moveItem(at: away, to: sidecar)

        await SessionPanels.restoreChosen(sidecar, into: again, appState: AppState(launch: LaunchOptions(arguments: [])))
        XCTAssertEqual(again.measurements.marks.count, 1)
        XCTAssertEqual(again.session.handScale, scale)
        XCTAssertEqual(again.session.image?.x?.unit, "µm")
        XCTAssertNil(again.particles.report, "its density is per the old scale's area")
        SessionGrants.drop(for: again)
    }

    /// The panel's line is the selected distance, else the last one drawn; its preview is the pixel size Apply would set.
    @MainActor func testThePanelsLineAndPreview() throws {
        let image = Self.image()
        let measurements = ImageMeasurements()
        XCTAssertNil(SetScaleFormat.linePixels(measurements))
        XCTAssertNil(measurements.add(Self.line(40), on: image))
        XCTAssertNil(measurements.add(Self.line(20), on: image))
        XCTAssertEqual(try XCTUnwrap(SetScaleFormat.linePixels(measurements)), 20, accuracy: 1e-12, "the last drawn is selected")
        measurements.selection = measurements.marks.first?.id
        XCTAssertEqual(try XCTUnwrap(SetScaleFormat.linePixels(measurements)), 40, accuracy: 1e-12)

        var entry = ImageRoomTools.ScaleEntry(text: "", unit: "µm")
        XCTAssertNil(SetScaleFormat.scale(pixels: 40, entry: entry))
        XCTAssertEqual(SetScaleFormat.hint(hasLine: false, hasLength: false),
                       "Drag a line on the image over a known length, such as the scale bar in the picture.")
        XCTAssertEqual(SetScaleFormat.hint(hasLine: true, hasLength: false), "Type the length the selected line spans. Drag a new line to replace it.")
        XCTAssertEqual(SetScaleFormat.hint(hasLine: false, hasLength: false, hidesDatabar: true),
                       "Drag a line on the image over a known length. For the scale bar in the databar, show the databar first.")
        // Red before: "the selected line" with a profile selected, or nothing.
        XCTAssertTrue(SetScaleFormat.usesSelection(measurements))
        measurements.selection = nil
        XCTAssertFalse(SetScaleFormat.usesSelection(measurements))
        XCTAssertEqual(SetScaleFormat.hint(hasLine: true, hasLength: true, usesSelection: false), "Uses the last distance drawn; drag a new one to replace it.")
        // The text counts as typed, on every change, with no Return (#1322).
        entry.text = "100"
        let scale = try XCTUnwrap(SetScaleFormat.scale(pixels: 40, entry: entry))
        XCTAssertEqual(SetScaleFormat.preview(scale, locale: Self.point), "2.5 µm/px")
        XCTAssertEqual(SetScaleFormat.hint(hasLine: true, hasLength: true), "Uses the selected line; drag a new one to replace it.")
        XCTAssertEqual(ImageInfoFormat.calibrationSource(image.withHandScale(scale), hand: scale, semSource: nil), "Set by hand")
        XCTAssertEqual(ImageInfoFormat.calibrationSource(image, hand: nil, semSource: nil), "None in the file")
    }

    /// The typed length: a point as written, a comma in the reader's locale, and no number while the text is not one.
    @MainActor func testTheTypedLengthIsReadAsItIsTyped() {
        func length(_ text: String, _ locale: Locale) -> Double? { ImageRoomTools.ScaleEntry(text: text, unit: "nm").length(locale: locale) }
        XCTAssertEqual(length("50", Self.point), 50)
        XCTAssertEqual(length(" 0.5 ", Locale(identifier: "de_DE")), 0.5)
        XCTAssertEqual(length("0,5", Locale(identifier: "de_DE")), 0.5)
        // Red before: 1 for "1,5" where the decimal sign is the point.
        for (text, point, comma) in [("1,5", 1.5, 1.5), ("0,500", 0.5, 0.5), ("1,500", 1500, 1.5), ("1,234.5", 1234.5, 1234.5), ("1.234,5", 1234.5, 1234.5)] {
            XCTAssertEqual(length(text, Self.point), point, text)
            XCTAssertEqual(length(text, Locale(identifier: "de_DE")), comma, text)
        }
        for text in ["1,5,2", "1.5,2", "1,5.2", "0.5,0"] {
            XCTAssertNil(length(text, Self.point), text)
            XCTAssertNil(length(text, Locale(identifier: "de_DE")), text)
        }
        // An Arabic region: neither sign is its own, so a comma never parts thousands there. Red under: 1500.
        let arabic = Locale(identifier: "ar_EG")
        XCTAssertEqual(length("1,500", arabic), 1.5)
        XCTAssertEqual(length("\u{0661}\u{066B}\u{0665}", arabic), 1.5)
        XCTAssertNil(length("", Self.point))
        XCTAssertNil(length("abc", Self.point))
    }

    /// Apply and Use the File's Calibration are one undo step each (#1322): Undo returns the scale the file had before (the file's
    /// own, or the earlier hand scale), Redo sets it again, and each step writes the status line. Mutation: no undo registered, or
    /// an undo that goes to the file's calibration instead of the earlier hand scale - red.
    @MainActor func testSetScaleIsOneUndoStepAndSaysWhatItSet() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.openDemo(.lattice)?.value
        try await waitUntil("the demo image to open", seconds: 60) { state.openItems.selected?.session.image != nil }
        let item = try XCTUnwrap(state.openItems.selected)
        let undo = UndoManager()
        undo.groupsByEvent = false
        func step(_ scale: HandScale?) {
            undo.beginUndoGrouping()
            XCTAssertNil(ScaleUndo.set(scale, on: item, appState: state, undoManager: undo))
            undo.endUndoGrouping()
        }
        let first = try XCTUnwrap(HandScale(pixels: 100, length: 50, unit: "µm"))
        let second = try XCTUnwrap(HandScale(pixels: 100, length: 20, unit: "nm"))
        step(first)
        XCTAssertEqual(state.statusText, ScaleUndo.line(first, fileX: item.session.fileX))
        XCTAssertEqual(ScaleUndo.line(first, fileX: nil, locale: Self.point), "Scale set by hand: 0.5 µm/px")
        XCTAssertEqual(undo.undoActionName, "Set Scale")
        step(second)
        XCTAssertEqual(item.session.handScale, second)

        undo.undo()
        XCTAssertEqual(item.session.handScale, first, "Undo returns the earlier hand scale, not the file's calibration")
        XCTAssertEqual(item.measurements.handScale, first)
        undo.undo()
        XCTAssertNil(item.session.handScale)
        XCTAssertEqual(item.session.image?.x?.unit, "nm", "the demo's own calibration")
        XCTAssertTrue(state.statusText.hasPrefix("The file's calibration again: "), state.statusText)
        undo.redo()
        XCTAssertEqual(item.session.handScale, first)
        XCTAssertEqual(ScaleUndo.line(nil, fileX: nil), "The file's calibration again: not calibrated")

        step(nil)
        XCTAssertNil(item.session.handScale)
        XCTAssertEqual(undo.undoActionName, "Use the File's Calibration")
        undo.undo()
        XCTAssertEqual(item.session.handScale, first)
    }

    /// Set Scale… turns the Distance tool on, starts in the image's unit when it is one of the four, else in the last unit applied,
    /// and selects a distance already drawn, so the line it uses is the one marked on the picture.
    @MainActor func testOpeningSetScaleTurnsTheDistanceToolOn() throws {
        let suite = "hand-scale-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let tools = ImageRoomTools()
        tools.beginSettingScale(imageUnit: nil, defaults: defaults)
        XCTAssertEqual(tools.tool, .distance)
        XCTAssertEqual(tools.scaleEntry, ImageRoomTools.ScaleEntry(text: "", unit: "nm"))
        tools.beginSettingScale(imageUnit: "um", defaults: defaults)
        XCTAssertEqual(tools.scaleEntry?.unit, "µm")
        defaults.set("mm", forKey: ImageRoomTools.scaleUnitKey)
        tools.beginSettingScale(imageUnit: "1/nm", defaults: defaults)
        XCTAssertEqual(tools.scaleEntry?.unit, "mm", "the last unit applied")

        let image = Self.image()
        let measurements = ImageMeasurements()
        XCTAssertNil(measurements.add(Self.line(40), on: image))
        XCTAssertNil(measurements.add(ImageMark(kind: .profile, points: [ImagePoint(x: 1, y: 1), ImagePoint(x: 9, y: 1)]), on: image))
        XCTAssertEqual(measurements.mark(measurements.selection)?.kind, .profile)
        tools.beginSettingScale(imageUnit: nil, measurements: measurements, defaults: defaults)
        XCTAssertEqual(measurements.selection, measurements.marks.first?.id, "the distance the panel uses is selected")
    }
}
