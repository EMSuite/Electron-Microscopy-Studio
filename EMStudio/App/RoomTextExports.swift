//
//  RoomTextExports.swift
//  Role: the Image and Diffraction rooms' text files that had a button only in the inspector's Export section (#1330): the found
//        objects' CSV, and the Diffraction room's readout, Spots table, tilt list and powder files. Export has one home, the toolbar's
//        Export button (and the File menu, the same list); these are its items for the two rooms. Each item is off with its reason
//        (`blocker`), and a run writes into a UI journey's export folder, else through a save panel on the asking window.
//

import AppKit
import Foundation
import TEMCore
import TEMSession
import UniformTypeIdentifiers

/// One text file of the Image or Diffraction room.
nonisolated enum RoomTextExport: String, CaseIterable, Identifiable, Sendable {
    case particles, readout, spots, tiltList, powderCSV, powderXY

    var id: String { rawValue }

    /// The item's title after "Export ".
    var title: String {
        switch self {
        case .particles: "Particles CSV…"
        case .readout: "Readout CSV…"
        case .spots: "Spots CSV…"
        case .tiltList: "Tilt List CSV…"
        case .powderCSV: "Powder CSV…"
        case .powderXY: "Powder XY…"
        }
    }

    /// The room's items, in the order the menu lists them.
    static func listed(in area: WorkspaceArea?) -> [RoomTextExport] {
        switch area {
        case .image: [.particles]
        case .diffraction: [.readout, .spots, .tiltList, .powderCSV, .powderXY]
        case .fft, .results, .edx, .eels, .patterns, .indexing, .maps, nil: []
        }
    }
}

@MainActor
enum RoomTextExports {
    /// What a run would write: the text, the file's base name, its extension and type. Nil with `reason` while it cannot run.
    struct File {
        let text: String
        let baseName: String
        let fileExtension: String
        let type: UTType
    }

    /// The file of `kind` for the selected item, or why there is none yet.
    static func file(_ kind: RoomTextExport, appState: AppState) -> Result<File, Refusal> {
        guard let item = appState.openItems.selected else { return .failure(Refusal("Open a file first")) }
        let image = item.session.imageOrBlank
        let analysis = item.diffraction
        let isSimulation = DiffractionSections.kind(of: item.url) == .simulation
        switch kind {
        case .particles:
            guard let report = item.particles.report else { return .failure(Refusal("The objects need Show Objects first")) }
            return .success(File(text: ExportSnapshot.particlesCSV(report, image: image, openItems: appState.openItems),
                                 baseName: ParticleExport.baseName(of: image.fileName), fileExtension: "csv", type: .commaSeparatedText))
        case .readout:
            guard !(analysis.rings.isEmpty && analysis.spots.isEmpty) else {
                return .failure(Refusal("The readout needs a fitted ring or a measured spot"))
            }
            return .success(File(text: ExportSnapshot.diffractionCSV(analysis, image: image, openItems: appState.openItems),
                                 baseName: DiffractionReadoutExport.baseName(of: image.fileName), fileExtension: "csv",
                                 type: .commaSeparatedText))
        case .spots:
            let hasSpots = isSimulation ? !SimulationEmptyState.spotRows(of: item, image: image).isEmpty : !analysis.indexSpotRows.isEmpty
            guard hasSpots else {
                return .failure(Refusal(isSimulation ? "Show the simulated spots to list them" : "The Spots table needs Index's answer"))
            }
            return .success(File(text: ExportSnapshot.diffractionSpotsCSV(analysis, image: image, openItems: appState.openItems,
                                                                          simulation: isSimulation),
                                 baseName: DiffractionReadoutExport.spotsBaseName(of: image.fileName), fileExtension: "csv",
                                 type: .commaSeparatedText))
        case .tiltList:
            guard let plan = item.diffractionHolder.plan(analysis: analysis, image: image) else {
                return .failure(Refusal("The tilt list needs Index's orientation"))
            }
            return .success(File(text: ExportSnapshot.tiltListCSV(plan, image: image, openItems: appState.openItems),
                                 baseName: DiffractionTiltListExport.baseName(of: image.fileName), fileExtension: "csv",
                                 type: .commaSeparatedText))
        case .powderCSV:
            let table = DiffractionPowderSection.table(of: item, openItems: appState.openItems)
            guard !table.rows.isEmpty else { return .failure(Refusal("No powder pattern could be computed for this crystal")) }
            return .success(File(text: ExportSnapshot.powderCSV(table, image: image, openItems: appState.openItems),
                                 baseName: DiffractionPowderExport.baseName(of: image.fileName), fileExtension: "csv",
                                 type: .commaSeparatedText))
        case .powderXY:
            let table = DiffractionPowderSection.table(of: item, openItems: appState.openItems)
            guard let text = table.xy(phase: 0), let phase = table.phases.first else {
                return .failure(Refusal("No powder pattern could be computed for this crystal"))
            }
            return .success(File(text: text, baseName: DiffractionPowderExport.baseName(of: image.fileName, phase: phase.name),
                                 fileExtension: "xy", type: DiffractionPowderExport.xyType))
        }
    }

