//
//  EMStudioPadApp.swift
//  Role: the iPad app's entry point: one window, the Image room in the iPad frame. The other rooms follow as steps of the same frame.
//  SPDX-License-Identifier: GPL-3.0-only
//

import SwiftUI

@main
struct EMStudioPadApp: App {
    var body: some Scene {
        WindowGroup {
            PadImageRoom()
        }
    }
}
