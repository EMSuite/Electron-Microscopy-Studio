//
//  AppWindows.swift
//  Role: the app's windows, as their states: one `AppState` per window (one file per window, 2026-11-10, as mac4DSTEM has one
//        dataset per window), and what the app must know across them. Three jobs, all plain bookkeeping with no science:
//          1. the window a Finder open or a File-menu action goes to (`front`: the window last brought forward);
//          2. the question at quit, over every window (`quitQuestion`);
//          3. nothing is lost by closing a window: a window closed with marks the app could not keep, or with a room
//             still working, is PARKED, not released, and the next window made takes it over (`stateForNewWindow`). The single
//             window made the same promise by keeping its state on the app (ADR 007); with several windows the registry keeps it.
//             A window closed with nothing to lose lets go of its files at once.
//        The launch arguments' documents (`--demo-…`, `--open`) open in the first window only (`launchOptionsForNewWindow`).
//        One file per window: a file opened into a window that holds one already gets a tab of its own (`openInTabs`).
//

import Foundation
import Observation
import ShellEDXModel
import TEMSession

/// Files opened as new (the agent door's `open_file` with `fresh`): nothing done on them earlier comes back, and what is done now is not
/// kept. A file is on the list from the door's call until it is closed, or its open failed; one only Maps shows, whose work is not
/// kept, stays on it.
@MainActor
final class FreshOpens {
    private var paths: Set<String> = []

    private static func path(_ url: URL) -> String { url.resolvingSymlinksInPath().standardizedFileURL.path }

    var isEmpty: Bool { paths.isEmpty }
    func contains(_ url: URL) -> Bool { paths.contains(Self.path(url)) }
    func insert(_ url: URL) { paths.insert(Self.path(url)) }
    func remove(_ url: URL) { paths.remove(Self.path(url)) }
}

@MainActor
@Observable
final class AppWindows {
    /// The windows on screen, in the order they appeared.
    private(set) var onScreen: [AppState] = []
    /// Windows closed with something to lose, oldest first: kept until a new window takes them over, or the quit question is answered.
    private(set) var parked: [AppState] = []
    /// The window last brought forward; nil when none is open.
    private(set) weak var front: AppState?
    /// A File-menu action chosen with no window focused needs a new window only when none is on screen. A minimised window is
    /// still on screen (it never disappeared) and takes the action itself (`MenuActionRelay`, its `requestCount` watch); a new
    /// window as well came up empty beside it (#762, the 2.1.1 walk: ⌘O with the only window minimised).
    var menuActionNeedsNewWindow: Bool { onScreen.isEmpty }
    /// The launch arguments' documents have gone to a window.
    @ObservationIgnored private var launchDocumentsTaken = false
    /// The batches waiting for a window, oldest first, each taken by one new window (`takeWaitingURLs`): a Finder open that arrived
    /// with no window on screen, and each file that gets a tab of its own (`openInTabs`). Observed: an image's Edit section is off while its
    /// copy waits here (`AppState.isMaking`).
    private var waiting: [(open: WaitingOpen, tab: TabRequest?)] = []

    /// What a new window takes when it comes up: a batch of files, or a generated demo that has no file (the EDS and EELS spectrum
    /// images, asked for in a window that holds another document, #1212).
    enum WaitingOpen: Equatable {
        case files([URL])
        case demo(DemoDocument)
        /// An image the app made from an open one: a series' sum, an edited copy.
        case made(MadeDocument)
    }
    /// Opens another window of the scene (SwiftUI's `openWindow`, handed over by a window on screen: only a view has it). Nil until
    /// a window has appeared; files then open in the window they were given to (`canOpenTabs`).
    @ObservationIgnored var openWindow: (() -> Void)?
    var canOpenTabs: Bool { openWindow != nil }
    /// A window asked for as a tab, and the window it belongs to: the one that asked, not whichever is in front when it comes up. Of three files
    /// opened at once the second one's window found the third's in front, and the two left the first alone (#1496).
    /// `open` numbers the opens, `place` the files of one: the tabs of one asker stand in that order, whichever window comes up first (`tabPlace`). It
    /// waits with its file and goes to a window together with it (`handWaiting`): taken apart, a window had one file's place and the other's picture
    /// (tabs 1, 3, 2). A window from File > New Window or a restored launch has none.
    struct TabRequest {
        weak var asker: AppState?
        var open = 0
        var place = 0

