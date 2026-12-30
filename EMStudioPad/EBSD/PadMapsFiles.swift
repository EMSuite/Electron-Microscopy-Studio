//
//  PadMapsFiles.swift
//  Role: the orientation maps as a room of the iPad's window: maps without patterns, as EDAX, Oxford, Bruker, EMsoft and orix write them.
//

import Foundation
import ShellLibrary
import SwiftUI
import TEMCore
import TEMSession

extension PadMaps: PadRoom {
    var landings: Set<FileInventory.Landing> { [.maps] }
    var extensions: [String] { ["ang", "ctf"] + EBSDOpening.h5Extensions }
    var fileKinds: String { "EBSD orientation maps" }

    var examples: [LibraryExample] {
        guard let url = DemoDocuments.Shipped.duplexSteelMap.url else { return [] }
        return [LibraryExample(name: "Duplex steel", kind: "Orientation map", picture: nil) { [weak self] in try await self?.open(url) }]
    }

    func open(_ access: LibraryAccess) async throws -> LibraryOpened {
        try await open(access.url, access: access)
        guard let raster = session.raster else { return LibraryOpened(kind: "Orientation map") }
        return LibraryOpened(kind: "Orientation map", picture: await Self.small(raster))
    }

    var openStage: String? { nil }
    var hasPicture: Bool { session.document != nil }
    func keepWork() {}

    func screen(in window: PadWindowParts) -> some View { PadMapsRoom(room: self, frame: window.frame, export: window.export) }

    /// The map in its colours, small: the library's row.
    @concurrent private nonisolated static func small(_ raster: OrientationMapRaster) async -> LibraryPicture? {
        MapsFigure.mapImage(raster).flatMap { LibraryPicture($0) }
    }
}
