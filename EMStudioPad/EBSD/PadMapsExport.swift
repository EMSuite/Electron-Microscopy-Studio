//
//  PadMapsExport.swift
//  Role: the EBSD room's exports on iPad: the map as it is on screen and the grain table, written by the Mac's own exports with their methods
//        record; the boundary angles as a table and the pole figures as they are on screen.
//

import Foundation
import ShellControls
import ShellExport
import ShellMetal
import ShellOrientation
import SwiftUI
import TEMCore
import TEMSession

struct PadMapsExportMenu: View {
    let room: PadMaps
    let export: PadExport

    var body: some View {
        switch room.step {
        case .patterns: PadScanExportItems(room: room, export: export)
        case .index: PadRunExportItems(room: room, export: export)
        case .maps, .texture: maps
        }
    }

    @ViewBuilder private var maps: some View {
        let session = room.session
        Menu("Map", systemImage: "map") {
            ForEach(FigureExport.Format.allCases, id: \.self) { format in
                Button("\(format.title)\u{2026}") { map(format) }.accessibilityIdentifier("pad.maps.export.map.\(format.rawValue)")
            }
        }
        .disabled(session.raster == nil || export.isWriting)
        .accessibilityIdentifier("pad.maps.export.map")
        Button("Grains (CSV)\u{2026}", systemImage: "tablecells") { PendingEdits.run { grains() } }
            .disabled(session.analysis == nil || room.isAnalysing || export.isWriting)
            .accessibilityIdentifier("pad.maps.export.grains")
        Button("Boundary Angles (CSV)\u{2026}", systemImage: "chart.bar") { PendingEdits.run { boundaries() } }
            .disabled(room.facts == nil || room.isAnalysing || export.isWriting)
            .accessibilityIdentifier("pad.maps.export.boundaries")
        Button("Pole Figures (PDF)\u{2026}", systemImage: "circle.grid.cross") { figures() }
            .disabled(room.texture.figures.isEmpty || export.isWriting)
            .accessibilityIdentifier("pad.maps.export.figures")
    }

    private var stem: String { (room.session.fileName as NSString).deletingPathExtension }

    private func map(_ format: FigureExport.Format) {
        let session = room.session
        export.write("\(stem) map \(PadMapsExport.fileWords(session.layer.title))", format.rawValue) { url in
            try await PadMapsExport.write(to: url) { folder in
                var said = ""
                await MapsRoomState().exportMap(from: session, format: format, directory: folder) { said = $0 }
                return said
            }
            return nil
        }
    }

    private func grains() {
        let session = room.session
        export.write("\(stem) grains", "csv") { url in
            try await PadMapsExport.settle(room)
            try await PadMapsExport.write(to: url) { folder in await PadMapsExport.grains(of: session, into: folder) }
            return nil
        }
    }

    private func boundaries() {
        export.write("\(stem) boundary angles", "csv") { url in
            try await PadMapsExport.boundaries(of: room).write(to: url, atomically: true, encoding: .utf8)
            return nil
        }
    }

    private func figures() {
        let figures = room.texture.figures, phase = room.session.document?.map.phases[id: room.texture.phaseID ?? 0]?.name ?? ""
        let title = PadExport.leavesOutFileNames ? phase : "\(stem), \(phase)", software = ExportSnapshot.provenance()
        export.write("\(stem) pole figures \(PadMapsExport.fileWords(phase))", "pdf") { url in
            try await PadMapsExport.figures(figures, title: title, software: software, to: url)
            return nil
        }
    }
}

enum PadMapsExport {
    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    /// Waits for the grains of the settings on screen, so no file holds those of the settings before.
    static func settle(_ room: PadMaps) async throws {
        guard await room.settled() else { throw Failure(errorDescription: room.failure ?? "The grains were not found.") }
    }

    static func boundaries(of room: PadMaps) async throws -> String {
        try await settle(room)
        return room.facts.map { csv($0.histogram) } ?? ""
    }

    nonisolated static func fileWords(_ words: String) -> String { words.replacing("/", with: "-").replacing(":", with: "-") }

    /// Lets one of the Mac's exports write into the file's folder, and gives what it wrote the file's name. `body` answers what the export said.
    static func write(to url: URL, _ body: @MainActor (URL) async -> String) async throws {
        let folder = url.deletingLastPathComponent()
        let said = await body(folder)
        guard let made = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first else { throw Failure(errorDescription: said) }
        if made.lastPathComponent != url.lastPathComponent { try FileManager.default.moveItem(at: made, to: url) }
    }

    /// Writes the Mac's grain table into `folder` and answers what the export said.
    static func grains(of session: OrientationMapSession, into folder: URL) async -> String {
        var said = ""
        await MapsRoomState().exportGrains(from: session, directory: folder) { said = $0 }
        return said
    }

    nonisolated static func csv(_ histogram: MisorientationHistogram) -> String {
        (["from_deg,to_deg,boundaries,percent"] + histogram.bins.map {
            String(format: "%g,%g,%d,%.6g", $0.range.lowerBound, $0.range.upperBound, $0.count, $0.percent)
        }).joined(separator: "\n") + "\n"
    }

    @concurrent nonisolated static func figures(_ figures: [OrientationFigure], title: String, software: String, to url: URL) async throws {
        let scene = OrientationScene.figures(figures, title: title, lut: Colormaps.lutRGBA(.inferno), style: FigureStyle(width: .mm190))
        try FigureExport.data(scene, format: .pdf, metadata: FigureMetadata(title: title, creator: software)).write(to: url)
    }
}
