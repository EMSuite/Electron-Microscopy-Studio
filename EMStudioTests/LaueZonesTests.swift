//
//  LaueZonesTests.swift
//  The Laue zones of a simulated pattern: the order a reflection lies in counts the planes that hold reflections, the rings lie where
//  the Ewald sphere cuts those planes, and the spots of the first ring carry their own hkl on the pattern and in the Spots table, the
//  same in the kinematic and the dynamical pattern. The naming itself is SimulatoKit's, pinned to abTEM 1.0.10. Red before: a dynamical
//  pattern had no spot on the ring, and nothing told a ring's spot from another.
//
//  At 200 kV λ = 0.0250793 Å. Si a = 5.4309 Å: along [1 1 1] the planes are 1 / (a√3) = 0.10631 Å⁻¹ apart, so the first ring is at
//  √(H (2 / λ − H)) = 2.910 Å⁻¹; along [0 0 1] H = 1 / a gives 3.827 Å⁻¹.
//

import XCTest
import DiffractoCore
import DiffractoGeometry
import DiffractoScattering
import SimulatoCore
import SimulatoMultislice
import TEMCore
import TEMSession

nonisolated final class LaueZonesTests: XCTestCase {
    private let silicon = CrystalPresets.silicon

    private func ring(_ zoneAxis: SIMD3<Int>, order: Int = 1) throws -> Double {
        try XCTUnwrap(try XCTUnwrap(LaueZones(silicon, zoneAxis: zoneAxis)).radius(order: order, volts: 200_000))
    }

    /// The radii by hand. Mutation: the planes of [1 1 0] counted without the centring (3.22 Å⁻¹ for its first ring).
    func testTheRingsLieWhereTheEwaldSphereCutsThePlanes() throws {
        func byHand(_ h: Double) -> Double { (h * (2 / 0.0250793 - h)).squareRoot() }
        XCTAssertEqual(try ring(SIMD3(1, 1, 1)), byHand(1 / (5.4309 * 3.0.squareRoot())), accuracy: 2e-4)
        XCTAssertEqual(try ring(SIMD3(0, 0, 1)), byHand(1 / 5.4309), accuracy: 2e-4)
        XCTAssertEqual(try ring(SIMD3(0, 0, 1), order: 2), byHand(2 / 5.4309), accuracy: 2e-4)
        XCTAssertEqual(try ring(SIMD3(1, 1, 0)), byHand(2 / (5.4309 * 2.0.squareRoot())), accuracy: 2e-4)
        let zones = try XCTUnwrap(LaueZones(silicon, zoneAxis: SIMD3(0, 0, 1)))
        XCTAssertNil(zones.radius(order: 0, volts: 200_000))
        XCTAssertNil(zones.radius(order: 10_000, volts: 200_000), "past the sphere")
    }

    /// Silicon has no reflection with h + k odd, so [1 1 0]'s first-order zone is h + k = 2; along [0 0 1] and [1 1 1] it is the first
    /// plane, and an axis typed as [2 2 0] is [1 1 0]. Mutation: the order as h u + k v + l w.
    func testTheOrderCountsThePlanesThatHoldReflections() throws {
        let zones = try XCTUnwrap(LaueZones(silicon, zoneAxis: SIMD3(2, 2, 0)))
        XCTAssertEqual(zones.zoneAxis, SIMD3(1, 1, 0))
        XCTAssertEqual(zones.firstPlane, 2)
        XCTAssertEqual(zones.order(of: MillerIndex(1, 1, 1)), 1)
        XCTAssertEqual(zones.order(of: MillerIndex(1, -1, 1)), 0)
        XCTAssertEqual(zones.order(of: MillerIndex(-2, -2, 0)), -2)
        XCTAssertEqual(try XCTUnwrap(LaueZones(silicon, zoneAxis: SIMD3(1, 1, 1))).firstPlane, 1)
        XCTAssertEqual(try XCTUnwrap(LaueZones(silicon, zoneAxis: SIMD3(1, 1, 2))).firstPlane, 2)
        XCTAssertNil(LaueZones(silicon, zoneAxis: .zero))
    }

    func testTheZonesAreNamedInWords() {
        XCTAssertNil(LaueZones.name(ofOrder: 0))
        XCTAssertEqual(LaueZones.name(ofOrder: 1), "first-order Laue zone")
        XCTAssertEqual(LaueZones.name(ofOrder: 4), "4th-order Laue zone")
        XCTAssertEqual(LaueZones.name(ofOrder: 12), "12th-order Laue zone")
        XCTAssertEqual(LaueZones.name(ofOrder: 21), "21st-order Laue zone")
        XCTAssertEqual(LaueZones.name(ofOrder: -1), "−1st-order Laue zone")
    }

    /// The app's order is the kit's plane over the first plane, for every beam of the run. Mutation: another sign of the zone axis.
    func testTheOrderIsTheKits() throws {
        for axis in [SIMD3(0, 0, 1), SIMD3(1, 1, 0)] {
            let built = try SimulationSpecimen.build(silicon, zoneAxis: axis, thicknessNM: 1).get()
            let exit = try HRTEMImage.exitWaves(built, optics: HRTEMOptics(), specimen: "Si")
            let perPeriod = built.slab.sliceThicknesses.count / built.slab.repeats.z
            let kit = try BeamIntensities(exitWaves: exit.waves, of: built.slab,
                                          exitPlanes: .afterSlices(exit.planePeriods.map { $0 * perPeriod - 1 }), naming: .smallestExcitationError())
            let zones = try XCTUnwrap(LaueZones(silicon, zoneAxis: axis))
            for beam in kit.beams {
                XCTAssertEqual(zones.order(of: MillerIndex(beam.hkl.x, beam.hkl.y, beam.hkl.z)) * zones.firstPlane, beam.laueZone, "\(beam.hkl)")
            }
            XCTAssertTrue(kit.beams.contains { $0.laueZone == zones.firstPlane })
        }
    }

    /// Si [1 1 1] on a pattern that holds the first ring: the dynamical spots at the ring are first-order reflections at 2.91 Å⁻¹, the
    /// kinematic pattern names the same places by the same hkl, and the table says which zone. Mutation: the ring's spots left out
    /// (as before); the other sign of l.
    @MainActor func testTheFirstRingCarriesItsOwnHKL() throws {
        let axis = SIMD3(1, 1, 1)
        let analysis = DiffractionAnalysis()
        let image = CalibratedImage(width: 512, height: 512, pixels: [Float](repeating: 1, count: 512 * 512), x: nil, y: nil,
                                    fileName: "blank", source: "test", voltage: 200_000)
        analysis.bind(image)
        analysis.typedDeltaQ = 0.0125
        analysis.simulation.isShown = true
        analysis.simulation.zoneAxis = axis
        analysis.setCrystal(.preset(try XCTUnwrap(StandardCrystals.named("Si"))))
        let built = try SimulationSpecimen.build(silicon, zoneAxis: axis, thicknessNM: 5).get()
        let exit = try HRTEMImage.exitWaves(built, optics: HRTEMOptics(), specimen: "Si [1 1 1]")
        let beams = try DynamicalSpots(exit, built: built).beams(at: 99)

        let first = try XCTUnwrap(analysis.laueZoneRings(image: image).first)
        XCTAssertEqual(first.order, 1)
        XCTAssertEqual(first.q, 2.910, accuracy: 1e-3)
        XCTAssertEqual(first.radiusPixels, first.q / 0.0125, accuracy: 1e-9)
        XCTAssertTrue(first.isOnPattern)
        XCTAssertEqual(first.sentence(), "The ring of the first-order Laue zone lies at 2.91 Å⁻¹.")
        XCTAssertEqual(first.label(locale: UnitDisplay.point), "First-order zone, 2.91 Å⁻¹")
        // The agent door reads a decimal point on every Mac; the reader sees their own (#1039).
        let german = Locale(identifier: "de_DE")
        XCTAssertEqual(first.sentence(locale: german), "The ring of the first-order Laue zone lies at 2,91 Å⁻¹.")
        XCTAssertEqual(first.label(locale: german), "First-order zone, 2,91 Å⁻¹")

        let kinematic = try XCTUnwrap(analysis.simulatedSpots(image: image)).get().filter { $0.laueZone == 1 }
        let dynamical = try XCTUnwrap(analysis.simulatedSpots(image: image, dynamical: beams)).get().filter { $0.laueZone == 1 }
        XCTAssertGreaterThan(kinematic.count, 6)
        XCTAssertGreaterThan(dynamical.count, 6)
        let strongest = try XCTUnwrap(dynamical.first)
        XCTAssertEqual(strongest.hkl.h + strongest.hkl.k + strongest.hkl.l, 1)
        XCTAssertEqual(hypot(strongest.row - 256, strongest.column - 256), first.radiusPixels, accuracy: 0.05 / 0.0125, "on the ring")
        for spot in dynamical {
            guard let twin = kinematic.first(where: { hypot($0.row - spot.row, $0.column - spot.column) < 1 }) else { continue }
            XCTAssertEqual(twin.hkl, spot.hkl, "one name in both patterns")
        }
        XCTAssertTrue(dynamical.contains { spot in kinematic.contains { $0.hkl == spot.hkl } }, "setup: the patterns share spots of the ring")

        let rows = analysis.simulatedSpotRows(image: image, dynamical: beams)
        let row = try XCTUnwrap(rows.first { $0.hkl == strongest.hkl })
        XCTAssertEqual(row.phase, "\(analysis.crystal.name) · first-order Laue zone")
        XCTAssertEqual(rows.first { $0.hkl == MillerIndex(2, -2, 0) }?.phase, analysis.crystal.name)
        for spot in dynamical where rows.first(where: { $0.hkl == spot.hkl })?.phase.contains("first-order") != true { XCTFail("\(spot.hkl)") }
    }

    /// Where the circles' names go: at the rightmost point, higher up where the picture ends or another name is in the way, else nowhere.
    /// Mutation: the name outside the picture; two names over each other.
    func testTheNamesOfTheCirclesStayInThePictureAndApart() throws {
        let size = SIMD2(400.0, 300.0), centre = SIMD2(200.0, 150.0), label = SIMD2(90.0, 14.0)
        func points(_ radii: [Double], centre: SIMD2<Double> = centre) -> [SIMD2<Double>?] {
            LaueZoneRing.labelPoints(centre: centre, circles: radii.map { ($0, label) }, size: size)
        }
        XCTAssertEqual(points([120]), [SIMD2(320, 150)])
        let wide = try XCTUnwrap(points([220])[0])
        XCTAssertLessThanOrEqual(wide.x, 400)
        XCTAssertGreaterThan(wide.x, 395, "near the picture's right side")
        XCTAssertEqual(hypot(wide.x - 200, wide.y - 150), 220, accuracy: 1e-9, "on the circle")
        XCTAssertLessThan(wide.y, 150, "above the centre")
        XCTAssertEqual(points([260]), [nil], "only the corners' outside")
        XCTAssertEqual(points([50], centre: SIMD2(500, 150)), [nil], "the centre lies right of the picture")
        let two = points([120, 150])
        let first = try XCTUnwrap(two[0]), second = try XCTUnwrap(two[1])
        XCTAssertEqual(first, SIMD2(320, 150))
        XCTAssertGreaterThanOrEqual(first.y - second.y, 14, "the second name is above the first")
        XCTAssertEqual(points([120, 220])[1], wide, "names that do not meet stay where they are")
    }

    /// A thin crystal shows reflections of the next zones far from their ring: Si [1 1 1] has {1 1 1} ones at ⅓ {4 2 2}, 0.30 Å⁻¹. The
    /// table says they are off the Ewald sphere, one zone up or down, and says nothing of the kind on the ring or in the zero-order zone.
    /// Red before: "first-order Laue zone" far from its ring, and a d that is not its hkl's with nothing beside it. Mutation: the sign lost;
    /// every outer spot off the sphere.
    @MainActor func testASpotInsideItsZonesRingIsSaidToBeOffTheSphere() throws {
        let axis = SIMD3(1, 1, 1)
        let zones = try XCTUnwrap(LaueZones(silicon, zoneAxis: axis))
        /// A reflection of the plane `order` at `q` across the beam, the crystal exactly on its axis.
        func isOff(_ order: Int, _ q: Double) -> Bool {
            zones.isOffSphere(order: order, lab: SIMD3(q, 0, Double(order) * zones.spacing), volts: 200_000)
        }
        XCTAssertTrue(isOff(1, 0.30))
        XCTAssertFalse(isOff(1, 2.9))
        XCTAssertTrue(isOff(1, 3.5), "outside the ring")
        XCTAssertTrue(isOff(-1, 2.9), "the sphere does not reach it")
        XCTAssertFalse(isOff(2, 4.12), "on the second ring")
        XCTAssertFalse(isOff(0, 5))

        let analysis = DiffractionAnalysis()
        let image = CalibratedImage(width: 512, height: 512, pixels: [Float](repeating: 1, count: 512 * 512), x: nil, y: nil,
                                    fileName: "blank", source: "test", voltage: 200_000)
        analysis.bind(image)
        analysis.typedDeltaQ = 0.0125
        analysis.simulation.isShown = true
        analysis.simulation.zoneAxis = axis
        analysis.setCrystal(.preset(try XCTUnwrap(StandardCrystals.named("Si"))))
        let built = try SimulationSpecimen.build(silicon, zoneAxis: axis, thicknessNM: 2).get()
        let exit = try HRTEMImage.exitWaves(built, optics: HRTEMOptics(), specimen: "Si [1 1 1]")
        let rows = analysis.simulatedSpotRows(image: image, dynamical: try DynamicalSpots(exit, built: built).beams(at: 99))
        let inner = rows.filter { $0.q < 0.35 && $0.laueZone != 0 }
        XCTAssertFalse(inner.isEmpty, "setup: ⅓ {4 2 2} shows")
        for row in inner {
            let name = row.laueZone == 1 ? "first-order Laue zone" : "−1st-order Laue zone"
            XCTAssertEqual(row.phase, "\(analysis.crystal.name) · \(name), off the Ewald sphere")
            // Its place gives ⅓ {4 2 2}'s 3.326 Å, the hkl beside it 3.136 Å: the table shows both.
            XCTAssertEqual(row.d, 3 * silicon.cell.a / 24.0.squareRoot(), accuracy: 1e-3)
            XCTAssertEqual(try XCTUnwrap(row.dExpected), silicon.cell.a / 3.0.squareRoot(), accuracy: 1e-9)
            XCTAssertNil(row.deltaPercent, "no misfit")
        }
        let ring = rows.filter { $0.laueZone == 1 && (2.8 ... 3.0).contains($0.q) }, outside = rows.filter { $0.laueZone == 1 && $0.q > 3.4 }
        XCTAssertFalse(ring.isEmpty || outside.isEmpty, "setup: spots on the ring and outside it")
        for row in ring { XCTAssertFalse(row.phase.contains("Ewald"), row.phase) }
        for row in outside { XCTAssertTrue(row.phase.contains("off the Ewald sphere"), row.phase) }
        for row in rows where row.laueZone == 0 {
            XCTAssertEqual(row.phase, analysis.crystal.name)
            XCTAssertNil(row.dExpected)
        }
    }

    /// On a crystal tilted by hand the rings are not about the centre, so a spot is told off the sphere by its own excitation error, on both
    /// sides of the beam: Si [1 1 1] tilted 1° has first-order spots on the sphere well inside 2.91 Å⁻¹, and −1st-order ones on it too. Red
    /// before: every spot within 0.85 of the untilted ring, and every −1st-order one, was said to be off the sphere. Mutation: the distance
    /// from the centre asked again; the crystal's axis taken for the beam.
    @MainActor func testOnATiltedCrystalTheExcitationErrorDecides() throws {
        let analysis = DiffractionAnalysis()
        let image = CalibratedImage(width: 512, height: 512, pixels: [Float](repeating: 1, count: 512 * 512), x: nil, y: nil,
                                    fileName: "blank", source: "test", voltage: 200_000)
        analysis.bind(image)
        analysis.typedDeltaQ = 0.0125
        analysis.simulation.isShown = true
        analysis.simulation.zoneAxis = SIMD3(1, 1, 1)
        analysis.setCrystal(.preset(try XCTUnwrap(StandardCrystals.named("Si"))))
        let zones = try XCTUnwrap(LaueZones(silicon, zoneAxis: SIMD3(1, 1, 1)))
        let ring = try XCTUnwrap(zones.radius(order: 1, volts: 200_000))
        let drawn = try XCTUnwrap(analysis.drawnOrientation)
        for degrees in [1.0, -1.0] {
            analysis.simulation.zoneAxis = SIMD3(1, 1, 1)
            analysis.simulation.indexed = drawn.tilted(by: SIMD2(degrees * .pi / 180, 0))
            let tilted = try XCTUnwrap(analysis.drawnOrientation)
            let kit = try SpotPatternSimulator(structure: silicon, kMax: 4)
                .pattern(orientation: tilted, volts: 200_000, settings: analysis.simulation.patternSettings)
            let errors = Dictionary(uniqueKeysWithValues: kit.spots.map { ($0.hkl, $0.excitationError) })
            let outer = try XCTUnwrap(analysis.simulatedSpots(image: image)).get().filter { try XCTUnwrap($0.laueZone) != 0 }
            var checked = 0
            for spot in outer {
                guard let error = errors[spot.hkl] else { continue }
                XCTAssertEqual(spot.isOffSphere, abs(error) > 0.28 * zones.spacing, "\(spot.hkl), \(error) Å⁻¹ off")
                checked += 1
            }
            XCTAssertEqual(checked, outer.count, "every drawn spot is the kit's")
            let inside = outer.filter { !$0.isOffSphere && hypot($0.row - 256, $0.column - 256) * 0.0125 < 0.8 * ring }
            XCTAssertFalse(inside.isEmpty, "spots on the sphere well inside the untilted ring, tilted \(degrees)°")
        }
    }

    /// More than 5° off the zone axis set no zone is known, and none is given: no zero-order zone in its place, and every spot has the d of
    /// its hkl beside the d of its place. Red before: 0, the zero-order zone. Mutation: a zone at any tilt.
    @MainActor func testFarOffTheAxisNoZoneIsGiven() throws {
        let analysis = DiffractionAnalysis()
        let image = CalibratedImage(width: 512, height: 512, pixels: [Float](repeating: 1, count: 512 * 512), x: nil, y: nil,
                                    fileName: "blank", source: "test", voltage: 200_000)
        analysis.bind(image)
        analysis.typedDeltaQ = 0.0125
        analysis.simulation.isShown = true
        analysis.simulation.zoneAxis = SIMD3(1, 1, 1)
        analysis.setCrystal(.preset(try XCTUnwrap(StandardCrystals.named("Si"))))
        analysis.simulation.indexed = try XCTUnwrap(analysis.drawnOrientation).tilted(by: SIMD2(6 * .pi / 180, 0))
        let rows = analysis.simulatedSpotRows(image: image)
        XCTAssertFalse(rows.isEmpty)
        for row in rows {
            XCTAssertNil(row.laueZone)
            XCTAssertEqual(row.phase, analysis.crystal.name)
            XCTAssertEqual(try XCTUnwrap(row.dExpected), silicon.cell.d(try XCTUnwrap(row.hkl)), accuracy: 1e-9)
        }
    }

    /// A Simulation document with no phase has no zone: the calibration standard is no specimen. Red before: gold's ring. Mutation: the
    /// phase not asked for.
    @MainActor func testADocumentWithoutAPhaseHasNoRing() {
        let analysis = DiffractionAnalysis()
        analysis.isSimulationDocument = true
        let image = CalibratedImage(width: 256, height: 256, pixels: [Float](repeating: 1, count: 256 * 256), x: nil, y: nil,
                                    fileName: "blank", source: "test", voltage: 200_000)
        analysis.bind(image)
        analysis.typedDeltaQ = 0.01
        analysis.simulation.isShown = true
        XCTAssertTrue(analysis.awaitsPhase)
        XCTAssertTrue(analysis.laueZoneRings(image: image).isEmpty)
        analysis.setCrystal(.phase(PhaseCrystal(id: "mp-149", name: "Si", structure: silicon)))
        XCTAssertEqual(analysis.laueZoneRings(image: image).count, 1)
    }

    /// A pattern too small for the first ring says where it starts, and a tilted pattern has no ring about its centre. Mutation: an empty
    /// list for the small pattern (nothing said); the ring kept on a tilt.
    @MainActor func testARingOutsideThePatternIsSaid() throws {
        let analysis = DiffractionAnalysis()
        let image = CalibratedImage(width: 256, height: 256, pixels: [Float](repeating: 1, count: 256 * 256), x: nil, y: nil,
                                    fileName: "blank", source: "test", voltage: 200_000)
        analysis.bind(image)
        analysis.typedDeltaQ = 0.01
        analysis.simulation.isShown = true
        analysis.simulation.zoneAxis = SIMD3(0, 0, 1)
        analysis.setCrystal(.preset(try XCTUnwrap(StandardCrystals.named("Si"))))
        let rings = analysis.laueZoneRings(image: image)
        XCTAssertEqual(rings.count, 1)
        XCTAssertEqual(rings.first?.isOnPattern, false)
        XCTAssertEqual(rings.first?.sentence(), "The ring of the first-order Laue zone lies at 3.83 Å⁻¹, outside this pattern.")
        let drawn = try XCTUnwrap(analysis.drawnOrientation)
        analysis.turnByHand(to: drawn.tilted(by: SIMD2(0.01, 0)))
        XCTAssertTrue(analysis.laueZoneRings(image: image).isEmpty)
    }

    /// Ten rings on one pattern are one sentence in the inspector (#1454): the first and the last; up to three keep a sentence each. Red
    /// before: ten sentences in one paragraph.
    func testManyRingsAreOneSentence() throws {
        let zones = try XCTUnwrap(LaueZones(silicon, zoneAxis: SIMD3(5, 7, 11)))
        let calibration = DiffractionCalibration(source: .typed, deltaQ: 0.01, ring: nil)
        let reach = try XCTUnwrap(zones.radius(order: 10, volts: 200_000))
        let rings = zones.rings(volts: 200_000, calibration: calibration, reach: reach)
        XCTAssertEqual(rings.count, 10)
        XCTAssertEqual(LaueZoneRing.sentence(rings, locale: UnitDisplay.point),
                       "The rings of 10 Laue zones are on this pattern, from the first at \(UnitDisplay.number(rings[0].q, digits: 3, locale: UnitDisplay.point)) Å⁻¹ "
                           + "to the 10th at \(UnitDisplay.number(reach, digits: 3, locale: UnitDisplay.point)) Å⁻¹.")
        XCTAssertEqual(LaueZoneRing.sentence(Array(rings.prefix(3)), locale: UnitDisplay.point),
                       rings.prefix(3).map { $0.sentence() }.joined(separator: " "))
        XCTAssertEqual(LaueZoneRing.sentence([], locale: UnitDisplay.point), "")
    }
}
