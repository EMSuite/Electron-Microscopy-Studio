//
//  RoomExportList.swift
//  Role: everything a room can export, as one list (#1349): each file by name, under Figure, Table or Data, with the reason it is off.
//        The toolbar's Export button opens it and the File menu repeats it (`RoomExportItems`), and no inspector has an Export section
//        of its own. `RoomExport` is the pure part (which room lists which file, its name and its group); `RoomExportList` reads the
//        window (what is off and why) and runs a file through the room's own export.
//
//        A room lists all its files at all times, dimmed with a reason where one cannot be written yet: a list that changes its length
//        with the state hides what the room can do (HIG, Menus). What costs a computation (a powder pattern, the simulated spots) is
//        computed when its item is chosen, never to draw the list.
//

import Foundation
import ShellEDXModel
import ShellSpectroscopy
import TEMCore
import TEMSession
import UniformTypeIdentifiers

/// One file a room can write.
nonisolated enum RoomExport: Hashable, Identifiable {
    // Image
    case imageFigure, profile, particles, columns(ColumnTableFile), drift, imageTIFF
    // Diffraction
    case diffractionFigure, readout, spots, tiltList, powderCSV, powderXY, phaseCIF
    // FFT
    case transform, radialProfile, measuredSpots
    // Results, and the rooms that feed the SEM session
    case results, sessionReport
    // The rooms with export kinds of their own
    case eds(EDXExportKind), eels(EELSExportKind), patterns(PatternsExportKind), indexing(IndexingExportKind), maps(MapsExportKind)
    // Every room
    case hyperSpy, hyperSpyCoreLoss, methodsRecord

    /// The list's three groups, in order: a picture for a paper, a table for a spreadsheet, a file for another program.
    enum Group: String, CaseIterable, Identifiable {
        case figure, table, data

        var id: String { rawValue }
        var title: String {
            switch self {
            case .figure: "Figure"
            case .table: "Table"
            case .data: "Data"
            }
        }
    }

    /// The item's identifier in both menus, without spaces: "eds.spectrumPDF", "particles".
    var id: String {
        switch self {
        case .imageFigure, .diffractionFigure: "figure"
        case .eds(let kind): "eds.\(kind.rawValue)"
        case .eels(let kind): "eels.\(kind.rawValue)"
        case .patterns(let kind): "patterns.\(kind.rawValue)"
        case .indexing(let kind): "indexing.\(kind.rawValue)"
        case .maps(let kind): "maps.\(kind.rawValue)"
        case .profile: "profile"
        case .particles: "particles"
        case .columns(let table): "atomColumns.\(table.rawValue)"
        case .drift: "drift"
        case .imageTIFF: "tiff"
        case .readout: "readout"
        case .spots: "spots"
        case .tiltList: "tiltList"
        case .powderCSV: "powderCSV"
        case .powderXY: "powderXY"
        case .phaseCIF: "phaseCIF"
        case .transform: "transform"
        case .radialProfile: "radialProfile"
        case .measuredSpots: "measuredSpots"
        case .results: "results"
        case .sessionReport: "sessionReport"
        case .hyperSpy: "hyperSpy"
        case .hyperSpyCoreLoss: "hyperSpyCoreLoss"
        case .methodsRecord: "methodsRecord"
        }
    }

    /// The item's title, the same in the toolbar's list and in the File menu.
    var title: String {
        switch self {
        case .imageFigure, .diffractionFigure: "Export Figure…"
        case .profile: "Export Profile…"
        case .particles: "Export Particles CSV…"
        case .columns(.columns): "Export Atom Columns CSV…"
        case .columns(.distances): "Export Column Distances CSV…"
        case .columns(.strain): "Export Column Strain CSV…"
        case .drift: "Export Drift CSV…"
        case .imageTIFF: "Export TIFF…"
        case .readout: "Export Readout CSV…"
        case .spots: "Export Spots CSV…"
        case .tiltList: "Export Tilt List CSV…"
        case .powderCSV: "Export Powder CSV…"
        case .powderXY: "Export Powder XY…"
        case .phaseCIF: "Save Phase as CIF…"
        case .transform: "Export Transform…"
        case .radialProfile: "Export Radial Profile…"
        case .measuredSpots: "Export Spots…"
        case .results: "Export Results…"
        case .sessionReport: "Export Session Report…"
        case .eds(let kind): "Export \(Self.edsTitle(kind))"
        case .eels(let kind): "Export \(kind.title)"
        case .patterns(let kind): "Export \(kind.title)"
        case .indexing(let kind): "Export \(kind.title)"
        case .maps(let kind): "Export \(kind.title)"
        case .hyperSpy: "Export HyperSpy File…"
        case .hyperSpyCoreLoss: "Export Core Loss HyperSpy File…"
        case .methodsRecord: "Export Methods Record…"
        }
    }

    /// The EDS files as the EELS room names its own; the shared room's kinds say "Spectrum as CSV…".
    private static func edsTitle(_ kind: EDXExportKind) -> String {
        switch kind {
        case .results: "Results CSV…"
        case .method: "Method JSON…"
        case .spectrum: "Spectrum CSV…"
        case .spectrumMSA: "Spectrum MSA…"
        case .pins: "Regions CSV…"
        case .mapsPNG: "Maps…"
        case .spectrumPDF: "Spectrum PDF…"
        case .spectrumSVG: "Spectrum SVG…"
        case .mapsPDF: "Maps PDF…"
        case .mapsSVG: "Maps SVG…"
        case .compositionByClass: "Composition by Class CSV…"
        }
    }

    var group: Group {
        switch self {
        case .imageFigure, .diffractionFigure, .transform: .figure
        case .profile, .particles, .columns, .drift, .readout, .spots, .tiltList, .powderCSV, .radialProfile, .measuredSpots, .results: .table
        case .imageTIFF, .powderXY, .phaseCIF, .sessionReport, .hyperSpy, .hyperSpyCoreLoss, .methodsRecord: .data
        case .eds(let kind):
            switch kind {
            case .mapsPNG, .mapsPDF, .mapsSVG, .spectrumPDF, .spectrumSVG: .figure
            case .spectrum, .results, .pins, .compositionByClass: .table
            case .spectrumMSA, .method: .data
            }
        case .eels(let kind):
            switch kind {
            case .mapsPNG, .mapsPDF, .mapsSVG, .spectrumPDF, .spectrumSVG: .figure
            case .spectrum, .results, .regions, .diagnostics: .table
            case .spectrumMSA, .method: .data
            }
        case .patterns(let kind):
            switch kind {
            case .mapPNG, .patternPNG, .overlayPNG: .figure
            case .overlayCSV: .table
            case .metadataJSON, .methodJSON: .data
            }
        case .indexing(let kind):
            switch kind {
            case .mapPNG: .figure
            case .resultsCSV: .table
            case .ang, .ctf, .methodJSON: .data
            }
        case .maps(let kind):
            switch kind {
            case .map, .mapPDF, .mapSVG, .texture: .figure
            case .grains, .histogram: .table
            }
        }
    }

    /// Every file `area` can write, in the list's order: Figure, then Table, then Data. The EELS room lists the core loss as a file of
    /// its own when the document has one. Results (every measurement of the file, the tray's CSV…) is listed in the image rooms; the EDS and
    /// EELS rooms list their own results file.
    static func listed(in area: WorkspaceArea, hasCoreLoss: Bool = false) -> [RoomExport] {
        let all: [RoomExport]
        switch area {
        case .image:
            all = [.imageFigure, .profile, .particles] + ColumnTableFile.allCases.map { .columns($0) } + [.drift, .results, .imageTIFF, .hyperSpy, .methodsRecord]
        case .diffraction:
            all = [.diffractionFigure, .readout, .spots, .tiltList, .powderCSV, .results, .powderXY, .phaseCIF, .hyperSpy, .methodsRecord]
        case .fft: all = [.transform, .radialProfile, .measuredSpots, .results, .methodsRecord]
        case .edx:
            let kinds: [EDXExportKind] = [.mapsPNG, .mapsPDF, .mapsSVG, .spectrumPDF, .spectrumSVG, .results, .spectrum, .pins, .spectrumMSA, .method]
            all = kinds.map { .eds($0) } + [.sessionReport, .methodsRecord]
        case .eels:
            let kinds: [EELSExportKind] = [.mapsPNG, .mapsPDF, .mapsSVG, .spectrumPDF, .spectrumSVG, .results, .spectrum, .regions, .diagnostics,
                                           .spectrumMSA, .method]
            all = kinds.map { .eels($0) } + (hasCoreLoss ? [.hyperSpy, .hyperSpyCoreLoss] : [.hyperSpy]) + [.methodsRecord]
        case .patterns: all = PatternsExportKind.allCases.map { .patterns($0) } + [.sessionReport, .methodsRecord]
        case .indexing: all = IndexingExportKind.allCases.map { .indexing($0) } + [.sessionReport, .methodsRecord]
        case .maps: all = MapsExportKind.allCases.map { .maps($0) } + [.sessionReport, .methodsRecord]
        }
        return Group.allCases.flatMap { group in all.filter { $0.group == group } }
    }
}

