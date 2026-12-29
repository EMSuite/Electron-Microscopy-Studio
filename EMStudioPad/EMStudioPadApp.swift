//
//  EMStudioPadApp.swift
//  Role: the iPad app's entry point: one window, the Image room in the iPad frame, and the library it opens with. The other rooms follow as
//        steps of the same frame.
//  SPDX-License-Identifier: GPL-3.0-only
//

import ShellLibrary
import SwiftUI
import TEMSession

@main
struct EMStudioPadApp: App {
    @State private var images: PadImages
    @State private var library: LibraryModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let images = PadImages()
        _images = State(initialValue: images)
        _library = State(initialValue: PadLibrary.model(images: images))
    }

    var body: some Scene {
        WindowGroup {
            PadImageRoom(room: images, library: library)
        }
        // iPadOS may end an app in the background without another word.
        .onChange(of: scenePhase) { if scenePhase != .active { images.work.flush() } }
    }
}
