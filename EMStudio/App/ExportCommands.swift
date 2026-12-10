//
//  ExportCommands.swift
//  Role: the File menu's export items, in their own `Commands`, so `ImageCommands` and `AppState` stay as they are; the scene adds
//        `ExportCommands()` to its `.commands`. They act on the focused window's `AppState`; the items are one view, `RoomExportItems`,
//        which the toolbar's Export menu lists too (#1048), so the two cannot drift. The menu lists only the room on
//        screen's exports, as mac4DSTEM's File menu does (#631, Paul's pick): Export Image… (⇧⌘E) and Export Profile… in the Image
//        room, Export Transform… (⌥⌘E), Export Radial Profile… and Export Spots… in the FFT room, Export Results… (⇧⌥⌘E) in the
//        Results room, and Export Session Report… in the Results room and the rooms that feed it (`FixedExports.listed(in:)`);
//        each still enabled only where it can act (`ExportSnapshot.availability`, `ExportSnapshot.fftAvailability`,
//        `SEMSessionLedger.hasRows`). The EDS room's nine (`ExportSnapshot.edsAvailability`), the EELS room's eleven
//        (`eelsAvailability`), the Patterns room's six (`patternsAvailability`), the Indexing room's five
//        (`indexingAvailability`) and the Maps room's six (`mapsAvailability`) are listed while their room shows its document,
//        each through the room's own export (`RoomExports`), the call its inspector button makes. Every room ends the group with
//        Export Methods Record… and puts Copy Methods Paragraph (⌥⌘C, the design's F3) in the Edit menu after the pasteboard's items (#818,
//        `MethodsRecordExport`), both enabled while the room holds a result. The Image, Diffraction and EELS rooms list Export
//        HyperSpy File… before it (#819, `HyperSpyExportPanel`) and the EELS room's core loss on its own item; a cube's write is
//        the room's running work, which ⌘. stops.
//
//        PLACEMENT: after the Save group, which this app's File menu fills with Close Image and Close Window (`ImageCommands`
//        replaces it) — the anchor already known to render here. `.importExport`, the HIG's home of Export, would put the items
//        in a group of their own, but it is not checked on screen in this window, and an item that silently does not appear
//        costs more than one without its own section; a Divider keeps them apart from Close. The drive confirms the menu,
//        and moving them is this one placement. ⇧⌘E collides with nothing in macTEM (⌘E is the system's Use Selection
//        for Find).
//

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

/// The room on screen's exports (#631), as the File menu lists them after its Save group and as the toolbar's Export menu lists them
/// (#1048): one view in both places, so the two lists, their order and their enabled state cannot drift. `dividesFromAbove` is the
/// File menu's: there a divider keeps the first group apart from Close; at the top of the toolbar's menu it would be a stray line.
struct RoomExportItems: View {
    let appState: AppState?
    var dividesFromAbove = true

