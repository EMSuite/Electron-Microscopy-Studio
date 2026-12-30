//
//  PanelSheetOnPad.swift
//  Role: what a save or open panel looks like on iPad (`PanelDoorOnPad`), the choice it holds, and the folders the app was given.
//

#if !os(macOS)
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The sheet's controller. Whatever takes it off the screen ends the panel.
final class PanelController: UIHostingController<PanelSheet> {
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // Files, over the sheet, may take it off the screen for a moment too.
        if isBeingDismissed || presentingViewController == nil { rootView.run.gone() }
    }
}

/// One panel on screen: the folder chosen so far, what the rule said, and the answer.
@MainActor
@Observable
final class PanelRun {
    let panel: SavePanel
    private(set) var folder: URL?
    private(set) var refusal: String?
    var isBrowsing = false
    var asksToReplace = false
    /// Set by the answer: the sheet goes away with it.
    private(set) var isOver = false
    @ObservationIgnored private var answer = PanelAnswer.cancel
    @ObservationIgnored private let pending: PendingAnswer<PanelAnswer>
    @ObservationIgnored private let folders: PanelFolders

    init(panel: SavePanel, pending: PendingAnswer<PanelAnswer>, folders: PanelFolders = .shared) {
        self.panel = panel
        self.pending = pending
        self.folders = folders
        guard !(panel is OpenPanel) else { return }
        if let start = panel.directoryURL, folders.mayWrite(in: start) {
            folder = start
        } else if panel.delegate == nil {
            folder = folders.last()   // a panel held to a rule is held to its folder: another one would only be refused
        }
    }

    var opens: OpenPanel? { panel as? OpenPanel }
    var isReady: Bool { opens != nil || !panel.typedName.isEmpty }

    /// What Files offers: the folder to write in, or what the open panel asks for.
    var offered: [UTType] {
        guard let opens else { return [.folder] }
        var kinds: [UTType] = opens.canChooseDirectories ? [.folder] : []
        if opens.canChooseFiles { kinds += opens.allowedContentTypes.isEmpty ? [.item] : opens.allowedContentTypes }
        return kinds
    }

    /// The blue button: asks for the folder when there is none yet, for a file that would be replaced, and ends the panel.
    func confirm() {
        refusal = nil
        staysAfterBrowsing = false   // a folder choice that was cancelled is over
        guard opens == nil, let folder else {
            isBrowsing = true
            return
        }
        let url = folder.appending(path: panel.fileName, directoryHint: .notDirectory)
        guard allows(url) else { return }
        if FileManager.default.fileExists(atPath: url.path) {
            asksToReplace = true
        } else {
            end(with: url)
        }
    }

    func replace() {
        guard let folder else { return }
        end(with: folder.appending(path: panel.fileName, directoryHint: .notDirectory))
    }

    /// The folder's own button: another folder, and the panel stays up.
    func browse() {
        refusal = nil
        staysAfterBrowsing = true
        isBrowsing = true
    }
    @ObservationIgnored private var staysAfterBrowsing = false

    /// What Files gave. The folder the blue button asked for carries straight on to the file.
    func picked(_ result: Result<URL, any Error>) {
        let stays = staysAfterBrowsing
        staysAfterBrowsing = false
        switch result {
        case .failure(let error):
            refusal = error.localizedDescription
        case .success(let url):
            folders.hold(url)
            if opens != nil {
                if allows(url) { end(with: url) }
                return
            }
            folder = url
            if panel.delegate == nil { folders.remember(url) }
            if !stays { confirm() }
        }
    }

    func cancel() {
        answer = .cancel   // also where an answer was given and the sheet is still up
        panel.url = nil
        isOver = true
    }

    /// The sheet is off the screen: now the action goes on, and may ask the next thing.
    func gone() { pending.end(answer) }

    private func end(with url: URL) {
        panel.url = url
        answer = .OK
        isOver = true
    }

