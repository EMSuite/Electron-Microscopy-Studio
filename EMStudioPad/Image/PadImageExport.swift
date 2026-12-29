//
//  PadImageExport.swift
//  Role: the Export menu of the Image room: the picture as PNG, the profile and the atom columns as CSV, written by the Mac app's own export code into a
//        temporary folder, then handed to Files, where the person says where it goes.
//

import Foundation
import ImagoCore
import TEMBase
import TEMCore
import TEMSession

@Observable
final class PadImageExport {
    /// A written file on its way to Files.
    private(set) var file: URL?
    var isMoving = false
    private(set) var isWriting = false
    var failure: String?

    /// `showingColumns`: the Atom Columns step is in front, so its marks are part of the picture, and the measuring marks are not.
    func picture(of item: OpenItem, showingColumns: Bool) {
        if let image = item.session.image, let refusal = ExportSnapshot.refusal(width: image.width, height: image.height) {
            failure = ErrorDetail.text(refusal)
            return
        }
        guard let snapshot = ExportSnapshot.imageSnapshot(of: item, showingColumns: showingColumns, drawsMarks: !showingColumns) else { return }
        let options = ExportSnapshot.options(scaleBar: snapshot.defaults.scaleBar, marks: snapshot.defaults.marks, offersMarks: snapshot.defaults.offersMarks)
        write(snapshot.defaultName, "png") { _ = try await snapshot.write(to: $0, options: options) }
    }

    func profile(of item: OpenItem) {
        guard let snapshot = ExportSnapshot.profileSnapshot(of: item) else { return }
        write(snapshot.defaultName, "csv") { try await snapshot.write(to: $0) }
    }

    func columns(_ table: ColumnTableFile, of item: OpenItem) {
        guard let image = item.session.image, let text = ExportSnapshot.columnsCSV(table, of: item) else { return }
        write(table.baseName(of: image.fileName), "csv") { try Data(text.utf8).write(to: $0, options: .atomic) }
    }

    private func write(_ name: String, _ type: String, _ body: @escaping @Sendable (URL) async throws -> Void) {
        guard !isWriting else { return }
        isWriting = true
        failure = nil
        Task {
            defer { isWriting = false }
            do {
                // A folder of its own, so the file keeps its name; iPadOS empties the place.
                let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let url = folder.appending(path: name).appendingPathExtension(type)
                try await body(url)
                file = url
                isMoving = true
            } catch {
                failure = "The export failed. \(ErrorDetail.text(error))"
            }
        }
    }
}
