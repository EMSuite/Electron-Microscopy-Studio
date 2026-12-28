//
//  PadLibrary.swift
//  Role: the shared library (EMSuiteUI's ShellLibrary) as this app uses it: the files it lists, how one is opened, the picture its row gets,
//        and the example a first launch shows.
//

import CoreGraphics
import Foundation
import ImagoCore
import ShellLibrary
import TEMBase
import TEMSession

@MainActor
enum PadLibrary {
    static func model(images: PadImages) -> LibraryModel {
        LibraryModel(recents: LibraryStore.standard().map { LibraryRecents(store: $0) } ?? LibraryRecents(),
                     pictures: .standard(),
                     extensions: Set(PadImageFiles.extensions),
                     sets: LibraryFileSet.electronMicroscopyStudio,
                     system: .live,
                     ownFolder: URL.documentsDirectory,
                     examples: [LibraryExample(name: "Lattice with bright discs", kind: "Computed image",
                                               picture: Bundle.main.url(forResource: "LatticeExample", withExtension: "jpg")) {
                         _ = try await images.open(DemoDocuments.latticeURL)
                     }],
                     host: LibraryHost(picture: { await LibraryPicture.firstFrame(of: $0) }) { access in
                         let item = try await images.open(access.url, access: access)
                         return LibraryOpened(kind: item.stack == nil ? "Image" : "Image stack", picture: await picture(of: item))
                     })
    }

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
