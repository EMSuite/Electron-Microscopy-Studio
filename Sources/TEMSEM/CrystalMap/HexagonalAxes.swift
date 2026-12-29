//
//  HexagonalAxes.swift
//  Role: which way a file's orientations take a hexagonal or trigonal cell (macEM#1505). Bunge's angles turn the sample into the
//        crystal's right-angled axes, z along c. Oxford puts x along a* = [10-10], 30° from a (Oxford's H5OINA specification, CS2;
//        MTEX reads a .ctf as x||a*), EDAX, EMsoft, orix and kikuchipy put it along a = [2-1-10], as the colours, the pole figures
//        and the unit cell here do. DefDAP's slip systems, as DiffractoKit reads them, are in Oxford's axes. Both were
//        measured on magnesium maps by the axis of the {10-12} twin. The angles on screen and in files stay the file's own.
//

import DiffractoOrientation
import Foundation

package nonisolated enum HexagonalAxes: Sendable {
    /// x along a = [2-1-10]: EDAX, EMsoft's own files, orix, kikuchipy, the Indexing room.
    case xAlongA
    /// x along a* = [10-10]: Oxford's files, and a `.ctf` from a program that writes one for Oxford's.
    case xAlongAStar
    /// EMsoft's `.ctf`: x along a* in a hexagonal phase, along a in a trigonal one (its `ctfebsd_writeFile` takes 30° off φ₂ for the
    /// Laue groups 6/m and 6/mmm only).
    case emsoftCTF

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
    package func alongA(_ map: CrystalMap) -> CrystalMap {
        let ids = Set(map.phases.entries.filter { hasXAlongAStar($0.phase) }.map(\.id))
        guard !ids.isEmpty else { return map }
        var euler = map.euler
        for i in euler.indices where ids.contains(map.allPhaseIDs[i]) { euler[i].z -= Self.turn }
        // The columns made a map once, so they make one again.
        return (try? CrystalMap(euler: euler, phaseIDs: map.allPhaseIDs, x: map.allX, y: map.allY, phaseList: map.phases,
                                properties: map.properties, scanUnit: map.scanUnit, isInData: map.isInData)) ?? map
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

// MARK: Slip

/// A grain's slip under one load, as `GrainSlip` in DiffractoKit, whose systems have x along a* only.
/// Delete at the DiffractoKit version that takes the axes (`MapAnalysis.slip(load:files:phases:axes:)`).
package nonisolated struct SlipOfGrain: Sendable, Equatable {
    package struct Plane: Sendable, Equatable {
        /// "(111)".
        package let label: String
        /// Radians from the sample's Y, counter-clockwise; NaN for a plane parallel to the map.
        package let traceAngle: Double
        /// Radians between the plane and the map plane.
        package let inclination: Double
        /// The largest Schmid factor of the plane's systems.
        package let schmid: Double
        /// DefDAP's trace colour of the group.
        package let colour: String
    }

    package let grain: Int
    package let planes: [Plane]
    package var maximumSchmid: Double { planes.map(\.schmid).max() ?? .nan }

    /// Each grain's `maximumSchmid` by grain number.
    package static func maximumSchmidByGrain(_ slip: [SlipOfGrain]) -> [Int: Double] {
        Dictionary(slip.map { ($0.grain, $0.maximumSchmid) }, uniquingKeysWith: { first, _ in first })
    }
}

nonisolated extension MapAnalysis {
    /// Every grain's slip under `load` (a sample direction), for the phases `files` gives systems; `axes` are those of the map analysed.
    package func slip(load: SIMD3<Double>, files: [Int: SlipSystemFile], phases: PhaseList, axes: HexagonalAxes) -> [SlipOfGrain] {
        var systems: [Int: (set: SlipSystemSet, turns: Bool)] = [:]
        for (id, file) in files {
            guard let phase = phases[id: id], let set = Self.slipSystems(file, phase: phase) else { continue }
            systems[id] = (set, phase.hasHexagonalCell && !axes.hasXAlongAStar(phase))
        }
        return table.compactMap { row in
            guard let id = row.phaseID, let (set, turns) = systems[id] else { return nil }
            let orientation = turns ? HexagonalAxes.turned(row.orientation, by: HexagonalAxes.turn) : row.orientation
            let schmid = SlipTraceAnalysis.schmidFactors(orientation: Rotation(unit: orientation), load: load, systems: set)
            let traces = SlipTraceAnalysis.traces(orientation: Rotation(unit: orientation), systems: set)
            let planes = set.groups.indices.map { k in
                SlipOfGrain.Plane(label: set.groups[k].first?.planeLabel ?? "", traceAngle: traces[k].angle,
                                  inclination: traces[k].inclination, schmid: schmid[k].max() ?? .nan,
                                  colour: k < set.traceColours.count ? set.traceColours[k] : (set.traceColours.last ?? "black"))
            }
            return SlipOfGrain(grain: row.id, planes: planes)
        }
    }
}
