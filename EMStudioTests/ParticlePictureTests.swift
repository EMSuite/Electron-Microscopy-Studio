//
//  ParticlePictureTests.swift
//  From a box on the iPad's canvas to the pixels that are analysed, from a touch to the particle it means, and what is said about them.
//

import CoreGraphics
import Foundation
import ImagoCore
import ShellUndo
import TEMBase
import TEMCore
import TEMSession
import XCTest

nonisolated final class ParticlePictureTests: XCTestCase {
    private let start = PixelCrop(row: 20, col: 30, height: 40, width: 60)

    private func region(_ start: PixelCrop?, _ boxes: (CGPoint, CGPoint)...) -> PixelCrop? {
        let gesture = ParticleBoxGesture(start: start, box: [boxes[0].0, boxes[0].1])
        return boxes.last.flatMap { gesture.region(of: [$0.0, $0.1], width: 200, height: 100) }
    }

    /// Red under: half a pixel lost between the canvas and the image, so a box in hand that has not moved is another region.
    func testARegionAndItsBoxAreTheSamePixels() {
        XCTAssertEqual(start.canvasBox, [CGPoint(x: 30, y: 20), CGPoint(x: 90, y: 60)])
        XCTAssertEqual(region(start, (start.canvasBox[0], start.canvasBox[1])), start)
        XCTAssertEqual(region(nil, (start.canvasBox[1], start.canvasBox[0])), start, "drawn from the other end")
        XCTAssertEqual(region(nil, (CGPoint(x: -5, y: -5), CGPoint(x: 400, y: 400))), PixelCrop(row: 0, col: 0, height: 100, width: 200))
    }

    /// Red under: a click that becomes a region, or a box of any height made square.
    func testABoxIsAnyShapeOfTwoPixelsOrMore() {
        XCTAssertNil(region(nil, (CGPoint(x: 10, y: 10), CGPoint(x: 11.4, y: 50))))
        XCTAssertEqual(region(nil, (CGPoint(x: 10.4, y: 10.6), CGPoint(x: 12.4, y: 50.2))), PixelCrop(row: 11, col: 10, height: 39, width: 2))
        XCTAssertNil(ParticleBoxGesture(start: nil, box: []).region(of: [], width: 200, height: 100))
    }

    /// Red under: a moved box that changes its size by a pixel between two places, or that is cut at the image's edge.
    func testAMovedBoxKeepsItsSize() {
        let first = (CGPoint(x: 30.5, y: 20.5), CGPoint(x: 90.5, y: 60.5))
        for shift in stride(from: 0.0, through: 9.9, by: 0.3) {
            let moved = region(start, first, (CGPoint(x: 30 + shift, y: 20 + shift), CGPoint(x: 90 + shift, y: 60 + shift)))
            XCTAssertEqual(moved?.width, 60)
            XCTAssertEqual(moved?.height, 40)
        }
        XCTAssertEqual(region(start, first, (CGPoint(x: 180, y: 90), CGPoint(x: 240, y: 130))), PixelCrop(row: 60, col: 140, height: 40, width: 60))
        // A corner in hand changes the size from its first place on.
        XCTAssertEqual(region(start, (CGPoint(x: 30, y: 20), CGPoint(x: 95, y: 60)), (CGPoint(x: 30, y: 20), CGPoint(x: 90, y: 70))), PixelCrop(row: 20, col: 30, height: 50, width: 60))
    }

    // MARK: Particles

    /// Two bright blocks, one cut by the left edge: 20 × 10 pixels from (40, 30), and 6 × 6 from (0, 60).
    private static func image() -> CalibratedImage {
        var pixels = [Float](repeating: 0, count: 200 * 100)
        for row in 30..<40 { for col in 40..<60 { pixels[row * 200 + col] = 1 } }
        for row in 60..<66 { for col in 0..<6 { pixels[row * 200 + col] = 1 } }
        return CalibratedImage(width: 200, height: 100, pixels: pixels, x: nil, y: nil, fileName: "blocks.dm4", source: "", voltage: nil)
    }

    private static func report(_ edit: (inout ParticleSettings) -> Void = { _ in }) throws -> ParticleReport {
        var settings = ParticleSettings()
        settings.splitsTouching = false
        edit(&settings)
        let image = image()
        return try ParticleCompute.analyse(pixels: image.pixels, width: image.width, height: image.height, settings: settings)
    }

    /// Red under: a row taken for a column, half a pixel lost, a touch beside a small particle that finds none, or one far away that finds it.
    func testATouchFindsItsParticle() throws {
        for region in [nil, PixelCrop(row: 10, col: 0, height: 80, width: 100)] {
            let report = try Self.report { $0.region = region }
            XCTAssertEqual(report.objects.count, 2)
            let long = try XCTUnwrap(report.objects.first(where: \.isCounted)), cut = try XCTUnwrap(report.objects.first(where: \.touchesEdge))
            XCTAssertEqual(report.object(at: CGPoint(x: 40.1, y: 30.1), reach: 0), long, "its first pixel")
            XCTAssertEqual(report.object(at: CGPoint(x: 59.9, y: 39.9), reach: 0), long, "its last pixel")
            XCTAssertNil(report.object(at: CGPoint(x: 60.1, y: 39.9), reach: 0))
            XCTAssertEqual(report.object(at: CGPoint(x: 9, y: 63), reach: 8), cut, "beside it, and near")
            XCTAssertNil(report.object(at: CGPoint(x: 150, y: 50), reach: 20))
            XCTAssertNil(report.object(at: CGPoint(x: -3, y: 900), reach: 20))
        }
    }

    /// Red under: an outline about another middle, or turned the other way.
    func testAnOutlineGoesRoundItsParticle() throws {
        let report = try Self.report { $0.region = PixelCrop(row: 10, col: 20, height: 80, width: 100) }
        let long = try XCTUnwrap(report.objects.first(where: \.isCounted)), outline = long.outline
        XCTAssertEqual(outline.count, 65)
        let across = outline.map(\.x), down = outline.map(\.y)
        XCTAssertEqual(try XCTUnwrap(across.min()) + XCTUnwrap(across.max()), 2 * 49.5, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(down.min()) + XCTUnwrap(down.max()), 2 * 34.5, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(across.max()) - XCTUnwrap(across.min()), long.moments.axisMajorLength, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(down.max()) - XCTUnwrap(down.min()), long.moments.axisMinorLength, accuracy: 0.01)
        // A bar that falls to the right, as the rows count.
        var pixels = [Float](repeating: 0, count: 200 * 100)
        for row in 20..<60 { for col in (row + 18)..<(row + 23) { pixels[row * 200 + col] = 1 } }
        var whole = ParticleSettings()
        whole.splitsTouching = false
        let bar = try XCTUnwrap(ParticleCompute.analyse(pixels: pixels, width: 200, height: 100, settings: whole).objects.first)
        let end = try XCTUnwrap(bar.outline.max { $0.x < $1.x })
        XCTAssertGreaterThan(end.y, bar.centroidRow + 10)
    }

    /// Red under: the rows in another order than the one asked for, or edge particles left in.
    func testTheTableIsSortedTheLargestFirst() throws {
        let report = try Self.report(), scale = ParticleScale(perPixel: 0.5, unit: "nm")
        XCTAssertEqual(ParticleOrder.number.rows(report, scale: scale, countedOnly: false).map(\.id), [1, 2])
        for order in [ParticleOrder.length, .width, .area] {
            let rows = order.rows(report, scale: scale, countedOnly: false)
            XCTAssertEqual(rows.map(\.note), ["", "edge"], order.rawValue)
        }
        XCTAssertEqual(ParticleOrder.area.rows(report, scale: scale, countedOnly: true).map(\.area), [50])
    }

    /// Red under: a length a thousand times off, or an image's own unit changed where it reads well.
    func testALengthIsReadInNanometresWhereAPixelIsSmall() throws {
        let micro = UnitDisplay.label("um"), scale = ParticleScale(perPixel: 0.00164, unit: micro), read = scale.forReading
        XCTAssertEqual(read.unit, "nm")
        XCTAssertEqual(read.perPixel, 1.64, accuracy: 1e-12)
        let long = try XCTUnwrap(try Self.report().objects.first(where: \.isCounted))
        XCTAssertEqual(ParticleRow(long, scale: read).area, ParticleRow(long, scale: scale).area * 1e6, accuracy: 1e-6)
        for same in [ParticleScale(perPixel: 0.4, unit: micro), ParticleScale(perPixel: 0.01, unit: "nm"), ParticleScale(perPixel: 1, unit: "px")] {
            XCTAssertEqual(same.forReading, same)
        }
    }

    // MARK: What is said

    /// Red under: old particles that pass for those of the settings now, or a selected one that hides a run.
    @MainActor func testWhatIsSaidFollowsTheSettingsAndTheRun() async throws {
        let analysis = ParticleAnalysis(), image = Self.image()
        XCTAssertEqual(analysis.situation, .notFoundYet(.bright))
        let run = analysis.analyse(image: image)
        XCTAssertEqual(analysis.situation, .finding)
        await run.value
        let report = try XCTUnwrap(analysis.report)
        XCTAssertEqual(analysis.situation, .found(report.summary))
        analysis.selectedLabel = 1
        XCTAssertEqual(analysis.situation, .selected(report.objects[0]))
        analysis.setSettings { $0.minimumArea = 50 }
        XCTAssertEqual(analysis.situation, .stale)
        analysis.setSettings { $0.minimumArea = 4 }
        XCTAssertNotEqual(analysis.situation, .stale, "the settings they were found with again")
    }

    /// Red under: a step for every place of a drag, or a moved box called drawn.
    @MainActor func testADragOnTheBoxIsOneStepNamedAfterWhatItDid() {
        let analysis = ParticleAnalysis(), undo = UndoManager()
        undo.groupsByEvent = false
        func drag(_ regions: PixelCrop...) {
            undo.beginUndoGrouping()
            for region in regions { analysis.dragBox(to: region, undoManager: undo) }
            analysis.steps.endDrag()
            undo.endUndoGrouping()
        }
        let moved = PixelCrop(row: 25, col: 35, height: 40, width: 60), larger = PixelCrop(row: 25, col: 35, height: 50, width: 60)
        drag(PixelCrop(row: 20, col: 30, height: 5, width: 5), start)
        XCTAssertEqual(undo.undoActionName, "Draw Region")
        drag(PixelCrop(row: 22, col: 32, height: 40, width: 60), moved)
        XCTAssertEqual(undo.undoActionName, "Move Region")
        drag(larger)
        XCTAssertEqual(undo.undoActionName, "Resize Region")
        undo.undo()
        XCTAssertEqual(analysis.settings.region, moved)
        undo.undo()
        XCTAssertEqual(analysis.settings.region, start)
        undo.undo()
        XCTAssertNil(analysis.settings.region)
    }
}
