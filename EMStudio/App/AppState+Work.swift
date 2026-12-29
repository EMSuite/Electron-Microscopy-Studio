//
//  AppState+Work.swift
//  Role: the work kept for each open file (#1378), wired to the window's rooms: a file's work is followed from its first read or bind,
//        written before its room is emptied, and what could not be written is named by the close and quit questions (CloseGuard.swift);
//        and File > Start Over…, which takes the file shown back to how it opened.
//

import Foundation
import ShellEDXModel
import SpectroCore
import TEMCore
import TEMSession

/// Start Over, waiting for the person's answer.
nonisolated struct StartOverRequest: Equatable, Sendable {
    let target: DocumentTarget
    /// Which file of its room: the answer is for no other that has come in its place.
    let document: String
    let name: String
    /// Marks kept for the file earlier that do not fit its picture go too: nothing else clears them.
    var deletesKeptMarks = false

    var title: String { "Start over on “\(name)”?" }
    /// What goes and what stays, by what the document has.
    var detail: String {
        switch target {
        case .image:
            "The FFT, diffraction and particle work on this file is cleared. The file, its marks and the scale set in Image stay as they are."
                + (deletesKeptMarks ? " The marks kept for it earlier, which do not fit its picture, are deleted." : "")
        case .ebsdDataset, .orientationMap:
            "The processing, the phases and the indexing done on this scan are cleared. The file stays as it is."
        case .eds:
            "The elements, regions, lines, results and a beam energy typed here are cleared. The file stays as it is, and so do the other "
                + "settings of Quantify and the maps."
        case .eels:
            "The work done on this file is cleared. The file stays as it is."
        }
    }
}

