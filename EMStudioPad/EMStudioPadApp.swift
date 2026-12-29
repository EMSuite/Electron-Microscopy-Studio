//
//  EMStudioPadApp.swift
//  Role: the iPad app's entry point: one window with the rooms (`PadRooms`) and the library it opens with.
//  SPDX-License-Identifier: GPL-3.0-only
//

import ShellLibrary
import SwiftUI
import TEMSession

@main
struct EMStudioPadApp: App {
    @State private var rooms: PadRooms
    @State private var library: LibraryModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let rooms = PadRooms()
        _rooms = State(initialValue: rooms)
        _library = State(initialValue: PadLibrary.model(rooms: rooms))
    }

    var body: some Scene {
        WindowGroup {
            PadWindow(rooms: rooms, library: library)
        }
        // iPadOS may end an app in the background without another word.
        .onChange(of: scenePhase) { if scenePhase != .active { rooms.keepWork() } }
    }
}
