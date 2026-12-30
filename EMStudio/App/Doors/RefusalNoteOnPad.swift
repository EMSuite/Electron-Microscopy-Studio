//
//  RefusalNoteOnPad.swift
//  Role: the sentence that says why nothing happened, where the Mac beeps: over the window's lower edge for a moment, and to VoiceOver. It
//        asks for nothing and takes no touch.
//

#if !os(macOS)
import SwiftUI
import UIKit

struct RefusalNote: View {
    let why: String

    var body: some View {
        Text(why)
            .font(.callout)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .glassEffect(.regular, in: .rect(cornerRadius: 22))
            .padding(.horizontal, 24)
            .accessibilityHidden(true)   // announced, not read in passing
    }

    /// From the window's lower edge to the note: over the bottom line of `ShellPad`'s frame, glass beside glass. The frame keeps its line's height
    /// to itself, so these are its numbers for the window's width and the text size, with its margin under the line and a gap over it.
    static func clearance(width: CGFloat, traits: UITraitCollection) -> CGFloat {
        let line: CGFloat = width >= 700 ? 60 : width >= 440 ? 76 : 140
        return max(line, UIFontMetrics(forTextStyle: .body).scaledValue(for: line, compatibleWith: traits)) + 16 + 12
    }

    /// The note on a window, found again by its class when the next one takes its place.
    final class Host: UIView {}

    /// Long enough to read: four seconds, and more for a long sentence.
    static func duration(of why: String) -> Duration { .seconds(max(4, Double(why.count) / 15)) }

    static func show(_ why: String, on window: UIWindow) {
        AccessibilityNotification.Announcement(why).post()
        window.subviews.filter { $0 is Host }.forEach { $0.removeFromSuperview() }
        let host = Host(), content = UIHostingConfiguration { RefusalNote(why: why) }.margins(.all, 0).makeContentView()
        host.isUserInteractionEnabled = false
        for (view, parent) in [(content, host), (host, window as UIView)] {
            view.translatesAutoresizingMaskIntoConstraints = false
            parent.addSubview(view)
        }
        // The root view's guide: a window's own stays empty at its upper left corner, and the note stood above the screen.
        let floor = window.rootViewController?.view.keyboardLayoutGuide.topAnchor ?? window.safeAreaLayoutGuide.bottomAnchor
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: host.topAnchor), content.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: host.leadingAnchor), content.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            host.centerXAnchor.constraint(equalTo: window.centerXAnchor),
            host.widthAnchor.constraint(lessThanOrEqualTo: window.widthAnchor), host.widthAnchor.constraint(lessThanOrEqualToConstant: 560),
            host.bottomAnchor.constraint(equalTo: floor, constant: -clearance(width: window.bounds.width, traits: window.traitCollection)),
        ])
        Task { [weak host] in
            try? await Task.sleep(for: duration(of: why))
            host?.removeFromSuperview()
        }
    }
}
#endif
