//
//  StoredPixels+Gather.swift
//  Role: a rectangle of pixels read from an image in any of its eight orientations, at the bit depth the image is stored in. A crop,
//        a flip and a quarter turn are each one start index and two steps, so no pixel is interpolated, rounded or widened.
//

import TEMBase

nonisolated extension StoredPixels {
    /// `rows` × `columns` pixels: output (r, c) is the pixel at `start + r * rowStep + c * columnStep`. The caller keeps every index
    /// inside the image.
    func gathered(rows: Int, columns: Int, start: Int, rowStep: Int, columnStep: Int) -> StoredPixels {
        func gather<T>(_ values: [T]) -> [T] {
            values.withUnsafeBufferPointer { source in
                [T](unsafeUninitializedCapacity: rows * columns) { target, count in
                    var k = 0
                    for r in 0..<rows {
                        var index = start + r * rowStep
                        for _ in 0..<columns {
                            target.initializeElement(at: k, to: source[index])
                            index += columnStep
                            k += 1
                        }
                    }
                    count = k
                }
            }
        }
        switch self {
        case .uint8(let v): return .uint8(gather(v))
        case .uint16(let v): return .uint16(gather(v))
        case .float32(let v): return .float32(gather(v))
        }
    }

    /// Calls `body(k, value)` for `count` pixels from `start`, as Float32: a row read without widening the image.
    @inline(__always)
    func forEach(from start: Int, count: Int, _ body: (Int, Float) -> Void) {
        switch self {
        case .uint8(let v): v.withUnsafeBufferPointer { p in for k in 0..<count { body(k, Float(p[start + k])) } }
        case .uint16(let v): v.withUnsafeBufferPointer { p in for k in 0..<count { body(k, Float(p[start + k])) } }
        case .float32(let v): v.withUnsafeBufferPointer { p in for k in 0..<count { body(k, p[start + k]) } }
        }
    }
}
