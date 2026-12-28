#if !os(macOS)
import SwiftUI

/// Throwaway stand-ins for Mac-only SwiftUI and Foundation calls (experiment): they compile and do nothing.
nonisolated enum MoveCommandDirection { case up, down, left, right }
nonisolated enum PointerStyle { case columnResize, rowResize, rectSelection, grabIdle, grabActive, link }
nonisolated enum AlternatingRowBackgroundBehavior { case automatic, enabled, disabled }

extension View {
    func onMoveCommand(perform: ((MoveCommandDirection) -> Void)?) -> some View { self }
    func onDeleteCommand(perform: (() -> Void)?) -> some View { self }
    func onCopyCommand(perform: (() -> [NSItemProvider])?) -> some View { self }
    func onExitCommand(perform: (() -> Void)?) -> some View { self }
    func pointerStyle(_ style: PointerStyle?) -> some View { self }
    func alternatingRowBackgrounds(_ behavior: AlternatingRowBackgroundBehavior = .enabled) -> some View { self }
    func onModifierKeysChanged(mask: EventModifiers = .all, initial: Bool = true, _ action: @escaping (EventModifiers, EventModifiers) -> Void) -> some View { self }
}
extension Gesture {
    func modifiers(_ modifiers: EventModifiers) -> Self { self }
}

struct PadCheckbox: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            Label { configuration.label } icon: { Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square") }
        }
    }
}
extension ToggleStyle where Self == PadCheckbox { static var checkbox: PadCheckbox { PadCheckbox() } }

extension URL.BookmarkCreationOptions {
    nonisolated static var withSecurityScope: Self { [] }
    nonisolated static var securityScopeAllowOnlyReadAccess: Self { [] }
}
extension URL.BookmarkResolutionOptions {
    nonisolated static var withSecurityScope: Self { [] }
}
#endif
