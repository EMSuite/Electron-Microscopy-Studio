//
//  LaueZones.swift
//  Role: the Laue zones of a crystal down a zone axis: which one a reflection lies in, and the radius at which the Ewald sphere cuts
//        each. The zones are the planes h u + k v + l w = N of the reciprocal lattice. A centred cell leaves planes empty (Si [1 1 0]
//        has none with N odd), so an order counts the planes that hold reflections: Si [1 1 0]'s first-order zone is N = 2.
//
//  The geometry (Williams & Carter, Transmission Electron Microscopy, HOLZ rings): planes H apart, a beam of wavelength λ along the axis,
//  so the sphere of radius K = 1 / λ through the origin cuts plane n at G = √(K² − (K − nH)²) = √(nH (2K − nH)).
//

import DiffractoCore
import Foundation
import SimulatoCore
import TEMBase

package nonisolated struct LaueZones: Sendable, Equatable {
    /// The zone axis in lowest terms.
    package let zoneAxis: SIMD3<Int>
    /// h u + k v + l w of the first plane that holds reflections of the lattice.
    package let firstPlane: Int
    /// The distance between two planes that hold reflections, H, 1/Å.
    package let spacing: Double

    /// The zones of `structure` down `zoneAxis`; nil for [0 0 0].
    package init?(_ structure: CrystalStructure, zoneAxis: SIMD3<Int>) {
        func divisor(_ a: Int, _ b: Int) -> Int { b == 0 ? abs(a) : divisor(b, a % b) }
        let common = divisor(divisor(zoneAxis.x, zoneAxis.y), zoneAxis.z)
        guard common > 0 else { return nil }
        let axis = SIMD3(zoneAxis.x / common, zoneAxis.y / common, zoneAxis.z / common)
        // The first plane is the number of lattice points along [u v w]: u / m is a translation of the lattice for the largest m.
        let centring = structure.operations.filter { $0.rotation == SymmetryOperation.identity.rotation }.map(\.translation)
        func isTranslation(_ m: Int) -> Bool {
            centring.contains { t in
                (0 ..< 3).allSatisfy { i in
                    let difference = Double(axis[i]) / Double(m) - t[i]
                    return abs(difference - difference.rounded()) < 1e-3
                }
            }
        }
        let first = centring.count > 1 ? (2 ... centring.count).last(where: isTranslation) ?? 1 : 1
        let a = structure.cell.realLattice
        let direction = Double(axis.x) * a[0] + Double(axis.y) * a[1] + Double(axis.z) * a[2]
        let length = (direction * direction).sum().squareRoot()
        guard length > 0 else { return nil }
        self.zoneAxis = axis
        firstPlane = first
        spacing = Double(first) / length
    }

    /// The zones of `structure` down `zoneAxis` where `beam` runs within 5° of it, so that they are the pattern's; nil elsewhere
    /// (a pattern Index found keeps the zone axis typed before).
    package init?(_ structure: CrystalStructure, zoneAxis: SIMD3<Int>, beam: CrystalOrientation) {
        let a = structure.cell.realLattice, u = SIMD3<Double>(zoneAxis)
        let axis = u.x * a[0] + u.y * a[1] + u.z * a[2], direction = beam.beamDirection
        let lengths = ((axis * axis).sum() * (direction * direction).sum()).squareRoot()
        guard lengths > 0, (axis * direction).sum() / lengths >= cos(5 * Double.pi / 180) else { return nil }
        self.init(structure, zoneAxis: zoneAxis)
    }

    /// The order of the zone `hkl` lies in: 0 for the zero-order zone, positive for those the Ewald sphere cuts.
    package func order(of hkl: MillerIndex) -> Int {
        (hkl.h * zoneAxis.x + hkl.k * zoneAxis.y + hkl.l * zoneAxis.z) / firstPlane
    }

    /// The radius of the ring of zone `order` for a beam of `volts` along the axis, 1/Å; nil for order 0 and for a zone the sphere
    /// does not reach.
    package func radius(order: Int, volts: Double) -> Double? {
        guard order > 0, let wavelength = try? ElectronBeam(energy: volts).wavelength else { return nil }
        let height = Double(order) * spacing, square = height * (2 / wavelength - height)
        return square > 0 ? square.squareRoot() : nil
    }

    /// "first-order Laue zone"; nil for the zero-order zone.
    package static func name(ofOrder order: Int) -> String? {
        order == 0 ? nil : "\(ordinal(order))-order Laue zone"
    }

    /// "first", "second", "third", "4th"; a zone on the other side of the origin (a tilted pattern) with its sign, "−1st".
    package static func ordinal(_ order: Int) -> String {
        switch order {
        case 1: return "first"
        case 2: return "second"
        case 3: return "third"
        default:
            let n = abs(order), tens = n % 100
            let ending = (11 ... 13).contains(tens) ? "th" : [1: "st", 2: "nd", 3: "rd"][n % 10] ?? "th"
            return "\(order < 0 ? "−" : "")\(n)\(ending)"
        }
    }
}

extension LaueZones {
    /// The rings of the zones the pattern holds, from the first-order one out, for a scale of `calibration` and an image whose farthest
    /// corner is `reach` 1/Å from the centre; the first-order ring alone when even that lies outside.
    package nonisolated func rings(volts: Double, calibration: DiffractionCalibration, reach: Double) -> [LaueZoneRing] {
        var rings: [LaueZoneRing] = []
        var order = 1
        while let q = radius(order: order, volts: volts), q > rings.last?.q ?? 0 {
            let onPattern = q <= reach
            guard onPattern || order == 1 else { break }
            rings.append(LaueZoneRing(order: order, q: q, radiusPixels: ZoneAxisOverlay.radius(q: q, calibration: calibration),
                                      isOnPattern: onPattern))
            order += 1
        }
        return rings
    }
}

/// One Laue zone's ring on a pattern: what a view needs to draw its circle or to say that it lies outside.
package nonisolated struct LaueZoneRing: Sendable, Equatable {
    package let order: Int
    /// The ring's radius, 1/Å.
    package let q: Double
    /// The same on the image, pixels.
    package let radiusPixels: Double
    /// Some of the ring is on the image; false when it is wider than the image's farthest corner.
    package let isOnPattern: Bool

    /// "First-order zone, 2.91 Å⁻¹", the circle's label.
    package var label: String {
        let name = LaueZones.ordinal(order)
        return "\(name.prefix(1).uppercased())\(name.dropFirst())-order zone, \(UnitDisplay.number(q, digits: 3)) Å⁻¹"
    }

    /// Where the name of a circle of `radius` about `centre` goes in a view of `size`: the circle's rightmost point, or where the
    /// circle leaves the view on the right, above the centre. Nil where neither is in the view.
    package static func labelPoint(centre: SIMD2<Double>, radius: Double, size: SIMD2<Double>) -> SIMD2<Double>? {
        let right = size.x - centre.x
        guard radius > 0, right >= 0 else { return nil }
        let point = radius <= right ? SIMD2(centre.x + radius, centre.y)
            : SIMD2(size.x, centre.y - (radius * radius - right * right).squareRoot())
        return point.x >= 0 && point.y >= 0 && point.y <= size.y ? point : nil
    }

    /// "The first-order Laue zone starts at 3.89 Å⁻¹, outside this pattern."; nil when it is on the pattern.
    package var outsideSentence: String? {
        isOnPattern ? nil : "The \(LaueZones.ordinal(order))-order Laue zone starts at \(UnitDisplay.number(q, digits: 3)) Å⁻¹, outside this pattern."
    }
}