/// The room on screen's list, read from the window.
enum RoomExportList {
    /// One item: the file, and why it cannot be written now (nil when it can).
    struct Entry: Identifiable {
        let export: RoomExport
        let blocker: String?

        var id: String { export.id }
    }

    /// The items of the room `appState` shows, in order.
    static func entries(in appState: AppState) -> [Entry] {
        let listed = RoomExport.listed(in: appState.navigation.workspaceArea, hasCoreLoss: HyperSpyExportPanel.hasCoreLoss(appState))
        return listed.map { Entry(export: $0, blocker: blocker($0, in: appState)) }
    }

    /// Why `export` cannot be written now, as the item says it; nil when it can.
    static func blocker(_ export: RoomExport, in appState: AppState) -> String? {
        if let reason = ToolbarExport.blocker(appState), export != .sessionReport { return reason }
        switch export {
        case .imageFigure:
            return ExportSnapshot.availability(of: appState).image ? nil : "The image is still opening"
        case .profile:
            return ExportSnapshot.availability(of: appState).profile ? nil : "Select a profile line first"
        case .particles:
            return appState.openItems.selected?.particles.report != nil ? nil : "Show Objects in the Particles step first"
        case .columns(let table):
            return appState.openItems.selected.map { table.blocker($0.columns) } ?? ToolbarExport.nothingSentence
        case .drift:
            guard let item = appState.openItems.selected else { return ToolbarExport.nothingSentence }
            if item.series == nil, item.made?.sum == nil { return "Only an image series has a drift" }
            return item.shownDrift == nil ? "Align and Sum first" : nil
        case .imageTIFF:
            return ImageTIFFExport.isAvailable(in: appState) ? nil : "Wait until the image is open and no other is being written"
        case .diffractionFigure:
            return ExportSnapshot.diffractionFigureAvailable(in: appState) ? nil : noPhase(in: appState) ?? "The pattern is not drawn yet"
        case .readout:
            guard let analysis = appState.openItems.selected?.diffraction else { return ToolbarExport.nothingSentence }
            return analysis.rings.isEmpty && analysis.spots.isEmpty ? "Fit a ring or measure a spot first" : nil
        case .spots:
            guard let item = appState.openItems.selected else { return ToolbarExport.nothingSentence }
            if DemoDocuments.isSimulation(item.url) { return noPhase(in: appState) }
            return item.diffraction.indexOutcome == nil ? "Index the pattern first" : nil
        case .tiltList:
            return appState.openItems.selected?.diffraction.indexedOrientation == nil ? "Index the pattern first" : nil
        case .powderCSV, .powderXY:
            return noPhase(in: appState)
        case .phaseCIF:
            return PhaseCIF.shownPhase(in: appState) == nil ? "Choose a phase of the library first" : nil
        case .transform, .radialProfile, .measuredSpots:
            return fftBlocker(export, in: appState)
        case .results:
            if ExportSnapshot.availability(of: appState).results { return nil }
            return appState.imageSession.isLoading ? "The file is still opening" : "Nothing measured yet"
        case .sessionReport:
            return SEMSessionLedger.hasRows(appState) ? nil : "No EDS or EBSD result yet"
        case .eds(let kind):
            return edsBlocker(kind, ExportSnapshot.edsAvailability(of: appState), isFitting: appState.edx.isFitting || appState.edx.isChecking,
                              isBusy: appState.edx.isBusy)
        case .eels(let kind):
            return eelsBlocker(kind, ExportSnapshot.eelsAvailability(of: appState))
        case .patterns(let kind):
            guard let available = ExportSnapshot.patternsAvailability(of: appState) else { return ToolbarExport.nothingSentence }
            if available.isEnabled(kind) { return nil }
            return kind == .mapPNG ? "The map is not ready yet" : "Turn the Kikuchi overlay on first"
        case .indexing:
            return ExportSnapshot.indexingAvailability(of: appState)?.indexed == true ? nil : "Index first"
        case .maps(let kind):
            guard let available = ExportSnapshot.mapsAvailability(of: appState) else { return ToolbarExport.nothingSentence }
            if available.isEnabled(kind) { return nil }
            switch kind {
            case .map, .mapPDF, .mapSVG: return "The map is not drawn yet"
            case .grains, .histogram: return "Segment the grains first"
            case .texture: return "The texture is not ready yet"
            }
        case .hyperSpy:
            return HyperSpyExportPanel.isAvailable(in: appState) ? nil : "Wait until the file is open and no other is being written"
        case .hyperSpyCoreLoss:
            return HyperSpyExportPanel.isAvailable(in: appState, coreLoss: true) ? nil : "Wait until no other file is being written"
        case .methodsRecord:
            return MethodsRecordExport.isAvailable(in: appState) ? nil : "No result to describe yet"
        }
    }

