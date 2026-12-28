//
//  SelectAllCommand.swift
//  Role: Edit > Select All (⌘A) for a view SwiftUI draws, as `onCopyCommand` is for Copy. AppKit, named here for the menu item's action
//        alone: SwiftUI has no command of its own for it, and its `onCommand` takes the selector.
//

import SwiftUI
import AppKit

extension View {
    /// Select All while this view, or one in it, has the keys; nil disables the item.
    func onSelectAllCommand(perform action: (() -> Void)?) -> some View {
        onCommand(#selector(NSResponder.selectAll(_:)), perform: action)
    }
}
