//
//  PanelDoorOnPad.swift
//  Role: the iPad's side of `PanelDoor`: a save or open panel is a sheet of our own (`PanelSheet`), which holds what the Mac's panel holds
//        (the sentence, the name, the options, the folder) and asks Files for the folder or the file. The caller awaits the answer and then
//        writes to `panel.url` itself, as on the Mac.
//
//  WHY A FOLDER, NOT THE SYSTEM'S EXPORT PICKER: that picker moves a file which is written already, so it can't come before the write, and it
//  gives access to the one file. Our writers write after the answer, replace a file whole, and some write a second file beside the first.
//
//  WHY UIKIT (the suite's rule: only where SwiftUI cannot do the job, named where used): the panel is awaited in the middle of an action that
//  no view started. SwiftUI's `.sheet` is a view's state; a second one on a window that shows a sheet already is dropped without a word,
//  and the await would never end. UIKit presents over whatever is on the window and says whether it did.
//

#if !os(macOS)
import SwiftUI
import UIKit
import UniformTypeIdentifiers

typealias PanelWindow = UIWindow

nonisolated enum PanelAnswer: Sendable { case OK, cancel }

/// Holds a chosen place to a rule: throws the sentence the panel shows, and the panel stays up.
@MainActor
protocol PanelRules: AnyObject {
    func panel(_ sender: Any, validate url: URL) throws
}

/// How a panel lays its options out: under each other, as the sheet is narrower than the Mac's panel.
struct PanelOptionsLayout<Content: View>: View {
    var spacing: CGFloat?
    @ViewBuilder var content: Content
    var body: some View { VStack(alignment: .leading, spacing: spacing) { content } }
}

/// Options shown inside the panel.
@MainActor
protocol PanelAccessoryContent: AnyObject {
    var shown: AnyView { get }
}

@MainActor
final class PanelAccessory<Content: View>: PanelAccessoryContent {
    var rootView: Content
    init(rootView: Content) { self.rootView = rootView }
    var shown: AnyView { AnyView(rootView) }
}

/// What a save panel is told, under the names of the Mac's panel.
@MainActor
@Observable
class SavePanel {
    /// The place that was chosen, once the panel has ended with `OK`.
    var url: URL?
    /// The first one's extension is added to the name.
    var allowedContentTypes: [UTType] = []
    var nameFieldStringValue = ""
    var nameFieldLabel = ""
    var prompt = ""
    var message = ""
    /// The folder the panel starts in: taken as it is when the app may write there, else where Files opens.
    var directoryURL: URL?
    var canCreateDirectories = true
    var isExtensionHidden = false
    var accessoryView: (any PanelAccessoryContent)?
    @ObservationIgnored weak var delegate: (any PanelRules)?

    /// The extension added to the typed name, with its dot; empty when the name has it already or the panel names no type.
    var addedExtension: String {
        guard let kind = allowedContentTypes.first?.preferredFilenameExtension,
              (typedName as NSString).pathExtension.lowercased() != kind.lowercased() else { return "" }
        return "." + kind
    }

    /// The file's name as it will be written.
    var fileName: String { typedName + addedExtension }

    /// A slash would name a folder.
    var typedName: String {
        nameFieldStringValue.trimmingCharacters(in: .whitespacesAndNewlines).replacing("/", with: "-")
    }
}

final class OpenPanel: SavePanel {
    var canChooseFiles = true
    var canChooseDirectories = false
    var allowsMultipleSelection = false
}

@MainActor
enum PanelDoor {
    /// The window in front, for an asking state that has none of its own.
    static var mainWindow: PanelWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let front = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first { $0.activationState == .foregroundInactive }
        return front?.keyWindow ?? front?.windows.first
    }

    /// An action refused: `why`, for a moment, over the window in front, and to VoiceOver.
    static func refuse(_ why: String) {
        guard let window = mainWindow else { return }
        RefusalNote.show(why, on: window)
    }

    static func accessory<Content: View>(_ content: Content) -> PanelAccessory<Content> { PanelAccessory(rootView: content) }

    /// `panel` as a sheet on `window`, and how it ended. Swiped away, or gone with its window, it is Cancel.
    static func present(_ panel: SavePanel, on window: PanelWindow) async -> PanelAnswer {
        await window.answer(cancelled: .cancel) { pending in
            PanelController(rootView: PanelSheet(run: PanelRun(panel: panel, pending: pending)))
        }
    }

    static func present(_ panel: OpenPanel) async -> PanelAnswer {
        guard let window = mainWindow else { return .cancel }
        return await present(panel, on: window)
    }
}

/// An answer somebody waits for. It comes once: from the button, or, when whatever asked is gone without one, as `cancelled`. So a sheet that
/// was never shown, or that went with its window, can't leave the action hanging.
@MainActor
final class PendingAnswer<Answer: Sendable> {
    private var waiting: CheckedContinuation<Answer, Never>?
    private let cancelled: Answer

    init(_ waiting: CheckedContinuation<Answer, Never>, cancelled: Answer) {
        self.waiting = waiting
        self.cancelled = cancelled
    }

    func end(_ answer: Answer) {
        waiting?.resume(returning: answer)
        waiting = nil
    }

    func cancel() { end(cancelled) }

    deinit { waiting?.resume(returning: cancelled) }
}

extension UIWindow {
    /// What stands over everything else on the window.
    fileprivate var top: UIViewController? {
        var top = rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }

    /// The panel or the question that is up on the window, if one is. Another sheet or popover is no obstacle: a panel goes over it.
    var attachedSheet: UIViewController? {
        var next = rootViewController?.presentedViewController
        while let shown = next {
            if shown is UIAlertController || shown is PanelController, !shown.isBeingDismissed { return shown }
            next = shown.presentedViewController
        }
        return nil
    }

    /// Shows what `make` builds over whatever is on the window, and waits for its answer. `make`'s controller holds the pending answer, so the
    /// wait ends with the controller at the latest.
    func answer<Answer: Sendable>(cancelled: Answer, _ make: (PendingAnswer<Answer>) -> UIViewController) async -> Answer {
        // A menu or a popover the action came from may still be going away, and UIKit presents nothing on a controller that is.
        for _ in 0..<40 where top?.isBeingDismissed == true || top?.isBeingPresented == true {
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard let top else { return cancelled }
        return await withCheckedContinuation { continuation in
            top.present(make(PendingAnswer(continuation, cancelled: cancelled)), animated: true)
        }
    }
}

/// Tells the window a view is in, so that an action asks on the window it came from.
struct PanelWindowReader: UIViewRepresentable {
    let found: (PanelWindow?) -> Void

    final class Probe: UIView {
        var found: ((PanelWindow?) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            found?(window)
        }
    }

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        probe.found = found
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) { probe.found = found }
}
#endif
