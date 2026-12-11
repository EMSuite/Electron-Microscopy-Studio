//
//  KikuchiReflectionConditionsTests.swift
//  The Kikuchi overlay's bands follow the space group's reflection conditions (#1254), checked against International Tables A:
//  P6_3/mmc (194) has 000l only for l = 2n, Fd-3m (227) has h00 only for h = 4n and 0kl only for k + l = 4n. Red before: the
//  overlay drew {001} for hcp titanium (the centring rule gave nothing for a primitive hexagonal lattice, so every plane passed) and
//  {200} for silicon (the F centring alone allows it). Mutation: the conditions not asked (both families come back), the rule
//  applied to an orthorhombic group (Pnma's 0kl condition would be applied to a file in Pbnm).
//

import XCTest
import TEMCore

nonisolated final class KikuchiReflectionConditionsTests: XCTestCase {
    private func families(_ phase: CrystalPhase, minD: Double = 1.0) throws -> [SIMD3<Int>] {
        try XCTUnwrap(KikuchiOverlay.bands(for: phase, minDSpacing: minD)).families
    }

    func testTitaniumHasTheBasalBandAtItsSecondOrder() throws {
        let ti = CrystalPhase(name: "Ti", spaceGroup: 194, pointGroup: "6/mmm", lattice: [2.951, 2.951, 4.684, 90, 90, 120], latticeUnit: .angstrom)
        let found = try families(ti)
        XCTAssertTrue(found.contains(SIMD3(0, 0, 2)), "\(found)")
        XCTAssertFalse(found.contains(SIMD3(0, 0, 1)), "(0001) is extinct by the 6_3 axis: \(found)")
        XCTAssertTrue(found.contains { abs($0.x) + abs($0.y) == 1 && $0.z == 0 }, "the prism band {10-10} stays: \(found)")
    }

    func testSiliconHasNoTwoHundredBand() throws {
        let si = CrystalPhase(name: "Si", spaceGroup: 227, pointGroup: "m-3m", lattice: [5.431, 5.431, 5.431, 90, 90, 90], latticeUnit: .angstrom)
        let found = try families(si)
        XCTAssertEqual(Array(found.prefix(3)), [SIMD3(1, 1, 1), SIMD3(2, 2, 0), SIMD3(3, 1, 1)], "\(found)")
        XCTAssertTrue(found.contains(SIMD3(4, 0, 0)), "\(found)")
        XCTAssertFalse(found.contains(SIMD3(2, 0, 0)), "{200} is extinct by the d glide: \(found)")
        XCTAssertFalse(found.contains(SIMD3(4, 2, 0)), "\(found)")
    }

    /// Nickel (225) keeps kikuchipy's tutorial families: the group's conditions are its centring's.
    func testNickelIsUnchanged() throws {
        let ni = CrystalPhase(name: "Ni", spaceGroup: 225, pointGroup: "m-3m", lattice: [3.524, 3.524, 3.524, 90, 90, 90], latticeUnit: .angstrom)
        XCTAssertEqual(try families(ni), [SIMD3(1, 1, 1), SIMD3(2, 0, 0), SIMD3(2, 2, 0), SIMD3(3, 1, 1)])
    }

    /// Where the number does not fix the axes the rule is not applied, and a rhombohedral group only on hexagonal axes.
    func testTheRuleIsAppliedOnlyWhereTheNumberFixesTheAxes() {
        let planes = [SIMD3(0, 0, 1), SIMD3(0, 1, 1), SIMD3(2, 0, 0)]
        XCTAssertNil(KikuchiReflectionConditions.allowed(planes, spaceGroup: 62, hexagonalAxes: false))
        XCTAssertNil(KikuchiReflectionConditions.allowed(planes, spaceGroup: 14, hexagonalAxes: false))
        XCTAssertNil(KikuchiReflectionConditions.allowed(planes, spaceGroup: 167, hexagonalAxes: false))
        XCTAssertNotNil(KikuchiReflectionConditions.allowed(planes, spaceGroup: 167, hexagonalAxes: true))
        XCTAssertNil(KikuchiReflectionConditions.allowed(planes, spaceGroup: 231, hexagonalAxes: false))
        XCTAssertEqual(KikuchiReflectionConditions.allowed(planes, spaceGroup: 194, hexagonalAxes: true), [false, true, true])
    }
}
