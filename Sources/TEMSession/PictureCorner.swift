//
//  PictureCorner.swift
//  Role: from a point on a picture as a canvas counts it to a point of the image, and back. A canvas counts from the corner of the first
//        pixel, an image from that pixel's centre: half a pixel lies between them.
//

import CoreGraphics
import ImagoCore
import TEMCore

package nonisolated enum PictureCorner {
    package static func imagePoint(_ point: CGPoint) -> ImagePoint { ImagePoint(x: point.x - 0.5, y: point.y - 0.5) }

    package static func canvasPoint(_ point: ImagePoint) -> CGPoint { CGPoint(x: point.x + 0.5, y: point.y + 0.5) }

    /// The pixel a touch at `point` reads. On the picture's own edge, where a finger dragged past it is held, that is the last one.
    package static func pixel(at point: CGPoint, of image: CalibratedImage) -> ImagePoint {
        let point = imagePoint(point)
        return ImagePoint(x: min(max(point.x, 0), Double(image.width - 1)), y: min(max(point.y, 0), Double(image.height - 1)))
    }
}
