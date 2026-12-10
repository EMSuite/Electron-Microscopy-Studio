//
//  PadImageModel.swift
//  Role: the iPad Image workspace's state and geometry. A first slice: one picture opened from Files through ImageIO (TIFF, PNG,
//        JPEG), shown fitted, zoomed and moved, with one measured line in pixels. The microscope formats, the calibration and
//        the display window come with FormatoKit and ImagoKit on iPadOS; this file is then replaced by the shared model.
//  SPDX-License-Identifier: GPL-3.0-only
//

import CoreGraphics
import Foundation
import ImageIO
import Observation

/// A measured line, in image pixels (x right, y down, the corner of the first pixel at 0, 0).
nonisolated struct PadMeasure: Equatable, Sendable {
    var start: CGPoint
    var end: CGPoint

    var lengthInPixels: Double {
        let dx = Double(end.x - start.x), dy = Double(end.y - start.y)
        return (dx * dx + dy * dy).squareRoot()
    }
}

/// Where the picture lies in its pane: fitted at zoom 1, larger above it, moved by `pan` (points).
nonisolated struct PadImageGeometry: Equatable, Sendable {
    let image: CGSize
    let box: CGSize
    let zoom: CGFloat
    let pan: CGSize

    /// Points per image pixel.
    var scale: CGFloat {
        guard image.width > 0, image.height > 0, box.width > 0, box.height > 0 else { return 1 }
        return min(box.width / image.width, box.height / image.height) * zoom
    }

    /// The picture's rectangle in the pane.
    var frame: CGRect {
        let width = image.width * scale, height = image.height * scale
        return CGRect(x: (box.width - width) / 2 + pan.width, y: (box.height - height) / 2 + pan.height, width: width, height: height)
    }

    func point(ofPixel pixel: CGPoint) -> CGPoint {
        CGPoint(x: frame.minX + pixel.x * scale, y: frame.minY + pixel.y * scale)
    }

    /// The image position under a point of the pane, held inside the picture.
    func pixel(at point: CGPoint) -> CGPoint {
        CGPoint(x: min(max((point.x - frame.minX) / scale, 0), image.width),
                y: min(max((point.y - frame.minY) / scale, 0), image.height))
    }
}

@Observable
final class PadImageModel {
    static let zoomRange: ClosedRange<CGFloat> = 1...64

    private(set) var image: CGImage?
    private(set) var name = ""
    var failure: String?
    /// 1 is the whole picture fitted in the pane.
    private(set) var zoom: CGFloat = 1
    var pan: CGSize = .zero
    var measure: PadMeasure?

    /// Opens the picture at `url` (a file picked in Files, read inside its security scope).
    func open(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let picture = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            failure = "\(url.lastPathComponent) could not be read as a picture."
            return
        }
        image = picture
        name = url.lastPathComponent
        failure = nil
        measure = nil
        fit()
    }

    func fit() {
        zoom = 1
        pan = .zero
    }

    func setZoom(_ value: CGFloat) {
        zoom = min(max(value, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        if zoom == 1 { pan = .zero }
    }

    var zoomWords: String {
        zoom == 1 ? "Fit" : "\(Self.number(Double(zoom), digits: 1))×"
    }

    var readout: String {
        if let measure { return "Length \(Self.number(measure.lengthInPixels, digits: 1)) px" }
        guard let image else { return "" }
        return "\(image.width) × \(image.height) px · \(zoomWords)"
    }

    static func number(_ value: Double, digits: Int) -> String {
        value.formatted(.number.precision(.fractionLength(digits)).grouping(.never))
    }
}