        /// Asked for before `other` by the same window: an earlier open, or an earlier file of the same one.
        func isBefore(_ other: TabRequest) -> Bool { asker === other.asker && (open, place) < (other.open, other.place) }
    }
    @ObservationIgnored private var opens = 0
    /// Files the agent door opens as new, whichever window takes them.
    @ObservationIgnored let freshOpens = FreshOpens()
    /// When a window came up, and the one in front until then.
    private struct Arrival {
        let time: ContinuousClock.Instant
        weak var before: AppState?
    }
    @ObservationIgnored private var arrivals: [ObjectIdentifier: Arrival] = [:]
    /// The windows that came up with the Finder open now on its way (`openArrived`), and the one in front until the first of them.
    @ObservationIgnored private var broughtUp: [AppState] = []
    @ObservationIgnored private weak var frontBefore: AppState?
    /// A window that gets an open event this soon after it came up was brought up for it.
    static let broughtUpWithin = Duration.seconds(1)
    /// The app is quitting (`AppDelegate`): the windows closing on the way out leave the last-session record as it is, so it keeps
    /// every window's files, not the last one's (driven 2026-11-10: Reopen Last Session brought back one of two files).
    @ObservationIgnored var isTerminating = false

    /// A window appeared (or came back): it is known, and it is the front one.
    func enroll(_ state: AppState) {
        parked.removeAll { $0 === state }
        if !onScreen.contains(where: { $0 === state }) {
            onScreen.append(state)
            arrivals[ObjectIdentifier(state)] = Arrival(time: .now, before: front)
        }
        state.windows = self
        state.freshOpens = freshOpens
        state.windowClosed = false
        front = state
    }

    /// A window was brought forward.
    func bringForward(_ state: AppState) {
        guard onScreen.contains(where: { $0 === state }) else { return }
        front = state
    }

    /// A window closed: parked when closing it would lose something (`AppState.quitQuestion`), released otherwise.
    func withdraw(_ state: AppState) {
        state.work.flush()
        onScreen.removeAll { $0 === state }
        arrivals[ObjectIdentifier(state)] = nil
        state.windows = nil
        state.showWindow = nil
        state.closeWindow = nil
        state.joinTabs = nil
        state.sheetWindow = nil
        if front === state { front = onScreen.last }
        if state.quitQuestion != nil, !parked.contains(where: { $0 === state }) { parked.append(state) }
        // The last-session record follows the windows still on screen; with none left it keeps what the last one held. Not while
        // quitting: every window closes then, and the record must keep them all.
        if !isTerminating { (front ?? onScreen.last)?.recordLastSession() }
    }

    /// The window really closed (AppKit's `willClose`, from `WindowTabbing`; not a tab moving behind another): a state with nothing to
    /// lose lets go of its files now, as the header promises. SwiftUI keeps a closed window's state alive in its scene list (12 Nov
    /// memgraph after closing the 375 MB SEM TIFF's tab: the 1.5 GB pixels <- ImagePresentation <- OpenItem <- OpenItems.selected <-
    /// AppState <- AppWindows.openWindow's context), so a state left holding them keeps them for the app's life. A state parked for
    /// what it would lose keeps everything; nothing is released while the app quits.
    func windowWillClose(_ state: AppState) {
        state.windowCloses += 1
        state.rippleScaleQuestion?.finish(nil)   // the Open that waits for it ends
        // Before the question: a write that fails now is one it must know of.
        state.work.flush()
        guard !isTerminating, state.quitQuestion == nil else { return }
        state.windowClosed = true
        state.releaseFiles()
    }

    /// Each file in a tab of its own (one file per window): a file a window on screen holds already comes forward there, not read
    /// twice; every other waits as a batch of one for the window opened for it (`takeWaitingURLs`). The system makes that window a
    /// tab of the one that asked, or, with none named, of the one in front now (`WindowTabbing`).
    func openInTabs(_ urls: [URL], from asker: AppState? = nil) {
        let asker = asker ?? front   // read once: each window that comes up is the front one
        opens += 1
        for (place, url) in urls.enumerated() {
            if let holder = holder(of: url) {
                holder.open(urls: [url])
                holder.showWindow?()
            } else if let openWindow {
                waiting.append((.files([url]), TabRequest(asker: asker, open: opens, place: place)))
                openWindow()
            }
        }
    }

