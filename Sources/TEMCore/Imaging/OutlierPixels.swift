//
//  OutlierPixels.swift
//  Role: a camera's bad pixels and single spikes taken out of a frame before it is compared with another. Bad pixels stay in place while the
//        specimen moves, so a registration that sees them finds no drift. Each becomes the median of the 3 × 3 pixels around it; every other
//        pixel stays.
//
//  BAD PIXELS come from the series (`BadPixels`): a hot one is hot in every frame, so it stands out in the smallest value each pixel has in a
//  few frames, where an electron or a spike of one frame is gone; a dead one stands out in the largest. One frame cannot tell: in a sparse frame
//  every electron looks like a hot pixel.
//  SPIKES (cosmic rays, X-rays) come from the frame itself. A few pixels far outside its noise are spikes; many are the electrons of a sparse
//  frame, and then only one far above the usual electron is a spike.
//  WHAT STAYS: two bad lines side by side or a block of 2 × 3 bad pixels, which are their own median, and in a series of
//  under eight frames bad pixels beyond 2 % of the frame.
//

package nonisolated enum OutlierPixels {
    /// How many standard deviations of the noise a pixel must lie outside it.
    static let sigmas: Float = 8

    /// `pixels` (all finite) without the `bad` ones and without spikes.
    package static func replaced(_ pixels: [Float], bad: [Int] = [], width: Int, height: Int) -> [Float] {
        var out = pixels, around = medians(pixels, width: width, height: height)
        if !bad.isEmpty {
            for i in bad { out[i] = around[i] }
            around = medians(out, width: width, height: height)
        }
        let limit = spikeLimit(out, around, width: width)
        for i in out.indices where abs(out[i] - around[i]) > limit { out[i] = around[i] }
        return out
    }

    /// The distance from its median beyond which a pixel of the frame is a spike.
    static func spikeLimit(_ pixels: [Float], _ medians: [Float], width: Int) -> Float {
        func middle(beyond limit: Float) -> (value: Float, count: Int) {
            var distances: [Float] = []
            for i in pixels.indices {
                let d = abs(pixels[i] - medians[i])
                if d > limit { distances.append(d) }
            }
            let taken = sample(distances, width: width)
            return (taken.isEmpty ? 0 : taken[taken.count / 2], distances.count)
        }
        // Pixels that equal their median do not count: nearly all do in a counted frame of 0.05 electrons a pixel. A normal distribution's median
        // distance is 0.6745 standard deviations.
        let noise = sigmas * middle(beyond: 0).value / 0.6745, far = middle(beyond: noise)
        return far.count <= max(8, pixels.count / 1000) ? noise : max(noise, sigmas * far.value)
    }

    /// `values` in order, or some 65,536 of them, evenly taken; never the same few columns of the frame.
    static func sample(_ values: [Float], width: Int) -> [Float] {
        var every = max(1, values.count >> 16)
        while every > 1, gcd(every, width) != 1 { every += 1 }
        return stride(from: 0, to: values.count, by: every).map { values[$0] }.sorted()
    }

    private static func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }

    /// `scipy.ndimage.median_filter(size=3)` inside the frame, eight pixels at a time. A pixel on the edge takes the median of the nearest 3 × 3
    /// block in the frame, its neighbour's: whatever SciPy's edge modes repeat, a bad line on or next to the edge would be 6 of the 9.
    package static func medians(_ pixels: [Float], width: Int, height: Int) -> [Float] {
        typealias Eight = SIMD8<Float>
        // Three rows, each with one more pixel at either end, and room for a last read of eight.
        let stride = width + 2 + 8
        var rows = [[Float]](repeating: [Float](repeating: 0, count: stride), count: 3)
        func fill(_ row: inout [Float], from r: Int) {
            let inside = r < 0 ? min(2, height - 1) : r >= height ? max(height - 3, 0) : r, start = inside * width
            for c in 0..<width { row[c + 1] = pixels[start + c] }
            row[0] = row[min(3, width)]
            row[width + 1] = row[max(width - 2, 1)]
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

/// The bad pixels of a series, found in some of its frames given one at a time.
package nonisolated struct BadPixels {
    /// How many frames are looked at. Where a sparse frame has one electron a pixel, 1 pixel in 10 has one in each of five frames, and 1 in
    /// 60 in each of nine.
    package static let frames = 9
    private let width: Int
    private let height: Int
    private var lowest: [Float] = []
    private var highest: [Float] = []
    /// The frames the two maps hold: all given but the flat ones, which a camera or a program wrote for a frame it lost and which hide every hot
    /// pixel.
    package private(set) var used: [Int] = []
    /// The sum of each frame in `used`.
    private var counts: [Double] = []

    package init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    /// Takes in frame `index`, all of whose pixels are finite.
    package mutating func add(_ pixels: [Float], index: Int) {
        if pixels.allSatisfy({ $0 == pixels[0] }) { return }
        used.append(index)
        counts.append(pixels.reduce(0.0) { $0 + Double($1) })
        guard used.count > 1 else { return (lowest, highest) = (pixels, pixels) }
        for i in pixels.indices {
            lowest[i] = min(lowest[i], pixels[i])
            highest[i] = max(highest[i], pixels[i])
        }
    }

    /// Their places in the frame. Of three frames or more, electrons fall on the same pixel in all too rarely to matter. Of fewer they do not, so a pixel
    /// must also be a spike in the frames themselves, which `frame` reads again.
    package func found(frame: (Int) throws -> [Float]) rethrows -> [Int] {
        guard !used.isEmpty else { return [] }
        // A frame of under half the usual counts (the beam was blanked) hides the pixels that are hot in the beam only: looked for again without
        // it. Those found with it count as well: fewer frames find less. The usual is the median, which one bright frame or one spike does not
        // move.
        let usual = counts.sorted()[counts.count / 2], lit = used.indices.filter { counts[$0] >= usual / 2 }
        if usual > 0, lit.count < used.count {
            var without = BadPixels(width: width, height: height)
            for n in lit { without.add(try frame(used[n]), index: used[n]) }
            return try Set(without.found(frame: frame)).union(outstanding(frame: frame)).sorted()
        }
        return try outstanding(frame: frame)
    }

    /// The pixels that stand out of the two maps.
    private func outstanding(frame: (Int) throws -> [Float]) rethrows -> [Int] {
        let hot = OutlierPixels.medians(lowest, width: width, height: height), dead = OutlierPixels.medians(highest, width: width, height: height)
        var out = [Float](repeating: 0, count: lowest.count)
        for (sign, map, medians) in [(Float(1), lowest, hot), (-1, highest, dead)] {
            let distances = map.indices.map { sign * (map[$0] - medians[$0]) }
            let limit = limit(distances)
            for i in distances.indices where distances[i] > limit { out[i] = max(out[i], distances[i]) }
        }
        let bad = out.indices.filter { out[$0] > 0 }
        guard used.count < 3, !bad.isEmpty else { return bad }
        var limits: [Float] = []
        for index in used {
            var pixels = try frame(index)
            let around = OutlierPixels.medians(pixels, width: width, height: height)
            for i in bad { pixels[i] = around[i] }
            limits.append(OutlierPixels.spikeLimit(pixels, OutlierPixels.medians(pixels, width: width, height: height), width: width))
        }
        let limit = limits.reduce(0, +) / Float(limits.count)
        return bad.filter { out[$0] > limit }
    }

    /// The noise from the distance that 2 % of the pixels exceed, 2.054 standard deviations, or a line and a half of them where that is more. Of
    /// eight frames or more also from the median distance, which stands more bad pixels than that; of fewer sparse ones it would take the
    /// electrons that fall on a pixel in all of them.
    private func limit(_ distances: [Float]) -> Float {
        let taken = OutlierPixels.sample(distances, width: width)
        let beyond = Double(taken.count) * max(0.02, 1.5 / Double(min(width, height)))
        let wide = max(0, taken[max(0, taken.count - 1 - Int(beyond))] / 2.054)
        guard used.count >= 8 else { return OutlierPixels.sigmas * wide }
        let some = OutlierPixels.sample(distances.filter { $0 != 0 }.map(abs), width: width)
        return OutlierPixels.sigmas * min(wide, some.isEmpty ? wide : some[some.count / 2] / 0.6745)
    }
}
