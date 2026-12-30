//
//  SampleXOnMap.swift
//  Role: how the sample's axes, the ones an orientation's Bunge angles are measured from, lie on the map's picture. A map file gives the
//        points from left to right and from the top down; how X and Y lie on that picture differs by its maker. What is
//        drawn on the map from an orientation (slip traces, the unit cell) goes through here (macEM#1497).
//

import DiffractoOrientation
import FormatoEBSD
import Foundation

/// Where the sample's X points on the map's picture. Z points at the reader, so Y points a quarter turn counter-clockwise from X.
package nonisolated enum SampleXOnMap: String, CaseIterable, Sendable, Hashable {
    case up, left, down, right

    /// A direction of the sample as the picture has it: to the right, down, and towards the reader.
    package func onPicture(_ v: SIMD3<Double>) -> SIMD3<Double> {
        switch self {
        case .right: SIMD3(v.x, -v.y, v.z)
        case .up: SIMD3(-v.y, -v.x, v.z)
        case .left: SIMD3(-v.x, v.y, v.z)
        case .down: SIMD3(v.y, v.x, v.z)
        }
    }

    /// How X lies on the map that comes with a scan's patterns: left in Oxford's and Bruker's files, up in the others.
    package init(_ format: EBSDFileFormat) {
        self = [.oxfordH5OINA, .oxfordBinary, .brukerH5EBSD].contains(format) ? .left : .up
    }

    /// The angle between this X and one that points up, counter-clockwise as seen with Z towards the reader.
    var turnFromUp: Double {
        switch self {
        case .up: 0
        case .left: Double.pi / 2
        case .down: Double.pi
        case .right: -Double.pi / 2
        }
    }
}

/// A pattern file's own orientations as the detector geometry here, kikuchipy's, and the Indexing room's runs have them: sample X up on
/// the map, crystal x along a in a hexagonal cell. Oxford's are 90° off in the one and 30° in the other (#1526); on real steel patterns
/// their bands lie on the pattern's only once turned. Compare shows the turned angles, beside a run's, and says so; the Maps room the file's.
package nonisolated enum PatternFrame {
    package static func rotation(_ rotation: SIMD4<Double>, phase: CrystalPhase, format: EBSDFileFormat) -> SIMD4<Double> {
        let crystal = MakerAxes(format).alongA(rotation, phase: phase)
        let turn = SampleXOnMap(format).turnFromUp
        guard turn != 0 else { return crystal }
        let euler = RotationConversions.qu2eu(crystal)
        return RotationConversions.eu2qu(SIMD3(euler.x + turn, euler.y, euler.z))
    }

    /// The whole map turned the same way; walks every point where something turns.
    package static func map(_ map: CrystalMap, format: EBSDFileFormat) -> CrystalMap {
        MakerAxes(format).alongA(map, sampleTurn: SampleXOnMap(format).turnFromUp)
    }

    /// Whether the angles come out other than the file has them.
    package static func turns(_ format: EBSDFileFormat) -> Bool { SampleXOnMap(format).turnFromUp != 0 }
}
