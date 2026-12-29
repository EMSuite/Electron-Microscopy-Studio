//
//  FocusedAppValues.swift
//  Role: what a window tells the menus: its `AppState`, and its own close. Apart from `EMStudioApp`, which is the Mac's alone.
//

import SwiftUI

private struct FocusedAppStateKey: FocusedValueKey {
    typealias Value = AppState
}

extension FocusedValues {
    var appState: AppState? {
        get { self[FocusedAppStateKey.self] }
        set { self[FocusedAppStateKey.self] = newValue }
    }
}

/// The focused image window's own close (`DismissWindowAction` called in that window): with several windows, File > Close Window
/// closes the one in front, which a dismiss by the scene's id does not name.
struct CloseWindowAction {
    let close: @MainActor () -> Void
}

private struct FocusedCloseWindowKey: FocusedValueKey {
    typealias Value = CloseWindowAction
}

extension FocusedValues {
    var closeImageWindow: CloseWindowAction? {
        get { self[FocusedCloseWindowKey.self] }
        set { self[FocusedCloseWindowKey.self] = newValue }
    }
}