    /// The window on screen that holds `url` already, by its standardised path; nil when none does.
    func holder(of url: URL) -> AppState? {
        let path = url.standardizedFileURL.path
        return onScreen.first { $0.heldFiles.contains(path) }
    }

    /// A Finder open's event reached `state`'s window (`.onOpenURL`). SwiftUI may bring up a window for it though one without a file is there: the
    /// app started by `open -g`, then `open -g -a` with a file, left the first window as an empty tab (#1463). A window that came up only now
    /// counts as brought up for the event, whatever the reason; so does one whose event arrives before its `onAppear` (`enroll`).
    func openArrived(in state: AppState, at now: ContinuousClock.Instant = .now) {
        let arrival = arrivals[ObjectIdentifier(state)]
        if let arrival, arrival.time.duration(to: now) > Self.broughtUpWithin { return }
        if broughtUp.isEmpty { frontBefore = arrival == nil ? front : arrival?.before }
        if !broughtUp.contains(where: { $0 === state }) { broughtUp.append(state) }
    }

    /// A Finder open's batch (`OpenURLRelay`): into the window in front, else the newest; with no window on screen it waits for the
    /// one the open brings up (`takeWaitingURLs`). A window SwiftUI brought up for it (`openArrived`) closes again when the one in front until then
    /// holds no file: that one takes it.
    func deliver(urls: [URL]) {
        let extra = broughtUp.filter { !$0.isTaken }
        broughtUp = []
        if !extra.isEmpty, let before = frontBefore, onScreen.contains(where: { $0 === before }), !before.isTaken, !before.windowClosed {
            before.showWindow?()   // first, or AppKit picks which tab comes forward when the others close
            front = before
            before.open(urls: urls)
            for state in extra where state !== before { state.closeWindow?() }
        } else if let target = front ?? onScreen.last { target.open(urls: urls) } else { waiting.append((.files(urls), nil)) }
    }

    /// Where `request`'s tab goes among `tabs`, a tab group from left to right without it, each with what it was asked for by (nil for a window of its
    /// own); `asker` is the place of the tab that asked. Behind the last tab the same window asked for earlier, else behind the asker, else before the
    /// first one asked for later (the asker has closed), else at the end.
    static func tabPlace(of request: TabRequest, among tabs: [TabRequest?], asker: Int?) -> Int {
        if let earlier = tabs.lastIndex(where: { $0?.isBefore(request) == true }) { return max(earlier, asker ?? 0) + 1 }
        if let asker { return asker + 1 }
        return tabs.firstIndex { $0.map(request.isBefore) == true } ?? tabs.count
    }

    /// The one of `tabs` that stays in front of `request`'s: the last file of the same open. nil when `request`'s own is the last.
    static func tabInFront(of request: TabRequest, among tabs: [TabRequest?]) -> Int? {
        var front: (at: Int, place: Int)?
        for (at, tab) in tabs.enumerated() {
            guard let tab, tab.open == request.open, request.isBefore(tab), tab.place > front?.place ?? request.place else { continue }
            front = (at, tab.place)
        }
        return front?.at
    }

    /// The oldest batch waiting for a window, once: a new window takes one.
    func takeWaitingURLs() -> [URL]? {
        guard case .files(let urls)? = waiting.first?.open else { return nil }
        waiting.removeFirst()
        return urls
    }

    /// A generated demo in a tab of its own: it waits for the window opened for it (`handWaiting`), which the system makes a tab of
    /// the one that asked. False, with nothing asked for, while no window can open another (a test's bare state).
    func openDemoInTab(_ demo: DemoDocument, from asker: AppState) -> Bool {
        guard let openWindow else { return false }
        opens += 1
        waiting.append((.demo(demo), TabRequest(asker: asker, open: opens)))
        openWindow()
        return true
    }

