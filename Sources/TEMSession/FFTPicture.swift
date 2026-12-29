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

/// One gesture on the region's box, from the touch to the lift. The canvas keeps the box square and inside the picture
/// (`CanvasModel.boxesAreSquare`) at any size and place; a region also has an even side of 32 or more and whole pixels.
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

    /// The gesture a box on the canvas shows once it has changed: a box of the region's size moves, any other is resized by the corner across
    /// from the one that stays.
    ///
    /// - Parameter box: As in `region(of:width:height:)`, at its first change.
    package init(start: PixelCrop?, box: [CGPoint]) {
        guard let start, box.count == 2, abs(abs(box[1].x - box[0].x) - Double(start.width)) > 1e-6 else {
            self.init(start: start, handle: nil)
            return
        }
        let middle = CGPoint(x: Double(start.col) + Double(start.width) / 2, y: Double(start.row) + Double(start.height) / 2)
        self.init(start: start, handle: CGPoint(x: 2 * middle.x - box[0].x, y: 2 * middle.y - box[0].y))
    }

    /// The region the box stands for now. Nil when `box` is no box, or when the image is too small for any region.
    ///
    /// - Parameter box: Two opposite corners as the canvas has them: the one that stays, then the one in hand. While the whole box moves
    ///   their order does not count.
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
            // From the region's own corner, not the box's: near the picture's edge the box has moved in, and the region does so by itself.
            return FFTRegion.resized(start, corner: corner, to: PictureCorner.imagePoint(box[1]).pixelPoint, width: width, height: height)
        }
    }

    /// The box of a region: the edges of the pixels that are transformed, top left and bottom right.
    package static func box(of region: PixelCrop) -> [CGPoint] { [point(of: .topLeft, in: region), point(of: .bottomRight, in: region)] }

    private static func point(of corner: FFTRegion.Corner, in region: PixelCrop) -> CGPoint {
        PictureCorner.canvasPoint(ImagePoint(FFTRegion.point(of: corner, in: region)))
    }
}

/// The transform as a picture on a canvas. Its bins are as wide as they are high only where the image is square, so the picture gets the
/// shape of its frequencies: a ring is a circle. Its width is always the same, so a canvas and its zoom stay while a box is resized.
package nonisolated struct FFTSpectrumPicture: Equatable, Sendable {
    package static let side = 1000.0

    /// The bins.
    package let width: Int
    package let height: Int
    /// What the canvas takes for the picture's size: as much frequency across as down for the same length.
    package let size: CGSize

    package init(width: Int, height: Int, spacingX: Double, unitsX: String, spacingY: Double, unitsY: String) {
        self.width = width
        self.height = height
        let aspect = SpectrumShape.aspect(width: width, height: height, spacingX: spacingX, unitsX: unitsX, spacingY: spacingY, unitsY: unitsY)
        // Rounded: every square region has the same shape, whatever its steps are rounded to.
        size = CGSize(width: Self.side, height: (Self.side / aspect * 1000).rounded() / 1000)
    }

    package init(_ spectrum: FFTSpectrumProduct) {
        self.init(width: spectrum.width, height: spectrum.height, spacingX: spectrum.spacingX, unitsX: spectrum.unitsX,
                  spacingY: spectrum.spacingY, unitsY: spectrum.unitsY)
    }

    private var binWidth: Double { width > 0 ? size.width / Double(width) : 1 }
    private var binHeight: Double { height > 0 ? size.height / Double(height) : 1 }

    /// The bin a touch lies on; past the picture's edge, the last one.
    package func bin(at point: CGPoint) -> (row: Int, col: Int) {
        SpectrumBin.at(PictureCorner.imagePoint(CGPoint(x: point.x / binWidth, y: point.y / binHeight)).pixelPoint, width: width, height: height)
    }

    /// Where a place in the transform is drawn: a spot's centroid lies between bins.
    package func point(row: Double, column: Double) -> CGPoint { CGPoint(x: (column + 0.5) * binWidth, y: (row + 0.5) * binHeight) }

    // MARK: Spots

    /// A spot's place: its measured centroid, or the bin that was touched while it has none.
    package func point(of spot: FFTSpot) -> CGPoint {
        guard let measured = spot.measured else { return point(row: Double(spot.row), column: Double(spot.col)) }
        return point(row: measured.centroidRow, column: measured.centroidCol)
    }

    /// The other spot of the pair: a real image has every reflection twice, across from each other. Nil for a spot that was not measured.
    package func partner(of spot: FFTSpot) -> CGPoint? {
        spot.measured.map { point(row: Double(2 * (height / 2)) - $0.centroidRow, column: Double(2 * (width / 2)) - $0.centroidCol) }
    }

    package enum Touch: Equatable, Sendable {
        case select(FFTSpot.ID)
        case measure(row: Int, col: Int)
    }

    /// What a touch at `point` does: it selects the nearest spot no farther than `reach` from it, itself or by its partner, else it measures.
    ///
    /// - Parameters:
    ///   - spots: Those of the transform shown.
    ///   - reach: In the units of `size`, so that it is one distance on screen at every zoom.
    package func touch(at point: CGPoint, spots: [FFTSpot], reach: Double) -> Touch {
        func distance(_ spot: FFTSpot) -> Double {
            [self.point(of: spot), partner(of: spot)].compactMap { $0.map { hypot($0.x - point.x, $0.y - point.y) } }.min() ?? .infinity
        }
        if let nearest = spots.min(by: { distance($0) < distance($1) }), distance(nearest) <= reach { return .select(nearest.id) }
        let bin = bin(at: point)
        return .measure(row: bin.row, col: bin.col)
    }
}

extension FFTSpectrumProduct {
    /// The display window as the shader and the exports take it: the owner's edges, else the product's default, as fractions of the
    /// canvas's range; with neither, the full range.
    package nonisolated func displayWindow(low: Float?, high: Float?) -> (low: Float, high: Float) {
        DisplayWindow.fractions(low: low ?? defaultWindow?.low, high: high ?? defaultWindow?.high, rawRange: canvas.rawRange)
    }
}
