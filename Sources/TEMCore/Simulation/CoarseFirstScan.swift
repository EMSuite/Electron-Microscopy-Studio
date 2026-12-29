//
//  CoarseFirstScan.swift
//  Role: the positions of a STEM scan in the order an image fills best: every fourth in both directions first, then every second, then
//        the rest. A run computes one unit of the crystal and the image repeats it, so a scan row by row leaves an empty stripe in every
//        repeat until its end; coarse first, the whole image is there after about a sixteenth of the run and sharpens. The positions do
//        not depend on each other, so the finished image is the one of a scan row by row.
//

import SimulatoProbe

package nonisolated struct CoarseFirstScan: ScanPattern, Sendable, Equatable {
    /// The grid row by row, index ix · ny + iy.
    private let grid: GridScan
    /// The grid index of each position, in the order they are computed.
    package let order: [Int]

    package init(_ grid: GridScan) {
        self.grid = grid
        /// 0 for every fourth position in both directions, 1 for every second, 2 for the rest.
        func pass(_ index: Int) -> Int {
            let both = (index / grid.ny) | (index % grid.ny)
            return both % 4 == 0 ? 0 : both % 2 == 0 ? 1 : 2
        }
        order = (0 ... 2).flatMap { wanted in (0 ..< grid.nx * grid.ny).filter { pass($0) == wanted } }
    }

    package var positions: [SIMD2<Double>] {
        let rows = grid.positions
        return order.map { rows[$0] }
    }

    package var shape: [Int] { grid.shape }

    /// `values`, one per position in the order computed, on the grid.
    package func onGrid(_ values: [Double]) -> [Double] {
        var result = values
        for (position, index) in order.enumerated() { result[index] = values[position] }
        return result
    }

    /// `values` on the grid with each position not among the first `drawn` computed given the value of the nearest one that is, the unit
    /// repeating at its edges; NaN where none lies within `reach` steps.
    package func filled(_ values: [Double], drawn: Int) -> [Double] {
        var isDrawn = [Bool](repeating: false, count: values.count)
        for index in order.prefix(drawn) { isDrawn[index] = true }
        var result = values
        for index in order.dropFirst(drawn) {
            let nearest = Self.neighbours.lazy.map { step in
                (index / grid.ny + step.x + Self.reach * grid.nx) % grid.nx * grid.ny + (index % grid.ny + step.y + Self.reach * grid.ny) % grid.ny
            }.first { isDrawn[$0] }
            result[index] = nearest.map { values[$0] } ?? .nan
        }
        return result
    }

    /// Half the first pass's spacing: every position has one of that pass within it.
    private static let reach = 2
    /// The steps to the positions within `reach`, the nearest first; among equals the one before, so every block is a plain square.
    private static let neighbours: [SIMD2<Int>] = (-reach ... reach).flatMap { x in (-reach ... reach).map { SIMD2(x, $0) } }
        .sorted { a, b in
            let (da, db) = (a.x * a.x + a.y * a.y, b.x * b.x + b.y * b.y)
            return da != db ? da < db : (a.x, a.y) < (b.x, b.y)
        }
}