    /// A Simulation document with no phase shown has no pattern, spots or powder rings.
    private static func noPhase(in appState: AppState) -> String? {
        guard let item = appState.openItems.selected else { return ToolbarExport.nothingSentence }
        return SimulationEmptyState.isShown(for: item) ? "Choose a phase first" : nil
    }

    private static func fftBlocker(_ export: RoomExport, in appState: AppState) -> String? {
        let available = ExportSnapshot.fftAvailability(of: appState)
        guard available.transform else { return "The transform is not ready yet" }
        switch export {
        case .radialProfile: return available.profile ? nil : "No radial profile for this transform"
        case .measuredSpots: return available.spots ? nil : "Measure a spot first"
        default: return nil
        }
    }

    /// Why an EDS file is off, from the room's rule.
    static func edsBlocker(_ kind: EDXExportKind, _ available: EDSExportAvailability?, isFitting: Bool, isBusy: Bool = false) -> String? {
        guard let available else { return ToolbarExport.nothingSentence }
        switch kind {
        case .spectrum, .spectrumMSA, .spectrumPDF, .spectrumSVG:
            if !available.spectrum { return "No spectrum is shown" }
        case .mapsPNG, .mapsPDF, .mapsSVG:
            if !available.maps { return "No maps are shown" }
        case .results, .method, .compositionByClass:
            if !available.results { return isFitting ? "Wait until the fit has finished" : "Quantify first" }
        case .pins:
            if !available.regions { return "Pin a region first" }
        }
        // Not while a run is in flight: the file would hold numbers about to change (EMSuiteUI#125).
        return isBusy ? "Wait until the room has finished" : nil
    }

