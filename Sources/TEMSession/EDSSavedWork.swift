//
//  EDSSavedWork.swift
//  Role: the EDS room's work on one file as it is kept (#1378): the shared room's own value (`EDXSession.work`: the elements, regions, lines
//        and settings, and whether Quantify had run), in a record of the app.
//

import Foundation
import ShellEDXModel
import TEMCore

package nonisolated struct EDSSavedWork: FileWork {
    package static let schema = 1
    package var room: EDXWork
    /// Whether the elements an SEM file names had been picked by then: an element of the file that is missing was taken out by the person.
    /// False when the file closed before the app came to them.
    package var hasFileElements: Bool

    package init(room: EDXWork, hasFileElements: Bool) { self.room = room; self.hasFileElements = hasFileElements }
}
