//
//  ImageTIFFExport.swift
//  Role: Export TIFF… in the Image room (#1382): the image shown, with its counts at the bit depth they are held in and its scale, for
//        ImageJ, HyperSpy, GMS and this app (`ImageTIFF`, TEMCore). The figure is Export Figure…. The methods record, with how a sum or an
//        edited copy was made, is in the file as ImageJ's image info.
//
//        The panel, the names left out on request and the write off the main actor are as every export's.
//

import ShellExport
import SwiftUI
import TEMCore
import TEMSession
import UniformTypeIdentifiers

enum ImageTIFFExport {
    /// What a write needs, taken when the item is chosen; the image is shared, not copied.
    nonisolated struct Snapshot: Sendable {
        var image: CalibratedImage
        var record: MethodsRecord?
        var name: String
        var directory: URL?
    }

    static func isAvailable(in appState: AppState) -> Bool {
        appState.exportsWriting == 0 && appState.openItems.selected?.session.image != nil && !appState.imageSession.isLoading
    }

    static func snapshot(of appState: AppState, software: String = ExportSnapshot.softwareName()) -> Snapshot? {
        guard isAvailable(in: appState), let item = appState.openItems.selected, let image = item.session.image else { return nil }
        // A series' frames share a name: the file says which frame it is.
        let frame = item.stack == nil ? "" : " frame \(item.frame + 1)"
        return Snapshot(image: image, record: ExportSnapshot.imageMethods(of: item, image: image, exportKind: "image-tiff", drawn: [], software: software),
                        name: HyperSpyExport.stem(image.fileName) + frame, directory: ExportPanels.defaultFolder(for: item.fileURL))
    }

    @concurrent nonisolated static func write(_ snapshot: Snapshot, to url: URL, leaveOutFileNames: Bool, software: String) async throws {
        let record = leaveOutFileNames ? snapshot.record?.withoutFileNames() : snapshot.record
        // A simulated image has no record; what it says of itself (a run stopped before the end) goes along, unless file names stay out:
        // a note can hold one (the picture placed beside it, the atom model).
        let notes = leaveOutFileNames || snapshot.image.notes.isEmpty ? nil : snapshot.image.notes.joined(separator: "\n")
        try ImageTIFF.write(ImageTIFF.Frames(snapshot.image), header: ImageTIFF.Header(software: software, info: record?.json() ?? notes), to: url)
    }

    /// The save panel, then the write; with `--export-dir` (a UI journey) into that folder without a panel.
    @discardableResult
    static func export(appState: AppState) -> Task<Void, Never>? {
        guard let snapshot = snapshot(of: appState) else { return nil }
        if let directory = appState.exportDirectory {
            return Task.immediate {
                do {
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                } catch {
                    appState.present(error)
                    return
                }
                await finish(snapshot, to: directory.appendingPathComponent(snapshot.name + ".tif"), leaveOutFileNames: false, appState: appState)
            }
        }
        guard let window = ExportPanels.hostWindow(for: appState) else {
            PanelDoor.refuse(ExportPanels.windowIsAsking)
            return nil
        }
        let fileNames = ExportPanels.rememberedFileNameChoice()
        let panel = ExportPanels.savePanel(type: .tiff, name: snapshot.name, directory: snapshot.directory,
                                           message: "The image's values and scale, not the contrast on screen. ImageJ, HyperSpy and GMS read both.")
        panel.accessoryView = ExportPanels.fileNameAccessory(for: fileNames)
        return Task.immediate {
            guard await ExportPanels.present(panel, on: window) == .OK, let url = panel.url else { return }
            ExportPanels.remember(fileNames)
            await finish(snapshot, to: url, leaveOutFileNames: fileNames.leaveOut, appState: appState)
        }
    }

    private static func finish(_ snapshot: Snapshot, to url: URL, leaveOutFileNames: Bool, appState: AppState) async {
        appState.exportsWriting += 1
        defer { appState.exportsWriting -= 1 }
        appState.statusText = ExportSnapshot.exportingLine(name: url.lastPathComponent)
        do {
            try await write(snapshot, to: url, leaveOutFileNames: leaveOutFileNames, software: ExportSnapshot.softwareName())
            appState.statusText = "Exported \(url.lastPathComponent)"
        } catch { appState.present(error) }
    }
}