    /// Why an EELS file is off, from the room's rule.
    static func eelsBlocker(_ kind: EELSExportKind, _ available: EELSExportAvailability?) -> String? {
        guard let available else { return ToolbarExport.nothingSentence }
        if available.isEnabled(kind) { return nil }
        switch kind {
        case .spectrum, .spectrumMSA, .spectrumPDF, .spectrumSVG: return "No spectrum is shown"
        case .diagnostics where available.maps: return "This file holds no low loss"
        case .mapsPNG, .mapsPDF, .mapsSVG, .diagnostics, .method: return "Run first"
        case .results: return "Pick edges, then Run"
        case .regions: return "Pin a region first"
        }
    }

    /// Writes `export` through the room's own export, when it can be written.
    static func run(_ export: RoomExport, appState: AppState) {
        guard blocker(export, in: appState) == nil else { return }
        switch export {
        case .imageFigure: ExportPanels.exportImage(appState: appState)
        case .profile: ExportPanels.exportProfile(appState: appState)
        case .diffractionFigure: ExportPanels.exportDiffractionFigure(appState: appState)
        case .phaseCIF: if let phase = PhaseCIF.shownPhase(in: appState) { PhaseCIF.save(phase, appState: appState) }
        case .transform: ExportPanels.exportTransform(appState: appState)
        case .radialProfile: ExportPanels.exportRadialProfile(appState: appState)
        case .measuredSpots: ExportPanels.exportSpots(appState: appState)
        case .results: ExportPanels.exportResults(appState: appState)
        case .sessionReport: appState.resultsTray.showsReport = true
        case .eds(let kind): RoomExports.eds(kind, appState: appState)
        case .eels(let kind): RoomExports.eels(kind, appState: appState)
        case .patterns(let kind): RoomExports.patterns(kind, appState: appState)
        case .indexing(let kind): RoomExports.indexing(kind, appState: appState)
        case .maps(let kind): RoomExports.maps(kind, appState: appState)
        case .imageTIFF: ImageTIFFExport.export(appState: appState)
        case .hyperSpy: HyperSpyExportPanel.export(appState: appState)
        case .hyperSpyCoreLoss: HyperSpyExportPanel.export(appState: appState, coreLoss: true)
        case .methodsRecord: MethodsRecordExport.exportRecord(appState: appState)
        case .particles, .columns, .drift, .readout, .spots, .tiltList, .powderCSV, .powderXY:
            if let file = textFile(export, in: appState) {
                ExportPanels.exportText(file, appState: appState)
            } else {
                appState.statusText = "Nothing to export: no row could be computed"
            }
        }
    }

