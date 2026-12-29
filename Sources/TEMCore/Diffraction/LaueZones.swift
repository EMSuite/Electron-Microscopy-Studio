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

    /// Whether a reflection of the outer zone `order` whose g is `lab` (1/Å, z along the beam, as the crystal is drawn) lies well off the
    /// Ewald sphere: it shows because the reflections of a thin crystal are drawn out along the beam, as at ⅓ {4 2 2} of silicon down
    /// [1 1 1]. Told from its own excitation error, so it holds on a tilted crystal, whose zones' rings are not about the centre.
    package func isOffSphere(order: Int, lab: SIMD3<Double>, volts: Double) -> Bool {
        guard order != 0, let wavelength = try? ElectronBeam(energy: volts).wavelength else { return false }
        let excitationError = (2 * lab.z - wavelength * (lab * lab).sum()) / (2 - 2 * wavelength * lab.z)
        return abs(excitationError) > Self.onSphere * spacing
    }

    /// The largest excitation error of a reflection counted as on the sphere, in distances between two zones: down the axis itself this is
    /// from 0.85 to 1.13 of the first ring's radius.
    private static let onSphere = 0.28

    /// "first", "second", "third", "4th"; a zone on the source's side of the origin with its sign, "−1st".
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

    /// "First-order zone, 2.91 Å⁻¹", the circle's label, its number in `locale`.
    package func label(locale: Locale) -> String {
        let name = LaueZones.ordinal(order)
        return "\(name.prefix(1).uppercased())\(name.dropFirst())-order zone, \(UnitDisplay.number(q, digits: 3, locale: locale)) Å⁻¹"
    }

    /// Where the names of circles about `centre` go in a view of `size`: each name ends on its circle, at the circle's rightmost point or
    /// the first one above it (up to the top) where the name is in the view and meets no name before it. Nil for a circle with no such point.
    package static func labelPoints(centre: SIMD2<Double>, circles: [(radius: Double, label: SIMD2<Double>)], size: SIMD2<Double>) -> [SIMD2<Double>?] {
        var taken: [(low: SIMD2<Double>, high: SIMD2<Double>)] = []
        return circles.map { circle in
            for degrees in 0 ... 90 {
                let angle = Double(degrees) * .pi / 180
                let point = centre + circle.radius * SIMD2(cos(angle), -sin(angle))
                let low = SIMD2(point.x - circle.label.x, point.y - circle.label.y / 2), high = SIMD2(point.x, point.y + circle.label.y / 2)
                guard low.x >= 0, low.y >= 0, high.x <= size.x, high.y <= size.y,
                      !taken.contains(where: { $0.low.x < high.x && low.x < $0.high.x && $0.low.y < high.y && low.y < $0.high.y }) else { continue }
                taken.append((low, high))
                return point
            }
            return nil
        }
    }

    /// "The ring of the first-order Laue zone lies at 3.83 Å⁻¹, outside this pattern.", without the last words when it is on the pattern; the
    /// number in `locale`: the reader's in the inspector, the point (the door's) by default (#1039).
    package func sentence(locale: Locale = UnitDisplay.point) -> String {
        let radius = UnitDisplay.number(q, digits: 3, locale: locale)
        return "The ring of the \(LaueZones.ordinal(order))-order Laue zone lies at \(radius) Å⁻¹\(isOnPattern ? "" : ", outside this pattern")."
    }

    /// The sentences of `rings`, one after another; more than three are one sentence, from the first to the last: with a long repeat along
    /// the beam ten rings fit on a pattern (#1454). The circles name those between where there is room, the agent door lists them all.
    package static func sentence(_ rings: [LaueZoneRing], locale: Locale) -> String {
        guard rings.count > 3, let first = rings.first, let last = rings.last else {
            return rings.map { $0.sentence(locale: locale) }.joined(separator: " ")
        }
        func place(_ ring: LaueZoneRing) -> String { "\(LaueZones.ordinal(ring.order)) at \(UnitDisplay.number(ring.q, digits: 3, locale: locale)) Å⁻¹" }
        return "The rings of \(rings.count) Laue zones are on this pattern, from the \(place(first)) to the \(place(last))."
    }
}
