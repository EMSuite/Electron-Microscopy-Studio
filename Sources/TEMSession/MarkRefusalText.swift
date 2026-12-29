//
//  MarkRefusalText.swift
//  Role: the sentences for a mark, a move, a width or a scale that the session record cannot take, on the Mac and on iPad.
//

import Foundation
import TEMCore

/// What is said when the session record cannot take a mark, a move or a width (the saved text is at most 60,000
/// bytes; the record also holds at most 2,000 entries): in plain words, what happened and what to do. Pure, so a test pins
/// every sentence. Never a silent no-op: the gesture's caller shows `refused`, and the Measure tail shows `standing`
/// while the next mark would be refused.
package nonisolated enum MarkRefusalText {
    package enum Action: Equatable { case added, moved, widthChanged, scaleSet }

    private static func opening(_ action: Action) -> String {
        switch action {
        case .added: "The mark was not added."
        case .moved: "The mark was not moved."
        case .widthChanged: "The width was not changed."
        case .scaleSet: "The scale was not set."
        }
    }

    /// The alert's text for a gesture the record refused. `refusal` nil is the budget (the only reason a move or a width
    /// is refused: a longer number costs bytes).
    package static func refused(_ refusal: SessionLineage.Refusal?, _ action: Action) -> String {
        let limit = SessionSidecarFile.maxTotalTextBytes
        switch refusal {
        case .tooLargeToSave(let bytes, let limit):
            return "\(opening(action)) With it the session record would take \(bytes) bytes of text, over the "
                + "\(limit) a session file holds. Remove a mark to make room."
        case nil:
            return "\(opening(action)) With it the session record would take more than the \(limit) bytes of text "
                + "a session file holds. Remove a mark to make room."
        case .tooManyNodes, .idsExhausted:
            return "\(opening(action)) The session record is full: it holds \(SessionLineage.maximumNodes) entries, "
                + "removed marks included. To start a new record, move the session file aside and open the image again."
        case .notFinite:
            return "\(opening(action)) A point of it is not a number."
        case .some(let other):
            return "\(opening(action)) \(other.reason.prefix(1).uppercased() + other.reason.dropFirst())."
        }
    }

    /// The Measure tail's line while the next mark would be refused.
    package static func standing(_ refusal: SessionLineage.Refusal) -> String {
        switch refusal {
        case .tooLargeToSave(let bytes, let limit):
            "The session record is full: another mark would take it to \(bytes) bytes of text, over the "
                + "\(limit) a session file holds. Remove a mark to draw another."
        case .tooManyNodes, .idsExhausted:
            "The session record is full: it holds \(SessionLineage.maximumNodes) entries, removed marks included. "
                + "To start a new record, move the session file aside and open the image again."
        default:
            "No more marks can be recorded: \(refusal.reason)."
        }
    }
}
