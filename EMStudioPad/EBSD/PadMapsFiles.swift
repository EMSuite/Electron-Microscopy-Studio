//
//  PadMapsFiles.swift
//  Role: EBSD as a room of the iPad's window: scans with their patterns, and maps without, as EDAX, Oxford, Bruker, EMsoft and orix write them.
//

import Foundation
import ShellLibrary
import SwiftUI
import TEMCore
import TEMSession

extension PadMaps: PadRoom {
    var landings: Set<FileInventory.Landing> { [.patterns, .maps] }
    var extensions: [String] { ["ang", "ctf"] + EBSDOpening.h5Extensions }
    var fileKinds: String { "EBSD patterns and orientation maps" }

    var examples: [LibraryExample] {
        [("Nickel", "EBSD patterns", DemoDocuments.Shipped.nickelEBSD.url), ("Duplex steel", "Orientation map", DemoDocuments.Shipped.duplexSteelMap.url)]
            .compactMap { name, kind, url in
                url.map { url in LibraryExample(name: name, kind: kind, picture: nil) { [weak self] in try await self?.open(url) } }
            }
    }

    func open(_ access: LibraryAccess) async throws -> LibraryOpened {
        try await open(access.url, access: access)
        let kind = patterns.hasDataset ? "EBSD patterns" : "Orientation map"
        guard let raster = session.raster else { return LibraryOpened(kind: kind) }
        return LibraryOpened(kind: kind, picture: await Self.small(raster))
    }

    var openStage: String? { nil }
    var hasPicture: Bool { session.document != nil || patterns.hasDataset }
    func keepWork() { leaveScreen() }

    func screen(in window: PadWindowParts) -> some View { PadMapsRoom(room: self, frame: window.frame, export: window.export) }

    /// The map in its colours, small: the library's row.
    @concurrent private nonisolated static func small(_ raster: OrientationMapRaster) async -> LibraryPicture? {
        MapsFigure.mapImage(raster).flatMap { LibraryPicture($0) }
    }
}
