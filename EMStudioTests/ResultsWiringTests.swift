//
//  ResultsWiringTests.swift
//  The Results tray's call sites (#1313): no workspace and no room is called Results, ⌘5 opens and shuts the tray in the room shown, the
//  tray is a tab of the bottom area in every room, a result added in a room is the newest in the collapsed line and opens nothing, File >
//  Export Results… is on ⇧⌥⌘E (a key no other item has) and enabled by `ExportSnapshot.availability`, its entry point writes only with a
//  row (into a journey's export folder, read back) and takes the EELS room's rows of the file on screen, the snapshot of the selected
//  file is what the panel's OK writes (a real file read back) and a saved file's snapshot takes the ISO 8601 session header, the tray's
//  state resets its selection with a file switch, and the table is a native `Table` with a `Section` per kind and ⌘C through
//  `onCopyCommand`.
//

import ImagoCore
import ShellEDXModel
import ShellLayout
import SpectroEDX
import XCTest
import AppKit
import FormatoCore
import TEMCore
import TEMSession
@testable import EMStudio

nonisolated final class ResultsWiringTests: XCTestCase {

    private static let software = "macEM 0.1.0 (1)"

    /// The repo's own source file at `path`, read beside this test file.
    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    private func squeezed(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    nonisolated private static func image(fileName: String = "scan.dm4") -> CalibratedImage {
        CalibratedImage(width: 40, height: 30, pixels: (0..<1200).map { Float($0 % 97) },
                        x: AxisCalibration(scale: 0.5, unit: "nm", origin: 0), y: AxisCalibration(scale: 0.8, unit: "nm", origin: 0),
                        fileName: fileName, source: "ImageList.1", voltage: nil)
    }

    @MainActor private func twoItems() async throws -> (items: OpenItems, a: OpenItem, b: OpenItem) {
        let a = URL(fileURLWithPath: "/data/one/a.dm4"), b = URL(fileURLWithPath: "/data/two/b.dm4")
        let items = OpenItems(identify: { FileIdentity(path: $0.path) }, reader: { request in
            let image = Self.image(fileName: request.url.lastPathComponent)
            return OpenedImage(image: image, canvas: AppState.canvas(for: image), metadata: AcquisitionMetadata(), url: request.url,
                               thumbnail: nil, bookmark: nil)
        })
        items.open(urls: [a, b])
        await items.settled()
        return (items, try XCTUnwrap(items.items.first { $0.url == a }), try XCTUnwrap(items.items.first { $0.url == b }))
    }

    // MARK: The tray is in every room

    /// Results is no room: eight rooms in four workspaces, and a window saved in the old room opens in the default one. Red under: the
    /// room back in the list.
    @MainActor func testResultsIsNoWorkspace() {
        XCTAssertEqual(WorkspaceArea.allCases, [.image, .fft, .edx, .eels, .diffraction, .patterns, .indexing, .maps])
        XCTAssertEqual(WorkspaceGroup.allCases, [.imaging, .diffraction, .ebsd, .spectroscopy])
        XCTAssertNil(WorkspaceArea(rawValue: "prepare"), "a window that saved Prepare opens in the default room")
        XCTAssertNil(WorkspaceArea(rawValue: "results"), "a window that saved Results opens in the default room")
        XCTAssertEqual(WorkspaceGroup.imaging.shortcutDigit, "1")
    }

    /// ⌘5 opens the bottom area on Results and shuts it; on another tab it brings Results forward. Show Output does the same for its tab.
    /// Red under: a toggle that shuts the area while another tab is in front; a fresh window opening on another tab.
    @MainActor func testTheShortcutOpensAndShutsTheTray() throws {
        let state = AppState()
        let panels = state.navigation.panels
        XCTAssertFalse(panels.showProcessArea, "shut in a fresh window")
        XCTAssertEqual(panels.selectedProcessPane, ResultsTrayState.paneID)
        state.toggleProcessPane(ResultsTrayState.paneID)
        XCTAssertTrue(state.showsProcessPane(ResultsTrayState.paneID))
        state.toggleProcessPane(.output)
        XCTAssertTrue(state.showsProcessPane(.output) && panels.showProcessArea, "Output comes to the front, the area stays open")
        state.toggleProcessPane(ResultsTrayState.paneID)
        XCTAssertTrue(state.showsProcessPane(ResultsTrayState.paneID))
        state.toggleProcessPane(ResultsTrayState.paneID)
        XCTAssertFalse(panels.showProcessArea)
        let app = squeezed(try source("EMStudio/App/EMStudioApp.swift"))
        XCTAssertTrue(app.contains("appState?.toggleProcessPane(ResultsTrayState.paneID) } .keyboardShortcut(\"5\", modifiers: .command) .disabled(appState?.processAreaHasDocument != true)"))
    }

    /// A distance measured in the Image room is the collapsed line's newest result, in the room, with nothing opened. Red under: the line
    /// naming the last row of the table instead of the last to arrive; a result opening the tray.
    @MainActor func testANewResultIsNamedAndOpensNothing() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.open(urls: [DemoDocuments.latticeURL])?.value
        let item = try XCTUnwrap(state.openItems.selected)
        let image = try XCTUnwrap(item.session.image)
        func follow() { state.resultsTray.follow(state.resultsTrayRows.map(\.id), of: item.id) }
        func line() -> String {
            let rows = state.resultsTrayRows
            return ResultsTrayRow.line(count: rows.count, newest: state.resultsTray.newest(in: rows))
        }
        follow()
        XCTAssertEqual(line(), "Results")
        item.measurements.add(ImageMark(kind: .distance, points: [ImagePoint(x: 10, y: 10), ImagePoint(x: 40, y: 30)]), on: image)
        follow()
        let row = try XCTUnwrap(state.resultsTrayRows.first)
        XCTAssertEqual(line(), "Results 1 · \(row.label) \(row.value)")
        XCTAssertTrue(row.label.hasPrefix("Distance"), row.label)
        XCTAssertEqual(row.from, "Image · mark")
        XCTAssertFalse(state.navigation.panels.showProcessArea, "a new result opens nothing")
    }

    /// A spectrum image with no picture is no open item; what the room measured is listed all the same, and its Info has a row to describe.
    /// Red before: the tray said "No results yet" beside a finished Quantify.
    @MainActor func testASpectrumImageWithNoPictureListsItsRoomsResults() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        state.navigation.workspaceArea = .edx
        await state.edx.bind(DemoDocuments.edx()).value
        await state.edx.settled()
        XCTAssertTrue(state.resultsTrayRows.isEmpty, "nothing is quantified yet")
        await state.edx.quantify()?.value
        await state.edx.settled()
        XCTAssertNil(state.openItems.selected)
        let fit = try XCTUnwrap(state.edx.fit, state.edx.fitFailure ?? "no fit")
        XCTAssertEqual(state.resultsTrayRows.count, fit.rows.count)
        XCTAssertTrue(state.resultsTrayRows.allSatisfy { $0.from.hasPrefix("EDS") }, "\(state.resultsTrayRows.map(\.from))")
        XCTAssertEqual(state.trayMeasurements.rows.map(\.id), state.resultsTrayRows.map(\.id))
    }

    /// A Diffraction table stays selected when the room changes, and the shell shows Output in its place: the menu says so and one press
    /// shuts the area. Red before: Show Output only moved the selection, and nothing happened on screen.
    @MainActor func testATabTheRoomDoesNotHaveCountsAsOutput() {
        let state = AppState()
        state.navigation.panels.selectProcessPane(DiffractionTable.readout.paneID)
        state.resultsTray.tabs = [ResultsTrayState.paneID, DiffractionTable.readout.paneID, .output]
        XCTAssertFalse(state.showsProcessPane(.output))
        state.resultsTray.tabs = [ResultsTrayState.paneID, .output]
        XCTAssertTrue(state.showsProcessPane(.output))
        state.toggleProcessPane(.output)
        XCTAssertFalse(state.navigation.panels.showProcessArea)
    }

    // MARK: Export Results… is enabled by the one rule

    /// Export Results… needs an image, no read running and at least one row, in whichever room the tray is open. Red under: enabled with no
    /// row; enabled while a read runs; off in a room.
    @MainActor func testExportResultsIsEnabledByTheOneRule() {
        func available(hasImage: Bool = true, area: WorkspaceArea = .fft, isLoading: Bool = false, rows: Int = 3) -> ExportAvailability {
            ExportSnapshot.availability(hasImage: hasImage, area: area, isLoading: isLoading, profileHasSamples: true, resultRows: rows)
        }
        XCTAssertEqual(available(), ExportAvailability(image: false, profile: false, results: true))
        XCTAssertFalse(available(rows: 0).results, "nothing to export")
        XCTAssertFalse(available(hasImage: false).results)
        XCTAssertFalse(available(isLoading: true).results)
        for area in WorkspaceArea.allCases { XCTAssertTrue(available(area: area).results, "\(area)") }
        XCTAssertEqual(available(area: .image), ExportAvailability(image: true, profile: true, results: true))
    }

    /// From the app's own state: the rule reads the selected file's ledger. Red under: the
    /// count taken from another item.
    @MainActor func testTheAvailabilityReadsTheSelectedFilesLedger() async throws {
        let (items, a, b) = try await twoItems()
        let state = AppState()
        // AppState owns its own OpenItems; drive its selected item through the same rule the menu uses.
        func count(_ item: OpenItem) -> Int { ResultsLedger.rows(of: item).count }
        let imageA = try XCTUnwrap(a.session.image)
        a.measurements.add(ImageMark(kind: .distance, points: [ImagePoint(x: 0, y: 0), ImagePoint(x: 3, y: 4)]), on: imageA)
        XCTAssertEqual(count(a), 1)
        XCTAssertEqual(count(b), 0)
        items.select(a.id)
        XCTAssertTrue(ExportSnapshot.availability(hasImage: true, area: .image, isLoading: false, profileHasSamples: false,
                                                  resultRows: count(items.selected!)).results)
        items.select(b.id)
        XCTAssertFalse(ExportSnapshot.availability(hasImage: true, area: .image, isLoading: false, profileHasSamples: false,
                                                   resultRows: count(items.selected!)).results)
        XCTAssertFalse(ExportSnapshot.availability(of: state).results, "no file open")
    }

    /// The entry point, with a journey's export folder (no panel): with nothing to export it writes nothing and leaves the status line as
    /// it was; with a row it says "Exporting…" at once, then writes the file on screen into the folder and says so. Red under: the entry
    /// point needing a room of its own.
    @MainActor func testExportResultsWritesOnlyWithARow() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ResultsWiringTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let state = AppState(launch: LaunchOptions(arguments: ["--export-dir", folder.path]))
        await state.open(urls: [DemoDocuments.latticeURL])?.value
        let item = try XCTUnwrap(state.openItems.selected)
        let image = try XCTUnwrap(item.session.image, "the demo lattice is read")

        let before = state.statusText
        ExportPanels.exportResults(appState: state)
        XCTAssertEqual(state.statusText, before, "nothing to export: the status line is as it was")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "nothing to export: nothing written")

        item.measurements.add(ImageMark(kind: .distance, points: [ImagePoint(x: 10, y: 10), ImagePoint(x: 40, y: 30)]), on: image)
        XCTAssertEqual(state.resultRows(of: item).count, 1, "a row to export")
        let snapshot = try XCTUnwrap(ExportSnapshot.resultsSnapshot(in: state))
        let exporting = ExportSnapshot.exportingLine(name: snapshot.defaultName)
        ExportPanels.exportResults(appState: state)
        XCTAssertEqual(state.statusText, exporting, "the line is up before the write, which runs off the main actor")
        try await waitUntil("the export to end", seconds: 10) { state.statusText != exporting }
        XCTAssertNil(state.errorMessage)
        XCTAssertEqual(state.statusText, ResultsFormat.exportingDoneLine(name: snapshot.defaultName, rows: 1))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [snapshot.defaultName])
        let text = try String(contentsOf: folder.appendingPathComponent(snapshot.defaultName), encoding: .utf8)
        XCTAssertEqual(text, ResultsCSV.text(snapshot.rows, source: snapshot.source, session: snapshot.session), "the file on screen")
    }

    /// The entry point takes the window's snapshot, with the spectrum rooms' rows: with the EELS room holding the file on screen (by its
    /// name, as a file read without a path is told) and its thickness map made, every row of the file is the room's t/λ, and the folder
    /// gets it. Red under: the entry point taking the open files' snapshot alone (`resultsSnapshot(in: appState.openItems)`), which has
    /// no row here, so nothing is written.
    @MainActor func testExportResultsTakesTheEELSRoomsRowsOfTheFileOnScreen() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ResultsWiringTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let state = AppState(launch: LaunchOptions(arguments: ["--export-dir", folder.path]))
        await state.open(urls: [DemoDocuments.latticeURL])?.value
        let item = try XCTUnwrap(state.openItems.selected)
        XCTAssertNotNil(item.session.image, "the demo lattice is read")
        XCTAssertTrue(state.resultRows(of: item).isEmpty, "the file has no row of its own")

        // The EELS room holds the file: it is one of the window's EELS files, and the room's cube (the demo spectrum image's) is bound
        // under the file's name, as the app's open hands a file to the room.
        let demo = try DemoDocuments.eels()
        let loaded = LoadedEELS(fileName: item.url.lastPathComponent, image: demo.image, beamEnergyKeV: demo.beamEnergyKeV,
                                convergenceMrad: demo.convergenceMrad, collectionMrad: demo.collectionMrad, origin: demo.origin)
        state.spectrumFiles.eelsFiles.insert(item.url)
        await state.eels.bind(loaded).value
        await state.eels.settled()
        XCTAssertNil(state.eels.failure)
        let rows = state.resultRows(of: item)
        XCTAssertFalse(rows.isEmpty, "the EELS room's thickness is the file's")
        XCTAssertTrue(rows.allSatisfy { $0.group == .eelsThickness }, "\(rows.map(\.label))")

        let snapshot = try XCTUnwrap(ExportSnapshot.resultsSnapshot(in: state))
        let exporting = ExportSnapshot.exportingLine(name: snapshot.defaultName)
        ExportPanels.exportResults(appState: state)
        XCTAssertEqual(state.statusText, exporting, "the EELS room's rows are something to export")
        try await waitUntil("the export to end", seconds: 10) { state.statusText != exporting }
        XCTAssertNil(state.errorMessage)
        XCTAssertEqual(state.statusText, ResultsFormat.exportingDoneLine(name: snapshot.defaultName, rows: rows.count))
        let text = try String(contentsOf: folder.appendingPathComponent(snapshot.defaultName), encoding: .utf8)
        XCTAssertEqual(text, ResultsCSV.text(snapshot.rows, source: snapshot.source, session: snapshot.session), "the room's rows, in the file")
    }

    // MARK: The snapshot is what the panel writes

    /// The snapshot is of the selected file only, names its default (`<image>.results`, then the panel adds .csv) and its folder, says
    /// what the file holds, and its `write(to:)` writes a real CSV that reads back with the file's rows. Red under: all open files
    /// taken; the name keeping the extension; the write handing the writer another snapshot's rows.
    @MainActor func testTheSnapshotIsOfTheSelectedFileAndItsWriteIsTheFile() async throws {
        let (items, a, b) = try await twoItems()
        let imageA = try XCTUnwrap(a.session.image)
        a.measurements.add(ImageMark(kind: .distance, points: [ImagePoint(x: 0, y: 0), ImagePoint(x: 6, y: 8)]), on: imageA)
        a.measurements.add(ImageMark(kind: .angle, points: [ImagePoint(x: 5, y: 5), ImagePoint(x: 10, y: 10), ImagePoint(x: 20, y: 6)]),
                           on: imageA)
        XCTAssertNil(ExportSnapshot.resultsSnapshot(of: b, software: Self.software), "b has no result: nothing to export")

        items.select(a.id)
        let snapshot = try XCTUnwrap(ExportSnapshot.resultsSnapshot(in: items, software: Self.software))
        XCTAssertEqual(snapshot.defaultName, "a.results")
        XCTAssertEqual(snapshot.directory?.path, "/data/one")
        XCTAssertEqual(snapshot.rows.count, 2)
        XCTAssertEqual(snapshot.source.fileName, "a.dm4")
        XCTAssertEqual(snapshot.source.software, Self.software)
        XCTAssertEqual(ResultsFormat.exportMessage(snapshot.rows), "2 results · Marks · numbers exact, one line per quantity")
        XCTAssertEqual(snapshot.session, "Not saved in a session file.")

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("results-\(UUID().uuidString).csv")
        defer { try? FileManager.default.removeItem(at: url) }
        try await snapshot.write(to: url)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertEqual(text, ResultsCSV.text(snapshot.rows, source: snapshot.source, session: snapshot.session))
        XCTAssertTrue(text.contains("# file: a.dm4\n"))
        XCTAssertTrue(text.contains(",length_px,10,px,"), "(0,0) to (6,8) is 10 px")
        XCTAssertEqual(text.components(separatedBy: "\n").filter { !$0.hasPrefix("#") && !$0.isEmpty }.count,
                       1 + snapshot.rows.reduce(0) { $0 + $1.entries.count }, "the column header and one line per quantity")

        items.select(b.id)
        XCTAssertNil(ExportSnapshot.resultsSnapshot(in: items, software: Self.software), "an export is of the file on screen")
    }

    /// Every measurement of an image in one file, with the pixel size set by hand and where it comes from: what the
    /// Mac's Export Results… writes and an iPad's Image room can. Red under: a kind of mark left out; the lengths in the file's own scale; the scale's source not said.
    @MainActor func testEveryMeasurementIsInTheFileWithItsUnitAndTheScalesSource() async throws {
        let (_, item, _) = try await twoItems()
        let image = try XCTUnwrap(item.session.image)
        func mark(_ kind: ImageMark.Kind, _ points: [(Double, Double)]) {
            item.measurements.add(ImageMark(kind: kind, points: points.map { ImagePoint(x: $0.0, y: $0.1) }), on: image)
        }
        mark(.distance, [(0, 0), (6, 8)])
        mark(.distance, [(0, 0), (4, 0)])
        mark(.angle, [(10, 0), (0, 0), (0, 10)])
        mark(.profile, [(2, 2), (2, 22)])
        XCTAssertNil(item.setScale(try XCTUnwrap(HandScale(pixels: 20, length: 5, unit: "nm"))))
        let snapshot = try XCTUnwrap(ExportSnapshot.resultsSnapshot(of: item, software: Self.software))
        let text = try XCTUnwrap(ResultsCSV.text(snapshot.rows, source: snapshot.source, session: snapshot.session))
        let lines = text.components(separatedBy: "\n")
        XCTAssertTrue(lines.contains { $0.hasPrefix("# x scale: 0.25 nm per px") }, text)
        XCTAssertTrue(lines.contains { $0.hasPrefix("# notes:") && $0.contains("Pixel size set by hand from a line of 20 px = 5 nm") }, text)
        for expected in ["Distance 1,length_px,10,px,", "Distance 1,length,2.5,nm,", "Distance 2,length,1,nm,", "Angle 1,angle,90,deg,",
                         "Profile 1,length_px,20,px,", "Profile 1,length,5,nm,", "Profile 1,width,"] {
            XCTAssertEqual(lines.filter { $0.contains("," + expected) }.count, 1, "\(expected) in \(text)")
        }
    }

    /// The CSV's session line says where the marks are kept, and never what to press on a Mac: the file may be written on an iPad. Red before:
    /// "Not saved. Save to Session (⌘S) keeps the marks in …".
    @MainActor func testTheSessionSentence() async throws {
        let (_, a, b) = try await twoItems()
        XCTAssertEqual(ExportSnapshot.sessionHeader(SessionTailInput(item: b)), "No marks in this file's session record.")
        let imageA = try XCTUnwrap(a.session.image)
        a.measurements.add(ImageMark(kind: .distance, points: [ImagePoint(x: 0, y: 0), ImagePoint(x: 6, y: 8)]), on: imageA)
        let sentence = ExportSnapshot.sessionHeader(SessionTailInput(item: a))
        XCTAssertEqual(sentence, "Not saved in a session file.")
        var input = SessionTailInput(item: a)
        input.needsAccess = true
        XCTAssertEqual(ExportSnapshot.sessionHeader(input), "A session file beside the image was not read.")
        input.needsAccess = false
        input.isSaving = true
        XCTAssertEqual(ExportSnapshot.sessionHeader(input), "Not saved in a session file.", "a save under way has kept nothing yet; red before: \"Saving…\"")
        input = SessionTailInput(item: a)
        (input.canEverSave, input.isMade) = (false, true)
        XCTAssertEqual(ExportSnapshot.sessionHeader(input), "Marks on a sum or a copy are not kept in a session file.")
        // Only a scale set by hand is left, and the session file beside the image holds other marks. Red before: "… holds other marks than these. Save
        // to Session asks before it replaces them."
        input = SessionTailInput(fileName: "a.dm4.mactem.h5", sidecar: .none, notes: [.sessionFileDiffers], needsAccess: false, newerVersion: nil,
                                 hasMarks: false, hasScale: true, isDirty: true, canSave: true, isSaving: false, savedAt: nil)
        XCTAssertEqual(ExportSnapshot.sessionHeader(input), "No marks in this file's session record.")
    }

    /// "Leave out file names" leaves the image's name out of the whole results CSV, the session line's file name included, and changes no other
    /// line (#1216). Red before: the methods record and the session line named the image's file.
    @MainActor func testTheImagesNameIsNowhereInAnAnonymousResultsCSV() async throws {
        let items = OpenItems(identify: { FileIdentity(path: $0.path) }, reader: { request in
            let image = Self.image(fileName: request.url.lastPathComponent)
            return OpenedImage(image: image, canvas: AppState.canvas(for: image), metadata: AcquisitionMetadata(), url: request.url,
                               thumbnail: nil, bookmark: nil, identity: SessionSourceIdentity.of(image, fileByteSize: 4096))
        })
        items.open(urls: [URL(fileURLWithPath: "/data/secret-sample.dm4")])
        await items.settled()
        let item = try XCTUnwrap(items.items.first)
        item.measurements.add(ImageMark(kind: .distance, points: [ImagePoint(x: 0, y: 0), ImagePoint(x: 6, y: 8)]), on: try XCTUnwrap(item.session.image))
        let snapshot = try XCTUnwrap(ExportSnapshot.resultsSnapshot(of: item, software: Self.software))
        func lines(leaveOut: Bool) async throws -> [String] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("anonymous-\(UUID().uuidString).csv")
            defer { try? FileManager.default.removeItem(at: url) }
            try await snapshot.write(to: url, leaveOutFileNames: leaveOut)
            return try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")
        }
        let named = try await lines(leaveOut: false), anonymous = try await lines(leaveOut: true)
        XCTAssertTrue(named.contains { $0.contains("secret-sample") }, "the name is there to leave out")
        XCTAssertEqual(anonymous.filter { $0.contains("secret-sample") }, [])
        XCTAssertTrue(anonymous.contains("# session: Not saved in a session file."), "\(anonymous)")
        XCTAssertEqual(anonymous.filter { !$0.hasPrefix("#") }, named.filter { !$0.hasPrefix("#") }, "the numbers are the same")
    }

    /// The results CSV's `session:` header writes a saved time in ISO 8601 with its zone's offset, the same in every locale and with the day; the
    /// Image room's tail keeps the reader's clock. That Export Results… takes the header is the next test's. Red
    /// before: the header was the tail's line, "Saved at 1:03 PM to …" in en_US and "Saved at 13:03 to …" in de_DE.
    @MainActor func testTheSessionHeaderWritesTheSavedTimeInISO8601() throws {
        let saved = Date(timeIntervalSince1970: 1_794_315_780) // 2026-11-10 13:03:00 UTC
        var input = SessionTailInput(fileName: "a.dm4.mactem.h5", sidecar: .saved, notes: [], needsAccess: false, newerVersion: nil,
                                     hasMarks: true, isDirty: false, canSave: false, isSaving: false, savedAt: saved)
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let berlin = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        XCTAssertEqual(ExportSnapshot.sessionHeader(input, timeZone: utc), "Saved at 2026-11-10T13:03:00Z to a.dm4.mactem.h5.")
        XCTAssertEqual(ExportSnapshot.sessionHeader(input, timeZone: berlin), "Saved at 2026-11-10T14:03:00+01:00 to a.dm4.mactem.h5.")
        for locale in [Locale(identifier: "en_US"), Locale(identifier: "de_DE")] {
            let screen = try XCTUnwrap(SessionFormat.tail(input, locale: locale).lines.first?.text)
            XCTAssertTrue(screen.hasPrefix("Saved at ") && !screen.contains("2026-11-10T"), "the screen keeps the reader's clock: \(screen)")
        }
        input.isDirty = true
        XCTAssertEqual(ExportSnapshot.sessionHeader(input, timeZone: utc), "Changed since saved at 2026-11-10T13:03:00Z.")
        var unnamed = input
        unnamed.fileName = nil
        unnamed.isDirty = false
        XCTAssertEqual(ExportSnapshot.sessionHeader(unnamed, timeZone: utc), "Saved at 2026-11-10T13:03:00Z to the session file.")
        input.sidecar = .none
        XCTAssertEqual(ExportSnapshot.sessionHeader(input, timeZone: utc), "Not saved in a session file.")
    }

    /// A saved file's export takes the header: the snapshot's session line is `sessionHeader`, the saved time in ISO 8601, and not the
    /// sentence the Image room's tail shows on the reader's clock. Red under: the snapshot taking the tail's line.
    @MainActor func testASavedFilesExportTakesTheHeaderNotTheScreensSentence() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ResultsWiringTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("a.dm4")
        // A read that gives the pixels' identity, as a read from disk does, so the marks can be saved beside the file.
        let items = OpenItems(identify: { FileIdentity(path: $0.path) }, reader: { request in
            let image = Self.image(fileName: request.url.lastPathComponent)
            return OpenedImage(image: image, canvas: AppState.canvas(for: image), metadata: AcquisitionMetadata(), url: request.url,
                               thumbnail: nil, bookmark: nil, identity: SessionSourceIdentity.of(image, fileByteSize: 4096))
        })
        items.open(urls: [file])
        await items.settled()
        let item = try XCTUnwrap(items.items.first)
        let image = try XCTUnwrap(item.session.image)
        item.measurements.add(ImageMark(kind: .distance, points: [ImagePoint(x: 0, y: 0), ImagePoint(x: 6, y: 8)]), on: image)
        let target = try SessionSidecarFile.sidecarURL(forSource: file)
        _ = try await SessionSaving.save(item, to: .url(target))
        XCTAssertNotNil(item.lastSavedAt, "the marks are saved")

        let header = ExportSnapshot.sessionHeader(SessionTailInput(item: item))
        XCTAssertTrue(header.hasPrefix("Saved at ") && header.hasSuffix(" to \(target.lastPathComponent)."), header)
        let snapshot = try XCTUnwrap(ExportSnapshot.resultsSnapshot(of: item, software: Self.software))
        XCTAssertEqual(snapshot.session, header, "Export Results… writes the header")
        XCTAssertNotEqual(snapshot.session, SessionFormat.tail(SessionTailInput(item: item)).lines.first?.text, "not the screen's sentence, on the reader's clock")
    }

    // MARK: The tray's state

    /// A file switch resets the selection and the same file keeps it; a result not listed before is the newest, wherever the table puts it,
    /// and when it goes the last row is; Copy takes the selected rows still there, else every row. Red under: the selection kept across
    /// files; the newest taken from the table's order.
    @MainActor func testTheStateFollowsTheFileAndTheNewestResult() {
        func row(_ id: String) -> ResultsTrayRow {
            ResultsTrayRow(id: id, section: "Marks", label: id, value: "1", uncertainty: "", from: "Image", spoken: id)
        }
        let first = [row("mark:1"), row("spot:1")]
        let state = ResultsTrayState()
        let fileA = UUID(), fileB = UUID()
        state.follow(first.map(\.id), of: fileA)
        XCTAssertEqual(state.newest(in: first)?.id, "spot:1", "a file just opened: its last row")
        state.selection = ["mark:1"]
        let second = [row("mark:1"), row("mark:2"), row("spot:1")]
        state.follow(second.map(\.id), of: fileA)
        XCTAssertEqual(state.newest(in: second)?.id, "mark:2", "the one that arrived, though a spot stands under it")
        XCTAssertEqual(state.selection, ["mark:1"], "the same file keeps its selection")
        XCTAssertEqual(state.selectedID, "mark:1")
        XCTAssertEqual(state.copied(second).map(\.id), ["mark:1"])
        state.selection = ["mark:1", "mark:9"]
        XCTAssertNil(state.selectedID, "several are selected")
        XCTAssertEqual(state.copied(second).map(\.id), ["mark:1"], "a row that has gone matches nothing")
        state.follow(first.map(\.id), of: fileA)
        XCTAssertEqual(state.newest(in: first)?.id, "spot:1", "the newest was removed: the last row")
        state.follow(["mark:7"], of: fileB)
        XCTAssertTrue(state.selection.isEmpty, "a file switch resets the selection")
        XCTAssertEqual(state.copied(first).count, 2, "nothing selected: every row")
        XCTAssertNil(state.newest(in: []))
    }

    /// Each window holds one tray state, its own. Red under: one state shared by every window.
    @MainActor func testTheWindowKeepsOneResultsState() {
        let state = AppState()
        let tray = state.resultsTray
        XCTAssertTrue(state.resultsTray === tray, "the same state on every read")
        XCTAssertFalse(AppState().resultsTray === tray, "another window has its own")
    }

    // MARK: The slots in the shell, and the keys

    /// The tray is the first tab of the bottom area in every room, its collapsed line stands in the status strip, its host (the newest
    /// result, the report's sheet) is always there, and every room's Info tab opens with the selected result. Red under: a slot removed.
    func testTheShellMountsTheTrayInEveryRoom() throws {
        let view = squeezed(try source("EMStudio/UI/WorkspaceView.swift"))
        XCTAssertTrue(view.contains("[ProcessTab(id: ResultsTrayState.paneID, title: \"Results\", systemImage: \"tablecells\") { ResultsTrayPane() }] + imageTabs"))
        XCTAssertTrue(view.contains("tabs: processTabs,"))
        XCTAssertTrue(view.contains("ResultsTrayLine(tabs: processTabs"))
        XCTAssertTrue(view.contains(".modifier(ResultsTrayHost())"))
        XCTAssertTrue(view.contains(".onChange(of: processTabs.map(\\.id), initial: true) { _, tabs in appState.resultsTray.tabs = tabs }"))
        let inspector = squeezed(try source("EMStudio/UI/WorkspaceInspector.swift"))
        XCTAssertEqual(inspector.components(separatedBy: "InspectorScrollColumn { ResultsTrayInfo()").count - 1, 6, "the image rooms and the five others")
    }

    /// File > Export Results… is ⇧⌥⌘E, is disabled by the rule, calls the one entry point; no other menu item takes the key. What the entry point does is testExportResultsWritesOnlyWithARow's
    /// and testExportResultsTakesTheEELSRoomsRowsOfTheFileOnScreen's. Red under: the key changed to a taken one;
    /// the item calling the Image room's export.
    func testExportResultsIsOnItsKeyAndNoOtherItemHasIt() throws {
        let commands = squeezed(try source("EMStudio/App/ExportCommands.swift"))
        XCTAssertTrue(commands.contains("case .results: self.keyboardShortcut(\"e\", modifiers: [.command, .option, .shift])"))
        XCTAssertTrue(squeezed(try source("EMStudio/App/RoomExportList.swift")).contains("case .results: ExportPanels.exportResults(appState: appState)"))
        // No other item of the app has ⇧⌥⌘E, whatever order its modifiers are written in.
        let root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
        var holders: [String] = []
        for folder in ["EMStudio/App", "EMStudio/UI"] {
            let dir = root.appendingPathComponent(folder)
            for file in try FileManager.default.contentsOfDirectory(atPath: dir.path) where file.hasSuffix(".swift") {
                let text = squeezed(try String(contentsOf: dir.appendingPathComponent(file), encoding: .utf8))
                for part in text.components(separatedBy: ".keyboardShortcut(").dropFirst() {
                    let call = String(part.prefix { $0 != ")" })
                    guard call.hasPrefix("\"e\"") else { continue }
                    let has = { (m: String) in call.contains(".\(m)") }
                    if has("command"), has("option"), has("shift") { holders.append(file) }
                }
            }
        }
        XCTAssertEqual(holders, ["ExportCommands.swift"], "exactly one item takes ⇧⌥⌘E")
    }

    /// The table is a native `Table` with a `Section` per kind, selection through the state, and ⌘C through `onCopyCommand`; no delete key
    /// is handled (a result is removed in the room that made it). Red under: the Section dropped; the copy command removed; a delete
    /// handler added.
    func testTheTableIsNativeWithSectionsAndCopy() throws {
        let tray = squeezed(try source("EMStudio/UI/ResultsTray.swift"))
        XCTAssertTrue(tray.contains("Table(of: ResultsTrayRow.self, selection: $state.selection)"))
        XCTAssertTrue(tray.contains("Section(section.title)"))
        XCTAssertTrue(tray.contains(".onCopyCommand { copied() }"))
        for column in ["Measurement", "Value", "±", "From"] { XCTAssertTrue(tray.contains("TableColumn(\"\(column)\")"), column) }
        XCTAssertFalse(tray.contains("onDeleteCommand"))
        XCTAssertFalse(tray.contains("deleteKey"))
        for id in ["results.tray", "results.table", "results.header", "results.row.", "results.copy", "results.csv", "results.report", "results.line"] {
            XCTAssertTrue(tray.contains("\"\(id)"), id)
        }
    }

    /// Nothing in the tray authors a trust claim: its files hold no validation sentence of their own — the words come from
    /// `ResultRow.Product` (the producers' constants), and no "Unvalidated" label is added. Red under: a sentence written into the room.
    func testTheTrayAuthorsNoClaimOfTrust() throws {
        for path in ["EMStudio/UI/ResultsTray.swift", "EMStudio/UI/ResultsTrayInfo.swift", "EMStudio/App/ResultsTrayRow.swift", "EMStudio/App/ResultsFormat.swift"] {
            let text = try source(path)
            XCTAssertFalse(text.contains("compared with"), "\(path): a validation sentence")
            XCTAssertFalse(text.contains("closed form"), "\(path): a validation sentence")
            XCTAssertFalse(text.lowercased().contains("validated"), "\(path)")
        }
    }
}
