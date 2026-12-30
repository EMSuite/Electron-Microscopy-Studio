//
//  PasteboardDoor.swift
//  Role: the general pasteboard of the Mac and of the iPad: a line of text, a figure as PDF and PNG at once. AppKit and UIKit, as SwiftUI
//        has no call that copies from a button's action or a menu item.
//

import Foundation
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
enum PasteboardDoor {
    static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }

    /// One picture in two types; the app that pastes takes the one it knows.
    static func copy(pdf: Data, png: Data) {
        #if os(macOS)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(pdf, forType: .pdf)
        pasteboard.setData(png, forType: .png)
        #else
        UIPasteboard.general.setItems([[UTType.pdf.identifier: pdf, UTType.png.identifier: png]])
        #endif
    }
}
