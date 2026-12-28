//
//  PadImageFiles.swift
//  Role: what the iPad's Files picker offers: every type the shared readers open (`ImageFile`, #1302). The formats that need HDF5 (Velox
//        .emd, HyperSpy) follow when FormatoKit's HDF5 builds for iPadOS.
//

import TEMImages
import UniformTypeIdentifiers

nonisolated enum PadImageFiles {
    /// Every type `ImageFile.extensions` names, declared by an app or not.
    static let contentTypes = ImageFile.extensions.compactMap { UTType(filenameExtension: $0) }
}
