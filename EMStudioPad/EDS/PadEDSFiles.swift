//
//  PadEDSFiles.swift
//  Role: the EDS spectra as a room of the iPad's window: every file the Mac's EDS room opens, Velox .emd and HyperSpy .hspy among them.
//

import CoreGraphics
import Foundation
import ShellEDXModel
import ShellLibrary
import SpectroCore
import SwiftUI
import TEMCore
import TEMSession

extension PadEDS: PadRoom {
    var landings: Set<FileInventory.Landing> { [.eds] }
    var extensions: [String] { EDXOpening.readableExtensions }
    var fileKinds: String { "EDS maps and spectra" }

    var examples: [LibraryExample] {
        [LibraryExample(name: "Particle in an Al matrix", kind: "Computed EDS map", picture: nil) { [weak self] in self?.openExample() }]
    }

    func open(_ access: LibraryAccess) async throws -> LibraryOpened {
        try await open(access.url, access: access)
        guard let source = session.source, !session.isSingleSpectrum else { return LibraryOpened(kind: "EDS spectrum") }
        return LibraryOpened(kind: "EDS map", picture: await Self.picture(of: source.scanImage, width: source.nx))
    }

    var openStage: String? {
        guard session.isOpening else { return nil }
        let part = Int(session.openProgress * 100)
        return part > 0 && part < 100 ? "Reading the spectra, \(part) %" : "Reading the spectra\u{2026}"
    }

    var hasPicture: Bool { session.hasImage }
    func keepWork() { appState.work.flush() }

    func screen(in window: PadWindowParts) -> some View { PadEDSRoom(room: self, frame: window.frame, export: window.export) }

    /// The scan image in grey over its full range, small; nil for a file without one.
    @concurrent
    nonisolated static func picture(of scan: [Float]?, width: Int) async -> LibraryPicture? {
        guard let scan, width > 0, scan.count >= width else { return nil }
        let finite = scan.lazy.filter(\.isFinite)
        guard let low = finite.min(), let high = finite.max(), high > low else { return nil }
        let height = scan.count / width, step = max(1, Int((Double(max(width, height)) / Double(LibraryPictures.side)).rounded(.up)))
        let columns = (width + step - 1) / step, rows = (height + step - 1) / step
        var bytes = [UInt8](repeating: 0, count: columns * rows)
        for row in 0..<rows {
            for column in 0..<columns {
                // The mean of the pixels one small pixel stands for.
                var sum: Float = 0, count: Float = 0
                for y in row * step..<min((row + 1) * step, height) {
                    for x in column * step..<min((column + 1) * step, width) where scan[y * width + x].isFinite {
                        sum += scan[y * width + x]
                        count += 1
                    }
                }
                if count > 0 { bytes[row * columns + column] = UInt8(max(0, min(1, (sum / count - low) / (high - low))) * 255) }
            }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: columns, height: rows, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: columns, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil,
                                  shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return LibraryPicture(image)
    }
}
