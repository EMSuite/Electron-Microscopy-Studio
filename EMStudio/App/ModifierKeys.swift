//
//  ModifierKeys.swift
//  Role: which modifier keys are down at this moment, for a gesture whose value carries none (a SwiftUI drag). AppKit, named here
//        because SwiftUI cannot do this job: `onModifierKeysChanged` keeps a stored state that can miss a key released while another
//        app is front, which would leave a plain click on an SEM map picking nothing. The UI layer reads this, never AppKit itself.
//

import SwiftUI
#if os(macOS)
import AppKit
#endif

nonisolated enum ModifierKeys {
    /// Whether ⌘ is down now (`NSEvent.modifierFlags`).
    static var commandIsDown: Bool { held.contains(.command) }
    /// Whether ⌥ is down now: the Diffraction room's Tilt tool turns the overlay in the plane on an ⌥ drag (#787).
    static var optionIsDown: Bool { held.contains(.option) }
    /// ⌘ and ⇧, as a click in a table takes them (`LongTable`).
    static var selecting: EventModifiers { held.intersection([.command, .shift]) }

    /// On iPad none yet, though a keyboard may be attached: a stand-in (docs/ipad-doors.tsv).
    private static var held: EventModifiers {
        #if os(macOS)
        let flags = NSEvent.modifierFlags
        var held: EventModifiers = []
        if flags.contains(.command) { held.insert(.command) }
        if flags.contains(.shift) { held.insert(.shift) }
        if flags.contains(.option) { held.insert(.option) }
        return held
        #else
        return []
        #endif
    }
}
