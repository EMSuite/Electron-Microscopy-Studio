//
//  PadEELSExport.swift
//  Role: the EELS room's exports: the files the Mac's room lists, each off with its reason while it cannot be written, made by the Mac's own
//        export and handed to Files.
//

import Foundation
import SwiftUI
import TEMBase
import TEMCore
import TEMSession
import UniformTypeIdentifiers

struct PadEELSExportMenu: View {
    let room: PadEELS
    let export: PadExport

    var body: some View {
        @Bindable var state = room.appState.eelsRoom
        let entries = RoomExportList.entries(in: room.appState)
        ForEach(RoomExport.Group.allCases) { group in
            Section(group.title) {
                ForEach(entries.filter { $0.export.group == group }) { entry in
                    Button { export.write(entry.export, of: room) } label: {
                        Text(entry.export.padEELSTitle)
                        if let blocker = entry.blocker { Text(blocker) }
                    }
                    .disabled(entry.blocker != nil || export.isWriting)
                    .accessibilityIdentifier("pad.eels.export.\(entry.export.id)")
                }
            }
        }
        if !room.session.isSingleSpectrum {
            Section("On the Maps") {
                Toggle("Scale Bar", isOn: $state.exportScaleBar).disabled(room.session.scanPixel == nil)
                Toggle("Regions", isOn: $state.exportRegions)
            }
        }
    }
}

private extension RoomExport {
    /// "Maps PDF…": the menu is called Export already. The picture beside the PDF and the SVG says that it is a PNG.
    var padEELSTitle: String { self == .eels(.mapsPNG) ? "Maps PNG\u{2026}" : title.hasPrefix("Export ") ? String(title.dropFirst("Export ".count)) : title }
}

extension PadExport {
    /// Writes one file of the EELS room; nothing where it cannot be written now.
    func write(_ file: RoomExport, of room: PadEELS) {
        let appState = room.appState
        guard RoomExportList.blocker(file, in: appState) == nil else { return }
        switch file {
        case .eels(let kind):
            write((appState.eels.fileName as NSString).deletingPathExtension + kind.suffix, kind.contentType.preferredFilenameExtension ?? "txt") { url in
                try await Self.write(kind, of: appState, to: url)
                return nil
            }
        case .hyperSpy, .hyperSpyCoreLoss:
            let software = ExportSnapshot.softwareName(), leavesOut = Self.leavesOutFileNames
            guard let snapshot = HyperSpyExportPanel.snapshot(of: appState, coreLoss: file == .hyperSpyCoreLoss, software: software) else { return }
            write(snapshot.name, "hspy") { url in
                try await HyperSpyExportPanel.write(snapshot, to: url, leaveOutFileNames: leavesOut, software: software)
                return nil
            }
        case .methodsRecord:
            write(MethodsRecordExport.defaultName(fileName: appState.eels.fileName), "json") { url in
                try await Self.writeEELSRecord(of: appState, to: url)
                return nil
            }
        default: break
        }
    }

    /// The room's export names its file itself, in the folder it is given: `url` has the same name.
    private static func write(_ kind: EELSExportKind, of appState: AppState, to url: URL) async throws {
        var said: String?
        await appState.eelsRoom.export(kind, from: appState.eels, maps: EELSMapsBlock.shownMaps(appState.eels, appState.eelsRoom),
                                       directory: url.deletingLastPathComponent()) { said = $0 }
        guard FileManager.default.fileExists(atPath: url.path) else { throw PadRooms.Refusal(sentence: said ?? "Nothing was written.") }
    }

    private static func writeEELSRecord(of appState: AppState, to url: URL) async throws {
        guard await MethodsRecordExport.prepare(appState) else { throw PadRooms.Refusal(sentence: MethodsRecordExport.unreadableLine) }
        guard let record = MethodsRecordExport.record(of: appState) else { throw PadRooms.Refusal(sentence: "There is no result to describe yet.") }
        try Data(MethodsRecordExport.json(record, leaveOutFileNames: leavesOutFileNames).utf8).write(to: url, options: .atomic)
    }
}
