//
//  FFTPicture.swift
//  Role: the FFT room's two pictures as a canvas counts them, on iPad: a box drawn, moved or resized by a finger as the square region that
//        is transformed, and the transform in the shape its frequencies have. A canvas counts from the corner of the first pixel
//        (`PictureCorner`). The rules of a region and of a bin are ImagoFFT's, the ones the Mac's panes use.
//

import CoreGraphics
import ImagoCore
import ImagoFFT
import TEMCore

/// One gesture on the region's box, from the touch to the lift. A canvas reports a box by two opposite corners and lets it be any rectangle;
/// a region is a square of even side inside the image.
package nonisolated struct FFTBoxGesture: Equatable, Sendable {
    /// What the touch does to the box.
    package enum Grip: Equatable, Sendable {
        case draw
        case move
        case resize(FFTRegion.Corner)
    }

    /// The region as it was at the touch: a gesture counts from there, never from its own last step.
    package let start: PixelCrop?
    package let grip: Grip

    /// - Parameters:
    ///   - start: The region before the touch; nil where none is drawn yet.
    ///   - handle: The canvas's point of the corner in hand; nil while the whole box moves.
    package init(start: PixelCrop?, handle: CGPoint?) {
        self.start = start
        guard let start else { grip = .draw; return }
        guard let handle else { grip = .move; return }
        func distance(_ corner: FFTRegion.Corner) -> CGFloat {
            let at = Self.point(of: corner, in: start)
            return hypot(at.x - handle.x, at.y - handle.y)
        }
        grip = .resize(FFTRegion.Corner.allCases.min { distance($0) < distance($1) } ?? .bottomRight)
    }

    /// The region the box stands for now. Nil when `box` is no box, or when the image is too small for any region.
    ///
    /// - Parameter box: Two opposite corners as the canvas has them; while a new box is drawn, the first is where the touch began.
    package func region(of box: [CGPoint], width: Int, height: Int) -> PixelCrop? {
        guard box.count == 2 else { return nil }
        switch grip {
        case .draw:
            return FFTRegion.drawn(from: PictureCorner.imagePoint(box[0]).pixelPoint, to: PictureCorner.imagePoint(box[1]).pixelPoint,
                                   width: width, height: height)
        case .move:
            guard let start else { return nil }
            return FFTRegion.moved(start, dx: min(box[0].x, box[1].x) - Double(start.col), dy: min(box[0].y, box[1].y) - Double(start.row),
                                   width: width, height: height)
        case .resize(let corner):
            guard let start else { return nil }
            // The corner in hand is the one across from the corner that stays, also after it was dragged past it.
            let stays = Self.point(of: corner.opposite, in: start)
            let hand = CGPoint(x: abs(box[0].x - stays.x) > abs(box[1].x - stays.x) ? box[0].x : box[1].x,
                               y: abs(box[0].y - stays.y) > abs(box[1].y - stays.y) ? box[0].y : box[1].y)
            return FFTRegion.resized(start, corner: corner, to: PictureCorner.imagePoint(hand).pixelPoint, width: width, height: height)
        }
    }

    /// The box of a region: the edges of the pixels that are transformed, top left and bottom right.
    package static func box(of region: PixelCrop) -> [CGPoint] { [point(of: .topLeft, in: region), point(of: .bottomRight, in: region)] }

    private static func point(of corner: FFTRegion.Corner, in region: PixelCrop) -> CGPoint {
        PictureCorner.canvasPoint(ImagePoint(FFTRegion.point(of: corner, in: region)))
    }
}

private extension FFTRegion.Corner {
    nonisolated var opposite: FFTRegion.Corner {
        switch self {
        case .topLeft: .bottomRight
        case .topRight: .bottomLeft
        case .bottomLeft: .topRight
        case .bottomRight: .topLeft
        }
    }
}

/// The transform as a picture on a canvas. Its bins are as wide as they are high only where the image is square, so the picture gets the
/// shape of its frequencies: a ring is a circle.
package nonisolated struct FFTSpectrumPicture: Equatable, Sendable {
    /// The bins.
    package let width: Int
    package let height: Int
    /// What the canvas takes for the picture's size: one unit is a bin across, and as much frequency down.
    package let size: CGSize

    package init(width: Int, height: Int, spacingX: Double, unitsX: String, spacingY: Double, unitsY: String) {
        self.width = width
        self.height = height
        let aspect = SpectrumShape.aspect(width: width, height: height, spacingX: spacingX, unitsX: unitsX, spacingY: spacingY, unitsY: unitsY)
        size = CGSize(width: Double(width), height: Double(width) / aspect)
    }

    package init(_ spectrum: FFTSpectrumProduct) {
        self.init(width: spectrum.width, height: spectrum.height, spacingX: spectrum.spacingX, unitsX: spectrum.unitsX,
                  spacingY: spectrum.spacingY, unitsY: spectrum.unitsY)
    }

    private var binHeight: Double { height > 0 ? size.height / Double(height) : 1 }

    /// The bin a touch lies on; past the picture's edge, the last one.
    package func bin(at point: CGPoint) -> (row: Int, col: Int) {
        SpectrumBin.at(PictureCorner.imagePoint(CGPoint(x: point.x, y: point.y / binHeight)).pixelPoint, width: width, height: height)
    }

    /// Where a place in the transform is drawn: a spot's centroid lies between bins.
    package func point(row: Double, column: Double) -> CGPoint { CGPoint(x: column + 0.5, y: (row + 0.5) * binHeight) }
}

extension FFTSpectrumProduct {
    /// The display window as the shader and the exports take it: the owner's edges, else the product's default, as fractions of the
    /// canvas's range; with neither, the full range.
    package nonisolated func displayWindow(low: Float?, high: Float?) -> (low: Float, high: Float) {
        DisplayWindow.fractions(low: low ?? defaultWindow?.low, high: high ?? defaultWindow?.high, rawRange: canvas.rawRange)
    }
}
