//
//  PadScanExport.swift
//  Role: what the steps Patterns and Index export on iPad, written by the Mac's own exports with their methods record.
//

import ShellControls
import SwiftUI
import TEMCore
import TEMSession
import UniformTypeIdentifiers

struct PadScanExportItems: View {
    let room: PadMaps
    let export: PadExport

    var body: some View {
        ForEach([PatternsExportKind.mapPNG, .patternPNG, .metadataJSON, .methodJSON]) { kind in
            Button(kind.title) { PendingEdits.run { write(kind) } }
                .disabled(export.isWriting || (kind == .mapPNG && room.patterns.mapPresentation.canvas == nil) || (kind == .patternPNG && room.patterns.patternPosition == nil))
                .accessibilityIdentifier("pad.patterns.export.\(kind.rawValue)")
        }
    }

    private func write(_ kind: PatternsExportKind) {
        let session = room.patterns, stem = (session.fileName as NSString).deletingPathExtension
        let map = PatternsRoomState.mapMenu(session.virtualGrid, hasMix: false).lazy.compactMap { entry -> String? in
            if case .map(session.mapChoice, let title) = entry { title.lowercased() } else { nil }
        }.first ?? ""
        export.write(PadMapsExport.fileWords(stem + kind.suffix(position: session.patternPosition ?? session.pinned, map: map)),
                     kind.contentType.preferredFilenameExtension ?? "json") { url in
            try await PadMapsExport.write(to: url) { folder in
                var said = ""
                await PatternsRoomState().export(kind, from: session, directory: folder) { said = $0 }
                return said
            }
            return nil
        }
    }
}

struct PadRunExportItems: View {
    let room: PadMaps
    let export: PadExport

    var body: some View {
        ForEach(IndexingExportKind.allCases) { kind in
            Button(kind.title) { write(kind) }
                .disabled(export.isWriting || room.indexing.openInMapsRefusal != nil)
                .accessibilityIdentifier("pad.index.export.\(kind.rawValue)")
        }
    }

    private func write(_ kind: IndexingExportKind) {
        let session = room.indexing, stem = (session.patterns.fileName as NSString).deletingPathExtension
        export.write(PadMapsExport.fileWords(stem + kind.suffix(layer: session.layer)), kind.fileExtension) { url in
            try await PadMapsExport.write(to: url) { folder in
                var said = ""
                await IndexingRoomState().export(kind, from: session, directory: folder) { said = $0 }
                return said
            }
            return nil
        }
    }
}
