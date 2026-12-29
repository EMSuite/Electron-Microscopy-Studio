//
//  PlantedNoise.swift
//  Images of noise with known objects or a known lattice in it, the same on every run.
//

import Foundation

enum PlantedNoise {
    /// Normal deviates (SplitMix64, Box and Muller).
    nonisolated static func normal(_ count: Int, seed: UInt64) -> [Float] {
        var state = seed
        func uniform() -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return (Double((z ^ (z >> 31)) >> 11) + 0.5) / Double(1 << 53)
        }
        return (0..<count).map { _ in Float((-2 * log(uniform())).squareRoot() * cos(2 * Double.pi * uniform())) }
    }

    /// A square image, noise of one standard deviation on a level of 100, `height` added where `inside` (column, row) holds.
    nonisolated static func image(_ side: Int, seed: UInt64, height: Float, where inside: (Int, Int) -> Bool) -> [Float] {
        var pixels = normal(side * side, seed: seed)
        for y in 0..<side { for x in 0..<side { pixels[y * side + x] += 100 + (inside(x, y) ? height : 0) } }
        return pixels
    }
}