extension AppState {
    /// Connects the rooms' open and close hooks to `work`; once, as the state is made.
    func keepWork() {
        work.onEvent = { [weak self] in self?.report(event: $0, in: nil) }
        // A file read with its folder (a TIA series, a NORDIF scan) is reached through the folder's grant alone.
        work.holdFolder = { url in FolderGrants.hold(forFolderOf: url).map { folder in { folder.release() } } }
        openItems.marksStore = { [weak self] item in
            guard let self, !freshOpens.contains(item.url) else { return nil }
            return work.store
        }
        openItems.onFirstRead = { [weak self] item in
            guard let self, item.keepsWork, !freshOpens.contains(item.url) else { return }
            // Also what comes later than the person's first click is brought back: each room they have begun in keeps theirs.
            let restore: (ImageWork, WorkBlobs) -> Task<Void, Never>? = { [weak item, weak items = openItems] saved, _ in
                guard let item, let items else { return nil }
                return item.restore(saved, in: items)
            }
            work.follow(.image(item.id), file: item.url, name: item.session.image?.fileName ?? item.url.lastPathComponent,
                        section: item.workSection, read: { [weak item] in item?.work }, complete: restore, restore: restore)
            work.followMarks(of: item)
        }
        openItems.onReread = { [weak self] item in
            self?.work.followMarksAgain(of: item)
        }
        openItems.onClose = { [weak self] item in
            self?.work.leave(.image(item.id))
            self?.work.leaveMarks(of: item)
            self?.letGoOfFresh(item.url, closing: item)
        }

        eels.onWillReplace = { [weak self] in
            guard let self else { return }
            work.leave(.eels)
            letGoOfFresh(URL(fileURLWithPath: eels.filePath))
        }
        eels.onBind = { [weak self] loaded, url in
            // A document made in memory has no file to find its work by.
            guard let self, let url, !DemoDocuments.isAnyDemo(url), !freshOpens.contains(url) else { return }
            work.follow(.eels, file: url, name: loaded.fileName, section: "eels", read: { [weak eels] in eels?.work },
                        joined: { own, saved in
                            var both = own.filled(from: saved)
                            both.ran = [:]   // as `complete`: with choices added, what ran is no longer theirs
                            return both
                        },
                        complete: { [weak eels] saved, _ in eels?.complete(from: saved) },
                        restore: { [weak eels] saved, _ in eels?.restore(saved) })
        }

        edx.onWillReplace = { [weak self] in
            guard let self else { return }
            work.leave(.eds)
            edsRestore = nil; edsCameBack = false; edsReturned = nil
            semEDS.clear()   // the same file opened again may hold something else by now
            if let url = edsFile { letGoOfFresh(url) }
        }
        edx.onBind = { [weak self] source in
            // A spectrum image made in memory has no file.
            guard let self, let url = edsFile, !DemoDocuments.isAnyDemo(url), !freshOpens.contains(url) else { return }
            edsRestore = work.follow(.eds, file: url, name: source.metadata.fileName, section: "eds",
                                     read: { [weak self] in self?.edsSavedWork },
                                     complete: { [weak self, weak source] saved, _ in
                                         guard let self, let source else { return nil }
                                         if edx.complete(from: saved.room, on: source) { edsCameBack = saved.hasFileElements }
                                         return nil
                                     },
                                     restore: { [weak self, weak source] saved, _ in
                                         guard let self, let source else { return nil }
                                         isRestoringEDS = true
                                         defer { isRestoringEDS = false }
                                         guard let coming = edx.restore(saved.room, on: source) else { return nil }
                                         edsCameBack = saved.hasFileElements
                                         edsReturned = edx.work
                                         edsSteps = saved.steps
                                         Task { [weak self] in
                                             await coming.value
                                             await self?.edx.settled()
                                             self?.edsReturned = nil   // from here on what runs is the person's
                                         }
                                         return coming
                                     })
        }

        // One record for the two rooms of a scan. The demo scans open as they are, whatever was tried on them.
        ebsd.onWillReplace = { [weak self] in
            guard let self else { return }
            // A run still going when another scan takes the room, or this one is read again, keeps its rows.
            indexing.stop()
            work.leave(.patterns)
            if let url = ebsd.document?.url { letGoOfFresh(url) }
        }
        ebsd.onOpened = { [weak self] document in
            guard let self, let url = document.url, !DemoDocuments.isAnyDemo(url), !freshOpens.contains(url) else { return }
            work.follow(.patterns, file: url, name: document.fileName, section: "patterns", read: { [weak ebsd, weak indexing] () -> PatternsWork? in
                guard let ebsd, let indexing else { return nil }
                return PatternsWork(ebsd, indexing)
            }, maker: { [weak indexing] in indexing?.archive($0) },
            complete: { [weak indexing] saved, archives in
                indexing.flatMap { saved.restoreRuns(to: $0, from: { archives[$0] }) }
            },
            restore: { [weak ebsd, weak indexing] saved, archives in
                guard let ebsd, let indexing else { return nil }
                return saved.restore(to: ebsd, indexing, from: { archives[$0] })
            })
        }
    }

    /// The file at `url` leaves a room or the sidebar: opened again it has its kept work, unless one of its images is still open (a spectrum
    /// image follows the image selected, so its room lets go of the file and takes it again while the file stays open).
    func letGoOfFresh(_ url: URL, closing: OpenItem? = nil) {
        let path = FreshOpens.path(url)
        guard !openItems.items.contains(where: { $0 !== closing && FreshOpens.path($0.url) == path }) else { return }
        freshOpens.remove(url)
    }

    /// The file the EDS room holds, as it was opened: Open Recent's address carries the access the sandbox gives, which one made of the
    /// reader's path does not. Nil for a spectrum image made in memory.
    private var edsFile: URL? {
        guard let path = edx.source?.metadata.filePath, !path.isEmpty else { return nil }
        let stated = URL(fileURLWithPath: path)
        return edsOpened?.standardizedFileURL.path == stated.standardizedFileURL.path ? edsOpened : stated
    }

    /// Opens the file at `url` in the EDS room, inside its folder's grant.
    @discardableResult
    func openEDS(_ url: URL) -> Task<Void, Never> {
        edsOpened = url
        return holdingFolder(of: url) { edx.open(url: $0) }
    }

    /// Whether all that runs in the EDS room is what it makes again of the work that came back with its file, which is kept: the check of the fit and
    /// the composition maps go on once the work is there. A step the work does not ask for is the person's: a slow one is not in `EDXSession.work`.
    var isEDSReturning: Bool {
        guard let edsReturned else { return work.restoring.contains(.eds) }
        guard let steps = edsSteps, edx.work == edsReturned else { return false }
        return (steps.isQuantified || !(edx.isFitting || edx.isChecking)) && (steps.hasMaps || edx.mapsState != .running)
            && (steps.isAutoIDDue || edx.autoID != .running)
    }

