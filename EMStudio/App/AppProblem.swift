//
//  AppProblem.swift
//  Role: an error of the app as the panel at the foot of the window says it (ShellStates' `Problem`): a file that did not open is named in
//        the title, with the ways out that make sense for its cause; anything else keeps its sentence. The panel stays until it is closed
//        or answered, and the data under it stays in use: an alert stopped the whole window for a file that did not open.
//

import Foundation
import ShellStates
import TEMBase
import TEMSession

extension Problem {
    /// `error` as the window says it; nil for an open the person stopped, which is no problem.
    nonisolated init?(shown error: any Error) {
        if let failure = error as? FileOpenFailure, let url = failure.url {
            self.init(.open(url.lastPathComponent), error: failure.underlying)
        } else {
            self.init(title: ErrorDetail.title(error), reason: ErrorDetail.text(error))
        }
    }

    /// The files one Open refused, a sentence each.
    nonisolated init(refused sentences: [String]) {
        self.init(title: ErrorDetail.openTitle(files: sentences.count), reason: sentences.joined(separator: "\n"), waysOut: [.chooseFile, .close])
    }
}

extension AppState {
    /// Whether the centre itself says `problem`: the selected image could not be read again and has no picture (`UnreadableScreen`). The
    /// panel would say it twice; a problem with anything else still shows.
    var centreSaysTheProblem: Bool {
        guard [.image, .fft, .diffraction].contains(navigation.workspaceArea), let item = openItems.selected, item.readFailure != nil,
              item.session.image == nil || item.presentation.canvas == nil else { return false }
        return problemFile == item.url
    }

    /// The selection has moved: a file in the list that could not be read again says so when it is selected, and is read again then, so
    /// its message does not follow the person to another picture.
    func dropProblemOfAnotherFile() {
        guard let file = problemFile, openItems.items.contains(where: { $0.url == file && $0.readFailure != nil }) else { return }
        errorMessage = nil
    }

    /// What the panel's buttons do. Try Again and Show in Finder need the file, so a problem without one does not offer them.
    var problemActions: [WayOut: () -> Void] {
        var actions: [WayOut: () -> Void] = [.chooseFile: { self.requestOpenImage() }]
        if let url = problemFile {
            actions[.tryAgain] = { self.open(urls: [url]) }
            actions[.showInFiles] = { DatasetLocationActions.reveal(url: url) }
        }
        return actions
    }
}
