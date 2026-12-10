//
//  EllipticalRingSpotTests.swift
//  A spot on a pattern whose calibrating ring is an ellipse has ONE radius, q and d: the readout's, Index's and the simulated
//  spot's are the same function (#1231, `DiffractionCompute.offset`). The truth is geometry: the calibrating ellipse (a = 101,
//  b = 99, turned 0.3 rad) is the ring of radius (a + b)/2 = 100 px that Δq was calibrated on (`RingCalibration.radius`), so every
//  point on it reads 100 px, and with Δq = 0.01 Å⁻¹/px q = 1 Å⁻¹ and d = 1 Å.
//  Red before: the readout's radius was 99 px at every angle (the kit's transform maps the ellipse to its b), Index's was the
//  plain 99 to 101 px, so the same spot had two d-spacings, and the simulated spots were drawn on a circle.
//

import DiffractoGeometry
import TEMCore
import XCTest
@testable import EMStudio

nonisolated final class EllipticalRingSpotTests: XCTestCase {
    private let centre = DiffractionCentre(row: 200, column: 300, source: .typed)
    private let ring = RingEllipse(x: 300, y: 200, a: 101, b: 99, theta: 0.3)
    private let calibration = DiffractionCalibration(source: .typed, deltaQ: 0.01, ring: nil)

    func testEveryPointOfTheCalibratingRingReadsTheRadiusItWasCalibratedOn() {
        for p in RingOverlay.polyline(ring, count: 24) {
            let r = DiffractionCompute.radius(row: p.y, column: p.x, centre: centre, ellipse: ring)
            XCTAssertEqual(r, 100, accuracy: 1e-3, "at (\(p.x), \(p.y))")
        }
    }

    func testIndexReadsTheReadoutsQAndD() throws {
        for p in RingOverlay.polyline(ring, count: 24) {
            let readout = calibration.q(radius: DiffractionCompute.radius(row: p.y, column: p.x, centre: centre, ellipse: ring))
            let q = try XCTUnwrap(PatternIndexing.q(row: p.y, column: p.x, centre: centre, calibration: calibration, ellipse: ring))
            let length = (q.x * q.x + q.y * q.y).squareRoot()
            XCTAssertEqual(length, readout, accuracy: 1e-12)
            XCTAssertEqual(1 / length, 1, accuracy: 1e-5, "d of the calibrating ring, Å")
        }
        // A spot at twice the ring's radius, anywhere, has half its d.
        let p = RingOverlay.polyline(RingEllipse(x: 300, y: 200, a: 202, b: 198, theta: 0.3), count: 7)[3]
        let q = try XCTUnwrap(PatternIndexing.q(row: p.y, column: p.x, centre: centre, calibration: calibration, ellipse: ring))
        XCTAssertEqual(1 / (q.x * q.x + q.y * q.y).squareRoot(), 0.5, accuracy: 1e-5)
    }

    func testASimulatedSpotIsDrawnWhereTheDetectorShowsItsQ() {
        for (row, column) in [(100.0, 0.0), (0.0, 100.0), (-60.0, 80.0), (35.0, -12.0)] {
            let drawn = DiffractionCompute.detectorOffset(row: row, column: column, ellipse: ring)
            let back = DiffractionCompute.offset(row: centre.row + drawn.row, column: centre.column + drawn.column, centre: centre, ellipse: ring)
            XCTAssertEqual(back.row, row, accuracy: 1e-3)
            XCTAssertEqual(back.column, column, accuracy: 1e-3)
        }
        // A spot of the ring's q lands on the ellipse, not on the circle of 100 px.
        let drawn = DiffractionCompute.detectorOffset(row: 100, column: 0, ellipse: ring)
        let radius = (drawn.row * drawn.row + drawn.column * drawn.column).squareRoot()
        XCTAssertGreaterThan(radius, 99 - 1e-3)
        XCTAssertLessThan(radius, 101 + 1e-3)
        XCTAssertNotEqual(radius, 100, accuracy: 0.05)
    }

    func testWithoutAnEllipseNothingChanges() throws {
        XCTAssertEqual(DiffractionCompute.radius(row: 230, column: 260, centre: centre, ellipse: nil), 50, accuracy: 1e-12)
        let q = try XCTUnwrap(PatternIndexing.q(row: 230, column: 260, centre: centre, calibration: calibration))
        XCTAssertEqual(q.x, 0.30, accuracy: 1e-12)
        XCTAssertEqual(q.y, -0.40, accuracy: 1e-12)
        let drawn = DiffractionCompute.detectorOffset(row: 30, column: -40, ellipse: nil)
        XCTAssertEqual(drawn.row, 30)
        XCTAssertEqual(drawn.column, -40)
    }
}
