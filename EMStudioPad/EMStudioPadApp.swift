//
//  EMStudioPadApp.swift
//  Role: the iPad app's entry point: one window, the Image room in the iPad frame, and the library it opens with. The other rooms follow as
//        steps of the same frame.
//  SPDX-License-Identifier: GPL-3.0-only
//

import ShellLibrary
import SwiftUI

@main
struct EMStudioPadApp: App {
    @State private var images: PadImages
    @State private var library: LibraryModel

    init() {
        let images = PadImages()
        _images = State(initialValue: images)
        _library = State(initialValue: PadLibrary.model(images: images))
    }

    var body: some Scene {
        WindowGroup {
            PadImageRoom(room: images, library: library)
        }
    }
}