    /// Why the item is off, as its title's tail says it; nil when it can run.
    struct Refusal: Error, Equatable {
        let reason: String
        init(_ reason: String) { self.reason = reason }
    }

    /// Why `kind` cannot run now, or nil: the facts only, no file is built (the menu asks every time it is drawn).
    static func blocker(_ kind: RoomTextExport, appState: AppState) -> String? {
        guard let item = appState.openItems.selected else { return "Open a file first" }
        let image = item.session.imageOrBlank
        let analysis = item.diffraction
        let isSimulation = DiffractionSections.kind(of: item.url) == .simulation
        switch kind {
        case .particles:
            return item.particles.report == nil ? "The objects need Show Objects first" : nil
        case .readout:
            return analysis.rings.isEmpty && analysis.spots.isEmpty ? "The readout needs a fitted ring or a measured spot" : nil
        case .spots:
            let hasSpots = isSimulation ? !SimulationEmptyState.spotRows(of: item, image: image).isEmpty : !analysis.indexSpotRows.isEmpty
            return hasSpots ? nil : (isSimulation ? "Show the simulated spots to list them" : "The Spots table needs Index's answer")
        case .tiltList:
            return item.diffractionHolder.plan(analysis: analysis, image: image) == nil ? "The tilt list needs Index's orientation" : nil
        case .powderCSV:
            return DiffractionPowderSection.table(of: item, openItems: appState.openItems).rows.isEmpty
                ? "No powder pattern could be computed for this crystal" : nil
        case .powderXY:
            return DiffractionPowderSection.table(of: item, openItems: appState.openItems).xy(phase: 0) == nil
                ? "No powder pattern could be computed for this crystal" : nil
        }
    }

    /// Writes the file of `kind`: into `--export-dir` (a UI journey) without a panel, else where the save panel says.
    static func run(_ kind: RoomTextExport, appState: AppState) {
        guard case .success(let file) = file(kind, appState: appState) else { return }
        let fileName = "\(file.baseName).\(file.fileExtension)"
        if let directory = appState.exportDirectory {
            do {
                let url = try ExportDirectoryFile.write(file.text, named: fileName, into: directory)
                appState.statusText = "Exported \(url.lastPathComponent)"
            } catch { appState.present(error) }
            return
        }
        guard appState.exportsWriting == 0, let window = ExportPanels.hostWindow(for: appState) else {
            NSSound.beep()
            return
        }
        Task.immediate {
            let panel = ExportPanels.savePanel(type: file.type, name: fileName, directory: ExportPanels.defaultFolder(for: appState.openItems.selected?.url),
                                               message: "")
            guard await ExportPanels.present(panel, on: window) == .OK, let url = panel.url else { return }
            do {
                try Data(file.text.utf8).write(to: url, options: .atomic)
                appState.statusText = "Exported \(url.lastPathComponent)"
            } catch { appState.present(error) }
        }
    }
}
