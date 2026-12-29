//
//  ColumnOverlayTests.swift
//  The Atom Columns step on the Mac's picture: the marks lie on the columns in the colour of their value, they are built once per result and
//  not per zoom frame, and the table is sorted once per result and order.
//

import CoreGraphics
import ImagoColumns
import ImagoCore
import ShellMetal
import SwiftUI
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class ColumnOverlayTests: XCTestCase {
    private static let width = 256, height = 224, zoom = 2

    @MainActor private func model(stretch: Double = 0) async -> ColumnAnalysis {
        let model = ColumnAnalysis(), image = PlantedColumns.image(width: Self.width, height: Self.height, stretch: stretch)
        model.image = { image }
        model.find()
        await model.settled()
        return model
    }

    /// The picture at two points for each pixel, in the middle of its pane.
    private static var geometry: MarkGeometry {
        let size = CGSize(width: width * zoom, height: height * zoom)
        return MarkGeometry(transform: MetalDisplayTransform(paneSize: size, imageBox: size, zoom: 1, offset: .zero), imageWidth: width, imageHeight: height)
    }

    /// The overlay over a white picture, as red, green and blue of every point.
    @MainActor private func drawn(_ model: ColumnAnalysis) throws -> (_ x: Double, _ y: Double) -> [Int] {
        let width = Self.width * Self.zoom, height = Self.height * Self.zoom
        let view = ColumnOverlay(analysis: model, geometry: Self.geometry, generation: 0)
            .background(Color.white)
            .frame(width: CGFloat(width), height: CGFloat(height))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.cgImage)
        var bytes = [UInt8](repeating: 0, count: 4 * width * height)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        try bytes.withUnsafeMutableBytes { raw in
            let context = try XCTUnwrap(CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 4 * width, space: space,
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        let made = bytes
        return { x, y in
            let column = min(max(Int((x + 0.5) * Double(Self.zoom)), 0), width - 1), row = min(max(Int((y + 0.5) * Double(Self.zoom)), 0), height - 1)
            let start = 4 * (row * width + column)
            return made[start..<(start + 3)].map(Int.init)
        }
    }

    /// Blue dots on the columns and nothing between them.
    @MainActor func testADotLiesOnEveryColumn() async throws {
        let model = await model()
        let color = try drawn(model)
        let report = try XCTUnwrap(model.report)
        for column in report.columns {
            let on = color(column.column.x, column.column.y), beside = color(column.column.x, column.column.y + 5)
            XCTAssertGreaterThan(on[2], on[0] + 80, "column \(column.id) has a blue dot")
            XCTAssertGreaterThan(beside[0], 240, "beside column \(column.id) the picture is free")
        }
    }

    /// The left half is the reference and white; the right half is 3 % wider and red; between the discs the picture is dimmed.
    @MainActor func testStrainIsRedWhereTheLatticeIsWider() async throws {
        let model = await model(stretch: 0.03)
        model.setShow(.strain)
        model.setStrain(.exx)
        model.setReference(PixelCrop(row: 0, col: 0, height: Self.height, width: 110))
        await model.settled()
        let color = try drawn(model)
        let report = try XCTUnwrap(model.report), strain = try XCTUnwrap(model.strain)
        XCTAssertGreaterThan(strain.values.count, 100)
        for value in strain.values {
            let place = report.columns[value.column].column
            // Away from the words and the line of the reference.
            guard place.y > 40, place.y < 210, abs(place.x - 110) > 12, place.x > 12 else { continue }
            let on = color(place.x, place.y)
            if place.x < 98 { XCTAssertLessThan(abs(on[0] - on[2]), 40, "column \(value.column) is unstrained") }
            if place.x > 156 { XCTAssertGreaterThan(on[0], on[2] + 40, "column \(value.column) is stretched") }
        }
    }

    @MainActor func testTheMarksAreBuiltOncePerResult() async throws {
        let model = await model()
        let memo = ColumnPathMemo()
        for _ in 0..<5 { _ = memo.paths(try XCTUnwrap(model.picture)) }
        XCTAssertEqual(memo.builds, 1, "a zoom or a selection builds nothing")
        model.setShow(.distances)
        await model.settled()
        let paths = memo.paths(try XCTUnwrap(model.picture))
        XCTAssertEqual(memo.builds, 2)
        XCTAssertFalse(paths.shaded.isEmpty)
        XCTAssertTrue(paths.dots.isEmpty)
    }

    /// The larger axis of an ellipse turned by +30° goes up to the right, where y counts down.
    @MainActor func testAnEllipseTurnsCounterClockwiseAsSeen() {
        var path = Path()
        ColumnPathMemo.add(ColumnPicture.Ellipse(centre: ImagePoint(x: 50, y: 50), major: 20, minor: 4, angle: .pi / 6), to: &path)
        XCTAssertTrue(path.contains(CGPoint(x: 50 + 18 * cos(Double.pi / 6), y: 50 - 18 * sin(Double.pi / 6))))
        XCTAssertFalse(path.contains(CGPoint(x: 50 + 18 * cos(Double.pi / 6), y: 50 + 18 * sin(Double.pi / 6))))
    }

    @MainActor func testTheTableIsSortedOncePerResultAndOrder() async throws {
        let model = await model()
        let report = try XCTUnwrap(model.report), memo = ColumnRowsMemo()
        let order = [KeyPathComparator(\ColumnRow.nearestOrder, order: .reverse)]
        let rows = memo.rows(model.rows, of: report, sortOrder: order)
        for _ in 0..<5 { _ = memo.rows(model.rows, of: report, sortOrder: order) }
        XCTAssertEqual(memo.builds, 1)
        XCTAssertEqual(rows, model.rows.sorted(using: order))
        _ = memo.rows(model.rows, of: report, sortOrder: [KeyPathComparator(\ColumnRow.id)])
        XCTAssertEqual(memo.builds, 2)
    }
}
