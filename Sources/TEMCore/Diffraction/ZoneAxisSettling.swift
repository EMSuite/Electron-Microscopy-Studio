//
//  ZoneAxisSettling.swift
//  Role: a crystal turned by touch comes to rest on a zone axis when it is close to one, and the short list of axes a person mostly looks
//        along, by crystal system. A finger cannot hold a tenth of a degree, and most simulations want the exact axis.
//

import DiffractoCore
import DiffractoGeometry
import simd

package nonisolated enum ZoneAxisSettling {
    /// How close is close, degrees.
    package static let reachDegrees = 3.0

    /// `orientation` turned the least way onto its nearest zone axis, when that is within `reachDegrees`; else as it is. The turn about the
    /// beam stays as the hand left it.
    package static func settled(_ orientation: CrystalOrientation, cell: UnitCell) -> CrystalOrientation {
        guard let near = orientation.nearestZoneAxis(cell: cell), near.angle > 0, near.angle * 180 / .pi <= reachDegrees else { return orientation }
        let lattice = cell.realLattice, uvw = SIMD3<Double>(near.uvw)
        let axis = simd_normalize(uvw.x * lattice[0] + uvw.y * lattice[1] + uvw.z * lattice[2])
        let turn = simd_double3x3(simd_quatd(from: simd_normalize(orientation.beamDirection), to: axis))
        return (try? CrystalOrientation(matrix: turn * orientation.matrix)) ?? orientation
    }

    /// The axes offered for a crystal, the usual first one first.
    package static func axes(for structure: CrystalStructure) -> [SIMD3<Int>] {
        switch structure.crystalSystem {
        case .cubic: [SIMD3(0, 0, 1), SIMD3(0, 1, 1), SIMD3(1, 1, 1), SIMD3(1, 1, 2), SIMD3(0, 1, 3)]
        case .trigonal where isRhombohedral(structure.cell): [SIMD3(1, 1, 1), SIMD3(1, -1, 0), SIMD3(2, -1, -1)]
        // [0 0 0 1], [2 -1 -1 0] and [1 0 -1 0] in four indices.
        case .hexagonal, .trigonal: [SIMD3(0, 0, 1), SIMD3(1, 0, 0), SIMD3(2, 1, 0)]
        case .tetragonal: [SIMD3(0, 0, 1), SIMD3(1, 0, 0), SIMD3(1, 1, 0), SIMD3(1, 0, 1), SIMD3(1, 1, 1)]
        case .orthorhombic, .monoclinic, .triclinic, nil: [SIMD3(0, 0, 1), SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(1, 1, 0), SIMD3(1, 1, 1)]
        }
    }

    /// Three equal lengths: rhombohedral axes, not hexagonal ones.
    private static func isRhombohedral(_ cell: UnitCell) -> Bool { abs(cell.a - cell.c) < 1e-3 * cell.a && abs(cell.gammaDeg - 120) > 0.01 }
}
