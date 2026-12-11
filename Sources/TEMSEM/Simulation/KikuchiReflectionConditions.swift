//
//  KikuchiReflectionConditions.swift
//  Role: which planes a phase's space group allows, for the Kikuchi overlay's bands (#1254): the general reflection conditions of the
//        group's operations (centring, glide planes and screw axes; International Tables A), by DiffractoKit
//        (`SpaceGroupType.operations(number:)`, `ReflectionList.isAllowed`). hcp Ti, Mg and Zr (194) have (0002) and no (0001); Si
//        and Ge (227) have (400) and no (200). Extinctions of special positions (|F| = 0 from where the atoms sit) are not
//        applied: a phase of a scan file carries no atoms.
//
//  A phase states its group by number alone, so the rule is applied only where the number fixes the axes: the tetragonal,
//  trigonal, hexagonal and cubic groups (75 to 230), and a rhombohedral group only on hexagonal axes (the kit's setting). A
//  monoclinic or orthorhombic group has several settings with different conditions (Pnma, Pbnm), so those keep the centring
//  rule (`KikuchiReflectors.allowed(centering:)`, diffsims'), as a phase with no group keeps every plane.
//

import DiffractoCore
import Foundation

package nonisolated enum KikuchiReflectionConditions {
    /// The groups whose number fixes the axes.
    static let settled = 75...230
    /// The rhombohedral groups, which the kit states on hexagonal axes.
    static let rhombohedral: Set<Int> = [146, 148, 155, 160, 161, 166, 167]

    /// Whether each of `hkl` is allowed by space group `spaceGroup`; nil where the rule is not applied (the file header).
    package static func allowed(_ hkl: [SIMD3<Int>], spaceGroup: Int, hexagonalAxes: Bool) -> [Bool]? {
        guard settled.contains(spaceGroup), !rhombohedral.contains(spaceGroup) || hexagonalAxes,
              let operations = SpaceGroupType.operations(number: spaceGroup) else { return nil }
        return hkl.map { ReflectionList.isAllowed(MillerIndex($0.x, $0.y, $0.z), by: operations) }
    }
}
