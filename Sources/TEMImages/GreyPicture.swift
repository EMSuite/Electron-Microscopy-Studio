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
    /// The finite range of the stored pixels, the window every image opens on, as on the Mac; nil when no pixel is finite.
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

    /// The 1st to 99th percentile of the finite pixels (linear between ranks, as numpy's `percentile`), read on at most 65 536 of them,
    /// evenly strided: the window Auto sets. Nil when it has no span.
    package static func autoWindow(of image: CalibratedImage) -> ClosedRange<Float>? {
        let step = max(1, image.stored.count / 65_536)
        var sample = stride(from: 0, to: image.stored.count, by: step).map { image.value(at: $0) }.filter(\.isFinite)
        guard sample.count >= 2 else { return nil }
        sample.sort()
        func at(_ q: Double) -> Float {
            let position = q * Double(sample.count - 1)
            let below = Int(position), above = min(below + 1, sample.count - 1)
            return sample[below] + (sample[above] - sample[below]) * Float(position - Double(below))
        }
        let low = at(0.01), high = at(0.99)
        return low < high ? low...high : nil
    }

    /// The picture: `window`'s lower edge black, its upper white, a pixel that is not finite black. Nil when the bytes make no image.
    package static func make(_ image: CalibratedImage, window: ClosedRange<Float>?) -> CGImage? {
        let low = window?.lowerBound ?? 0
        let span = window.map { $0.upperBound - $0.lowerBound } ?? 0
        func grey(_ v: Float) -> UInt8 {
            guard v.isFinite, span > 0 else { return 0 }
            return UInt8((min(max((v - low) / span, 0), 1) * 255).rounded())
        }
        let bytes: [UInt8]
        switch image.stored {
        case .uint8(let v):
            let table = (0...Int(UInt8.max)).map { grey(Float($0)) }
            bytes = v.map { table[Int($0)] }
        case .uint16(let v):
            let table = (0...Int(UInt16.max)).map { grey(Float($0)) }
            bytes = v.map { table[Int($0)] }
        case .float32(let v):
            bytes = v.map(grey)
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: image.width, height: image.height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: image.width,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
