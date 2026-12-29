//
//  AppWindowsTests.swift
//  The app's windows as their states (`AppWindows`, one file per window, 2026-11-10): the front window is the one last brought
//  forward; a window closed with marks not saved is parked and comes back with the next window, one with nothing to lose is let
//  go; the quit question names what every window, open or parked, would lose; the launch's documents go to the first window only;
//  a window's state is made once (`LazyAppState`); a batch is split one file per window, a second file gets a tab of its own, the
//  last-session record covers every window. The planted fixture (Fixtures/planted-2d.dm4) is copied per test.
//

import AppKit
import SwiftUI
import XCTest
import ImagoCore
import ShellLayout
@testable import EMStudio
import TEMCore
import TEMSession

nonisolated final class AppWindowsTests: XCTestCase {

    private func plantedCopy(named name: String) throws -> URL {
        let source = try XCTUnwrap(Bundle(for: AppWindowsTests.self).url(forResource: "planted-2d", withExtension: "dm4"),
                                   "planted-2d.dm4 is not in the test bundle")
        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("mactem-windows-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(name)
        try FileManager.default.copyItem(at: source, to: url)
        return url
    }

    /// A window's state with one file open and one distance drawn on it: its marks are not saved.
    @MainActor private func dirtyState(named name: String) async throws -> AppState {
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.open(urls: [try plantedCopy(named: name)])?.value
        let item = try XCTUnwrap(state.openItems.selected)
        let image = try XCTUnwrap(item.session.image, "the file is read")
        XCTAssertNil(item.measurements.add(ImageMark(kind: .distance, points: [ImagePoint(x: 1, y: 1), ImagePoint(x: 4, y: 3)]), on: image))
        return state
    }

    /// File > Open with the only window minimised (#762, the 2.1.1 walk): the minimised window is still on screen and takes the action,
    /// so no second, empty window opens; with every window closed one does. Red before: Open… opened a window whenever none
    /// was focused.
    @MainActor func testAMenuActionWithTheOnlyWindowMinimisedOpensNoSecondWindow() throws {
        let windows = AppWindows()
        XCTAssertTrue(windows.menuActionNeedsNewWindow, "no window: the action opens one")
        let minimised = AppState(launch: LaunchOptions(arguments: []))
        windows.enroll(minimised)
        XCTAssertFalse(windows.menuActionNeedsNewWindow, "a minimised window never disappeared: it takes the action itself")
        windows.withdraw(minimised)
        XCTAssertTrue(windows.menuActionNeedsNewWindow, "the window closed: the action opens one again")

        let root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
        let app = try String(contentsOf: root.appendingPathComponent("EMStudio/App/EMStudioApp.swift"), encoding: .utf8)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        XCTAssertTrue(app.contains("menuRelay.request(action) if windows.menuActionNeedsNewWindow { openWindow(id: \"image\") }"),
                      "the File menu opens a window for its action only when none is on screen")
    }

    /// A new window opens at 1440 × 900 (review of 2026-11-26): at the shell's 1280 × 800 the two-panel rooms drew 350 pt pictures in
    /// mostly empty panes. The size is the app's own; ShellLayout's stays the other app's. Red before: the window group's default size
    /// was `LayoutPolicy.datasetWindowIdealSize`.
    @MainActor func testANewWindowOpensAt1440By900() throws {
        XCTAssertEqual(LayoutPolicy.windowDefaultSize, CGSize(width: 1440, height: 900))
        let root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
        let app = try String(contentsOf: root.appendingPathComponent("EMStudio/App/EMStudioApp.swift"), encoding: .utf8)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        XCTAssertTrue(app.contains(".defaultSize(width: LayoutPolicy.windowDefaultSize.width, height: LayoutPolicy.windowDefaultSize.height)"),
                      "the window group opens at the app's size")
        XCTAssertFalse(app.contains("datasetWindowIdealSize"), "not at the shell's")
    }

    /// Red under: the front window staying the first one; a closed front window still named as front.
    @MainActor func testTheFrontWindowIsTheOneLastBroughtForward() {
        let windows = AppWindows()
        let a = AppState(launch: LaunchOptions(arguments: [])), b = AppState(launch: LaunchOptions(arguments: []))
        XCTAssertNil(windows.front)
        windows.enroll(a)
        windows.enroll(b)
        XCTAssertTrue(windows.front === b)
        windows.bringForward(a)
        XCTAssertTrue(windows.front === a)
        windows.enroll(a)
        XCTAssertEqual(windows.onScreen.count, 2, "a window that appears again is not listed twice")
        windows.withdraw(a)
        XCTAssertTrue(windows.front === b, "the front window closed: the one left is in front")
        windows.withdraw(b)
        XCTAssertNil(windows.front)
        XCTAssertTrue(windows.parked.isEmpty, "windows with nothing to lose are let go")
    }

    /// Red under: a window closed with unsaved marks released (its marks lost); the parked state not handed to the next window;
    /// the quit question leaving a parked window out.
    @MainActor func testAWindowClosedWithUnsavedMarksIsParkedAndComesBack() async throws {
        let windows = AppWindows()
        let dirty = try await dirtyState(named: "a.dm4")
        let clean = AppState(launch: LaunchOptions(arguments: []))
        windows.enroll(dirty)
        windows.enroll(clean)
        XCTAssertEqual(windows.quitQuestion, "The marks on “a.dm4” are not saved to its session file.")
        windows.withdraw(dirty)
        XCTAssertEqual(windows.parked.count, 1)
        XCTAssertEqual(windows.quitQuestion, "The marks on “a.dm4” are not saved to its session file.", "a parked window is still asked about")
        var made = 0
        let next = windows.stateForNewWindow { made += 1; return AppState(launch: LaunchOptions(arguments: [])) }
        XCTAssertTrue(next === dirty, "the next window takes the parked one over")
        XCTAssertEqual(made, 0)
        XCTAssertTrue(windows.parked.isEmpty)
        let fresh = windows.stateForNewWindow { made += 1; return AppState(launch: LaunchOptions(arguments: [])) }
        XCTAssertFalse(fresh === dirty)
        XCTAssertEqual(made, 1)
    }

    /// A window closed with nothing to lose lets go of its file at once; one with unsaved marks keeps it. Red before (12 Nov memgraph): the
    /// closed window's state, kept alive by SwiftUI's scene list, still selected its item and held the 375 MB SEM TIFF's 1.5 GB of pixels.
    @MainActor func testAWindowClosedWithNothingToLoseLetsGoOfItsFile() async throws {
        let windows = AppWindows()
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.open(urls: [try plantedCopy(named: "clean.dm4")])?.value
        let item = try XCTUnwrap(state.openItems.selected)
        let presentation = item.presentation, session = item.session
        XCTAssertNotNil(session.image)
        windows.enroll(state)
        windows.windowWillClose(state)
        windows.withdraw(state)
        XCTAssertTrue(state.openItems.items.isEmpty)
        XCTAssertNil(state.openItems.selected, "the closed window selects nothing")
        XCTAssertNil(session.image, "the image is let go even while its session is held")
        XCTAssertNil(presentation.canvas, "the canvas too")

        let dirty = try await dirtyState(named: "dirty.dm4")
        windows.enroll(dirty)
        windows.windowWillClose(dirty)
        windows.withdraw(dirty)
        XCTAssertNotNil(dirty.openItems.selected?.session.image, "a window parked for its unsaved marks keeps its file")
    }

    /// Red under: two windows' files not both named.
    @MainActor func testTheQuitQuestionNamesEveryWindowsFiles() async throws {
        let windows = AppWindows()
        windows.enroll(try await dirtyState(named: "a.dm4"))
        windows.enroll(try await dirtyState(named: "b.dm4"))
        XCTAssertEqual(windows.quitQuestion, "The marks on “a.dm4” and “b.dm4” are not saved to their session files.")
        XCTAssertNil(AppWindows().quitQuestion)
    }

    /// Red under: a second window opening the launch's demo again; a second window losing the UI-testing flag or the export folder.
    @MainActor func testTheLaunchDocumentsGoToTheFirstWindowOnly() {
        let windows = AppWindows()
        let launch = LaunchOptions(arguments: ["--ui-testing", "--demo-fixture", "--open", "/tmp/a.dm4", "--appearance", "light", "--export-dir", "out"])
        XCTAssertEqual(windows.launchOptionsForNewWindow(launch), launch)
        let second = windows.launchOptionsForNewWindow(launch)
        XCTAssertFalse(second.demoImage)
        XCTAssertTrue(second.openFiles.isEmpty)
        XCTAssertTrue(second.isUITesting)
        XCTAssertEqual(second.appearance, "light")
        XCTAssertEqual(second.exportDirectoryName, "out")
        XCTAssertEqual(second.exportDirectory, launch.exportDirectory)
    }

    /// A Finder open goes to the window in front; with none on screen it waits for the window it brings up, once. Red under: the
    /// batch dropped with no window, or handed over twice.
    @MainActor func testAFinderOpenGoesToTheFrontWindowOrWaitsForOne() async throws {
        let windows = AppWindows()
        let url = try plantedCopy(named: "a.dm4")
        windows.deliver(urls: [url])
        XCTAssertEqual(windows.takeWaitingURLs(), [url])
        XCTAssertNil(windows.takeWaitingURLs())
        let a = AppState(launch: LaunchOptions(arguments: [])), b = AppState(launch: LaunchOptions(arguments: []))
        windows.enroll(a)
        windows.enroll(b)
        windows.bringForward(a)
        windows.deliver(urls: [url])
        await a.lastOpen?.value
        XCTAssertEqual(a.openItems.items.map(\.url), [url])
        XCTAssertTrue(b.openItems.items.isEmpty)
        XCTAssertNil(windows.takeWaitingURLs())
    }

    /// SwiftUI brings up a window for a Finder open though the one in front holds no file (#1463: `open -g -n` the app, then `open -g -a` a file).
    /// The file goes to the window that was there and the new one closes. Red before: the new window took the file, and the first stayed as an empty tab.
    @MainActor func testAWindowBroughtUpForAnOpenBesideAnEmptyOneCloses() async throws {
        let windows = AppWindows()
        var done: [String] = []
        func window(_ name: String) -> AppState {
            let state = AppState(launch: LaunchOptions(arguments: []))
            windows.enroll(state)
            state.showWindow = { done.append("show \(name)") }
            state.closeWindow = { done.append("close \(name)") }
            return state
        }
        // Two opens in one breath bring up a window each; both close.
        let first = window("first"), extra = window("extra"), another = window("another")
        let a = try plantedCopy(named: "a.dm4")
        windows.openArrived(in: extra)
        windows.openArrived(in: another)
        windows.openArrived(in: another)   // a third open reaches the same window: it closes once
        windows.deliver(urls: [a])
        await first.lastOpen?.value
        XCTAssertEqual(first.openItems.items.map(\.url), [a])
        XCTAssertTrue(extra.openItems.items.isEmpty)
        XCTAssertEqual(done, ["show first", "close extra", "close another"])
        XCTAssertTrue(windows.front === first)
        windows.withdraw(extra)
        windows.withdraw(another)

        // The window in front holds a file: the one brought up keeps the next, though an empty window stands behind.
        done = []
        let behind = window("behind")
        windows.bringForward(first)
        let second = window("second")
        let b = try plantedCopy(named: "b.dm4")
        windows.openArrived(in: second)
        windows.deliver(urls: [b])
        await second.lastOpen?.value
        XCTAssertEqual(second.openItems.items.map(\.url), [b])
        XCTAssertTrue(behind.openItems.items.isEmpty)
        XCTAssertEqual(done, [])

        // A window that has been there a while is the person's own: it takes the file, and none closes.
        windows.bringForward(behind)
        let own = window("own")
        windows.openArrived(in: own, at: .now + AppWindows.broughtUpWithin + .seconds(1))
        let c = try plantedCopy(named: "c.dm4")
        windows.deliver(urls: [c])
        await own.lastOpen?.value
        XCTAssertEqual(own.openItems.items.map(\.url), [c])
        XCTAssertEqual(done, [])

        // The two places that tell the registry.
        let root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
        func source(_ path: String) throws -> String {
            try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        XCTAssertTrue(try source("EMStudio/App/EMStudioApp.swift").contains(".onOpenURL { windows.openArrived(in: appState) OpenURLRelay.shared.add([$0]) }"))
        XCTAssertTrue(try source("EMStudio/App/WindowTabbing.swift").contains("state?.closeWindow = { [weak window] in window?.close() }"))
    }

    /// One file per window: an empty window takes a batch's first file and each other file gets a tab; a window that holds a file,
    /// or has an Open on its way in, takes none but the files it holds already. Red under: a batch of three in one window; a file
    /// the window holds opened a second time in a tab.
    func testABatchIsSplitOneFilePerWindow() {
        func url(_ name: String) -> URL { URL(fileURLWithPath: "/tmp/mactem-per-window/\(name)") }
        let a = url("a.dm4"), b = url("b.dm4"), c = url("c.dm4")
        let empty = OpenBatch.perWindow([a, b, c], held: [], windowIsTaken: false)
        XCTAssertEqual(empty.here, [a])
        XCTAssertEqual(empty.elsewhere, [b, c])
        let taken = OpenBatch.perWindow([b, c], held: [a.standardizedFileURL.path], windowIsTaken: true)
        XCTAssertEqual(taken.here, [])
        XCTAssertEqual(taken.elsewhere, [b, c])
        let again = OpenBatch.perWindow([a, b], held: [a.standardizedFileURL.path], windowIsTaken: true)
        XCTAssertEqual(again.here, [a], "a file the window holds is selected there, not opened in a tab")
        XCTAssertEqual(again.elsewhere, [b])
    }

    /// A second file opened into a window that holds one asks for a new window and waits for it as its own batch; a file another
    /// window holds comes forward there and no window is asked for; a state no window shows takes everything, as before. Red under:
    /// both files as rows of one window; a window opened for a file that is open already.
    @MainActor func testAFileOpenedIntoATakenWindowGetsATabOfItsOwn() async throws {
        let windows = AppWindows()
        var asked = 0
        windows.openWindow = { asked += 1 }
        let a = try plantedCopy(named: "a.dm4"), b = try plantedCopy(named: "b.dm4"), c = try plantedCopy(named: "c.dm4")
        let first = AppState(launch: LaunchOptions(arguments: []))
        windows.enroll(first)
        await first.open(urls: [a, b])?.value
        XCTAssertEqual(first.openItems.items.map(\.url), [a], "the window keeps one file")
        XCTAssertEqual(asked, 1)
        // The window the app opened for b: it takes b's batch, as `ImageWindow` does when it appears.
        let second = AppState(launch: LaunchOptions(arguments: []))
        windows.enroll(second)
        await second.open(urls: try XCTUnwrap(windows.takeWaitingURLs()))?.value
        XCTAssertEqual(second.openItems.items.map(\.url), [b])
        XCTAssertNil(windows.takeWaitingURLs())
        XCTAssertEqual(asked, 1)

        var shown = 0
        first.showWindow = { shown += 1 }
        second.open(urls: [a])
        await first.lastOpen?.value
        XCTAssertEqual(asked, 1, "a is open in the first window: no new window")
        XCTAssertEqual(shown, 1, "its window comes forward")
        XCTAssertEqual(second.openItems.items.map(\.url), [b])

        await second.open(urls: [c])?.value   // a new file is looked at before its tab is made (`tabsChecked`)
        XCTAssertEqual(asked, 2)
        XCTAssertEqual(windows.takeWaitingURLs(), [c])

        let alone = AppState(launch: LaunchOptions(arguments: []))
        await alone.open(urls: [a, b])?.value
        XCTAssertEqual(alone.openItems.items.map(\.url), [a, b], "a state no window shows takes the whole batch")
    }

    /// A file the routing refuses gets no tab: it is named in the alert of the window it was opened from, and no window is asked for,
    /// so no empty tab is left behind. A good file beside it still gets its tab. Red before: a tab asked for each file of the batch,
    /// the refused one left empty with its alert.
    @MainActor func testARefusedFileGetsNoTabOfItsOwn() async throws {
        let windows = AppWindows()
        var asked = 0
        windows.openWindow = { asked += 1 }
        let a = try plantedCopy(named: "a.dm4"), b = try plantedCopy(named: "b.dm4")
        let junk = a.deletingLastPathComponent().appendingPathComponent("notes.xyz")
        try Data("hello".utf8).write(to: junk)
        let first = AppState(launch: LaunchOptions(arguments: []))
        windows.enroll(first)
        await first.open(urls: [a, junk, b])?.value
        XCTAssertEqual(first.openItems.items.map(\.url), [a])
        XCTAssertEqual(asked, 1, "one tab, for b")
        XCTAssertEqual(windows.takeWaitingURLs(), [b])
        XCTAssertNil(windows.takeWaitingURLs())
        XCTAssertEqual(first.errorMessage, "notes.xyz is not a format Electron Microscopy Studio opens (or its extension and its first bytes disagree).")

        // A window that holds a file, and only a refused one opened: the alert, no tab.
        first.errorMessage = nil
        await first.open(urls: [junk])?.value
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(first.errorMessage, "notes.xyz is not a format Electron Microscopy Studio opens (or its extension and its first bytes disagree).")
    }

    /// A launch restores no window: a restored window came back empty (its file is read only when the person asks, File > Reopen Last
    /// Session) or had its Finder open handed back by a path the sandbox does not grant. Red before: `.automatic` for a person's launch.
    func testALaunchRestoresNoWindow() throws {
        let root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
        let app = try String(contentsOf: root.appendingPathComponent("EMStudio/App/EMStudioApp.swift"), encoding: .utf8)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let scene = try XCTUnwrap(app.components(separatedBy: "WindowGroup(AppName.display, id: \"image\")").last?.components(separatedBy: ".commands").first)
        XCTAssertTrue(scene.contains(".restorationBehavior(.disabled)"), scene)
        XCTAssertFalse(scene.contains(".automatic"), scene)
    }

    /// The last-session record covers every window on screen, in their order, and drops a closed window's file. Red under: the
    /// record holding only the file of the window that changed last.
    @MainActor func testTheLastSessionRecordCoversEveryWindow() async throws {
        let windows = AppWindows()
        let session = LastSession()
        let a = try plantedCopy(named: "a.dm4"), b = try plantedCopy(named: "b.dm4")
        let first = AppState(launch: LaunchOptions(arguments: []), lastSession: session)
        let second = AppState(launch: LaunchOptions(arguments: []), lastSession: session)
        windows.enroll(first)
        windows.enroll(second)
        await first.open(urls: [a])?.value
        await second.open(urls: [b])?.value
        XCTAssertEqual(session.current?.files.map(\.path), [a.standardizedFileURL.path, b.standardizedFileURL.path])
        XCTAssertEqual(session.current?.selectedPath, b.standardizedFileURL.path)
        windows.withdraw(second)
        XCTAssertEqual(session.current?.files.map(\.path), [a.standardizedFileURL.path])
    }

    /// An Open still sniffing its file when its window closes brings nothing into the closed window's state, and the last-session
    /// record keeps the windows on screen (#925). Red before: the file loaded into a state no window shows, and the record was
    /// written from that state alone.
    @MainActor func testAnOpenWhoseWindowClosedLoadsNothingAndKeepsTheRecord() async throws {
        let windows = AppWindows()
        let session = LastSession()
        let a = try plantedCopy(named: "a.dm4"), b = try plantedCopy(named: "b.dm4"), late = try plantedCopy(named: "late.dm4")
        let first = AppState(launch: LaunchOptions(arguments: []), lastSession: session)
        let second = AppState(launch: LaunchOptions(arguments: []), lastSession: session)
        let third = AppState(launch: LaunchOptions(arguments: []), lastSession: session)
        for state in [first, second, third] { windows.enroll(state) }
        await first.open(urls: [a])?.value
        await second.open(urls: [b])?.value
        let opening = try XCTUnwrap(third.open(urls: [late]))
        windows.windowWillClose(third)
        windows.withdraw(third)
        await opening.value
        XCTAssertTrue(third.openItems.items.isEmpty, "the closed window's state holds no file")
        XCTAssertTrue(third.heldFiles.isEmpty)
        XCTAssertEqual(session.current?.files.map(\.path), [a.standardizedFileURL.path, b.standardizedFileURL.path])
    }

    /// A window that comes up with a file from `openInTabs` has a place beside the window that asked, given once; a file another window holds asks
    /// for none. Red under: the new window left a window of its own (driven 2026-11-10); every new window, New Window too, made a tab.
    @MainActor func testOnlyAWindowOpenedForAFileIsMadeATab() async throws {
        let windows = AppWindows()
        windows.openWindow = {}
        func newWindow() async -> AppState {
            let state = AppState(launch: LaunchOptions(arguments: []))
            await windows.handWaiting(to: state)?.value
            return state
        }
        let own = await newWindow()
        XCTAssertNil(own.tabRequest, "File > New Window and a restored window stay windows of their own")
        let a = try plantedCopy(named: "a.dm4"), b = try plantedCopy(named: "b.dm4")
        let first = AppState(launch: LaunchOptions(arguments: []))
        windows.enroll(first)
        await first.open(urls: [a, b])?.value
        let second = await newWindow()
        XCTAssertTrue(second.tabRequest?.asker === first, "b's window is a tab beside a")
        let third = await newWindow()
        XCTAssertNil(third.tabRequest, "once")
        await first.open(urls: [a])?.value
        let fourth = await newWindow()
        XCTAssertNil(fourth.tabRequest, "a is open here: no window, no tab")
    }

    /// Real windows, on screen before their view enters them, as SwiftUI brings them up.
    @MainActor private final class TabbedWindows {
        let windows = AppWindows()
        private(set) var opened: [(window: NSWindow, state: AppState)] = []
        /// The tabs of the first window, as the places of their windows in `opened`: the files' order when they stand right.
        var tabs: [Int?] { (opened[0].window.tabGroup?.windows ?? [opened[0].window]).map { tab in opened.firstIndex { $0.window === tab } } }
        var front: Int? { opened.firstIndex { $0.window === opened[0].window.tabGroup?.selectedWindow } }

        /// The first window, and `files` asked for by it, each with a window on screen whose view has not entered it.
        init(files: Int) {
            bringUp()
            enter(0)
            windows.openWindow = { [weak self] in self?.bringUp() }
            windows.openInTabs((0..<files).map { URL(fileURLWithPath: "/nowhere/\($0).dm4") }, from: opened[0].state)
        }

        private func bringUp() {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled, .closable, .resizable],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.tabbingIdentifier = "files-opened-at-once"
            // Only the test makes tabs, also on a Mac set to "Prefer tabs: Always".
            window.tabbingMode = .disallowed
            window.orderFront(nil)
            window.tabbingMode = .automatic
            opened.append((window, AppState(launch: LaunchOptions(arguments: []))))
        }

        /// The view enters its window.
        func enter(_ at: Int) {
            opened[at].window.contentView = NSHostingView(rootView: WindowTabbing(state: opened[at].state, windows: windows))
            opened[at].window.contentView?.layoutSubtreeIfNeeded()
            windows.enroll(opened[at].state)
        }

        /// The window takes its file.
        func take(_ at: Int) { windows.handWaiting(to: opened[at].state) }

        func wait(forTabs count: Int, front: Int) async throws {
            for _ in 0..<200 where tabs.count != count || self.front != front { try await Task.sleep(for: .milliseconds(10)) }
        }

        func wait(for order: [Int], front: Int) async throws {
            for _ in 0..<200 where tabs != order || self.front != front { try await Task.sleep(for: .milliseconds(10)) }
        }

        func close() { for (window, _) in opened { window.close() } }
    }

    /// Three files opened at once: the second and the third window both become tabs of the window that asked, in the files' order, though the second
    /// one finds the third in front when it looks for its place (#1496). Red under: a new window joins the frontmost other one, which left the
    /// first alone and made a second window of the other two.
    @MainActor func testFilesOpenedAtOnceAreTabsOfTheWindowThatAsked() async throws {
        let app = TabbedWindows(files: 2)
        defer { app.close() }
        for at in 1...2 { app.enter(at) }
        for at in 1...2 { app.take(at) }
        try await app.wait(forTabs: 3, front: 2)
        XCTAssertEqual(app.tabs, [0, 1, 2], "one window, the tabs in the files' order")
        XCTAssertEqual(app.front, 2)
    }

    /// The windows of one open come up in any order, and a window may have its file before its view is in place: the tabs stand in the files' order,
    /// the last in front. Red before: the view that entered its window first took the first place, whatever file it got (1, 3, 2, on the Mac 29 Dec).
    @MainActor func testTabsStandInTheFilesOrderWhicheverWindowIsReadyFirst() async throws {
        let app = TabbedWindows(files: 3)
        defer { app.close() }
        app.enter(3)
        app.enter(2)
        for at in 1...3 { app.take(at) }
        try await app.wait(forTabs: 3, front: 3)
        XCTAssertEqual(app.tabs, [0, 2, 3])
        app.enter(1)
        try await app.wait(forTabs: 4, front: 3)
        XCTAssertEqual(app.tabs, [0, 1, 2, 3])
        XCTAssertEqual(app.front, 3)
    }

    /// A tab's place does not hang on the tab shown when it comes: here the person is back on the first. Red before: it came right behind that one.
    @MainActor func testATabsPlaceIsNotTheShownTabs() async throws {
        let app = TabbedWindows(files: 2)
        defer { app.close() }
        app.enter(1)
        app.take(1)
        try await app.wait(forTabs: 2, front: 1)
        app.opened[0].window.makeKeyAndOrderFront(nil)
        app.enter(2)
        app.take(2)
        try await app.wait(forTabs: 3, front: 2)
        XCTAssertEqual(app.tabs, [0, 1, 2])
    }

    /// With "Prefer tabs: Always" the system makes the windows tabs before the app does, where it likes: they move to the files' order. Red before: a
    /// window that was a tab already stayed where it was.
    @MainActor func testWindowsTheSystemMadeTabsMoveToTheFilesOrder() async throws {
        let app = TabbedWindows(files: 2)
        defer { app.close() }
        app.opened[0].window.addTabbedWindow(app.opened[2].window, ordered: .above)
        app.opened[0].window.addTabbedWindow(app.opened[1].window, ordered: .below)
        XCTAssertEqual(app.tabs, [1, 0, 2])
        for at in 1...2 { app.enter(at) }
        for at in 1...2 { app.take(at) }
        try await app.wait(forTabs: 3, front: 2)
        XCTAssertEqual(app.tabs, [0, 1, 2])
    }

    /// The system also shows each tab it makes, so the tab shown is one of the new windows when it looks for its place. Red before: that window took its
    /// asker for closed and stayed where it was.
    @MainActor func testATabTheSystemShowsStillFindsItsPlace() async throws {
        let app = TabbedWindows(files: 3)
        defer { app.close() }
        for at in 1...3 {
            app.opened[at - 1].window.addTabbedWindow(app.opened[at].window, ordered: .above)
            app.opened[at].window.makeKeyAndOrderFront(nil)
        }
        XCTAssertEqual(app.front, 3)
        for at in 1...3 { app.enter(at) }
        for at in [3, 1, 2] { app.take(at) }
        try await app.wait(for: [0, 3, 1, 2], front: 2)
        XCTAssertEqual(app.tabs, [0, 3, 1, 2])
        XCTAssertEqual(app.front, 2, "the last file")
    }

    /// The same with one file and another window on screen: the tab stands right already and stays. Mutation: a shown tab counted as no asker and the
    /// window in front taken as its host, which moved it into that other window.
    @MainActor func testATabTheSystemShowsStaysWithTheWindowThatAsked() async throws {
        let app = TabbedWindows(files: 1), other = TabbedWindows(files: 0)
        defer { app.close(); other.close() }
        app.opened[0].window.addTabbedWindow(app.opened[1].window, ordered: .above)
        app.opened[1].window.makeKeyAndOrderFront(nil)
        app.enter(1)
        XCTAssertNotNil(app.opened[1].state.joinTabs, "or the window below is not asked to join")
        app.take(1)
        await Task { @MainActor in }.value   // behind the join's own task, which `take` put on the main queue
        XCTAssertEqual(app.tabs, [0, 1])
        XCTAssertEqual(app.front, 1)
        XCTAssertEqual(other.tabs, [0])
    }

    /// A launch with three `--open` files: the first window asks for the tabs of the other two, and then looks for what waits, as every new window does.
    /// It takes neither. Red before: it took the second file, and the window made for it stayed empty.
    @MainActor func testTheWindowThatAskedDoesNotTakeWhatItAskedFor() throws {
        let windows = AppWindows(), first = AppState(launch: LaunchOptions(arguments: [])), second = AppState(launch: LaunchOptions(arguments: []))
        windows.enroll(first)
        windows.openWindow = {}
        windows.openInTabs([URL(fileURLWithPath: "/nowhere/b.dm4")], from: first)
        XCTAssertNil(windows.handWaiting(to: first))
        XCTAssertNil(first.tabRequest)
        XCTAssertNotNil(windows.handWaiting(to: second))
        XCTAssertTrue(second.tabRequest?.asker === first)
    }

    /// Where a tab goes: behind what the same window asked for earlier, in this open or one before; right behind the asker when it is the first; before
    /// the later ones when the asker has closed; at the end when nothing says more.
    @MainActor func testATabStandsBehindWhatTheSameWindowAskedForEarlier() {
        let asker = AppState(launch: LaunchOptions(arguments: [])), other = AppState(launch: LaunchOptions(arguments: []))
        func request(_ open: Int, _ place: Int, by state: AppState? = nil) -> AppWindows.TabRequest {
            AppWindows.TabRequest(asker: state ?? asker, open: open, place: place)
        }
        XCTAssertEqual(AppWindows.tabPlace(of: request(1, 0), among: [nil, nil], asker: 0), 1, "the first: right behind the asker")
        XCTAssertEqual(AppWindows.tabPlace(of: request(2, 1), among: [nil, request(1, 0), request(2, 0), request(2, 2)], asker: 0), 3, "between its neighbours")
        XCTAssertEqual(AppWindows.tabPlace(of: request(1, 0), among: [nil, request(2, 0)], asker: 0), 1, "two opens, the second one's window came up first")
        XCTAssertEqual(AppWindows.tabPlace(of: request(3, 0), among: [nil, request(1, 0, by: other), nil], asker: 0), 1, "another window's tabs don't count")
        XCTAssertEqual(AppWindows.tabPlace(of: request(1, 0), among: [nil, request(1, 1)], asker: nil), 1, "the asker is gone, the later file is there")
        XCTAssertEqual(AppWindows.tabPlace(of: request(1, 0), among: [nil, nil], asker: nil), 2)
        XCTAssertEqual(AppWindows.tabInFront(of: request(2, 0), among: [nil, request(2, 2), request(2, 1), request(3, 0)]), 1, "the last file of the open")
        XCTAssertNil(AppWindows.tabInFront(of: request(2, 2), among: [nil, request(2, 1), request(3, 0)]))
    }

    /// What a closed window held comes back in a window of its own: not as a tab beside the one that once asked, and free to take what it asked for itself.
    @MainActor func testAWindowThatComesBackIsNoTab() async throws {
        let windows = AppWindows(), asker = AppState(launch: LaunchOptions(arguments: [])), closed = try await dirtyState(named: "a.dm4")
        for state in [asker, closed] { windows.enroll(state) }
        closed.tabRequest = AppWindows.TabRequest(asker: asker, open: 1)
        windows.openWindow = {}
        windows.openInTabs([URL(fileURLWithPath: "/nowhere/b.dm4")], from: closed)
        windows.withdraw(closed)
        XCTAssertTrue(windows.stateForNewWindow { AppState(launch: LaunchOptions(arguments: [])) } === closed)
        XCTAssertNil(closed.tabRequest)
        XCTAssertNotNil(windows.handWaiting(to: closed), "the file it asked for is not left waiting")
    }

    /// Quitting closes every window: the record keeps them all. Red under: the record left with the last window's file (driven
    /// 2026-11-10: Reopen Last Session brought back one of two files).
    @MainActor func testQuittingKeepsEveryWindowInTheLastSession() async throws {
        let windows = AppWindows()
        let session = LastSession()
        let a = try plantedCopy(named: "a.dm4"), b = try plantedCopy(named: "b.dm4")
        let first = AppState(launch: LaunchOptions(arguments: []), lastSession: session)
        let second = AppState(launch: LaunchOptions(arguments: []), lastSession: session)
        windows.enroll(first)
        windows.enroll(second)
        await first.open(urls: [a])?.value
        await second.open(urls: [b])?.value
        windows.isTerminating = true
        windows.withdraw(first)
        windows.withdraw(second)
        XCTAssertEqual(session.current?.files.map(\.path), [a.standardizedFileURL.path, b.standardizedFileURL.path])
    }

    /// Red under: a state built before it is asked for, or built twice.
    @MainActor func testAWindowsStateIsMadeOnce() {
        var made = 0
        let holder = LazyAppState { made += 1; return AppState(launch: LaunchOptions(arguments: [])) }
        XCTAssertFalse(holder.isBuilt)
        XCTAssertEqual(made, 0)
        let first = holder.state
        XCTAssertTrue(holder.state === first)
        XCTAssertEqual(made, 1)
        XCTAssertTrue(holder.isBuilt)
    }
}
