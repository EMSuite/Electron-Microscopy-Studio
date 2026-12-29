//
//  PadImageExport.swift
//  Role: the Export menu of the Image room: the picture as PNG and the profile as CSV, written by the Mac app's own export code into a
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

    func picture(of item: OpenItem) {
        if let image = item.session.image, let refusal = ExportSnapshot.refusal(width: image.width, height: image.height) {
            failure = ErrorDetail.text(refusal)
            return
        }
        guard let snapshot = ExportSnapshot.imageSnapshot(of: item) else { return }
        let options = ExportSnapshot.options(scaleBar: snapshot.defaults.scaleBar, marks: snapshot.defaults.marks, offersMarks: snapshot.defaults.offersMarks)
        write(snapshot.defaultName, "png") { _ = try await snapshot.write(to: $0, options: options) }
    }

    func profile(of item: OpenItem) {
        guard let snapshot = ExportSnapshot.profileSnapshot(of: item) else { return }
        write(snapshot.defaultName, "csv") { try await snapshot.write(to: $0) }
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