    private func allows(_ url: URL) -> Bool {
        do {
            try panel.delegate?.panel(panel, validate: url)
            return true
        } catch {
            refusal = error.localizedDescription
            return false
        }
    }
}

/// The folders Files gave the app. Access to one is held until the app ends: what is written there, and the bookmark made of it, come after the
/// panel. The last one is remembered, so the next export needs no second trip to Files.
@MainActor
final class PanelFolders {
    static let shared = PanelFolders()
    static let key = "panel.lastFolder"
    private let defaults: UserDefaults
    private var held: Set<String> = []

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func hold(_ url: URL) {
        let path = url.standardizedFileURL.path
        if !held.contains(path), url.startAccessingSecurityScopedResource() { held.insert(path) }
    }

    func mayWrite(in folder: URL) -> Bool { FileManager.default.isWritableFile(atPath: folder.path) }

    func remember(_ folder: URL) {
        if let bookmark = try? folder.bookmarkData() { defaults.set(bookmark, forKey: Self.key) }
    }

    /// The folder of the last export, if it is still there and still open to the app.
    func last() -> URL? {
        var isStale = false
        guard let bookmark = defaults.data(forKey: Self.key),
              let folder = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale) else { return nil }
        hold(folder)
        guard mayWrite(in: folder) else { return nil }
        if isStale { remember(folder) }
        return folder
    }
}

struct PanelSheet: View {
    @Bindable var run: PanelRun
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var panel = run.panel
        NavigationStack {
            Form {
                if !panel.message.isEmpty { Section { Text(panel.message) } }
                if run.opens == nil {
                    Section {
                        LabeledContent(label) {
                            HStack(spacing: 0) {
                                TextField(label, text: $panel.nameFieldStringValue)
                                    .multilineTextAlignment(.trailing)
                                    .autocorrectionDisabled()
                                    .textInputAutocapitalization(.never)
                                    .submitLabel(.done)
                                    .accessibilityIdentifier("panel.name")
                                Text(panel.addedExtension).foregroundStyle(.secondary)
                            }
                        }
                        LabeledContent("Folder") {
                            Button(run.folder.map { FileManager.default.displayName(atPath: $0.path) } ?? "Choose…", action: run.browse)
                                .accessibilityIdentifier("panel.folder")
                        }
                    }
                    if let options = panel.accessoryView { Section("Options") { options.shown } }
                }
                if let refusal = run.refusal {
                    Section {
                        Label(refusal, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .accessibilityIdentifier("panel.refusal")
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel, action: run.cancel).accessibilityIdentifier("panel.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(run.opens == nil ? title : chooses, action: run.confirm)
                        .disabled(!run.isReady)
                        .accessibilityIdentifier("panel.confirm")
                }
            }
        }
        .fileImporter(isPresented: $run.isBrowsing, allowedContentTypes: run.offered, onCompletion: run.picked)
        .fileDialogDefaultDirectory(run.folder ?? panel.directoryURL)
        .alert("“\(panel.fileName)” is in this folder already.", isPresented: $run.asksToReplace) {
            Button("Replace", role: .destructive, action: run.replace)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Replacing it removes what the file holds now.")
        }
        .onChange(of: run.refusal) { _, refusal in
            if let refusal { AccessibilityNotification.Announcement(refusal).post() }
        }
        .onChange(of: run.isOver) { if run.isOver { dismiss() } }
    }

    private var title: String { run.panel.prompt.isEmpty ? (run.opens == nil ? "Save" : "Open") : run.panel.prompt }
    private var chooses: String { run.opens?.canChooseFiles == false ? "Choose Folder…" : "Choose File…" }
    /// The Mac's label ends in a colon, a row's does not.
    private var label: String {
        let given = run.panel.nameFieldLabel
        return given.isEmpty ? "Name" : given.hasSuffix(":") ? String(given.dropLast()) : given
    }
}
#endif
