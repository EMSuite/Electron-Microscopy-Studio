//
//  SampleXOnMap.swift
//  Role: how the sample's axes, the ones an orientation's Bunge angles are measured from, lie on the map's picture. A map file gives the
//        points from left to right and from the top down, but not how X and Y lie on that picture, and the makers differ. What is
//        drawn on the map from an orientation (slip traces, the unit cell) goes through here (macEM#1497).
//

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
}
