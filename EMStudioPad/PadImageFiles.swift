//
//  PadImageFiles.swift
//  Role: what the iPad's Files picker offers: every image the shared reader opens (`ImageOpening`), but for Velox and HyperSpy files (`.emd`,
//        `.hspy` and `.zspy`), which follow when FormatoKit's HDF5 is in the iPad app.
//

import TEMCore
import UniformTypeIdentifiers

nonisolated enum PadImageFiles {
    static let extensions = ImageOpening.readableExtensions.filter { $0 != "emd" }
    /// Every type `extensions` names, declared by an app or not.
    static let contentTypes = extensions.compactMap { UTType(filenameExtension: $0) }
}
