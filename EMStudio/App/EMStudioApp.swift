// Adapted from mac4DSTEM (mac4DSTEM/App/mac4DSTEMApp.swift).
import ShellHelp
import ShellLayout
import TEMCore
import ShellControls
import SwiftUI
import AppKit
import TEMSession
import ShellEDXModel
import ShellSpectroscopy

/// Finder integration stays in App/; the window and its controls stay SwiftUI.
@MainActor enum DatasetLocationActions {
    static func reveal(url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

private struct FocusedAppStateKey: FocusedValueKey {
    typealias Value = AppState
}

extension FocusedValues {
    var appState: AppState? {
        get { self[FocusedAppStateKey.self] }
        set { self[FocusedAppStateKey.self] = newValue }
    }
}

/// The focused image window's own close (`DismissWindowAction` called in that window): with several windows, File > Close Window
/// closes the one in front, which a dismiss by the scene's id does not name.
struct CloseWindowAction {
    let close: @MainActor () -> Void
}

private struct FocusedCloseWindowKey: FocusedValueKey {
    typealias Value = CloseWindowAction
}

extension FocusedValues {
    var closeImageWindow: CloseWindowAction? {
        get { self[FocusedCloseWindowKey.self] }
        set { self[FocusedCloseWindowKey.self] = newValue }
    }
}

/// A window, one of several (one file per window, 2026-11-10, as mac4DSTEM's dataset windows): each has its own `AppState`, made on
/// the first read in `body` and never again (`LazyAppState`). The app knows its windows through `AppWindows`: which is in front (a
/// Finder open goes there), what quitting would lose over all of them, and a window closed with marks the app could not keep, whose state is
/// parked there and shown again by the next window, so closing a window loses nothing (the single window's promise, ADR 007).
private struct ImageWindow: View {
    /// A File-menu action asked for while no window was focused (`MenuActionRelay`).
    let menuRelay: MenuActionRelay
    let windows: AppWindows
    @State private var holder: LazyAppState
    private var appState: AppState { holder.state }
    /// This window is the active one: it is then the app's front window (`AppWindows.bringForward`).
    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openWindow) private var openWindow
    /// The window's undo manager, handed to the state so the agent door's removals can be undone (#1268).
    @Environment(\.undoManager) private var undoManager

    init(menuRelay: MenuActionRelay, windows: AppWindows, recents: RecentFiles, lastSession: LastSession, workStore: WorkStore?) {
        self.menuRelay = menuRelay
        self.windows = windows
        _holder = State(initialValue: LazyAppState {
            windows.stateForNewWindow {
                AppState(launch: windows.launchOptionsForNewWindow(), recents: recents, lastSession: lastSession, workStore: workStore)
            }
        })
    }

    /// The scheme `--appearance` forces (a journey's light-mode screenshot), else nil: the system's.
    private static func colorScheme(_ name: String?) -> ColorScheme? {
        switch name { case "light": .light; case "dark": .dark; default: nil }
    }

    var body: some View {
        ContentView()
            .environment(appState)
            .preferredColorScheme(Self.colorScheme(appState.launch.appearance))
            .focusedSceneValue(\.appState, appState)
            .focusedSceneValue(\.closeImageWindow, CloseWindowAction { dismissWindow() })
            // The app's windows know this one while it is on screen; a window closed with something to lose is parked (`AppWindows`).
            .onAppear {
                // The action alone, not this view: a closure that reads `openWindow` captures the view and, through its state, the
                // window's `AppState`, which the app-lifetime `AppWindows` would then keep with its files after the window closed (#617).
                let open = openWindow
                windows.openWindow = { open(id: "image") }
                windows.enroll(appState)
                appState.undoManager = undoManager
                // The agent door (Settings > Agents) lists this window, and opens when it was left on.
                MacTEMAgentDoor.start(with: appState)
                // The launch's other `--open` files, each in a tab of its own (one file per window).
                if !appState.launchFilesForTabs.isEmpty {
                    windows.openInTabs(appState.launchFilesForTabs)
                    appState.launchFilesForTabs = []
                }
            }
            // A window opened for a file joins the tabs of the one that asked (`WindowTabbing`, AppKit). The tab's title is the window's (`AppState.windowTitle`).
            .background(WindowTabbing(state: appState, windows: windows))
            .onChange(of: undoManager.map(ObjectIdentifier.init)) { appState.undoManager = undoManager }
            .onDisappear {
                windows.withdraw(appState)
                MacTEMAgentDoor.withdraw(appState)
            }
            .onChange(of: appearsActive) { _, active in if active { windows.bringForward(appState) } }
            // Info.plist declares CFBundleDocumentTypes, which puts macTEM in Finder's "Open With" — this is
            // the handler that requires. It gets only the FIRST file of a multi-file open; `AppDelegate` gets
            // the rest, and the relay rebuilds the batch.
            .onOpenURL {
                windows.openArrived(in: appState)
                OpenURLRelay.shared.add([$0])
            }
            .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
            // The minimum sits ABOVE ContentView: `WindowFillingLayout` answers a finite proposal with itself.
            .frame(minWidth: LayoutPolicy.datasetWindowMinimumSize.width,
                   minHeight: LayoutPolicy.datasetWindowMinimumSize.height)
            // "Open…" chosen with no window focused opened this one; a `.task`, so the content's own
            // request observer exists before the action fires. The relay's handler is set here too, which
            // delivers a Finder open that arrived before the window did, and the delegate's hook for the quit question. Both go
            // through the app's windows: a batch opens in the window in front, the question is asked over all of them.
            .task {
                OpenURLRelay.shared.handler = { [windows] in windows.deliver(urls: $0) }
                AppDelegate.windows = windows
                windows.handWaiting(to: appState)
                if let action = menuRelay.take() { MenuActionRelay.run(action, in: appState) }
            }
            // A window that was minimised, not closed, does not run its `.task` again; `take` runs an action once.
            .onChange(of: menuRelay.requestCount) {
                if let action = menuRelay.take() { MenuActionRelay.run(action, in: appState) }
            }
            // A close of files with unsaved marks waits for the answer (`AppState.requestClose`), asked as a sheet here.
            .onChange(of: appState.closeRequest) { _, request in
                if let request { SessionPanels.askToClose(request, appState: appState) }
            }
            .onChange(of: appState.roomCloseRequest) { _, request in
                if let request { SessionPanels.askToCloseRoom(request, appState: appState) }
            }
            // File > Reopen Last Session's record follows what the window holds: a file opened or closed, a room's document read in or
            // closed, the selection and the room (`AppState.recordLastSession`, which saves only a changed record).
            .onChange(of: appState.lastSessionState) { appState.recordLastSession() }
    }
}

private struct ImageCommands: Commands {
    @FocusedValue(\.appState) private var appState
    @FocusedValue(\.closeImageWindow) private var closeImageWindow
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openURL) private var openURL
    let menuRelay: MenuActionRelay
    /// The app's windows: a menu action with no window focused goes to a minimised one before a new one opens (#762).
    let windows: AppWindows
    /// File > Open Recent's list, the app's, not the focused window's: the menu lists it with no window focused too.
    let recents: RecentFiles
    /// File > Reopen Last Session's record, the app's for the same reason.
    let lastSession: LastSession

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            // A window per file: an empty one to open a file in, also as a tab (the system's Window > Merge All Windows and tab bar).
            Button("New Window") { openWindow(id: "image") }
                .keyboardShortcut("n", modifiers: .command)
            // A simulated pattern with no measured one, in the Diffraction room (#788): as Open…, with no window focused it opens
            // one and the simulation there (`MenuActionRelay`); a window that holds a file gives it a tab of its own.
            Button("New Simulation") { perform(.newSimulation) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(!MenuActionRelay.isEnabled(
                    hasFocusedWindow: appState != nil,
                    blocked: appState?.imageSession.isLoading == true))
            // With no window focused it opens one and runs there (`MenuActionRelay`), so it is enabled then too.
            Button("Open…") { perform(.openImage) }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(!MenuActionRelay.isEnabled(
                    hasFocusedWindow: appState != nil,
                    blocked: appState?.imageSession.isLoading == true))
            // The last eight files opened (`RecentFiles`), two of one name told apart by their folders. As Open…, with no window
            // focused it opens the window and the file there (`MenuActionRelay`).
            Menu("Open Recent") {
                ForEach(recents.entries) { entry in
                    Button(recents.title(of: entry)) { perform(.openRecent(entry)) }
                }
                Divider()
                Button("Clear Menu") { recents.clear() }
            }
            .disabled(recents.entries.isEmpty || !MenuActionRelay.isEnabled(
                hasFocusedWindow: appState != nil,
                blocked: appState?.imageSession.isLoading == true))
            // The files, the selected one and the room the last launch had open (`LastSession`), listed only when that launch left a
            // record (mac4DSTEM's Reopen ⇧⌘O). Offered, never opened at launch: a mapped multi-GB file must not load before the person
            // asks. As Open…, with no window focused it opens the window and runs there (`MenuActionRelay`).
            if lastSession.previous != nil {
                Button("Reopen Last Session") { perform(.reopenLastSession) }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                    .disabled(!MenuActionRelay.isEnabled(
                        hasFocusedWindow: appState != nil,
                        blocked: appState?.imageSession.isLoading == true))
            }
            // The macOS term (ADR 011); no key of its own. It acts on the document the room shows (`DocumentTarget`): the selected
            // file in the image rooms, as the row's menu does, the dataset, the map or the spectrum image in theirs.
            Button("Show in Finder") {
                if let url = appState?.documentURL { DatasetLocationActions.reveal(url: url) }
            }
            .disabled(appState?.documentURL == nil)
        }
        // Replaces the system's Close (⌘W), which would close the window: ⌘W closes the document the room shows (`DocumentTarget`),
        // "Close File" in every room (#1349), and ⇧⌘W the window (the owner, ADR 007); with nothing shown
        // ⌘W closes the window, as the system's would. Close is the part of the Save group that SwiftUI exposes. An image with
        // unsaved marks asks first (`requestClose`).
        CommandGroup(replacing: .saveItem) {
            let close = CloseCommand.close(imageWindowFocused: appState != nil, shown: appState?.documentTarget)
            Button(close.closeTitle) { runClose(close) }
                .keyboardShortcut("w", modifiers: .command)
                .disabled(close == .unavailable)
            let closeWindow = CloseCommand.closeWindow(imageWindowFocused: appState != nil)
            Button("Close Window") { runClose(closeWindow) }
                .keyboardShortcut("w", modifiers: [.command, .shift])
                .disabled(closeWindow == .unavailable)
            // A step's result, not the file: the map an Indexing run handed to Maps (#1349).
            Button("Discard Indexing Map") { appState?.discardIndexingMap() }
                .disabled(appState?.showsIndexingMap != true)
            // The file as it opened, without the work done on it (#1378); it asks first.
            Button("Start Over…") { appState?.requestStartOver() }
                .disabled(appState?.canStartOver != true)
        }
        CommandGroup(replacing: .sidebar) {
            Button(appState?.navigation.panels.sidebarIsVisible == true ? "Hide Sidebar" : "Show Sidebar") {
                appState?.navigation.panels.toggleSidebar()
            }
            .keyboardShortcut("s", modifiers: [.command, .control])
            Button(appState?.navigation.panels.inspectorIsVisible == true ? "Hide Inspector" : "Show Inspector") {
                appState?.navigation.panels.showInspectorPane.toggle()
            }
            // The one key, also the toolbar button's (`InspectorToggleButton`): Opt-Cmd-I, as Mac apps with an inspector
            // have it (HIG, Keyboards). It was Ctrl-Cmd-I here and a hidden Opt-Cmd-0 on the button.
            .keyboardShortcut("i", modifiers: [.command, .option])
            // The bottom area's two standing tabs (#1313): Results (⌘5, the key its workspace had) and Output; each opens the area on its tab
            // and shuts it when that tab is in front.
            // On wherever the bottom area has a document to sit under, the pane's own rule: an image, or the EDS, EELS, Patterns,
            // Indexing or Maps room's document with no image open (`ProcessAreaDocuments`).
            Button(appState?.showsProcessPane(ResultsTrayState.paneID) == true ? "Hide Results" : "Show Results") {
                appState?.toggleProcessPane(ResultsTrayState.paneID)
            }
            .keyboardShortcut("5", modifiers: .command)
            .disabled(appState?.processAreaHasDocument != true)
            Button(appState?.showsProcessPane(.output) == true ? "Hide Output" : "Show Output") {
                appState?.toggleProcessPane(.output)
            }
            .keyboardShortcut("l", modifiers: [.command, .control])
            .disabled(appState?.processAreaHasDocument != true)
            // The Diffraction room's crystal pane beside the pattern (#789); on in that room only (the bottom bar's toggle is #921).
            let diffractionView = appState?.navigation.workspaceArea == .diffraction ? appState?.openItems.selected?.diffractionView : nil
            // As the section's switch: off while the pane is hidden, and in the parts of the room that have no crystal pane.
            let showsCrystalPane = diffractionView?.showsCrystal == true && appState.map { DiffractionPart.showsCrystalPane($0.diffractionPart) } == true
            Button(diffractionView?.showsCrystal == true ? "Hide Crystal" : "Show Crystal") {
                diffractionView?.showsCrystal.toggle()
            }
            .disabled(diffractionView == nil)
            Toggle("Crystal in Perspective", isOn: Binding(get: { diffractionView?.showsCrystalInPerspective == true },
                                                           set: { diffractionView?.showsCrystalInPerspective = $0 }))
                .disabled(!showsCrystalPane)
        }
        CommandMenu("Image") {
            // The Image room's measuring tools (V1-5), ⌃⌘1…4: a Toggle each, so the chosen tool carries the menu's
            // checkmark and a chosen one cannot be switched off (the strip beside the picture is the same state).
            // Always listed, so the menu is never empty (HIG, Menus: disable an item that does not apply, never hide it).
            // Outside the Image room they are disabled and carry no key: the EDS room's region tools take ⌃⌘0…4 there
            // (Workspace menu), and two items in the menu bar never share a key. With no image open, disabled.
            let inImageRoom = appState?.navigation.workspaceArea == .image
            ForEach(ImageRoomTools.Tool.allCases) { tool in
                Toggle(tool.title, isOn: Binding(get: { appState?.imageRoomTools.tool == tool },
                                                 set: { if $0 { appState?.imageRoomTools.tool = tool } }))
                    .keyboardShortcut(inImageRoom ? KeyboardShortcut(KeyEquivalent(tool.shortcutDigit), modifiers: [.command, .control]) : nil)
                    .disabled(!inImageRoom || appState?.hasImage != true)
            }
        }
        CommandMenu("Workspace") {
            // ⌘1…⌘4 go to the workspaces (`WorkspaceGroup`), as the sidebar lists them; a workspace's parts are its submenu, as they are
            // the section under it in the sidebar. The file decides: a workspace or a part with no data for what is open is disabled.
            ForEach(WorkspaceGroup.allCases) { group in
                Button("Go to \(group.title)") { appState?.movingRoom { appState?.selectWorkspaceGroup(group) } }
                    .keyboardShortcut(KeyEquivalent(group.shortcutDigit), modifiers: .command)
                    .disabled(appState.map { $0.workspaceUnavailableReason(group) != nil } ?? true)
            }
            // The rooms of the workspace in front, one after the other, on the system's next and previous tab keys (Safari, Finder,
            // Xcode): disabled where the workspace has no other room with data, so the key is never dead.
            // In Diffraction and Imaging they go through the steps (#1044, #1345), Calibrate to Thickness, Measure to FFT.
            Button("Show Next Room") { appState?.movingRoom { appState?.showNeighbour(forward: true) } }
                .keyboardShortcut("]", modifiers: [.command, .shift])
                .disabled(appState?.canShowNeighbour(forward: true) != true)
            Button("Show Previous Room") { appState?.movingRoom { appState?.showNeighbour(forward: false) } }
                .keyboardShortcut("[", modifiers: [.command, .shift])
                .disabled(appState?.canShowNeighbour(forward: false) != true)
            Divider()
            ForEach(WorkspaceGroup.allCases.filter(\.hasParts)) { group in
                Menu(group.title) {
                    // Imaging lists its steps (#1345), as the sidebar does.
                    ForEach(group == .imaging ? appState?.imagingSteps ?? ImagingStep.steps(.measured) : []) { step in
                        Button(step.title) { appState?.movingRoom { appState?.selectImagingStep(step) } }
                            .disabled(appState.map { $0.imagingStepUnavailableReason(step) != nil } ?? true)
                    }
                    ForEach(group == .imaging ? [] : group.parts) { area in
                        Button(area.title) { appState?.movingRoom { appState?.selectWorkspace(area) } }
                            .disabled(appState.map { $0.roomUnavailableReason(area) != nil } ?? true)
                    }
                }
            }
            Divider()
            // The room's verb (⌘R), titled with it, as mac4DSTEM's Run Current Task: on only when the toolbar's button can run it, so ⌘R
            // is never a dead key. The button keeps its own ⌘↩.
            Button(RoomPrimaryAction.runTitle(appState)) { if let appState { RoomPrimaryAction.runActive(appState) } }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(!RoomPrimaryAction.canRun(appState.flatMap { RoomPrimaryAction.current($0) }))
            // The room's Stop (the toolbar's verb turns into Cancel while a run is in flight; this is its key). While the shown room is
            // idle it stops the run of another room the toolbar shows, and says which ("Stop Indexing").
            Button(appState.map { RoomPrimaryAction.stopTitle($0) } ?? "Stop") { if let appState { RoomPrimaryAction.stopActive(appState) } }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(appState.map { !RoomPrimaryAction.canStop($0) } ?? true)
            // The EDS room's region tools and Pin Region from the keyboard, as mac4DSTEM's Analysis menu lists them: in the menu
            // only while that room shows a spectrum image (the strip beside the maps is the pointer's way).
            if let appState, appState.navigation.workspaceArea == .edx, appState.edx.hasImage {
                Divider()
                Button("Select Tool") { appState.edxRoom.tool = .pointer }
                    .keyboardShortcut("0", modifiers: [.command, .control])
                Button("Rectangle Region Tool") { appState.edxRoom.tool = .rectangle }
                    .keyboardShortcut("1", modifiers: [.command, .control])
                Button("Ellipse Region Tool") { appState.edxRoom.tool = .ellipse }
                    .keyboardShortcut("2", modifiers: [.command, .control])
                Button("Polygon Region Tool") { appState.edxRoom.tool = .polygon }
                    .keyboardShortcut("3", modifiers: [.command, .control])
                Button("Line Tool") { appState.edxRoom.tool = .line }
                    .keyboardShortcut("4", modifiers: [.command, .control])
                Button("Pin Region") { appState.edx.pinRegion() }
                    .disabled(appState.edx.selectedPin != nil)
            }
        }
        // The Help menu (#753, `HelpMenuLinks`): the documentation on the website in place of the system's Help book item (which would
        // only say help is unavailable), the tutorials, the example data and the release notes, then Support, Send Feedback… and
        // Report a Problem… (EMSuiteUI's report window).
        CommandGroup(replacing: .help) {
            Button(HelpMenuLinks.help.title) { openURL(HelpMenuLinks.help.url) }
                .keyboardShortcut("?", modifiers: .command)
            ForEach(HelpMenuLinks.guides) { link in
                Button(link.title) { openURL(link.url) }
            }
            Divider()
            ForEach(HelpMenuLinks.contact) { link in
                Button(link.title) { openURL(link.url) }
            }
            Button("Report a Problem…") { openWindow(id: FeedbackWindow.id) }
            Divider()
        }
        // Generated documents for someone with no microscope file at hand, App Review first (macTEM#105, DemoData.swift).
        CommandGroup(after: .help) {
            // As Open…: with no window focused it opens one and the document there (`MenuActionRelay`).
            Menu("Open Demo Data") {
                ForEach(DemoDocument.allCases) { demo in
                    Button(demo.title) { perform(.openDemo(demo)) }
                }
            }
            .disabled(!MenuActionRelay.isEnabled(
                hasFocusedWindow: appState != nil,
                blocked: appState?.imageSession.isLoading == true))
            // The app's citation and the room in front's references (#828).
            Button("How to Cite") { openWindow(id: HowToCiteWindow.id) }
        }
    }

    private func perform(_ action: MenuAction) {
        if let appState {
            MenuActionRelay.run(action, in: appState)
        } else {
            // A minimised window takes the request itself; only with none on screen does a window open for it (#762).
            menuRelay.request(action)
            if windows.menuActionNeedsNewWindow { openWindow(id: "image") }
        }
    }

    /// File > Close and Close Window (`CloseCommand`): the shown document or the image window.
    private func runClose(_ command: CloseCommand) {
        switch command {
        case .document(let target): appState?.requestCloseDocument(target)
        case .imageWindow: closeImageWindow?.close()
        case .unavailable: break
        }
    }
}

