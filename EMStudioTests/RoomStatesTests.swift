//
//  RoomStatesTests.swift
//  What the window says while a file opens, when a room has none and when something went wrong (plan 2.22): the name of the file on its
//  way, one next step for an empty room, and an error as a panel in the window that stays until it is answered, in place of an alert.
//  Red before: the sessions knew only that they were opening, not what; and every error was a modal alert titled without the file.
//

import ShellStates
import TEMBase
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

    /// The window has no error alert, and the panel stands over the science, not over the status line and the tables.
    func testTheWindowShowsErrorsInAPanel() throws {
        XCTAssertFalse(try source("EMStudio/UI/ContentView.swift").contains("errorMessage"))
        XCTAssertTrue(try source("EMStudio/UI/WorkspaceView.swift").contains(".problemPanel("))
    }
}