    /// The text of a table made when its item is chosen; nil when it has no row.
    static func textFile(_ export: RoomExport, in appState: AppState) -> ExportTextFile? {
        guard let item = appState.openItems.selected else { return nil }
        let image = item.session.imageOrBlank
        let openItems = appState.openItems
        let analysis = item.diffraction
        func csv(_ text: String, _ name: String, _ message: String) -> ExportTextFile {
            ExportTextFile(text: text, name: name, type: .commaSeparatedText, fileExtension: "csv", source: item.fileURL, message: message)
        }
        switch export {
        case .particles:
            guard let report = item.particles.report else { return nil }
            return csv(ExportSnapshot.particlesCSV(report, image: image, openItems: openItems), ExportSnapshot.particlesName(fileName: image.fileName),
                       "Each found object with its size, shape and note")
        case .columns(let table):
            return ExportSnapshot.columnsCSV(table, of: item).map { csv($0, table.baseName(of: image.fileName), table.message) }
        case .drift:
            guard let drift = item.shownDrift else { return nil }
            return csv(ExportSnapshot.driftCSV(drift, of: item), HyperSpyExport.stem(image.fileName) + " drift",
                       "How far each frame drifted, how well it matches the others, and whether it is in the sum")
        case .readout:
            return csv(ExportSnapshot.diffractionCSV(analysis, image: image, openItems: openItems),
                       DiffractionReadoutExport.baseName(of: image.fileName), "The rings and spots as the readout lists them, with the calibration")
        case .spots:
            let isSimulation = DemoDocuments.isSimulation(item.url)
            let hasRows = isSimulation ? !SimulationEmptyState.spotRows(of: item, image: image).isEmpty : !analysis.indexSpotRows.isEmpty
            guard hasRows else { return nil }
            return csv(ExportSnapshot.diffractionSpotsCSV(analysis, image: image, openItems: openItems, simulation: isSimulation, dynamical: item.dynamicalBeams),
                       DiffractionReadoutExport.spotsBaseName(of: image.fileName), "The spots as the Spots table lists them")
        case .tiltList:
            guard let plan = item.diffractionHolder.plan(analysis: analysis, image: image) else { return nil }
            return csv(ExportSnapshot.tiltListCSV(plan, image: image, openItems: openItems), DiffractionTiltListExport.baseName(of: image.fileName),
                       "The zone axes near the beam, with the tilts to each")
        case .powderCSV:
            let table = DiffractionPowderSection.table(of: item, openItems: openItems)
            guard !table.rows.isEmpty else { return nil }
            return csv(ExportSnapshot.powderCSV(table, image: image, openItems: openItems), DiffractionPowderExport.baseName(of: image.fileName),
                       "The peak table of the shown phases, with how it was computed")
        case .powderXY:
            let table = DiffractionPowderSection.table(of: item, openItems: openItems)
            guard let phase = table.phases.first, let text = table.xy(phase: 0) else { return nil }
            return ExportTextFile(text: text, name: DiffractionPowderExport.baseName(of: image.fileName, phase: phase.name),
                                  type: DiffractionPowderExport.xyType, fileExtension: "xy", source: item.url,
                                  message: "This crystal's drawn profile: two columns, position and intensity")
        default: return nil
        }
    }
}

/// A table as text, ready for the save panel (`ExportPanels.exportText`).
nonisolated struct ExportTextFile: Equatable {
    let text: String
    /// The name offered, without its extension.
    let name: String
    let type: UTType
    let fileExtension: String
    /// The file it was measured in, whose folder the panel opens in.
    let source: URL?
    let message: String

    var fileName: String { "\(name).\(fileExtension)" }
}
