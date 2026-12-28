//
//  OutlierPixels.swift
//  Role: a camera's hot and dead pixels and single spikes taken out of a frame before it is compared with another. They stay in place while the
//        specimen moves, so a registration that sees them finds no drift. A pixel is one when it lies more than `sigmas` standard
//        deviations of the frame's own pixel noise from the median of the 3 × 3 pixels around it, and it becomes that median; every other pixel stays.
//        A single bad column or row goes too (3 of 9 pixels); a block of 2 × 3 bad pixels or more does not.
//

package nonisolated enum OutlierPixels {
    /// At 8 a frame of Poisson noise loses next to nothing, down to a tenth of a count a pixel.
    package static let sigmas: Float = 8

    /// `pixels` (all finite) with the outliers replaced. The edge pixels are repeated outside the frame.
    package static func replaced(_ pixels: [Float], width: Int, height: Int) -> [Float] {
        let medians = medians(pixels, width: width, height: height)
        // The noise is the distances' standard deviation without the outliers, which a first, rougher limit from their mean leaves out.
        func spread(below limit: Float) -> (mean: Float, deviation: Float) {
            var sum = 0.0, squares = 0.0, count = 0
            for i in pixels.indices {
                let d = Double(abs(pixels[i] - medians[i]))
                if d <= Double(limit) { sum += d; squares += d * d; count += 1 }
            }
            return count > 0 ? (Float(sum / Double(count)), Float((squares / Double(count)).squareRoot())) : (0, 0)
        }
        // A normal distribution's mean distance is 0.8 standard deviations.
        let limit = sigmas * spread(below: sigmas * spread(below: .infinity).mean / 0.8).deviation
        var out = pixels
        for i in pixels.indices where abs(pixels[i] - medians[i]) > limit { out[i] = medians[i] }
        return out
    }

    /// `scipy.ndimage.median_filter(size=3, mode="nearest")`, eight pixels at a time.
    package static func medians(_ pixels: [Float], width: Int, height: Int) -> [Float] {
        typealias Eight = SIMD8<Float>
        // Three rows, each with its edge pixels repeated, and room for a last read of eight.
        let stride = width + 2 + 8
        var rows = [[Float]](repeating: [Float](repeating: 0, count: stride), count: 3)
        func fill(_ row: inout [Float], from r: Int) {
            let start = min(max(r, 0), height - 1) * width
            for c in 0..<width { row[c + 1] = pixels[start + c] }
            row[0] = row[1]
            row[width + 1] = row[width]
        }
        fill(&rows[0], from: -1)
        fill(&rows[1], from: 0)
        return [Float](unsafeUninitializedCapacity: pixels.count) { out, count in
            for r in 0..<height {
                fill(&rows[(r + 2) % 3], from: r + 1)
                rows[0].withUnsafeBytes { a in rows[1].withUnsafeBytes { b in rows[2].withUnsafeBytes { c in
                    var x = 0
                    while x < width {
                        func at(_ row: UnsafeRawBufferPointer, _ shift: Int) -> Eight { row.loadUnaligned(fromByteOffset: (x + shift) * 4, as: Eight.self) }
                        let m = median(at(a, 0), at(a, 1), at(a, 2), at(b, 0), at(b, 1), at(b, 2), at(c, 0), at(c, 1), at(c, 2))
                        for k in 0..<min(8, width - x) { out.initializeElement(at: r * width + x + k, to: m[k]) }
                        x += 8
                    }
                } } }
            }
            count = pixels.count
        }
    }

    /// The median of nine by 19 exchanges (J. L. Smith, "Implementing median filters in XC4000E FPGAs", 1996).
    @inline(__always)
    private static func median(_ v0: SIMD8<Float>, _ v1: SIMD8<Float>, _ v2: SIMD8<Float>, _ v3: SIMD8<Float>, _ v4: SIMD8<Float>, _ v5: SIMD8<Float>,
                               _ v6: SIMD8<Float>, _ v7: SIMD8<Float>, _ v8: SIMD8<Float>) -> SIMD8<Float> {
        var (p0, p1, p2, p3, p4, p5, p6, p7, p8) = (v0, v1, v2, v3, v4, v5, v6, v7, v8)
        @inline(__always) func order(_ a: inout SIMD8<Float>, _ b: inout SIMD8<Float>) { (a, b) = (pointwiseMin(a, b), pointwiseMax(a, b)) }
        order(&p1, &p2); order(&p4, &p5); order(&p7, &p8)
        order(&p0, &p1); order(&p3, &p4); order(&p6, &p7)
        order(&p1, &p2); order(&p4, &p5); order(&p7, &p8)
        order(&p0, &p3); order(&p5, &p8); order(&p4, &p7)
        order(&p3, &p6); order(&p1, &p4); order(&p2, &p5)
        order(&p4, &p7); order(&p4, &p2); order(&p6, &p4)
        order(&p4, &p2)
        return p4
    }
}
