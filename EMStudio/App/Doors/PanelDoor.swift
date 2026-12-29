//
//  PanelDoor.swift
//  Role: the save and open panels, the window they are a sheet on, and the beep of a refused action, under names both systems have. On
//        the Mac each name is AppKit's own type, so nothing changes there. On iPad each is a stand-in that holds what it is told and
//        answers Cancel (docs/ipad-doors.tsv); no window can host a panel yet, so every caller ends where it ends today when the Mac's
//        window has a sheet up already.
//

import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit

typealias PanelWindow = NSWindow
typealias SavePanel = NSSavePanel
typealias OpenPanel = NSOpenPanel
typealias PanelAnswer = NSApplication.ModalResponse
typealias PanelRules = NSOpenSavePanelDelegate
typealias PanelAccessory<Content: View> = NSHostingView<Content>

@MainActor
enum PanelDoor {
    /// The window a panel goes to when the asking state has none of its own.
    static var mainWindow: PanelWindow? { NSApp.mainWindow }

    /// An action refused, as AppKit says it.
    static func beep() { NSSound.beep() }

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
#else

/// The window a panel would be a sheet on. Nothing makes one on iPad yet.
@MainActor
final class PanelWindow {
    var attachedSheet: PanelWindow?
}

nonisolated enum PanelAnswer { case OK, cancel }

@MainActor
protocol PanelRules: AnyObject {
    func panel(_ sender: Any, validate url: URL) throws
}

@MainActor
final class PanelAccessory<Content: View> {
    var rootView: Content
    init(rootView: Content) { self.rootView = rootView }
}

/// What a save panel is told, kept for the iPad's own way to ask.
@MainActor
class SavePanel {
    var url: URL?
    var allowedContentTypes: [UTType] = []
    var nameFieldStringValue = ""
    var nameFieldLabel = ""
    var prompt = ""
    var message = ""
    var directoryURL: URL?
    var canCreateDirectories = true
    var isExtensionHidden = false
    var accessoryView: AnyObject?
    weak var delegate: (any PanelRules)?
}

final class OpenPanel: SavePanel {
    var canChooseFiles = true
    var canChooseDirectories = false
    var allowsMultipleSelection = false
}

@MainActor
enum PanelDoor {
    static var mainWindow: PanelWindow? { nil }
    static func beep() {}
    static func accessory<Content: View>(_ content: Content) -> PanelAccessory<Content> { PanelAccessory(rootView: content) }
    static func present(_ panel: SavePanel, on window: PanelWindow) async -> PanelAnswer { .cancel }
    static func present(_ panel: OpenPanel) async -> PanelAnswer { .cancel }
}
#endif
