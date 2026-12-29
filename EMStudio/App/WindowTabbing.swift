//
//  WindowTabbing.swift
//  Role: a file opened while another is open comes up as a tab of the window that asked for it, as in Finder and Safari (Paul,
//        2026-11-10). AppKit, named: SwiftUI has no way to put a window in another's tab group, nor a modifier for the tabbing mode
//        (`NSWindow.addTabbedWindow`, `tabbingMode`); without them a new window is a tab only for someone whose System Settings
//        say "Prefer tabs: Always". File > New Window stays a window of its own, as Safari's. The same place hands
//        the window's state a way to bring its window forward (`AppState.showWindow`), for a file opened again that another
//        window holds, and to close it (`AppState.closeWindow`), for a window SwiftUI brought up beside an empty one. An empty view
//        that draws nothing; the window stays SwiftUI's.
//

#if os(macOS)
import AppKit
import SwiftUI

struct WindowTabbing: NSViewRepresentable {
    let state: AppState
    let windows: AppWindows

    func makeNSView(context: Context) -> NSView { Probe(state: state, windows: windows) }

    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class Probe: NSView {
        private weak var state: AppState?
        private weak var windows: AppWindows?
        /// The window's tab request has been answered (`AppWindows.takeTabRequest`): once per window.
        private var placed = false
        /// The window's `willClose` (a real close, not a tab going behind another): its state lets go of its files (`AppWindows.windowWillClose`).
        nonisolated(unsafe) private var closeObserver: (any NSObjectProtocol)?

        init(state: AppState, windows: AppWindows) {
            self.state = state
            self.windows = windows
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not decoded") }

        deinit { if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) } }

        /// Runs when the view enters its window. The mode alone came too late: AppKit had already decided the window was not a tab
        /// (driven 2026-11-10, System Settings' "Prefer tabs" at its default). So a window asked for as a tab (`AppWindows.openInTabs`)
        /// is added to the tab group of the window that asked for it once it is on screen, AppKit's own `addTabbedWindow(_:ordered:)`, after the
        /// tab shown there, so the files of one open keep their order. The asker closed meanwhile: the window in front takes its place.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.tabbingMode = .preferred
            state?.showWindow = { [weak window] in
                guard let window else { return }
                if window.isMiniaturized { window.deminiaturize(nil) }
                window.makeKeyAndOrderFront(nil)
            }
            state?.closeWindow = { [weak window] in window?.close() }
            state?.sheetWindow = { [weak window] in window }
            if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
            closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) {
                [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let state = self.state else { return }
                    self.windows?.windowWillClose(state)
                }
            }
            guard !placed else { return }
            placed = true
            guard let request = windows?.takeTabRequest() else { return }
            Task { @MainActor [weak window] in
                guard let window, (window.tabbedWindows?.count ?? 1) <= 1 else { return }
                // A tab behind another is not on screen: the tab shown stands for its group. A minimised asker comes back from the Dock with its new
                // tab. One that has just closed is none of these, and its state may have moved into this very window (`stateForNewWindow`).
                let shown = (request.asker?.sheetWindow?() as? NSWindow).map { $0.tabGroup?.selectedWindow ?? $0 }
                let asker = shown.flatMap { $0 !== window && ($0.isVisible || $0.isMiniaturized || NSApp.isHidden) ? $0 : nil }
                if let asker, asker.isMiniaturized { asker.deminiaturize(nil) }
                let front = NSApp.orderedWindows.first {
                    $0 !== window && $0.isVisible && !($0 is NSPanel) && $0.tabbingIdentifier == window.tabbingIdentifier
                }
                guard let host = asker ?? front else { return }
                host.addTabbedWindow(window, ordered: .above)
                window.makeKeyAndOrderFront(nil)
            }
        }
    }
}
#endif
