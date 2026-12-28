//
//  GreyPicture.swift
//  Role: an image's pixels as an 8-bit grey `CGImage` over a contrast window, for a view that draws without Metal (the iPad app until
//        EMSuiteUI's Metal view builds for iPadOS). Display only: nothing measured reads it. Here, not in the iPad target, because the
//        package is optimised in Debug too and a 4096² image is 17 million pixels.
//

import CoreGraphics
import Foundation
import ImagoCore
import TEMBase

package nonisolated enum GreyPicture {
    /// The finite range of the stored pixels; nil when no pixel is finite.
    package static func range(of image: CalibratedImage) -> ClosedRange<Float>? {
        switch image.stored {
        case .uint8(let v): return v.min().flatMap { low in v.max().map { Float(low)...Float($0) } }
        case .uint16(let v): return v.min().flatMap { low in v.max().map { Float(low)...Float($0) } }
        case .float32(let v):
            var low = Float.infinity, high = -Float.infinity
            for x in v where x.isFinite { low = min(low, x); high = max(high, x) }
            return low <= high ? low...high : nil
        }
    }

    /// The window an image opens on, as on the Mac: Auto's, and the whole range of a picture whose contrast was chosen when it was exported
    /// or whose pixels leave Auto no span.
    package static func openingWindow(of image: CalibratedImage) -> ClosedRange<Float>? {
        (OpeningContrast.isRendered(notes: image.notes) ? nil : autoWindow(of: image)) ?? range(of: image)
    }

    /// `OpeningContrast.quantiles` of the finite pixels (linear between ranks, as numpy's `percentile`), read on at most 65 536 of them,
    /// evenly strided by an odd step (an even one reads the same few columns of every row): the window Auto sets. Nil when it has no span.
    package static func autoWindow(of image: CalibratedImage) -> ClosedRange<Float>? {
        let step = (image.stored.count + 65_535) / 65_536 | 1
        var sample = stride(from: 0, to: image.stored.count, by: step).map { image.value(at: $0) }.filter(\.isFinite)
        guard sample.count >= 2 else { return nil }
        sample.sort()
        func at(_ q: Double) -> Float {
            let position = q * Double(sample.count - 1)
            let below = Int(position), above = min(below + 1, sample.count - 1)
            let low = Double(sample[below]), high = Double(sample[above])
            return Float(low + (high - low) * (position - Double(below)))
        }
        let low = at(OpeningContrast.quantiles.lowerBound), high = at(OpeningContrast.quantiles.upperBound)
        return low < high ? low...high : nil
    }

    /// The black or the white edge moved to `value`: inside the file's range, and never past the other edge. The least window is a
    /// millionth of the range whatever was set before, so a slider pushed on and on never closes it; one narrower already stays as it is.
    package static func window(_ now: ClosedRange<Float>, black: Double? = nil, white: Double? = nil, in range: ClosedRange<Float>) -> ClosedRange<Float> {
        let low = Double(now.lowerBound), high = Double(now.upperBound)
        let least = max((Double(range.upperBound) - Double(range.lowerBound)) / 1e6, 16 * Double(max(now.lowerBound.magnitude, now.upperBound.magnitude).ulp))
        if let black { return Float(min(max(black, Double(range.lowerBound)), max(high - least, low)))...now.upperBound }
        if let white { return now.lowerBound...Float(max(min(white, Double(range.upperBound)), min(low + least, high))) }
        return now
    }

    /// The picture: `window`'s lower edge black, its upper white, a pixel that is not finite black. Nil when the bytes make no image.
    package static func make(_ image: CalibratedImage, window: ClosedRange<Float>?) -> CGImage? {
        // Double: the span of a float image that runs from -3e38 to 3e38 is no finite Float, and a grey of it would trap.
        let low = Double(window?.lowerBound ?? 0), span = Double(window?.upperBound ?? 0) - low
        func grey(_ v: Float) -> UInt8 {
            guard v.isFinite, span > 0 else { return 0 }
            return UInt8((min(max((Double(v) - low) / span, 0), 1) * 255).rounded())
        }
        var bytes = Data(count: image.stored.count)   // filled in place: a large picture is held once, not twice
        func fill(_ grey: (Int) -> UInt8) {
            bytes.withUnsafeMutableBytes { for i in $0.indices { $0[i] = grey(i) } }
        }
        switch image.stored {
        case .uint8(let v):
            let table = (0...Int(UInt8.max)).map { grey(Float($0)) }
            fill { table[Int(v[$0])] }
        case .uint16(let v):
            let table = (0...Int(UInt16.max)).map { grey(Float($0)) }
            fill { table[Int(v[$0])] }
        case .float32(let v):
            fill { grey(v[$0]) }
        }
        guard let provider = CGDataProvider(data: bytes as CFData) else { return nil }
        return CGImage(width: image.width, height: image.height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: image.width,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
