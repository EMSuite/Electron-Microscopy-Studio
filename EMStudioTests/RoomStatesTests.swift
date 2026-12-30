//
//  RoomStatesTests.swift
//  What the window says while a file opens, when a room has none and when something went wrong (plan 2.22): the name of the file on its
//  way, one next step for an empty room, and an error as a panel in the window that stays until it is answered, in place of an alert.
//  Red before: the sessions knew only that they were opening, not what; and every error was a modal alert titled without the file.
//

import ShellStates
import SpectroEELS
import TEMBase
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class RoomStatesTests: XCTestCase {
    private static let missing = URL(fileURLWithPath: "/nowhere/rooms-\(UUID().uuidString)/grid.dm4")

    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    // MARK: Opening

    /// Each session names the file it reads, from the call on, and lets go of it on Stop and when the read has ended.
    @MainActor func testTheSessionsNameTheFileTheyOpen() async {
        let ebsd = EBSDSession(), eels = EELSSession(), maps = OrientationMapSession()
        let opens = [ebsd.open(url: Self.missing), eels.open(url: Self.missing), maps.open(url: Self.missing)]
        XCTAssertEqual(ebsd.opening?.name, "grid.dm4")
        XCTAssertEqual(eels.opening?.name, "grid.dm4")
        XCTAssertEqual(maps.opening?.name, "grid.dm4")
        XCTAssertTrue(ebsd.isOpening && eels.isOpening && maps.isOpening)
        ebsd.stop()
        XCTAssertNil(ebsd.opening, "Stop ends the open at once")
        for open in opens { await open.value }
        XCTAssertNil(eels.opening, "a read that failed is over")
        XCTAssertNil(maps.opening)
        XCTAssertFalse(eels.isOpening || maps.isOpening)
    }

    /// A first map that was stopped is made again by itself, for a file with only a core loss too, and without Align. Red under: the button
    /// calling Run, which maps nothing for such a file and aligns the others first.
    @MainActor func testAStoppedFirstMapIsMadeAgain() async throws {
        let whole = try EELSRoomTests.image()
        // The same counts on an axis that starts at 400 eV: no zero-loss peak, so the file's one cube is a core loss.
        let core = try LowLossSpectrumImage(nx: whole.nx, ny: whole.ny, channels: whole.channels, storedCounts: whole.storedCounts,
                                            energyOffsetEV: 400, energyScaleEV: whole.energyScaleEV)
        for (image, onlyCoreLoss) in [(whole, false), (core, true)] {
            let session = EELSSession()
            let first = session.bind(LoadedEELS(fileName: "planted.dm4", image: image, beamEnergyKeV: nil, convergenceMrad: 0, collectionMrad: 10,
                                                origin: "planted"))
            XCTAssertEqual(session.onlyCoreLoss, onlyCoreLoss)
            session.stop()
            await first.value
            await session.settled()
            XCTAssertNil(session.map, "setup: the first map was stopped")
            session.mapAgain()
            XCTAssertTrue(session.isComputing)
            await session.settled()
            XCTAssertTrue(session.map != nil || session.failure != nil, "the pass ran to its end")
            XCTAssertNil(session.alignment, "nothing was aligned")
        }
        XCTAssertEqual(FirstMapScreen.subject(onlyCoreLoss: true), "total counts")
    }

    // MARK: Empty

    /// One sentence and one button each, and the four rooms draw it with the shared screens.
    func testEachRoomOffersOneStep() throws {
        for (file, room, words) in [("EELSRoom", "eels", EmptyRoom.eels), ("PatternsRoom", "patterns", .patterns),
                                    ("IndexingRoom", "indexing", .indexing), ("MapsRoom", "maps", .maps)] {
            XCTAssertTrue(words.title.hasPrefix("No "), words.title)
            XCTAssertTrue(words.action.hasPrefix("Open ") && words.action.hasSuffix("…"), words.action)
            XCTAssertTrue(words.text.hasSuffix("."), words.text)
            let view = try source("EMStudio/UI/\(file).swift")
            XCTAssertTrue(view.contains("EmptyRoomScreen(room: .\(room))"), file)
            XCTAssertTrue(view.contains("OpeningScreen(file, room: .\(room))"), file)
            XCTAssertFalse(view.contains("ContentUnavailableView {\n                    Label(\"No "), "\(file) draws its own empty page again")
        }
    }

    /// While a file opens the inspector must not say that none is open, nor ask for one: it says what its tab is for, true before the file
    /// and while it opens. Red before: "No orientation map open. Open an .ang or .ctf map…" beside "Opening large-scan.ang".
    func testTheInspectorIsTrueWhileAFileOpens() throws {
        var texts = [OpenItemRowFormat.welcomeInspectorPrompt]
        for (file, room, words) in [("EELSRoomInspector", "eels", EmptyRoom.eels), ("PatternsRoomInspector", "patterns", .patterns),
                                    ("IndexingRoomInspector", "indexing", .indexing), ("MapsRoomInspector", "maps", .maps)] {
            texts += [words.settings, words.info]
            let view = try source("EMStudio/UI/\(file).swift")
            XCTAssertTrue(view.contains("InspectorPlaceholder(EmptyRoom.\(room).settings)"), file)
            XCTAssertTrue(view.contains("InspectorPlaceholder(EmptyRoom.\(room).info)"), file)
            XCTAssertFalse(view.contains("ContentUnavailableView(\"No "), file)
        }
        XCTAssertFalse(try source("EMStudio/UI/WorkspaceInspector.swift").contains("No image open"))
        for text in texts {
            XCTAssertFalse(text.hasPrefix("No ") || text.hasPrefix("Open "), text)
            XCTAssertTrue(text.hasSuffix(" here."), text)
        }
    }

    // MARK: Errors

    /// A file that did not open: named in the title, the cause in plain words, the codes kept for Copy Details, and the ways out with
    /// something behind each. Red under: `present` leaving the file out, or an action missing for a way the panel offers.
    @MainActor func testAFileThatDidNotOpenIsNamedWithItsWaysOut() throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        state.present(FileOpenFailure(CocoaError(.fileReadCorruptFile), url: Self.missing))
        let problem = try XCTUnwrap(state.problem)
        XCTAssertEqual(problem.title, "Can't open grid.dm4")
        XCTAssertEqual(problem.reason, "The file is damaged or not complete.")
        XCTAssertTrue(problem.details?.contains("NSCocoaErrorDomain 259") == true, problem.details ?? "none")
        for way in problem.waysOut where way != .close { XCTAssertNotNil(state.problemActions[way], "\(way) does nothing") }
        XCTAssertTrue(state.errorMessage?.contains("NSCocoaErrorDomain 259") == true, "the agent door still reads the codes")

        state.present(FileOpenFailure(CocoaError(.fileReadNoPermission), url: Self.missing))
        XCTAssertEqual(state.problem?.waysOut.first, .chooseFile, "picking it once gives the app access")

        state.errorMessage = nil
        XCTAssertNil(state.problem, "Close ends the message")
        XCTAssertNil(state.problemFile)
    }

    /// An error without a file keeps its whole sentence and offers only Close; so does text set by itself.
    @MainActor func testOtherErrorsKeepTheirSentence() {
        let state = AppState(launch: LaunchOptions(arguments: []))
        let denied = CocoaError(.fileWriteNoPermission)
        state.present(denied)
        XCTAssertEqual(state.problem?.title, "Something went wrong")
        XCTAssertEqual(state.problem?.reason, ErrorDetail.text(denied))
        XCTAssertEqual(state.problem?.waysOut, [.close])
        XCTAssertNil(state.problemActions[.tryAgain], "nothing to open again")
        state.errorMessage = "The mark was not recorded."
        XCTAssertEqual(state.problem?.reason, "The mark was not recorded.")
        XCTAssertEqual(state.problem?.title, "Something went wrong", "never titled by the one before")
    }

    /// An image in the list that can't be read again says so in the centre, so the panel keeps quiet about it, but not about another file;
    /// and its message does not follow the person to another picture. Red under: the panel hidden for every problem while the centre shows
    /// the unreadable file; the message kept when the selection moves on.
    @MainActor func testAnUnreadableImageSpeaksForItselfAndForNoOther() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("room-states-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let files = ["a.dm4", "b.dm4"].map { folder.appendingPathComponent($0) }
        for file in files { try FileManager.default.copyItem(at: URL(fileURLWithPath: FileRoutingTests.fixture("planted-2d.dm4")), to: file) }
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.open(urls: files)?.value
        let a = try XCTUnwrap(state.openItems.items.first), b = try XCTUnwrap(state.openItems.items.last)
        XCTAssertEqual(state.openItems.items.count, 2)
        state.openItems.select(b.id)
        state.openItems.budgetBytes = 1
        XCTAssertEqual(a.residency, .cold, "setup: a is read again when it is selected")
        try FileManager.default.removeItem(at: files[0])

        state.openItems.select(a.id)
        state.openItems.restoreSelected()
        await state.openItems.settled()
        XCTAssertNotNil(a.readFailure)
        XCTAssertNotNil(state.errorMessage, "the agent door reads it")
        XCTAssertNil(state.panelProblem, "the centre says it")
        state.navigation.workspaceArea = .eels
        XCTAssertNotNil(state.panelProblem, "another room's centre says nothing of it")
        state.navigation.workspaceArea = .image

        state.presentRefusals(["c.txt is a .txt file."])
        XCTAssertNotNil(state.panelProblem, "the panel shows what the centre does not say")
        state.openItems.select(b.id)
        state.selectionDidChange()
        XCTAssertNotNil(state.panelProblem, "a message about no image of the list stays")

        state.openItems.select(a.id)
        state.openItems.restoreSelected()
        await state.openItems.settled()
        XCTAssertNotNil(state.problem)
        state.openItems.select(b.id)
        XCTAssertNil(state.panelProblem, "a's message does not stand over b, not for a moment")
        state.selectionDidChange()
        XCTAssertNil(state.errorMessage)

        // Closed with ⌘W instead of the screen's own button: the message goes with the image.
        state.openItems.select(a.id)
        state.openItems.restoreSelected()
        await state.openItems.settled()
        XCTAssertNotNil(state.problem)
        state.openItems.closeSelected()
        XCTAssertNil(state.panelProblem)
    }

    /// An open the person stopped is no error.
    @MainActor func testAStoppedOpenSaysNothing() {
        let state = AppState(launch: LaunchOptions(arguments: []))
        state.present(FileOpenFailure(CancellationError(), url: Self.missing))
        XCTAssertNil(state.problem)
        XCTAssertNil(state.errorMessage)
    }

    /// The refused files of one Open stand together, and the next Open takes the message away.
    @MainActor func testTheNextOpenTakesTheMessageAway() async {
        let state = AppState(launch: LaunchOptions(arguments: []))
        state.presentRefusals(["a.txt is a .txt file.", "b.doc is a .doc file."])
        XCTAssertEqual(state.problem?.title, "Electron Microscopy Studio can't open these files")
        XCTAssertEqual(state.problem?.reason, "a.txt is a .txt file.\nb.doc is a .doc file.")
        XCTAssertEqual(state.problem?.waysOut, [.chooseFile, .close])
        await state.open(urls: [DemoDocuments.latticeURL])?.value
        XCTAssertNil(state.problem)
    }

    /// The two files the journey presses the buttons on (RoomStatesJourney): the damaged one is refused by name with the ways out of a file,
    /// the large map is a whole one, so its open would end by itself.
    @MainActor func testTheJourneysFilesAreWhatTheyShouldBe() async throws {
        let state = AppState(launch: LaunchOptions(arguments: ["--demo-damaged-file"]))
        try await waitUntil("the damaged file to be refused", seconds: 30) { state.problem != nil }
        XCTAssertEqual(state.problem?.title, "Can't open damaged.dm4")
        XCTAssertEqual(state.problem?.waysOut.contains(.showInFiles), true)
        XCTAssertNotNil(state.problemActions[.showInFiles])

        let url = try await DemoDocuments.largeMapFile(rows: 3)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let map = OrientationMapSession()
        await map.open(url: url).value
        XCTAssertEqual(map.document?.map.pointCount, 6000)
    }

    /// The window has no error alert, and the panel hangs on the whole column, so a table that fills it does not hide the error.
    func testTheWindowShowsErrorsInAPanel() throws {
        XCTAssertFalse(try source("EMStudio/UI/ContentView.swift").contains("errorMessage"))
        let column = try source("EMStudio/UI/WorkspaceView.swift")
        let panel = try XCTUnwrap(column.range(of: ".problemPanel(")).lowerBound
        XCTAssertGreaterThan(panel, try XCTUnwrap(column.range(of: ".modifier(ResultsTrayHost())")).lowerBound, "outside the canvas")
        XCTAssertTrue(column.contains("topInset: LayoutPolicy.steadyRowHeight + 8 + LayoutPolicy.paneHeaderHeight"), "at the head, below the next step and the pane's header; RoomStatesJourney measures it against the zoom")
    }
}
