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

    /// The steps the room makes again by itself with `room`, read by the names its files hold them under: the module gives no others out.
    package struct Steps: Decodable, Equatable, Sendable {
        package var isQuantified: Bool
        package var isAutoIDDue: Bool
        private var mapMode: String
        package var hasMaps: Bool { mapMode != EDXMapMode.net.rawValue }
    }
    package var steps: Steps? { (try? JSONEncoder().encode(room)).flatMap { try? JSONDecoder().decode(Steps.self, from: $0) } }
}
