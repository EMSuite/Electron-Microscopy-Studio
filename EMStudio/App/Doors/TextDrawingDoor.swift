//
//  TextDrawingDoor.swift
//  Role: text drawn into a bitmap's `CGContext` whose y runs down: the font, the colour and the "current context" of AppKit and of UIKit.
//        SwiftUI has no off-screen text renderer that writes into a `CGContext`.
//

import CoreGraphics
#if os(macOS)
import AppKit

typealias DrawnColor = NSColor
typealias DrawnFont = NSFont
#else
import UIKit

typealias DrawnColor = UIColor
typealias DrawnFont = UIFont
#endif

@MainActor
enum TextDrawingDoor {
    /// `color` for a string's attributes; the system's blue when it has no such colour there.
    static func color(_ color: CGColor) -> DrawnColor {
        #if os(macOS)
        NSColor(cgColor: color) ?? .systemBlue
        #else
        UIColor(cgColor: color)
        #endif
    }

    /// Runs `body` with `context` as the one strings draw into.
    static func draw(in context: CGContext, _ body: () -> Void) {
        #if os(macOS)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        defer { NSGraphicsContext.restoreGraphicsState() }
        #else
        UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext() }
        #endif
        body()
    }
}