    var body: some View {
        let availability = appState.map(ExportSnapshot.availability(of:))
        let fft = appState.map(ExportSnapshot.fftAvailability(of:))
        // Why an FFT item is off, or what it saves: the words the inspector's buttons had (`FFTExportMenu`, #1330).
        let fftEntries = appState.map { FFTExportMenu.entries(ExportSnapshot.fftAvailability(of: $0),
                                                              hasSpectrum: $0.openItems.selected?.fft.isSpectrumCurrent == true) } ?? []
        let hasResultRows = appState.flatMap { state in state.openItems.selected.map { !state.resultRows(of: $0).isEmpty } } ?? false
        let session = appState.map(SEMSessionLedger.hasRows(_:))
        let eds = appState.flatMap(ExportSnapshot.edsAvailability(of:))
        let eels = appState.flatMap(ExportSnapshot.eelsAvailability(of:))
        let patterns = appState.flatMap(ExportSnapshot.patternsAvailability(of:))
        let indexing = appState.flatMap(ExportSnapshot.indexingAvailability(of:))
        let maps = appState.flatMap(ExportSnapshot.mapsAvailability(of:))
        let fixed = FixedExports.listed(in: appState?.navigation.workspaceArea)
        let methods = appState.map(MethodsRecordExport.isAvailable(in:))
        let hyperSpy = appState.map { HyperSpyExportPanel.isAvailable(in: $0) }
        let diffractionFigure = appState.map { ExportSnapshot.diffractionFigureAvailable(in: $0) }
        // Export Figure…: the Image room's picture, or the Diffraction room's figure of the pattern on screen (#822). One item on
        // one key, as one room is on screen at a time.
        let inDiffraction = appState?.navigation.workspaceArea == .diffraction
        if fixed.contains(.image) || inDiffraction {
            if dividesFromAbove { Divider() }
            Button("Export Figure…") {
                guard let appState else { return }
                if inDiffraction { ExportPanels.exportDiffractionFigure(appState: appState) } else { ExportPanels.exportImage(appState: appState) }
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .disabled(inDiffraction ? diffractionFigure != true : availability?.image != true)
        }
        // The phase the Diffraction room shows, as CIF (#821); a phase row's context menu saves any phase of the library.
        if inDiffraction {
            Button("Save Phase as CIF…") {
                if let appState, let phase = PhaseCIF.shownPhase(in: appState) { PhaseCIF.save(phase, appState: appState) }
            }
            .disabled(appState.flatMap(PhaseCIF.shownPhase(in:)) == nil)
        }
        // The Image room's profile.
        if fixed.contains(.image) {
            Button("Export Profile…") {
                if let appState { ExportPanels.exportProfile(appState: appState) }
            }
            .disabled(availability?.profile != true)
        }
        // The Image room's objects and the Diffraction room's tables: the files that had a button in the inspector only (#1330).
        if let appState { textItems(appState) }
        // The FFT room's three, enabled with the spectrum on screen current.
        if fixed.contains(.fft) {
            if dividesFromAbove { Divider() }
            Button("Export Transform…") {
                if let appState { ExportPanels.exportTransform(appState: appState) }
            }
            .keyboardShortcut("e", modifiers: [.command, .option])
            .disabled(fft?.transform != true)
            .help(Self.help(.transform, in: fftEntries))
            Button("Export Radial Profile…") {
                if let appState { ExportPanels.exportRadialProfile(appState: appState) }
            }
            .disabled(fft?.profile != true)
            .help(Self.help(.profile, in: fftEntries))
            Button("Export Spots…") {
                if let appState { ExportPanels.exportSpots(appState: appState) }
            }
            .disabled(fft?.spots != true)
            .help(Self.help(.spots, in: fftEntries))
        }
        if dividesFromAbove && (fixed.contains(.results) || fixed.contains(.sessionReport)) { Divider() }
        // The Results room's one: every finished measurement of the file as one CSV. ⇧⌥⌘E is free (⌘E is the
        // system's Use Selection for Find; ⇧⌘E and ⌥⌘E are the Image and FFT rooms').
        if fixed.contains(.results) {
            Button("Export Results…") { if let appState { ExportPanels.exportResults(appState: appState) } }
            .keyboardShortcut("e", modifiers: [.command, .option, .shift])
            .disabled(availability?.results != true)
            .help(ResultsExportButton.help(enabled: availability?.results == true, hasRows: hasResultRows))
        }
        // The SEM session as one report (D-SEM-103): enabled wherever the SEM rooms hold a result; no key.
        if fixed.contains(.sessionReport) {
            Button("Export Session Report…") {
                if let appState { ExportPanels.exportSessionReport(appState: appState) }
            }
            .disabled(session != true)
        }
        // The EDS room's nine, in the menu only while that room shows a spectrum image.
        if let appState, let eds { edsItems(eds, appState: appState) }
        // The EELS room's eleven, on the same terms.
        if let appState, let eels { eelsItems(eels, appState: appState) }
        // The Patterns room's six, while that room shows a dataset.
        if let appState, let patterns { patternsItems(patterns, appState: appState) }
        // The Indexing room's five, on the same terms.
        if let appState, let indexing { indexingItems(indexing, appState: appState) }
        // The Maps room's six, while that room shows a map.
        if let appState, let maps { mapsItems(maps, appState: appState) }
        // Every room's methods record of its result (#818), last: it describes what the exports above hold. Before it, in the
        // Image and Diffraction rooms, the image or pattern as a HyperSpy file (#819).
        Divider()
        if let appState, [.image, .diffraction, .eels].contains(appState.navigation.workspaceArea) {
            hyperSpyItems(appState, available: hyperSpy == true)
        }
        Button("Export Methods Record…") { if let appState { MethodsRecordExport.exportRecord(appState: appState) } }
            .disabled(methods != true)
            .accessibilityIdentifier("menu.exportMethodsRecord")
    }

    /// Why an FFT item is off, or what it saves.
    private static func help(_ item: FFTExportMenu.Item, in entries: [FFTExportMenu.Entry]) -> String {
        entries.first { $0.item == item }?.help ?? item.saves
    }

    /// The Image room's Particles CSV and the Diffraction room's Readout, Spots, Tilt List and Powder files (`RoomTextExports`, #1330):
    /// an item that cannot run is dimmed and says why under its title.
    @ViewBuilder
    private func textItems(_ appState: AppState) -> some View {
        ForEach(RoomTextExport.listed(in: appState.navigation.workspaceArea)) { kind in
            let blocker = RoomTextExports.blocker(kind, appState: appState)
            Button {
                RoomTextExports.run(kind, appState: appState)
            } label: {
                Text("Export \(kind.title)")
                if let blocker { Text(blocker) }
            }
            .disabled(blocker != nil)
            .accessibilityIdentifier("menu.export.\(kind.rawValue)")
        }
    }

    /// Export HyperSpy File… (#819) in the Image, Diffraction and EELS rooms, and the EELS room's core loss on an item of its own. A
    /// cube's write is the EELS room's running work, which ⌘. stops.
    @ViewBuilder
    private func hyperSpyItems(_ appState: AppState, available: Bool) -> some View {
        Button("Export HyperSpy File…") { HyperSpyExportPanel.export(appState: appState) }
            .disabled(!available)
            .accessibilityIdentifier("menu.exportHyperSpy")
        if HyperSpyExportPanel.hasCoreLoss(appState) {
            Button("Export Core Loss HyperSpy File…") { HyperSpyExportPanel.export(appState: appState, coreLoss: true) }
                .disabled(!HyperSpyExportPanel.isAvailable(in: appState, coreLoss: true))
                .accessibilityIdentifier("menu.exportHyperSpyCoreLoss")
        }
    }

    /// The EDS room's exports, named and ordered as mac4DSTEM's Spectroscopy exports are: each enabled by the rule of its button in
    /// the room's inspector (`ExportSnapshot.edsAvailability`) and written by the room's own export (`RoomExports.eds`). No keys.
    @ViewBuilder
    private func edsItems(_ eds: EDSExportAvailability, appState: AppState) -> some View {
        Divider()
        Button("Export Spectrum CSV…") { RoomExports.eds(.spectrum, appState: appState) }
            .disabled(!eds.spectrum)
        Button("Export Maps…") { RoomExports.eds(.mapsPNG, appState: appState) }
            .disabled(!eds.maps)
        Button("Export Results CSV…") { RoomExports.eds(.results, appState: appState) }
            .disabled(!eds.results)
        Button("Export Method JSON…") { RoomExports.eds(.method, appState: appState) }
            .disabled(!eds.results)
        Button("Export Regions CSV…") { RoomExports.eds(.pins, appState: appState) }
            .disabled(!eds.regions)
        // The figures for a paper (#902), named as the inspector's buttons.
        Button("Export Spectrum PDF…") { RoomExports.eds(.spectrumPDF, appState: appState) }
            .disabled(!eds.spectrum)
        Button("Export Spectrum SVG…") { RoomExports.eds(.spectrumSVG, appState: appState) }
            .disabled(!eds.spectrum)
        Button("Export Maps PDF…") { RoomExports.eds(.mapsPDF, appState: appState) }
            .disabled(!eds.maps)
        Button("Export Maps SVG…") { RoomExports.eds(.mapsSVG, appState: appState) }
            .disabled(!eds.maps)
    }

    /// The EELS room's exports, each named "Export" and its inspector button's title, in the EDS items' order with the two the EELS
    /// room adds (`EELSExportAvailability.menuKinds`): enabled by the button's rule and written by the room's own export. No keys.
    @ViewBuilder
    private func eelsItems(_ eels: EELSExportAvailability, appState: AppState) -> some View {
        // First in its room (`FixedExports` lists none there).
        if dividesFromAbove { Divider() }
        ForEach(EELSExportAvailability.menuKinds) { kind in
            Button("Export \(kind.title)") { RoomExports.eels(kind, appState: appState) }
                .disabled(!eels.isEnabled(kind))
        }
        // What the exported maps carry, chosen where they are exported (#1330; the inspector's Export section had the two switches).
        Divider()
        let hasPixelSize = appState.eels.scanPixel != nil
        Toggle("Scale Bar on Exported Maps", isOn: Binding(get: { appState.eelsRoom.exportScaleBar && hasPixelSize },
                                                            set: { appState.eelsRoom.exportScaleBar = $0 }))
            .disabled(!hasPixelSize)
            .accessibilityIdentifier("eels.export.scaleBar")
        Toggle("Regions on Exported Maps", isOn: Binding(get: { appState.eelsRoom.exportRegions },
                                                          set: { appState.eelsRoom.exportRegions = $0 }))
            .accessibilityIdentifier("eels.export.regions")
    }

    /// The Patterns room's exports, each named "Export" and its inspector button's title, in the inspector's order: the map and the
    /// overlay items enabled by `ExportSnapshot.patternsAvailability`, each written by the room's own export. No keys.
    @ViewBuilder
    private func patternsItems(_ patterns: PatternsExportAvailability, appState: AppState) -> some View {
        Divider()
        ForEach(PatternsExportKind.allCases) { kind in
            Button("Export \(kind.title)") { RoomExports.patterns(kind, appState: appState) }
                .disabled(!patterns.isEnabled(kind))
        }
    }

    /// The Indexing room's exports, each named "Export" and its inspector button's title, in the inspector's order: all enabled once
    /// the run on screen has reached a point (`ExportSnapshot.indexingAvailability`), each written by the room's own export. No keys.
    @ViewBuilder
    private func indexingItems(_ indexing: IndexingExportAvailability, appState: AppState) -> some View {
        Divider()
        ForEach(IndexingExportKind.allCases) { kind in
            Button("Export \(kind.title)") { RoomExports.indexing(kind, appState: appState) }
                .disabled(!indexing.indexed)
        }
    }

    /// The Maps room's exports, each named "Export" and its inspector button's title, in the inspector's order: enabled by the
    /// button's rule (`ExportSnapshot.mapsAvailability`) and written by the room's own export. No keys.
    @ViewBuilder
    private func mapsItems(_ maps: MapsExportAvailability, appState: AppState) -> some View {
        Divider()
        ForEach(MapsExportKind.allCases) { kind in
            Button("Export \(kind.title)") { RoomExports.maps(kind, appState: appState) }
                .disabled(!maps.isEnabled(kind))
        }
    }
}

/// Which of the File menu's fixed export groups a room lists (#631): each room only its own, as mac4DSTEM's File menu does. No window
/// in focus lists none. The rooms with their own items (EDS, EELS, Patterns, Indexing, Maps) list them through their availability.
nonisolated enum FixedExports: Hashable, Sendable {
    case image, fft, results, sessionReport

    static func listed(in area: WorkspaceArea?) -> Set<FixedExports> {
        guard let area else { return [] }
        switch area {
        case .image: return [.image]
        case .fft: return [.fft]
        case .results: return [.results, .sessionReport]
        case .edx, .patterns, .indexing, .maps: return [.sessionReport]
        case .diffraction, .eels: return []
        }
    }
}
