//
//  QuestionDoor.swift
//  Role: a question asked in the middle of an action, as a sheet, and the button that ended it. `NSAlert` on the Mac, under a name both
//        systems have; on iPad a stand-in that keeps the words and the buttons and answers none of them (docs/ipad-doors.tsv).
//

#if os(macOS)
import AppKit

typealias QuestionSheet = NSAlert

@MainActor
enum QuestionDoor {
    /// `alert` as a sheet on `window`, and the index of the button that ended it (0 the first). A window that closes under its
    /// sheet takes the sheet with it and never calls the completion handler (`PanelDoor.present`), so the await would hang for
    /// the life of the process, holding the save that asked and its file's place in `panelItems`: the sheet is ended as `.cancel`
    /// when the window is about to close, an index outside the buttons, and the observer goes when the sheet is over.
    static func button(_ alert: QuestionSheet, on window: PanelWindow) async -> Int {
        let observer = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window,
                                                              queue: .main) { _ in
            MainActor.assumeIsolated {
                if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .cancel) }
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        let response: Int = await withCheckedContinuation { continuation in
            alert.beginSheetModal(for: window) { continuation.resume(returning: $0.rawValue) }
        }
        return response - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    }
}
#else

@MainActor
final class QuestionSheet {
    enum Style { case warning, informational }

    final class Button {
        let title: String
        var hasDestructiveAction = false
        var keyEquivalent = ""
        init(title: String) { self.title = title }
    }

    var alertStyle = Style.warning
    var messageText = ""
    var informativeText = ""
    private(set) var buttons: [Button] = []

    @discardableResult
    func addButton(withTitle title: String) -> Button {
        let button = Button(title: title)
        buttons.append(button)
        return button
    }
}

@MainActor
enum QuestionDoor {
    /// An index outside the buttons: every caller takes it as Cancel.
    static func button(_ alert: QuestionSheet, on window: PanelWindow) async -> Int { -1 }
}
#endif
