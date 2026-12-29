//
//  ErrorDetail.swift
//  Role: the words an error message, a status line or a reader's refusal gives for an error. The app's own errors read as they are written
//        (their `errorDescription`); a system error keeps its sentence and adds the Cocoa domain, the code and the underlying error,
//        as mac4DSTEM's `sessionErrorDetail` does and the sidecar layer here already did (`SessionSidecarFile`). Without them a
//        sandbox denial (NSPOSIXErrorDomain 1), a missing file (NSPOSIXErrorDomain 2) and an I/O error read the same, and the
//        readers' "could not be read." said none of them.
//

import Foundation

package nonisolated enum ErrorDetail {
    /// `error`'s sentence; for a system error followed by its domain and code and the underlying error's, as
    /// "The file “a.spc” couldn’t be opened because you don’t have permission to view it. (NSCocoaErrorDomain 257; underlying
    /// NSPOSIXErrorDomain 1)". An app error's bridged domain is its type's name and its code an enum index, so it adds nothing.
    package static func text(_ error: any Error) -> String {
        let sentence = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        guard isSystem(error) else { return sentence }
        let ns = error as NSError
        var code = "\(ns.domain) \(ns.code)"
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError {
            code += "; underlying \(underlying.domain) \(underlying.code)"
        }
        return "\(sentence) (\(code))"
    }

    /// The message's title for `error` where no file name is known (#529): a file that could not be opened says so; anything else stays
    /// "Something went wrong".
    package static func title(_ error: any Error) -> String {
        error is FileOpenFailure ? openTitle(files: 1) : genericTitle
    }

    /// The title of the message that lists the files one Open refused.
    package static func openTitle(files: Int) -> String {
        files == 1 ? "\(AppName.display) can't open this file" : "\(AppName.display) can't open these files"
    }

    package static let genericTitle = "Something went wrong"

    /// An error the system made (an `NSError`, or Foundation's Cocoa, POSIX or URL error), not one of the app's own.
    package static func isSystem(_ error: any Error) -> Bool {
        type(of: error) is NSError.Type || error is CocoaError || error is POSIXError || error is URLError
    }
}

/// An error met while opening a file (#529), so its message is titled with the file and not "Something went wrong". Its
/// sentence is the underlying error's, with a system error's domain and code (`ErrorDetail.text`).
package nonisolated struct FileOpenFailure: Error, LocalizedError {
    package let underlying: any Error
    /// The file, where opening it again through the app's Open is a way out; nil for one a room reads beside its data (a master pattern).
    package let url: URL?
    package init(_ underlying: any Error, url: URL? = nil) {
        self.underlying = underlying
        self.url = url
    }
    package var errorDescription: String? { ErrorDetail.text(underlying) }
}
