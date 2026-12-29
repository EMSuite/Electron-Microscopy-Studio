//
//  MakerAxes.swift
//  Role: which way a file's orientations take a hexagonal or trigonal cell (#1505). Bunge's angles turn the sample into the
//        crystal's right-angled axes, z along c. Oxford puts x along a* = [10-10], 30° from a (Oxford's H5OINA specification, CS2;
//        MTEX reads a .ctf as x||a*), EDAX, EMsoft, orix and kikuchipy put it along a = [2-1-10], as the colours, the pole figures
//        and the unit cell here do. Both were measured on magnesium maps by the axis of the {10-12} twin. The angles the Maps room shows
//        and writes stay the file's own.
//

import DiffractoOrientation
import FormatoEBSD
import Foundation

package nonisolated enum MakerAxes: Sendable {
    /// x along a = [2-1-10]: EDAX, EMsoft's own files, orix, kikuchipy, the Indexing room.
    case xAlongA
    /// x along a* = [10-10]: Oxford's files, and a `.ctf` from a program that writes one for Oxford's.
    case xAlongAStar
    /// EMsoft's `.ctf`: x along a* in a hexagonal phase, along a in a trigonal one (its `ctfebsd_writeFile` takes 30° off φ₂ for the
    /// Laue groups 6/m and 6/mmm only).
    case emsoftCTF

    /// The axes of the orientations that come with a scan's patterns.
    package init(_ format: EBSDFileFormat) {
        self = format == .oxfordH5OINA || format == .oxfordBinary ? .xAlongAStar : .xAlongA
    }

    /// The axes DefDAP's slip systems are read in for a map of this maker: only hexagonal phases (6/mmm) have any that differ.
    package var slipAxes: HexagonalAxes { self == .xAlongA ? .tsl : .hkl }

    /// Whether the crystal's x lies along a* in `phase`: a hexagonal or trigonal one in a hexagonal cell.
    package func hasXAlongAStar(_ phase: CrystalPhase) -> Bool {
        switch self {
        case .xAlongA: false
        case .xAlongAStar: phase.hasHexagonalCell
        case .emsoftCTF: phase.hasHexagonalCell && phase.pointGroup?.system == "hexagonal"
        }
    }

    /// a* lies 30° from a, towards b, so φ₂ from a is 30° less than φ₂ from a*.
    static let turn = Double.pi / 6

    /// The rotation (sample to crystal) with the crystal's axes turned by `angle` about c: φ₂ grows by it.
    static func turned(_ rotation: SIMD4<Double>, by angle: Double) -> SIMD4<Double> {
        let euler = RotationConversions.qu2eu(rotation)
        return RotationConversions.eu2qu(SIMD3(euler.x, euler.y, euler.z + angle))
    }

    /// A rotation read in these axes, with x along a.
    package func alongA(_ rotation: SIMD4<Double>, phase: CrystalPhase) -> SIMD4<Double> {
        hasXAlongAStar(phase) ? Self.turned(rotation, by: -Self.turn) : rotation
    }

    /// A map read in these axes, with x along a in every hexagonal and trigonal phase; the same map where nothing turns.
    package func alongA(_ map: CrystalMap) -> CrystalMap { alongA(map, sampleTurn: 0) }

    /// The same with the sample turned by `sampleTurn` about its normal as well: φ₁ grows by it at every point.
    func alongA(_ map: CrystalMap, sampleTurn: Double) -> CrystalMap {
        let ids = Set(map.phases.entries.filter { hasXAlongAStar($0.phase) }.map(\.id))
        guard !ids.isEmpty || sampleTurn != 0 else { return map }
        var euler = map.euler
        for i in euler.indices {
            euler[i].x += sampleTurn
            if ids.contains(map.allPhaseIDs[i]) { euler[i].z -= Self.turn }
        }
        // The columns made a map once, so they make one again.
        return (try? CrystalMap(euler: euler, phaseIDs: map.allPhaseIDs, x: map.allX, y: map.allY, phaseList: map.phases,
                                properties: map.properties, scanUnit: map.scanUnit, isInData: map.isInData)) ?? map
    }

    /// The map as grains are found in it: the angles as they are, and in a trigonal phase the twofold axes where they lie when x is
    /// along a* (32 as 312). Taken along x, they made two grains of one whose points were written as two equal descriptions (#1527).
    package func forGrains(_ map: CrystalMap) -> CrystalMap {
        var out = map
        for (id, phase) in map.phases.entries where hasXAlongAStar(phase) {
            guard let group = phase.pointGroupName, PointGroup.laueName(group) == "-3m" else { continue }
            var turned = phase
            turned.pointGroupName = "312"
            out.phases.set(turned, id: id)
        }
        return out
    }
}

nonisolated extension CrystalPhase {
    /// A hexagonal or trigonal phase in a hexagonal cell (γ = 120°, or no cell in the file).
    var hasHexagonalCell: Bool {
        guard let system = pointGroup?.system, system == "hexagonal" || system == "trigonal" else { return false }
        guard let lattice, lattice.count == 6 else { return true }
        return abs(lattice[5] - 120) < 1
    }
}
