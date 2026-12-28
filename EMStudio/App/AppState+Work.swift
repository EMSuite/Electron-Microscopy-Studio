//
//  AppState+Work.swift
//  Role: the work kept for each open file (#1378), wired to the window's rooms: a file's work is followed from its first read or bind,
//        written before its room is emptied, and what could not be written is named by the close and quit questions (CloseGuard.swift).
//

import Foundation
import TEMCore
import TEMSession

extension AppState {
    /// Connects the rooms' open and close hooks to `work`; once, as the state is made.
    func keepWork() {
        work.onEvent = { [weak self] in self?.report(event: $0, in: nil) }
        openItems.onFirstRead = { [weak self] item in
            guard let self, item.keepsWork else { return }
            let items = openItems
            work.follow(.image(item.id), file: item.url, name: item.session.image?.fileName ?? item.url.lastPathComponent,
                        section: item.workSection, read: { [weak item] in item?.work },
                        restore: { [weak item, weak items] saved, _ in
                guard let item, let items else { return }
                await item.restore(saved, in: items)
            })
        }
        openItems.onClose = { [weak self] item in self?.work.leave(.image(item.id)) }

        eels.onWillReplace = { [weak self] in self?.work.leave(.eels) }
        eels.onBind = { [weak self] loaded, url in
            // A document made in memory (the demo) has no file to find its work by.
            guard let self, let url else { return }
            work.follow(.eels, file: url, name: loaded.fileName, section: "eels", read: { [weak eels] in eels?.work },
                        restore: { [weak eels] saved, _ in await eels?.restore(saved) })
        }
    }
}
