//
//  PanelDoor.swift
//  Role: the save and open panels, the window they are a sheet on, and the word on a refused action, under names both systems have. This
//        is the Mac's side: each name is AppKit's own type. The iPad's side is `PanelDoorOnPad`.
//
//  The files `PanelDoor`, `PanelDoorOnPad`, `PanelSheetOnPad`, `QuestionDoor` and `RefusalNoteOnPad` know nothing of this app, so
//  that they can move to EMSuiteUI for 4DSTEM Studio as they are.
//

#if os(macOS)
import AppKit
import SwiftUI

typealias PanelWindow = NSWindow
typealias SavePanel = NSSavePanel
typealias OpenPanel = NSOpenPanel
typealias PanelAnswer = NSApplication.ModalResponse
typealias PanelRules = NSOpenSavePanelDelegate
typealias PanelAccessory<Content: View> = NSHostingView<Content>
/// How a panel lays its options out: in one row under the name.
typealias PanelOptionsLayout = HStackLayout

@MainActor
enum PanelDoor {
    /// The window a panel goes to when the asking state has none of its own.
    static var mainWindow: PanelWindow? { NSApp.mainWindow }

    /// An action refused, as AppKit says it: a beep. `why` is the sentence the iPad shows, which has no beep.
    static func refuse(_ why: String) { NSSound.beep() }

    /// `content` as a view a panel can hold: its fitting size set as its frame once, so it never changes height after the panel is up.
    static func accessory<Content: View>(_ content: Content) -> PanelAccessory<Content> {
        let hosting = NSHostingView(rootView: content)
        hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
        return hosting
    }

    /// `panel` as a sheet on `window`, and how it ended. A window that closes under its sheet takes the sheet with it
    /// and the completion handler is never called, so the await would hang for the life of the process holding the
    /// panel, the options and the snapshot (a review found: after `close()` the continuation stayed suspended; after
    /// `cancel(nil)` it resumed at once). The panel is cancelled when the window is about to close, and the observer
    /// goes when the sheet is over.
    static func present(_ panel: SavePanel, on window: PanelWindow) async -> PanelAnswer {
        let observer = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window,
                                                              queue: .main) { [weak panel] _ in
            MainActor.assumeIsolated { panel?.cancel(nil) }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        return await panel.beginSheetModal(for: window)
    }

    /// An open panel of its own, on no window (Settings has none to give).
    static func present(_ panel: OpenPanel) async -> PanelAnswer {
        await withCheckedContinuation { continuation in
            panel.begin { continuation.resume(returning: $0) }
        }
    }
}
#endif