    /// A line of the EDS room. As the work comes back the room says again that the file opened, over the line that names the work; it is said
    /// only where it tells what could not be used.
    func report(eds line: String) {
        if isRestoringEDS, edx.workLeftOut == nil { return }
        report(event: line, in: nil)
    }

    /// What the person did in the EDS room; nil while it only holds the elements an SEM file names, which the app picked.
    var edsWork: EDXWork? {
        edx.work.flatMap { semEDS.isAsOpened($0) ? nil : $0 }
    }

    private var edsSavedWork: EDSSavedWork? {
        edsWork.map { EDSSavedWork(room: $0, hasFileElements: edsCameBack || semEDS.hasFileElements) }
    }

    /// The SEM additions of the EDS room for the file it holds, once the work kept with the file is back.
    func addSEMToEDS() async {
        await semEDS.load(path: edx.source?.metadata.filePath)
        await edsRestore?.value
        await semEDS.pickFileElements(in: edx, isRestored: edsCameBack)
    }

    // MARK: Start Over

    /// Whether anything was done on the document shown that Start Over would clear.
    var canStartOver: Bool {
        guard let target = documentTarget else { return false }
        return switch target {
        case .image: openItems.selected.map { $0.hasWorkToClear || $0.hasKeptMarksToDelete } ?? false
        case .ebsdDataset, .orientationMap: closesTheScan(target) && (ebsd.work != nil || indexing.work != nil)
        case .eels: eels.work != nil
        case .eds: edsWork != nil && !work.restoring.contains(.eds)   // the work on its way back would come after the start
        }
    }

    /// File > Start Over…: asks first, as the work is not brought back by Undo.
    func requestStartOver() {
        guard startOverRequest == nil, canStartOver, let target = documentTarget else { return }
        let name = switch target {
        case .image: openItems.selected.map { openItems.displayTitles[$0.id] ?? $0.url.lastPathComponent }
        case .ebsdDataset, .orientationMap: ebsd.document?.fileName
        case .eds: edx.source?.metadata.fileName
        case .eels: eels.source?.fileName
        }
        startOverRequest = StartOverRequest(target: target, document: documentIdentity(target), name: name ?? "this file",
                                            deletesKeptMarks: target == .image && openItems.selected?.hasKeptMarksToDelete == true)
    }

    /// Tells the file `target` stands for now from another in the same room.
    private func documentIdentity(_ target: DocumentTarget) -> String {
        switch target {
        case .image: openItems.selected.map { "\($0.id)" } ?? ""
        case .ebsdDataset, .orientationMap: ebsd.document?.url?.path ?? ""
        case .eds: edx.source?.metadata.filePath ?? ""
        case .eels: eels.filePath
        }
    }

    /// Start Over in the question: the rooms of the document are as it opened, and its record goes with them.
    func startOver(_ request: StartOverRequest) {
        startOverRequest = nil
        guard request.target == documentTarget, request.document == documentIdentity(request.target), canStartOver else { return }
        switch request.target {
        case .image:
            openItems.selected?.startOver()
            if request.deletesKeptMarks, let item = openItems.selected, let why = work.deleteKeptMarks(of: item) {
                report(event: "The marks kept for \(request.name) could not be deleted: \(why)", in: nil)
                return
            }
        case .ebsdDataset, .orientationMap: ebsd.startOver()
        case .eels:
            // Aligned cubes are read again from the file, inside its folder's grant; the room says why when it cannot.
            let reading = holdingFolder(of: URL(fileURLWithPath: eels.filePath)) { _ in eels.startOver() }
            Task {
                await reading.value
                if eels.work == nil { report(event: "Started over on \(request.name)", in: nil) }
            }
            return
        case .eds:
            edsCameBack = false; edsReturned = nil
            edx.startOver()
            Task { await semEDS.pickFileElements(in: edx) }
        }
        report(event: "Started over on \(request.name)", in: nil)
    }
}
