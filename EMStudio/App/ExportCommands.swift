#if os(macOS)
//
//  ExportCommands.swift
//  Role: the File menu's export items, in their own `Commands`, so `ImageCommands` and `AppState` stay as they are; the scene adds
//        `ExportCommands()` to its `.commands`. They act on the focused window's `AppState`; the items are one view, `RoomExportItems`,
//        which the toolbar's Export button opens too (#1048), so the two cannot drift. What a room lists, under Figure, Table and Data,
//        why an item is off and what it runs are `RoomExportList`'s (#1349); this file draws it and holds the keys: Export Figure… ⇧⌘E,
//        Export Transform… ⌥⌘E and Export Results… ⇧⌥⌘E. The menu lists only the room on screen's exports (#631, Paul's pick). Copy
//        Figure and Copy Methods Paragraph go in the Edit menu after the pasteboard's items (#818, #823).
//
//        PLACEMENT: after the Save group, which this app's File menu fills with Close File and Close Window (`ImageCommands` replaces it) — the anchor already
//        known to render here. `.importExport`, the HIG's home of Export, would put the items in a group of their own, but it is not
//        checked on screen in this window, and an item that silently does not appear costs more than one without its own section.
//

import ShellEDXModel
import ShellSpectroscopy
import SwiftUI
import TEMSession

struct ExportCommands: Commands {
    @FocusedValue(\.appState) private var appState

    var body: some Commands {
        // Read once: both items follow the same state, and a second read of the focused value is a second dependency.
        let methods = appState.map(MethodsRecordExport.isAvailable(in:))
        let diffractionFigure = appState.map { ExportSnapshot.diffractionFigureAvailable(in: $0) }
        CommandGroup(after: .saveItem) {
            // The room's exports: the same view the toolbar's Export menu lists (#1048), so the two cannot drift.
            RoomExportItems(appState: appState)
        }
        // The figure and the paragraph go where a copy goes: Edit, after the pasteboard's items, always listed and dimmed where they
        // cannot act (HIG, Menus). Copy Figure (#823) puts the Diffraction room's figure on the clipboard as PDF and PNG on ⇧⌘C, beside
        // Copy's ⌘C, which stays the system's for the inspector's fields; free in this app's key table.
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Copy Figure") { if let appState { ExportPanels.copyDiffractionFigure(appState: appState) } }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(diffractionFigure != true)
            Button("Copy Methods Paragraph") { if let appState { MethodsRecordExport.copyParagraph(appState: appState) } }
                .keyboardShortcut("c", modifiers: [.command, .option])
                .disabled(methods != true)
                .accessibilityIdentifier("menu.copyMethodsParagraph")
        }
    }
}

/// The room on screen's exports (#631), as the File menu lists them after its Save group and as the toolbar's Export button lists them
/// (#1048): one view in both places, so the two lists, their order and their enabled state cannot drift.
struct RoomExportItems: View {
    let appState: AppState?
    /// Whether an item that is off says why under its name: in the toolbar's list, which is read; the File menu stays one line an item.
    var showsReasons = false

    var body: some View {
        if let appState {
            let entries = RoomExportList.entries(in: appState)
            ForEach(RoomExport.Group.allCases) { group in
                let items = entries.filter { $0.export.group == group }
                if !items.isEmpty {
                    Section(group.title) {
                        ForEach(items) { entry in item(entry, appState: appState) }
                    }
                }
            }
            if appState.navigation.workspaceArea == .eels, appState.eels.hasImage {
                @Bindable var state = appState.eelsRoom
                MapsFigureOptions(room: "eels", hasPixelSize: appState.eels.scanPixel != nil, scaleBar: $state.exportScaleBar,
                                  regions: $state.exportRegions)
            }
            if appState.navigation.workspaceArea == .edx, appState.edx.hasImage {
                @Bindable var state = appState.edxRoom
                MapsFigureOptions(room: "edx", hasPixelSize: appState.edx.scanPixel != nil, scaleBar: $state.exportScaleBar,
                                  regions: $state.exportRegions)
            }
        }
    }

    private func item(_ entry: RoomExportList.Entry, appState: AppState) -> some View {
        Button {
            RoomExportList.run(entry.export, appState: appState)
        } label: {
            Text(entry.export.title)
            if showsReasons, let blocker = entry.blocker { Text(blocker) }
        }
        .exportKey(entry.export)
        .disabled(entry.blocker != nil)
        .accessibilityIdentifier("export.\(entry.id)")
    }
}

/// What a spectrum room's maps figure draws besides the maps, at the end of the room's list.
private struct MapsFigureOptions: View {
    let room: String
    let hasPixelSize: Bool
    @Binding var scaleBar: Bool
    @Binding var regions: Bool

    var body: some View {
        Section("On the Maps Figure") {
            // Off where the file has no pixel size: there is no length to draw.
            Toggle("Scale Bar", isOn: Binding(get: { scaleBar && hasPixelSize }, set: { scaleBar = $0 }))
                .disabled(!hasPixelSize)
                .accessibilityIdentifier("\(room).export.scaleBar")
            Toggle("Selected Region", isOn: $regions)
                .accessibilityIdentifier("\(room).export.regions")
        }
    }
}

private extension View {
    /// The keys of the three exports that have one: ⇧⌘E is the figure of the Image and the Diffraction room, one room being on screen at
    /// a time. ⌘E is the system's Use Selection for Find.
    @ViewBuilder
    func exportKey(_ export: RoomExport) -> some View {
        switch export {
        case .imageFigure, .diffractionFigure: self.keyboardShortcut("e", modifiers: [.command, .shift])
        case .transform: self.keyboardShortcut("e", modifiers: [.command, .option])
        case .results: self.keyboardShortcut("e", modifiers: [.command, .option, .shift])
        default: self
        }
    }
}
#endif // os(macOS) whole file
