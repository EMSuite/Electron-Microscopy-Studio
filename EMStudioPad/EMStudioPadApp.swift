//
//  EMStudioPadApp.swift
//  Role: the iPad app's entry point. A shell for now: it builds, launches and names the app. The rooms arrive as the kits and
//        EMSuiteUI build for iPadOS; nothing here is shared with the Mac target yet, and the Mac app does not see this folder.
//  SPDX-License-Identifier: GPL-3.0-only
//

import SwiftUI

@main
struct EMStudioPadApp: App {
    var body: some Scene {
        WindowGroup {
            PadShell()
        }
    }
}
