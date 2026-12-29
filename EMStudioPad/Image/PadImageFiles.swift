//
//  PadImageFiles.swift
//  Role: the images as a room of the iPad's window: its files are every image the shared reader opens (`ImageOpening`), but for the formats of
//        HDF5 (Velox and HyperSpy files), which follow once the Image room has opened them on iPad.
//

import CoreGraphics
import Foundation
import ImagoCore
import ShellLibrary
import SwiftUI
import TEMBase
import TEMCore
import TEMSession

extension PadImages: PadRoom {
    var landings: Set<FileInventory.Landing> { [.image] }
    var extensions: [String] { ImageOpening.readableExtensions.filter { $0 != "emd" } }
    var fileKinds: String { "TEM and SEM images and diffraction patterns" }

    var examples: [LibraryExample] {
        [LibraryExample(name: "Lattice with bright discs", kind: "Computed image",
                        picture: Bundle.main.url(forResource: "LatticeExample", withExtension: "jpg")) { [weak self] in
            _ = try await self?.open(DemoDocuments.latticeURL)
        }, LibraryExample(name: "Gold rings and spots", kind: "Computed diffraction pattern", picture: nil) { [weak self] in
            _ = try await self?.open(DemoDocuments.patternURL)
        }]
    }

    func open(_ access: LibraryAccess) async throws -> LibraryOpened {
        let item = try await open(access.url, access: access)
        return LibraryOpened(kind: item.stack == nil ? "Image" : "Image stack", picture: await Self.picture(of: item))
    }

    var openStage: String? { items.selected?.openStage?.sentence }
    var fileID: UUID? { page?.id }
    func keepWork() { work.flush() }

    func screen(in window: PadWindowParts) -> some View { PadImagesScreen(room: self, window: window) }

    /// The whole image in grey over its full range, small: what the row shows, whatever contrast is set on screen.
    private static func picture(of item: OpenItem) async -> LibraryPicture? {
        guard let canvas = item.presentation.canvas else { return nil }
        return await small(canvas)
    }

    @concurrent
    private nonisolated static func small(_ canvas: CanvasPixels) async -> LibraryPicture? {
        guard let thumbnail = canvas.thumbnail(maxSide: LibraryPictures.side) else { return nil }
        let bytes = thumbnail.normalized.map { UInt8(max(0, min(1, $0)) * 255) }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: thumbnail.width, height: thumbnail.height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: thumbnail.width,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return LibraryPicture(image)
    }
}
