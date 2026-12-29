//
//  MarkDrawingTests.swift
//  The shape of a measured mark, one for the screen, the PNG and the figure (`MarkDrawing`): the ticks across a line's ends, a value that
//  never lies on its own mark, and one yellow.
//

import ImagoCore
import ShellControls
import ShellExport
import SwiftUI
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class MarkDrawingTests: XCTestCase {
    /// A tick is centred on the line's end, across it and as long as asked. Mutation: a tick along the line, or half as long.
    func testATickIsCentredOnTheEndAndAcrossTheLine() {
        let a = CGPoint(x: 10, y: 20), b = CGPoint(x: 40, y: 60)
        let ticks = MarkDrawing.ticks(from: a, to: b, length: 10)
        XCTAssertEqual(ticks.count, 2)
        for (end, (from, to)) in zip([a, b], ticks) {
            XCTAssertEqual((from.x + to.x) / 2, end.x, accuracy: 1e-9)
            XCTAssertEqual((from.y + to.y) / 2, end.y, accuracy: 1e-9)
            XCTAssertEqual(hypot(to.x - from.x, to.y - from.y), 10, accuracy: 1e-9)
            XCTAssertEqual((to.x - from.x) * (b.x - a.x) + (to.y - from.y) * (b.y - a.y), 0, accuracy: 1e-9)
        }
        XCTAssertTrue(MarkDrawing.ticks(from: a, to: a, length: 10).isEmpty, "a line without a length has no ends")
    }

    /// The label of a line in any direction stands `gap` off the line, on the upper side of a flat one and to the right of a steep one.
    /// Mutation: the label up and to the right of the middle whatever the direction, which lay on every line rising to the right.
    func testALabelNeverLiesOnItsLine() throws {
        let size = CGSize(width: 70, height: 16), pane = CGSize(width: 1000, height: 1000), middle = CGPoint(x: 500, y: 500)
        for degrees in stride(from: 0.0, to: 360, by: 7.5) {
            let along = CGVector(dx: cos(degrees * .pi / 180), dy: sin(degrees * .pi / 180))
            let ends = [CGPoint(x: middle.x - 200 * along.dx, y: middle.y - 200 * along.dy), CGPoint(x: middle.x + 200 * along.dx, y: middle.y + 200 * along.dy)]
            let anchor = try XCTUnwrap(MarkDrawing.labelAnchor(ends))
            XCTAssertEqual(anchor.at.x, middle.x, accuracy: 1e-9)
            let box = MarkDrawing.labelBox(of: size, at: anchor.at, away: anchor.away, gap: 7, margin: 2, in: pane)
            // The signed distance of the box's corners from the line: all on one side, the nearest 7 away.
            let corners = [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY), CGPoint(x: box.minX, y: box.maxY), CGPoint(x: box.maxX, y: box.maxY)]
            let off = corners.map { ($0.x - middle.x) * -along.dy + ($0.y - middle.y) * along.dx }
            XCTAssertEqual(try XCTUnwrap(off.map(abs).min()), 7, accuracy: 1e-6, "\(degrees)°")
            XCTAssertTrue(off.allSatisfy { $0 > 0 } || off.allSatisfy { $0 < 0 }, "\(degrees)°: the line crosses the label")
        }
        let flat = try XCTUnwrap(MarkDrawing.labelAnchor([CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 5)]))
        XCTAssertLessThan(flat.away.dy, 0, "above a flat line")
        let steep = try XCTUnwrap(MarkDrawing.labelAnchor([CGPoint(x: 0, y: 100), CGPoint(x: -5, y: 0)]))
        XCTAssertGreaterThan(steep.away.dx, 0, "to the right of a steep line")
    }

    /// An angle's value stands outside the angle, so it crosses neither arm. Mutation: the label inside.
    func testAnAnglesLabelStandsOutsideIt() throws {
        let vertex = CGPoint(x: 100, y: 100)
        let right = try XCTUnwrap(MarkDrawing.labelAnchor([CGPoint(x: 200, y: 100), vertex, CGPoint(x: 100, y: 200)]))
        XCTAssertEqual(right.at, vertex)
        XCTAssertEqual(right.away.dx, -sqrt(0.5), accuracy: 1e-9)
        XCTAssertEqual(right.away.dy, -sqrt(0.5), accuracy: 1e-9)
        let straight = try XCTUnwrap(MarkDrawing.labelAnchor([CGPoint(x: 0, y: 100), vertex, CGPoint(x: 200, y: 100)]))
        XCTAssertEqual(straight.away.dy, -1, accuracy: 1e-9, "two arms on one line: above it")
        XCTAssertNil(MarkDrawing.labelAnchor([vertex]))
    }

    /// A label near an edge stays inside the picture.
    func testALabelStaysInThePicture() {
        let box = MarkDrawing.labelBox(of: CGSize(width: 70, height: 16), at: CGPoint(x: 5, y: 4), away: CGVector(dx: 0, dy: -1), gap: 7, margin: 2,
                                       in: CGSize(width: 300, height: 200))
        XCTAssertEqual(box.origin, CGPoint(x: 2, y: 2))
    }

    /// The exports' yellow is the shared ink of the screen's marks. Mutation: either changed alone.
    @MainActor func testTheExportsDrawTheScreensYellow() {
        let ink = MarkInk.measure.color.resolve(in: EnvironmentValues())
        XCTAssertEqual(Double(ink.red), MarkDrawing.yellow.red, accuracy: 0.005)
        XCTAssertEqual(Double(ink.green), MarkDrawing.yellow.green, accuracy: 0.005)
        XCTAssertEqual(Double(ink.blue), MarkDrawing.yellow.blue, accuracy: 0.005)
        XCTAssertEqual(FigureExport.markColor, FigureColor(red: MarkDrawing.yellow.red, green: MarkDrawing.yellow.green, blue: MarkDrawing.yellow.blue))
    }

    /// A profile's row says its length after the kind; the picture's end label says the length alone, the same words.
    func testAProfilesLengthIsTheRowsWords() {
        let nm = AxisCalibration(scale: 0.5, unit: "nm")
        let mark = ImageMark(kind: .profile, points: [ImagePoint(x: 0, y: 0), ImagePoint(x: 30, y: 40)])
        let locale = Locale(identifier: "en_US_POSIX")
        XCTAssertEqual(MarkFormat.length(mark, x: nm, y: nm, locale: locale), "25 nm")
        XCTAssertEqual(MarkFormat.value(mark, x: nm, y: nm, locale: locale), "Profile \u{00B7} 25 nm")
        XCTAssertEqual(MarkFormat.length(mark, x: nil, y: nil, locale: locale), "50 px")
    }
}
