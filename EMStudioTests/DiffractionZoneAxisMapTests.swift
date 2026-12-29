//
//  DiffractionZoneAxisMapTests.swift
//  The zone-axis map in the Holder section (#814): the plan of Al indexed down [0 0 1] holds the zone axes to index 3 within 60°
//  of the beam at their stereographic positions (the kit's `ZoneAxisMap.poles`), [0 0 1] on the beam at the centre and [0 1 1]
//  45° off at tan(22.5°); three plane families; and the map says how many it shows and which is picked. Red before: no map.
//

import SwiftUI
import XCTest
import DiffractoCore
import DiffractoGeometry
import TEMCore
@testable import EMStudio

nonisolated final class DiffractionZoneAxisMapTests: XCTestCase {

    private func down001() throws -> CrystalOrientation {
        try CrystalOrientation(zoneAxis: SIMD3(0, 0, 1), cell: CrystalPresets.aluminum.cell)
    }

    private func plan() throws -> TiltPlan {
        TiltPlanning.plan(phase: "Al", structure: CrystalPresets.aluminum, orientation: try down001(),
                          holder: HolderSettings(), wavelengthAngstroms: 0.025079)
    }

    private func length(_ p: SIMD2<Double>) -> Double { (p.x * p.x + p.y * p.y).squareRoot() }

    func testThePolesSitWhereTheKitProjectsThem() throws {
        let plan = try plan()
        let poles = ZoneAxisMap.poles(structure: CrystalPresets.aluminum, orientation: try down001(), maxIndex: 3, withinDeg: 60)
        XCTAssertEqual(plan.rows.map(\.uvw), poles.map(\.uvw))
        XCTAssertEqual(plan.rows.map(\.position), poles.map(\.position))
        let beam = try XCTUnwrap(plan.row(SIMD3(0, 0, 1)))
        XCTAssertEqual(beam.angleFromBeamDeg, 0, accuracy: 1e-9)
        XCTAssertEqual(length(beam.position), 0, accuracy: 1e-12)
        let off = try XCTUnwrap(plan.row(SIMD3(0, 1, 1)))
        XCTAssertEqual(off.angleFromBeamDeg, 45, accuracy: 1e-9)
        XCTAssertEqual(length(off.position), tan(22.5 * Double.pi / 180), accuracy: 1e-12)
        XCTAssertEqual(plan.traces.count, 13, "one trace per ±(hkl) pair: 3 {100}, 6 {110}, 4 {111}")
    }

    func testTheMapSaysWhatItShows() throws {
        let plan = try plan()
        let families = DiffractionZoneAxisMapText.families(plan)
        XCTAssertEqual(families.count, 3, "13 traces, one a ±(hkl) pair, of three families: \(plan.traces.map(\.family))")
        let named = families.joined(separator: ", ")
        XCTAssertEqual(DiffractionZoneAxisMapText.spoken(plan, selected: nil),
                       "\(plan.rows.count) zone axes and 3 plane families (\(named))")
        XCTAssertEqual(DiffractionZoneAxisMapText.spoken(plan, selected: SIMD3(0, 1, 1)),
                       "\(plan.rows.count) zone axes and 3 plane families (\(named)); [0 1 1] picked, 45.0° from the beam")
    }

    /// A plane family's trace is a thin line on the window, so its colour keeps 3 to 1 against it, light and dark, and 4.5 to 1 with
    /// Increase Contrast. Red before: one value for both, orange 1.9 and sky blue 2.0 to 1 on a light window.
    func testThePlaneFamiliesReadOnBothWindows() {
        func luminance(_ ink: UInt32) -> Double {
            func linear(_ byte: UInt32) -> Double {
                let c = Double(byte & 0xFF) / 255
                return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(ink >> 16) + 0.7152 * linear(ink >> 8) + 0.0722 * linear(ink)
        }
        func contrast(_ a: UInt32, _ b: UInt32) -> Double {
            let (x, y) = (luminance(a), luminance(b))
            return (max(x, y) + 0.05) / (min(x, y) + 0.05)
        }
        for (scheme, grounds) in [(ColorScheme.light, [0xFFFFFF, 0xECECEC] as [UInt32]), (.dark, [0x1E1E1E, 0x323232])] {
            for (increased, least) in [(false, 3.0), (true, 4.5)] {
                let inks = (0 ..< 3).map { DiffractionZoneAxisMap.familyInk($0, scheme: scheme, increasedContrast: increased) }
                XCTAssertEqual(Set(inks).count, 3)
                for ink in inks {
                    for ground in grounds { XCTAssertGreaterThanOrEqual(contrast(ink, ground), least, "\(String(ink, radix: 16)) on \(String(ground, radix: 16))") }
                }
            }
        }
    }

    /// Red before (#1351): a pole was picked within 12 pt, labels were drawn over each other, and the map shared the crystal's third of
    /// the centre.
    func testTheMapIsLargeEnoughToHitAndToRead() {
        XCTAssertGreaterThanOrEqual(2 * DiffractionZoneAxisMap.pickRadius, 44)
        XCTAssertGreaterThanOrEqual(DiffractionTiltPlanSplit.defaultMapFraction, 0.5)
        XCTAssertNotEqual(DiffractionTiltPlanSplit.storageKey, DiffractionCrystalSplit.storageKey)
        let frames = [CGRect(x: 0, y: 0, width: 40, height: 14), CGRect(x: 30, y: 5, width: 40, height: 14), CGRect(x: 60, y: 5, width: 40, height: 14)]
        XCTAssertEqual(DiffractionZoneAxisMap.clear(frames), [0, 2], "the second meets the first; the third meets only the one not drawn")
    }

    func testTheListNamesTheAngleAndTheTilts() throws {
        let en = Locale(identifier: "en_US")
        let row = try XCTUnwrap(try plan().row(SIMD3(0, 1, 1)))
        XCTAssertEqual(DiffractionZoneAxisMapText.angle(row, locale: en), "45.0°")
        XCTAssertNil(DiffractionZoneAxisMapText.tilts(row, locale: en), "no tilts before the axis is calibrated")
    }
}