    /// An image the app made in a tab of its own, as `openDemoInTab`.
    func openMadeInTab(_ document: MadeDocument, from asker: AppState) -> Bool {
        guard let openWindow else { return false }
        opens += 1
        waiting.append((.made(document), TabRequest(asker: asker, open: opens)))
        openWindow()
        return true
    }

    /// The made images that wait for their window.
    var waitingMade: [MadeDocument] {
        waiting.compactMap { if case .made(let document) = $0.open { document } else { nil } }
    }

    /// The oldest thing waiting for a window goes to `state`, the window that just came up: its files open there, its demo is
    /// generated there, and one asked for as a tab takes its place (`AppState.joinTabs`). Nothing when nothing waits.
    @discardableResult
    func handWaiting(to state: AppState) -> Task<Void, Never>? {
        // Not what this window asked for itself: a launch's first window asks for the tabs of the later files before it looks here.
        guard let at = waiting.firstIndex(where: { $0.tab == nil || $0.tab?.asker !== state }) else { return nil }
        let next = waiting.remove(at: at)
        if let tab = next.tab {
            state.tabRequest = tab
            state.joinTabs?()
        }
        switch next.open {
        case .files(let urls): return state.open(urls: urls)
        case .demo(let demo): return state.openDemo(demo)
        case .made(let document):
            state.show(document)
            return nil
        }
    }

    /// The state a new window shows: the oldest parked one, so what a closed window held comes back with the next window, else a new one.
    /// It comes back in a window of its own, whatever tab it was.
    func stateForNewWindow(make: () -> AppState) -> AppState {
        guard !parked.isEmpty else { return make() }
        let state = parked.removeFirst()
        state.tabRequest = nil
        for at in waiting.indices where waiting[at].tab?.asker === state { waiting[at].tab?.asker = nil }   // it may take what it asked for now
        return state
    }

    /// The launch options a new window's state is made with: the launch's own for the first window, and for every later one the
    /// same without its documents (a second window must not open the demo or the `--open` files again).
    func launchOptionsForNewWindow(_ launch: LaunchOptions = LaunchOptions()) -> LaunchOptions {
        defer { launchDocumentsTaken = true }
        return launchDocumentsTaken ? launch.withoutDocuments : launch
    }

    /// Writes the work on every open file now (#1378): the app is about to quit.
    func flushWork() {
        for state in onScreen + parked { state.work.flush() }
    }

    /// The person quits: every run going ends as Stop ends it, and everything is written.
    func endRunsAndKeepWork() {
        for state in onScreen + parked { state.endRunsAndKeepWork() }
    }

    /// The files whose work could not be kept, over every window.
    var unkeptFileNames: Set<String> { Set((onScreen + parked).flatMap(\.unkeptFileNames)) }

    /// The files the quit question tells of: those, and the scans whose run going gives way to a finished one, before its first row too.
    var toldAtQuit: Set<String> {
        unkeptFileNames.union((onScreen + parked).filter { $0.runAtQuit == .behindFinished }.compactMap { $0.ebsd.document?.fileName })
    }

    /// What quitting would lose, over every window open or parked; nil when nothing.
    var quitQuestion: String? {
        let states = onScreen + parked
        return CloseGuard.question(dirtyFiles: states.flatMap(\.unsavedFileNames), unkept: states.flatMap(\.unkeptNamedAtQuit),
                                   busyRooms: states.flatMap(\.busyRooms).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } },
                                   runs: states.compactMap(\.runAtQuit))
    }
}

extension AppState {
    /// Closes every file this window holds (images, the spectrum images, the EBSD dataset, the orientation maps), letting go of their pixels: its window closed
    /// with nothing to lose (`AppWindows.windowWillClose`).
    func releaseFiles() {
        hyperSpyWrite?.task.cancel() // a HyperSpy file half written from the cube is left out, as Stop leaves it
        for id in openItems.items.map(\.id) { openItems.close(id) }
        eels.close()
        edx.close()
        ebsd.close()
        maps.close()
    }

    /// The open files whose marks closing would lose, by the sidebar's titles (the quit question's names).
    var unsavedFileNames: [String] {
        let titles = openItems.displayTitles
        return openItems.items.filter(work.losesMarks).map { titles[$0.id] ?? $0.url.lastPathComponent }
    }
}
