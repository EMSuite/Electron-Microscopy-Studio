//
//  PadBase.swift
//  Role: the iPad app's link to the code it shares with the Mac app. TEMBase (the package's Foundation-only target, on
//        FormatoCore and ImagoCore) is the first shared target that builds for iPadOS (#1302); the readers follow when
//        they leave the macOS-only targets.
//

import Foundation
import TEMBase

nonisolated enum PadBase {
    /// The writer every file the iPad app writes names, the same words the Mac app's files carry.
    static let writer = AppName.writer
}
