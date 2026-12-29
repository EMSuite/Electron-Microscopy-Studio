//
//  MacCommandsOnPad.swift
//  Role: the SwiftUI calls macOS has and iPadOS lacks, under their own names, so the rooms' files read the same on both. The Mac app
//        compiles nothing of this file. The keys are real on iPad: Delete, the arrows and ⌘C of a hardware keyboard, while the view has
//        the focus. The rest is what an iPad has no use for (a pointer's shape, a table's stripes) or a stand-in (docs/ipad-doors.tsv).
//

#if !os(macOS)
import SwiftUI
import UIKit

/// An arrow of `onMoveCommand`.
nonisolated enum MoveCommandDirection: Sendable { case up, down, left, right }

/// The pointers the rooms ask for.
nonisolated enum PadPointerShape { case rectSelection, grabIdle, grabActive, columnResize }

/// On the Mac a UI test's windows are moved onto the main screen (EMSuiteUI's `UITestingPlacement`); an iPad's app has the one screen.
enum UITestingPlacement {
    static func installIfTesting() {}
}

extension View {
    func onMoveCommand(perform action: ((MoveCommandDirection) -> Void)?) -> some View {
        onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            guard let action else { return .ignored }
            switch press.key {
            case .leftArrow: action(.left)
            case .rightArrow: action(.right)
            case .upArrow: action(.up)
            default: action(.down)
            }
            return .handled
        }
    }

    func onDeleteCommand(perform action: (() -> Void)?) -> some View {
        onKeyPress(keys: [.delete, .deleteForward], phases: .down) { _ in
            guard let action else { return .ignored }
            action()
            return .handled
        }
    }

    func onCopyCommand(perform action: (() -> [NSItemProvider])?) -> some View {
        onKeyPress(keys: ["c"], phases: .down) { press in
            guard press.modifiers == .command, let items = action?(), !items.isEmpty else { return .ignored }
            UIPasteboard.general.setItemProviders(items, localOnly: false, expirationDate: nil)
            return .handled
        }
    }

    func pointerStyle(_ shape: PadPointerShape?) -> some View { self }

    func alternatingRowBackgrounds(_ behavior: AlternatingRowBackgroundBehavior = .automatic) -> some View { self }

    func onModifierKeysChanged(mask: EventModifiers = .all, _ action: @escaping (EventModifiers, EventModifiers) -> Void) -> some View { self }
}

nonisolated enum AlternatingRowBackgroundBehavior { case automatic, enabled, disabled }

/// The Mac's checkbox: a box with a tick before the words, as a list's rows and an export's options show it.
struct PadCheckboxStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
                    .foregroundStyle(configuration.isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                configuration.label
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// A gesture that asks for a key held with it. iPadOS has none, and without its key it would take every tap, so a view leaves it out: a type
/// of its own, not a `Gesture`, that the two modifiers below accept and drop.
struct KeyedGesture<Base: Gesture> {
    func onEnded(_ action: @escaping (Base.Value) -> Void) -> Self { self }
}

extension Gesture {
    func modifiers(_ modifiers: EventModifiers) -> KeyedGesture<Self> { KeyedGesture() }
}

extension View {
    func highPriorityGesture<Base: Gesture>(_ gesture: KeyedGesture<Base>, including mask: GestureMask = .all) -> some View { self }
    func simultaneousGesture<Base: Gesture>(_ gesture: KeyedGesture<Base>, including mask: GestureMask = .all) -> some View { self }
}

extension ToggleStyle where Self == PadCheckboxStyle {
    static var checkbox: PadCheckboxStyle { PadCheckboxStyle() }
}
#endif
