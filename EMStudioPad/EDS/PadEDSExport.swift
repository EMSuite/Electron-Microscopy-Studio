//
//  PadEDSExport.swift
//  Role: the EDS room's exports: the files the Mac's room lists, each off with its reason while it cannot be written, made by the Mac's own
//        export and handed to Files.
//

import Foundation
import ShellEDXModel
import ShellSpectroscopy
import SwiftUI
import TEMBase
import TEMCore
import TEMSession
import UniformTypeIdentifiers

struct PadEDSExportMenu: View {
    let room: PadEDS
    let export: PadExport

    var body: some View {
        @Bindable var state = room.appState.edxRoom
        let entries = Self.entries(of: room)
        ForEach(RoomExport.Group.allCases) { group in
            Section(group.title) {
                ForEach(entries.filter { $0.export.group == group }) { entry in
                    Button { export.write(entry.export, of: room) } label: {
                        Text(entry.export.padTitle)
                        if let blocker = entry.blocker { Text(blocker) }
                    }
                    .disabled(entry.blocker != nil || export.isWriting)
                    .accessibilityIdentifier("pad.eds.export.\(entry.export.id)")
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

    /// The Mac's list without the session report, which is a window of its own there and gathers several rooms.
    static func entries(of room: PadEDS) -> [RoomExportList.Entry] { RoomExportList.entries(in: room.appState).filter { $0.export != .sessionReport } }
}

private extension RoomExport {
    /// "Maps PDF…": the menu is called Export already. The picture beside the PDF and the SVG says that it is a PNG.
    var padTitle: String { self == .eds(.mapsPNG) ? "Maps PNG\u{2026}" : title.hasPrefix("Export ") ? String(title.dropFirst("Export ".count)) : title }
}

extension PadExport {
    /// Writes one file of the EDS room; nothing where it cannot be written now.
    func write(_ file: RoomExport, of room: PadEDS) {
        let appState = room.appState
        guard RoomExportList.blocker(file, in: appState) == nil else { return }
        switch file {
        case .eds(let kind):
            write(appState.edx.exportStem + kind.suffix, kind.contentType.preferredFilenameExtension ?? "txt") { url in
                try await Self.write(kind, of: appState, to: url)
                return nil
            }
        case .methodsRecord:
            write(MethodsRecordExport.defaultName(fileName: appState.edx.fileName), "json") { url in
                try await Self.writeRecord(of: appState, to: url)
                return nil
            }
        default: break
        }
    }

    /// The room's export names its file itself, in the folder it is given: `url` has the same name.
    private static func write(_ kind: EDXExportKind, of appState: AppState, to url: URL) async throws {
        var said: String?
        await appState.edxRoom.export(kind, from: appState.edx, directory: url.deletingLastPathComponent()) { said = $0 }
        guard FileManager.default.fileExists(atPath: url.path) else { throw PadRooms.Refusal(sentence: said ?? "Nothing was written.") }
    }

    private static func writeRecord(of appState: AppState, to url: URL) async throws {
        guard await MethodsRecordExport.prepare(appState) else { throw PadRooms.Refusal(sentence: MethodsRecordExport.unreadableLine) }
        guard let record = MethodsRecordExport.record(of: appState) else { throw PadRooms.Refusal(sentence: "There is no result to describe yet.") }
        try Data(MethodsRecordExport.json(record, leaveOutFileNames: leavesOutFileNames).utf8).write(to: url, options: .atomic)
    }
}