@main
struct EMStudioApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    /// The app's windows, as their states (`AppWindows`): each window makes its own `AppState`.
    @State private var windows = AppWindows()
    /// Open Recent's list and the last session's record are the app's, shared by every window: the ones kept in UserDefaults, except
    /// for a UI-testing launch, which keeps them in memory and leaves a person's alone.
    @State private var recents = EMStudioApp.isUITesting ? RecentFiles() : RecentFiles.stored()
    @State private var lastSession = EMStudioApp.isUITesting ? LastSession() : LastSession.stored()
    // File-menu actions asked for while no window is focused (`MenuActionRelay`): read by the commands, taken
    // by the window they open.
    @State private var menuRelay = MenuActionRelay()
    #if SPARKLE
    // The website download's updater (App/SoftwareUpdate.swift, #583); the App Store build has none.
    @State private var softwareUpdate = SoftwareUpdate()
    #endif
    private static let isUITesting = LaunchOptions().isUITesting
    /// The work kept for each file (#1378), one store for every window; none for a UI-testing launch, whose files open as new. Brought
    /// within its capacity once per launch.
    private static let workStore: WorkStore? = {
        guard !isUITesting, let store = WorkStore.standard() else { return nil }
        Task { await offMainActor { store.prune() } }
        return store
    }()

    /// What Report a Problem names: the support page, the project's address and repository, and which build this is.
    static var helpLinks: HelpLinks {
        #if SPARKLE
        let channel = DistributionChannel.website
        #elseif DEBUG
        let channel = DistributionChannel.development
        #else
        let channel = DistributionChannel.appStore
        #endif
        return HelpLinks(appName: AppName.display, support: URL(string: "https://mac4dstem.com/support.html")!,
                         destination: FeedbackDestination(address: "mail@mac4dstem.com", repository: "EMSuite/Electron-Microscopy-Studio"),
                         channel: channel)
    }

    var body: some Scene {
        WindowGroup(AppName.display, id: "image") {
            ImageWindow(menuRelay: menuRelay, windows: windows, recents: recents, lastSession: lastSession, workStore: Self.workStore)
        }
            .handlesExternalEvents(matching: ["*"])
            .defaultLaunchBehavior(.presented)
            // Not restored: a window comes back without its file (a file is never read before the person asks: File > Reopen Last
            // Session, through bookmarks), so a restored window was an empty tab, and one restored from a Finder open had the open
            // handed to it again by path, which the sandbox does not grant: refused, with an empty tab (driven 2026-11-11). A launch
            // presents one window (`defaultLaunchBehavior`).
            .restorationBehavior(.disabled)
            // The app's own opening size (`LayoutPolicy.windowDefaultSize`), larger than the shell's.
            .defaultSize(width: LayoutPolicy.windowDefaultSize.width,
                         height: LayoutPolicy.windowDefaultSize.height)
            .windowStyle(.titleBar)
            .windowToolbarStyle(.unified)
            .commands {
                ImageCommands(menuRelay: menuRelay, windows: windows, recents: recents, lastSession: lastSession)
                // File > Save to Session (V1-2), listed before the export group so it sits above its Divider.
                SessionCommands()
                // File > Export Image… and Export Profile… (V1-10), their own `Commands` (`ExportCommands.swift`).
                ExportCommands()
                // View > Zoom In, Zoom Out, Zoom to Fit (⌘+ ⌘− ⌘0) on the pane that publishes its zoom (control placement §6).
                ZoomCommands()
                #if SPARKLE
                SoftwareUpdateCommands(update: softwareUpdate)   // Microscopy Studio > Check for Updates…
                #endif
            }
        // Settings (⌘,): Images, Agents and, in the website download, Software Update (`SettingsWindow`).
        Settings {
            SettingsWindow()
                #if SPARKLE
                .environment(softwareUpdate)
                #endif
        }
        // Report a Problem (EMSuiteUI's ShellHelp): the report and its diagnostics summary, sent from the person's own mail app or
        // browser; the welcome canvas opens it after a crash (#801). Never opened at launch.
        FeedbackWindow(Self.helpLinks)
            // Not a Window-menu item: it sat there after Move & Resize (#1032). Help > Report a Problem… opens it (#753).
            .commandsRemoved()
        // Help > How to Cite (#828); never opened at launch.
        HowToCiteWindow(windows: windows)
    }
}
