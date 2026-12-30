//
//  PanelDoorOnPadTests.swift
//  The iPad's panels, questions and refusals (`PanelDoorOnPad`, `PanelSheetOnPad`, `QuestionDoor`, `RefusalNoteOnPad`), in the iPad app's own
//  window: what the Mac's panels promise the actions holds here too. Each test names the change that turns it red.
//

#if !os(macOS)
import SwiftUI
import TEMSession
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import EMStudio

nonisolated final class PanelDoorOnPadTests: XCTestCase {
    @MainActor private var folder: URL!
    @MainActor private var windows: [UIWindow] = []
    @MainActor private var lastFolder: Data?

    @MainActor override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "panels-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        lastFolder = UserDefaults.standard.data(forKey: PanelFolders.key)
        UserDefaults.standard.removeObject(forKey: PanelFolders.key)
    }

    @MainActor override func tearDown() async throws {
        UserDefaults.standard.set(lastFolder, forKey: PanelFolders.key)
        for window in windows { window.isHidden = true }
        windows = []
        try? FileManager.default.removeItem(at: folder)
    }

    /// The state is read in a body, as in the app: read by the test itself, its changes reach no view.
    private struct Asking: View {
        let state: AppState
        var body: some View { Color.clear.asksBeforeClosing(state) }
    }

    /// A window of the test's own on the app's screen.
    @MainActor private func shownWindow(_ content: some View = Color.clear) throws -> UIWindow {
        let scene = try XCTUnwrap(PanelDoor.mainWindow?.windowScene, "the iPad app has a window")
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: content)
        window.isHidden = false
        windows.append(window)
        return window
    }

    @MainActor private func waitUntil(_ what: String, _ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(condition(), "never came: \(what)")
    }

    @MainActor private func run(on window: UIWindow) async throws -> PanelRun {
        try await waitUntil("the panel") { window.attachedSheet?.isBeingPresented == false }
        return try XCTUnwrap(window.attachedSheet as? PanelController).rootView.run
    }

    @MainActor private func press(_ index: Int, of alert: UIAlertController) {
        typealias Handler = @convention(block) (UIAlertAction) -> Void
        let action = alert.actions[index]
        let handler = unsafeBitCast(action.value(forKey: "handler") as AnyObject, to: Handler.self)
        alert.dismiss(animated: false) { handler(action) }
    }

    @MainActor private func panel(_ name: String = "Profile", in directory: URL? = nil) -> SavePanel {
        ExportPanels.savePanel(type: .commaSeparatedText, name: name, directory: directory, message: "The profile as a table.")
    }

    // MARK: Save

    /// Mutation: the door answers Cancel, or leaves `url` empty - red.
    @MainActor func testASavePanelGivesThePlaceAndTheNameWithItsExtension() async throws {
        let window = try shownWindow(), panel = panel(in: folder)
        async let answer = PanelDoor.present(panel, on: window)
        let run = try await run(on: window)
        XCTAssertEqual(run.folder, folder, "the app may write there, so nobody is asked for a folder")
        run.panel.nameFieldStringValue = " line 1/2 "
        run.confirm()
        let ended = await answer
        XCTAssertEqual(ended, .OK)
        XCTAssertEqual(panel.url, folder.appending(path: "line 1-2.csv"))
        XCTAssertNil(window.attachedSheet, "the next question finds the window free")
    }

    @MainActor func testAnExtensionIsNotAddedTwiceAndFollowsTheFormat() {
        let panel = panel("scan.v2")
        XCTAssertEqual(panel.fileName, "scan.v2.csv")
        panel.nameFieldStringValue = "scan.CSV"
        XCTAssertEqual(panel.fileName, "scan.CSV")
        panel.allowedContentTypes = [.pdf]
        XCTAssertEqual(panel.fileName, "scan.CSV.pdf")
        panel.allowedContentTypes = []
        panel.nameFieldStringValue = "scan.dm4.mactem.h5"
        XCTAssertEqual(panel.fileName, "scan.dm4.mactem.h5", "a session file keeps its whole name")
    }

    /// Mutation: a file that is there is overwritten without a word - red.
    @MainActor func testAFileThatIsThereIsReplacedOnlyAfterAYes() async throws {
        try Data("old".utf8).write(to: folder.appending(path: "Profile.csv"))
        let window = try shownWindow(), panel = panel(in: folder)
        async let answer = PanelDoor.present(panel, on: window)
        let run = try await run(on: window)
        run.confirm()
        XCTAssertTrue(run.asksToReplace)
        XCTAssertFalse(run.isOver)
        run.asksToReplace = false
        run.replace()
        let ended = await answer
        XCTAssertEqual(ended, .OK)
        XCTAssertEqual(panel.url?.lastPathComponent, "Profile.csv")
    }

    /// Without a folder the blue button asks Files for one and goes on with it; the folder's own button only changes it. The next panel starts
    /// there. Mutation: the picked folder is not remembered, or either button does the other's work - red.
    @MainActor func testTheFolderIsAskedForOnceAndRemembered() async throws {
        let suite = "panel-folders-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func started(_ panel: SavePanel) async -> (PanelRun, Task<PanelAnswer, Never>) {
            var made: PanelRun?
            let task = Task.immediate {
                await withCheckedContinuation {
                    made = PanelRun(panel: panel, pending: PendingAnswer($0, cancelled: .cancel), folders: PanelFolders(defaults: defaults))
                }
            }
            return (made!, task)
        }
        let first = panel()
        let (run, answer) = await started(first)
        XCTAssertNil(run.folder)
        XCTAssertEqual(run.offered, [.folder])
        run.confirm()
        XCTAssertTrue(run.isBrowsing)
        run.isBrowsing = false
        run.picked(.success(folder))
        XCTAssertTrue(run.isOver, "the folder was the last thing missing")
        run.gone()
        let ended = await answer.value
        XCTAssertEqual(ended, .OK)

        let (next, waiting) = await started(panel())
        XCTAssertEqual(next.folder?.standardizedFileURL.lastPathComponent, folder.lastPathComponent)
        next.browse()
        XCTAssertTrue(next.isBrowsing)
        next.picked(.success(folder))
        XCTAssertFalse(next.isOver, "another folder is not yet the export")
        next.cancel()
        next.gone()
        let cancelled = await waiting.value
        XCTAssertEqual(cancelled, .cancel)
    }

    // MARK: A rule, a file, a cancel

    @MainActor private final class OnlyHere: PanelRules {
        func panel(_ sender: Any, validate url: URL) throws {
            if url.lastPathComponent != "scan.csv" { throw NSError(domain: "t", code: 1, userInfo: [NSLocalizedDescriptionKey: "Keep the name."]) }
        }
    }

    /// Mutation: the delegate is not asked, or its sentence does not reach the sheet - red.
    @MainActor func testARuleKeepsThePanelUpAndSaysWhy() async throws {
        let window = try shownWindow(), panel = panel("other", in: folder), rule = OnlyHere()
        panel.delegate = rule
        async let answer = PanelDoor.present(panel, on: window)
        let run = try await run(on: window)
        run.confirm()
        XCTAssertEqual(run.refusal, "Keep the name.")
        XCTAssertFalse(run.isOver)
        run.panel.nameFieldStringValue = "scan"
        run.confirm()
        XCTAssertNil(run.refusal)
        let ended = await answer
        XCTAssertEqual(ended, .OK)
        withExtendedLifetime(rule) {}
    }

    @MainActor func testAnOpenPanelGivesWhatFilesGave() async throws {
        let window = try shownWindow(), panel = OpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        async let answer = PanelDoor.present(panel, on: window)
        let run = try await run(on: window)
        XCTAssertEqual(run.offered, [.folder])
        run.picked(.success(folder))
        let ended = await answer
        XCTAssertEqual(ended, .OK)
        XCTAssertEqual(panel.url, folder)
    }

    /// A panel that goes without a button is Cancel, and the action does not hang. Mutation: `viewDidDisappear` ends nothing and the pending
    /// answer has no `deinit` - never ends.
    @MainActor func testAPanelThatGoesAwayIsCancel() async throws {
        let window = try shownWindow(), panel = panel(in: folder)
        async let answer = PanelDoor.present(panel, on: window)
        _ = try await run(on: window)
        window.rootViewController?.dismiss(animated: false)
        let ended = await answer
        XCTAssertEqual(ended, .cancel)
        XCTAssertNil(panel.url)
    }

    @MainActor func testAWindowThatCanShowNothingIsCancel() async throws {
        let scene = try XCTUnwrap(PanelDoor.mainWindow?.windowScene)
        let empty = UIWindow(windowScene: scene)
        let ended = await PanelDoor.present(panel(in: folder), on: empty)
        XCTAssertEqual(ended, .cancel)
    }

    /// A room's own sheet is no obstacle. Mutation: the panel is presented by the window's root, which shows a sheet already - Cancel, red.
    @MainActor func testAPanelGoesOverARoomsOwnSheet() async throws {
        let window = try shownWindow(), panel = panel(in: folder)
        window.rootViewController?.present(UIHostingController(rootView: Text("Settings")), animated: false)
        XCTAssertNil(window.attachedSheet, "a room's sheet asks nothing")
        async let answer = PanelDoor.present(panel, on: window)
        try await run(on: window).confirm()
        let ended = await answer
        XCTAssertEqual(ended, .OK)
    }

    // MARK: Questions

    /// Mutation: the index is counted from another end, or the destructive button takes Return - red.
    @MainActor func testAQuestionGivesTheButtonThatEndedIt() async throws {
        let window = try shownWindow()
        for (index, wanted) in [(0, true), (1, false)] {
            async let answer = SessionPanels.confirm(title: "Replace?", detail: "It is gone then.", action: "Replace", on: window)
            try await waitUntil("the alert") { window.attachedSheet?.isBeingPresented == false }
            let alert = try XCTUnwrap(window.attachedSheet as? UIAlertController)
            XCTAssertEqual(alert.title, "Replace?")
            XCTAssertEqual(alert.message, "It is gone then.")
            XCTAssertEqual(alert.actions.map(\.title), ["Replace", "Cancel"])
            XCTAssertEqual(alert.actions.map(\.style), [.destructive, .cancel])
            XCTAssertNil(alert.preferredAction, "Return does not destroy")
            press(index, of: alert)
            let given = await answer
            XCTAssertEqual(given, wanted)
        }
    }

    @MainActor func testAQuestionThatGoesAwayIsCancel() async throws {
        let window = try shownWindow()
        async let answer = SessionPanels.confirm(title: "Replace?", detail: "", action: "Replace", on: window)
        try await waitUntil("the alert") { window.attachedSheet?.isBeingPresented == false }
        window.rootViewController?.dismiss(animated: false)
        let given = await answer
        XCTAssertFalse(given)
    }

    /// The question before files close comes up on the state's own window, and Cancel keeps them. Mutation: `asksBeforeClosing` does not name the
    /// window, or does not follow the request - red.
    @MainActor func testTheQuestionBeforeClosingIsAskedOnTheStatesOwnWindow() async throws {
        let state = AppState()
        let window = try shownWindow(Asking(state: state))
        try await waitUntil("the state's window") { state.sheetWindow?() === window }
        state.closeRequest = CloseRequest(items: [], keeping: nil, question: "2 marks are not saved.", canSave: true)
        try await waitUntil("the question") { window.attachedSheet?.isBeingPresented == false }
        let alert = try XCTUnwrap(window.attachedSheet as? UIAlertController)
        XCTAssertEqual(alert.title, state.closeRequest?.title)
        let cancel = try XCTUnwrap(alert.actions.firstIndex { $0.style == .cancel })
        press(cancel, of: alert)
        try await waitUntil("the answer") { state.closeRequest == nil }
    }

    // MARK: The whole export, and a refusal

    /// An action of the Mac app, unchanged, writes its file on iPad.
    @MainActor func testAnExportOfTheMacAppWritesItsFile() async throws {
        let state = AppState()
        let window = try shownWindow(Asking(state: state))
        try await waitUntil("the state's window") { state.sheetWindow?() === window }
        ExportPanels.exportText(ExportTextFile(text: "d,I\n1,2\n", name: "Rings", type: .commaSeparatedText, fileExtension: "csv", source: nil,
                                               message: "The rings as a table."), appState: state)
        let run = try await run(on: window)
        run.picked(.success(folder))
        try await waitUntil("the status line") { state.statusText == "Exported Rings.csv" }
        XCTAssertEqual(try String(contentsOf: folder.appending(path: "Rings.csv"), encoding: .utf8), "d,I\n1,2\n")
    }

    /// Mutation: `refuse` says nothing, or a second refusal is written over the first - red.
    @MainActor func testARefusedActionSaysWhyOnce() throws {
        let window = try shownWindow()
        func notes() -> [UIView] { window.subviews.filter { $0 is RefusalNote.Host } }
        RefusalNote.show(ExportPanels.stillWriting, on: window)
        RefusalNote.show(ExportPanels.windowIsAsking, on: window)
        XCTAssertEqual(notes().count, 1)
        window.layoutIfNeeded()
        let note = try XCTUnwrap(notes().first)
        XCTAssertGreaterThan(note.bounds.height, 40)
        XCTAssertTrue(window.bounds.contains(note.frame), "\(note.frame) in \(window.bounds)")
        XCTAssertGreaterThan(note.frame.minY, window.bounds.midY, "at the lower edge")
        XCTAssertLessThanOrEqual(note.frame.maxY, window.bounds.maxY - 60 - 16, "over the frame's bottom line, not on it")
        XCTAssertFalse(note.isUserInteractionEnabled, "a touch goes to what is under it")
        XCTAssertGreaterThan(RefusalNote.duration(of: ExportPanels.stillWriting), .seconds(3.9))
    }
}
#endif
