//
//  FigureExportTests.swift
//  Export Figure… as a vector figure (#822, plan row X6; `FigureExport`): the Image room's image drawn as EMSuiteUI's figure scene
//  at a journal width, its picture the display's own mapping at the image's pixels, the marks and the scale bar as lines and
//  live text over it. PDFKit finds every label as text in the PDF, the SVG holds them as <text>, and a figure of an image
//  without a scale says the bar was left out. The PNG is untouched: Export Figure…'s PNG is `ImageExport`'s, the file Export
//  Image… wrote (`ImageExportRenderTests` pins it).
//  In the Diffraction room the figure is the pattern on screen: the measured rings and spots, the simulated spots with their hkl,
//  the centre and a bar in Å⁻¹ (`FigureExport.patternScene`, `DiffractionFigureSnapshot`).
//  Red before: `FigureExport` did not exist; Export Image… wrote PNG only, and the Diffraction room had no figure.
//  A figure carries its key and spot table (#823, plan row X7): the legend's rows for the marks drawn, the readout as a table under
//  the picture, the scene grown to hold them, and Copy Figure's PDF and PNG of the same scene.
//  Red before: the pattern's scene had no legend or table, and nothing drew a figure for the clipboard.
//

import CoreGraphics
import DiffractoCore
import Foundation
import ImageIO
import ImagoCore
import PDFKit
import ShellControls
import ShellExport
import SwiftUI
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class FigureExportTests: XCTestCase {
    /// Entry i is (i, i, i, 255): black at 0.
    private static let grayLUT: [UInt8] = (0..<1024).map { (i: Int) -> UInt8 in i % 4 == 3 ? 255 : UInt8(i / 4) }
    private static let w = 512, h = 256

    private func source(calibrated: Bool = true) -> ExportSource {
        let axis = calibrated ? AxisCalibration(scale: 0.5, unit: "nm") : nil
        let image = CalibratedImage(width: Self.w, height: Self.h, pixels: [Float](repeating: 0, count: Self.w * Self.h), x: axis, y: axis,
                                    fileName: "lattice.dm4", source: "ImageList.1", voltage: nil)
        return ExportSource(image: image, software: "Electron Microscopy Studio 2.4.0 (1)")
    }

    /// A left-to-right ramp, so the picture's pixels are not all one value.
    private func display() -> ImageExport.Display {
        let values = (0..<(Self.w * Self.h)).map { Float($0 % Self.w) / Float(Self.w - 1) }
        return ImageExport.Display(normalized: values, width: Self.w, height: Self.h, low: 0, high: 1, gamma: 1, lut: Self.grayLUT,
                                   colormap: "gray")
    }

    private let distance = ImageExport.Mark(kind: .distance, points: [ImagePoint(x: 10, y: 20), ImagePoint(x: 110, y: 20)], width: 1,
                                            label: "50.0 nm")

    /// The number of a spot beside the scale bar keeps clear of the bar's plate. The spot is set where its number would stand on the plate,
    /// which the figure without a bar shows. Red when the scene leaves the bar out of what it hands to the marks.
    func testASpotsNumberKeepsClearOfTheScaleBar() throws {
        func plates(_ marks: [ImageExport.Mark], scaleBar: Bool) throws -> (boxes: [CGRect], k: Double) {
            let scene = try FigureExport.scene(source: source(), display: display(), marks: marks,
                                               options: ImageExport.Options(scaleBar: scaleBar, marks: true), width: .mm90).scene
            let boxes = scene.layers.compactMap { layer -> CGRect? in
                guard case .path(let path) = layer, path.fill == FigureExport.plateColor, let corner = path.points.first else { return nil }
                return path.points.reduce(CGRect(x: corner.x, y: corner.y, width: 0, height: 0)) {
                    $0.union(CGRect(x: $1.x, y: $1.y, width: 0, height: 0))
                }
            }
            return (boxes, scene.widthPoints / Double(Self.w))
        }
        func shared(_ a: CGRect, _ b: CGRect) -> Double {
            let both = a.intersection(b)
            return both.isNull ? 0 : both.width * both.height
        }
        let bare = try plates([], scaleBar: true)
        let bar = try XCTUnwrap(bare.boxes.first)
        // Its ring ends half a point above the bar's plate, and the way out from the middle of the transform runs over the plate.
        let spot = ImageExport.Mark(kind: .spot, points: [ImagePoint(x: bar.midX / bare.k - 0.5, y: (bar.minY - 4) / bare.k - 0.5)], width: 1, label: "1")
        XCTAssertGreaterThan(shared(try XCTUnwrap(plates([spot], scaleBar: false).boxes.first), bar), 1, "without a bar the number stands there")
        let both = try plates([spot], scaleBar: true).boxes
        XCTAssertEqual(both.count, 2, "the number's plate and the bar's")
        XCTAssertEqual(shared(both[0], both[1]), 0)
    }

    /// The picture fills 90 mm and keeps the image's aspect; the mark is a yellow line from pixel centre to pixel centre with its
    /// value beside it; the bar is ImagoKit's plan with its label as text. Mutation: the picture's pixels not the display's
    /// mapping, a mark off its pixel centre, the label left out, or the figure's height not the image's aspect - red.
    func testTheSceneHoldsThePictureTheMarksAndTheBar() throws {
        let made = try FigureExport.scene(source: source(), display: display(), marks: [distance],
                                          options: ImageExport.Options(scaleBar: true, marks: true), width: .mm90)
        let scene = made.scene
        XCTAssertFalse(made.barLeftOut)
        XCTAssertEqual(scene.widthMM, 90)
        XCTAssertEqual(scene.heightMM, 45, accuracy: 1e-9)
        let k = scene.widthPoints / Double(Self.w)
        guard case .raster(let raster, let frame) = scene.layers.first else { return XCTFail("the picture is not the first layer") }
        XCTAssertEqual(raster.width, Self.w)
        XCTAssertEqual(raster.height, Self.h)
        XCTAssertEqual(Array(raster.pixels[(3 * (Self.w - 1))..<(3 * Self.w)]), [255, 255, 255], "the row's last pixel is white")
        XCTAssertEqual(Array(raster.pixels[0..<3]), [0, 0, 0])
        XCTAssertEqual(frame, FigureRect(x: 0, y: 0, width: scene.widthPoints, height: scene.heightPoints))

        let paths = scene.layers.compactMap { layer -> FigurePath? in if case .path(let path) = layer { path } else { nil } }
        let line = try XCTUnwrap(paths.first { $0.stroke == FigureExport.markColor })
        XCTAssertEqual(line.points, [FigurePoint(x: 10.5 * k, y: 20.5 * k), FigurePoint(x: 110.5 * k, y: 20.5 * k)])
        let texts = scene.layers.compactMap { layer -> FigureText? in if case .text(let text) = layer { text } else { nil } }
        XCTAssertTrue(texts.contains { $0.string == "50.0 nm" && $0.color == FigureExport.markColor })
        let plan = try XCTUnwrap(ImageExport.scaleBarPlan(x: source().x, y: source().y, width: Self.w, height: Self.h))
        XCTAssertTrue(texts.contains { $0.string == plan.label && $0.color == .white })
        XCTAssertTrue(paths.contains { $0.fill == .white && abs(($0.points[1].x - $0.points[0].x) - plan.lengthPixels * k) < 1e-9 },
                      "the bar is the plan's length")
        XCTAssertTrue(texts.allSatisfy { ($0.size ?? scene.style.typeSize) >= 7 }, "no text under 7 pt")
    }

    /// The options leave out what they say, and an image without a scale gets the PNG's bar in pixels.
    /// Mutation: the marks or the bar drawn with their option off, or the figure's bar not the PNG's for an uncalibrated image - red.
    func testTheOptionsAndAnUncalibratedImage() throws {
        let bare = try FigureExport.scene(source: source(calibrated: false), display: display(), marks: [distance],
                                          options: ImageExport.Options(scaleBar: false, marks: false), width: .mm140)
        XCTAssertFalse(bare.barLeftOut)
        XCTAssertEqual(bare.scene.widthMM, 140)
        XCTAssertEqual(bare.scene.layers.count, 1, "the picture alone")

        let pixels = try FigureExport.scene(source: source(calibrated: false), display: display(), marks: [],
                                            options: ImageExport.Options(scaleBar: true, marks: false), width: .mm140)
        let plan = try XCTUnwrap(ImageExport.scaleBarPlan(x: nil, y: nil, width: Self.w, height: Self.h))
        XCTAssertEqual(plan.unit, "px")
        XCTAssertFalse(pixels.barLeftOut)
        let texts = pixels.scene.layers.compactMap { layer -> FigureText? in if case .text(let text) = layer { text } else { nil } }
        XCTAssertEqual(texts.map(\.string), [plan.label], "the PNG's bar, in pixels")
    }

    /// A small calibrated image, such as a 64-pixel region, has room for its bar across 90 mm though the PNG's pixels have none (#1217); a
    /// strip too flat for the plate leaves it out. Red before: the figure asked whether the plate fits the PNG.
    func testASmallImagesFigureKeepsItsScaleBar() throws {
        func bar(_ width: Int, _ height: Int) throws -> (label: String?, leftOut: Bool, lengthNM: Double?) {
            let axis = AxisCalibration(scale: 0.5, unit: "nm"), values = [Float](repeating: 0.5, count: width * height)
            let image = CalibratedImage(width: width, height: height, pixels: values, x: axis, y: axis, fileName: "crop.dm4", source: "ImageList.1", voltage: nil)
            let shown = ImageExport.Display(normalized: values, width: width, height: height, low: 0, high: 1, gamma: 1, lut: Self.grayLUT, colormap: "gray")
            let made = try FigureExport.scene(source: ExportSource(image: image, software: "test"), display: shown, marks: [],
                                              options: ImageExport.Options(scaleBar: true, marks: false), width: .mm90)
            let label = made.scene.layers.compactMap { layer -> String? in if case .text(let text) = layer { text.string } else { nil } }.first
            let white = made.scene.layers.compactMap { layer -> FigurePath? in if case .path(let path) = layer, path.fill == .white { path } else { nil } }.first
            let xs = white?.points.map(\.x) ?? []
            let length = xs.max().flatMap { most in xs.min().map { (most - $0) / made.scene.widthPoints * Double(width) * 0.5 } }
            let pattern = try FigureExport.patternScene(source: ExportSource(image: image, software: "test"), display: shown, overlay: .init(centre: nil, rings: [], spots: [], simulated: [], labelMode: .off),
                                                        scaleBar: true, labels: true, width: .mm90)
            XCTAssertEqual(pattern.barLeftOut, made.barLeftOut, "a pattern's figure by the same rule")
            return (label, made.barLeftOut, length)
        }
        XCTAssertNil(ImageExport.scaleBarPlan(x: AxisCalibration(scale: 0.5, unit: "nm"), y: nil, width: 64, height: 64), "the PNG has no room")
        let small = try bar(64, 64)
        XCTAssertFalse(small.leftOut)
        let label = try XCTUnwrap(small.label), length = try XCTUnwrap(small.lengthNM)
        XCTAssertEqual(label, "\(ScaleBarMath.format(length)) nm", "the bar is as long as its label says")
        XCTAssertFalse(try bar(1024, 128).leftOut, "a strip that had its bar keeps it")
        XCTAssertTrue(try bar(1024, 64).leftOut)
    }

    /// A pattern's figure: the rings closed yellow paths, the found spots cyan rings, one Index left unexplained an orange cross, the
    /// simulated spots cyan dots by their intensity with their hkl in white, the centre a plus, the bar in Å⁻¹, and without Labels no
    /// text but the bar's. A prediction on a found spot has no dot: the ring says both. Mutation: a ring left open, found and predicted
    /// drawn in one shape, an hkl drawn with Labels off, or the bar not in the room's units - red.
    func testAPatternFigureDrawsEachPhaseInItsShapeWithItsLabels() throws {
        let ring = FigureExport.PatternOverlay.Measured(points: (0..<12).map { i in
            let a = Double(i) / 12 * 2 * .pi
            return ImagePoint(x: 256 + 80 * cos(a), y: 128 + 80 * sin(a))
        }, label: "d 2.355 Å · {111}")
        let spot = FigureExport.PatternOverlay.Measured(points: [ImagePoint(x: 300, y: 100)], label: "d 2.039 Å")
        let stray = FigureExport.PatternOverlay.Measured(points: [ImagePoint(x: 200, y: 60)], label: "", isUnexplained: true)
        let simulated = [ZoneAxisOverlay.Spot(hkl: MillerIndex(2, 0, 0), row: 128, column: 340, intensity: 1, relative: 1),
                         ZoneAxisOverlay.Spot(hkl: MillerIndex(0, 2, 0), row: 44, column: 256, intensity: 0.25, relative: 0.25),
                         ZoneAxisOverlay.Spot(hkl: MillerIndex(2, 2, 0), row: 100, column: 300.5, intensity: 0.2, relative: 0.2),
                         ZoneAxisOverlay.Spot(hkl: MillerIndex(1, 0, 0), row: 200, column: 400, intensity: 0, relative: 0, isDoubleDiffraction: true)]
        let overlay = FigureExport.PatternOverlay(centre: ImagePoint(x: 256, y: 128), rings: [ring], spots: [spot, stray], simulated: simulated,
                                                  labelMode: .all)
        var pattern = source()
        pattern.x = AxisCalibration(scale: 0.0125, unit: "Å⁻¹", origin: 256)
        pattern.y = AxisCalibration(scale: 0.0125, unit: "Å⁻¹", origin: 128)

        let made = try FigureExport.patternScene(source: pattern, display: display(), overlay: overlay, scaleBar: true, labels: true, width: .mm90)
        let layers = made.scene.layers
        let paths = layers.compactMap { layer -> FigurePath? in if case .path(let path) = layer { path } else { nil } }
        XCTAssertTrue(paths.contains { $0.closed && $0.stroke == FigureExport.ringColor && $0.points.count == 12 }, "the ring")
        // The marks' inks; the dark edge under each is `testEveryMarkAndWordOfAFigureReadsOnWhite`'s.
        let markers = layers.compactMap { layer -> FigureMarkers? in if case .markers(let m) = layer { m } else { nil } }
            .filter { $0.stroke != FigureExport.edgeColor && $0.fill != FigureExport.edgeColor }
        XCTAssertEqual(markers.filter { $0.shape == .cross }.map(\.stroke), [FigureExport.unexplainedColor], "the spot Index left unexplained")
        let dots = markers.filter { $0.shape == .circle && $0.fill != nil }
        XCTAssertEqual(dots.count, 2, "a dot a simulated spot, but none on the found spot")
        XCTAssertEqual(dots[0].size, 3.4, accuracy: 1e-12)
        XCTAssertEqual(dots[1].size, 2.3, accuracy: 1e-12, "by the square root of its intensity")
        XCTAssertTrue(dots.allSatisfy { $0.fill == FigureExport.simulatedColor && $0.stroke == nil })
        let open = markers.filter { $0.shape == .circle && $0.fill == nil }
        XCTAssertEqual(open.map { $0.centers.count }, [1, 1], "the hollow dot of double diffraction, then the found spot's ring")
        XCTAssertLessThan(open[0].size, open[1].size / 2)
        XCTAssertEqual(open[1].stroke, FigureExport.spotColor)
        XCTAssertEqual(markers.filter { $0.shape == .plus }.count, 1, "the centre")
        let texts = layers.compactMap { layer -> String? in if case .text(let text) = layer { text.string } else { nil } }
        XCTAssertTrue(texts.contains("d 2.355 Å · {111}"))
        XCTAssertTrue(texts.contains("d 2.039 Å"))
        XCTAssertTrue(texts.contains(simulated[0].label))
        XCTAssertTrue(texts.contains(simulated[1].label))
        XCTAssertTrue(texts.contains(simulated[2].label), "a spot with no dot of its own is named beside the found ring")
        let plan = try XCTUnwrap(ImageExport.scaleBarPlan(x: pattern.x, y: pattern.y, width: Self.w, height: Self.h))
        XCTAssertTrue(plan.label.contains("Å"), plan.label)
        XCTAssertTrue(texts.contains(plan.label))

        let bare = try FigureExport.patternScene(source: pattern, display: display(), overlay: overlay, scaleBar: true, labels: false, width: .mm90)
        let bareTexts = bare.scene.layers.compactMap { layer -> String? in if case .text(let text) = layer { text.string } else { nil } }
        XCTAssertEqual(bareTexts, [plan.label], "Labels off: the bar's label alone")
    }

    /// #1053: the figure's hkl labels follow the room's mode and never overprint. A row of 40 spots 6 px apart: None draws no hkl,
    /// Strongest at most `strongestCap`, All more, and no two of the label boxes meet. Mutation: the 60-strongest rule back, the
    /// mode ignored, or the labels drawn at a fixed offset with no placement - red.
    func testAPatternFiguresHKLLabelsFollowTheModeAndNeverMeet() throws {
        var simulated: [ZoneAxisOverlay.Spot] = []
        for i in 0..<40 {
            let strength = Double(40 - i)
            let column = 20.0 + 6.0 * Double(i)
            simulated.append(ZoneAxisOverlay.Spot(hkl: MillerIndex(i + 1, 0, 0), row: 128, column: column, intensity: strength,
                                                  relative: strength / 40))
        }
        let labels = Set(simulated.map { (spot: ZoneAxisOverlay.Spot) -> String in spot.label })
        // Each word follows its plate.
        func hklTexts(_ mode: HKLLabelMode) throws -> [(string: String, plate: FigurePath)] {
            let overlay = FigureExport.PatternOverlay(centre: nil, rings: [], spots: [], simulated: simulated, labelMode: mode)
            let layers = try FigureExport.patternScene(source: source(), display: display(), overlay: overlay, scaleBar: false, labels: true,
                                                       width: .mm90).scene.layers
            return zip(layers, layers.dropFirst()).compactMap { before, layer in
                if case .path(let plate) = before, case .text(let text) = layer, labels.contains(text.string) { (text.string, plate) } else { nil }
            }
        }
        XCTAssertTrue(try hklTexts(.off).isEmpty)
        let strongest = try hklTexts(.strongest), all = try hklTexts(.all)
        XCTAssertFalse(strongest.isEmpty)
        XCTAssertLessThanOrEqual(strongest.count, HKLLabelPlacement.strongestCap)
        XCTAssertEqual(strongest.first?.string, simulated[0].label, "the strongest is always named")
        XCTAssertGreaterThanOrEqual(all.count, strongest.count)
        XCTAssertLessThan(all.count, simulated.count, "6 px apart, not every label has room")
        for texts in [strongest, all] {
            let boxes = texts.map { text -> (low: SIMD2<Double>, high: SIMD2<Double>) in
                XCTAssertEqual(text.plate.fill, FigureExport.plateColor)
                let xs = text.plate.points.map(\.x), ys = text.plate.points.map(\.y)
                return (low: SIMD2(xs.min() ?? 0, ys.min() ?? 0), high: SIMD2(xs.max() ?? 0, ys.max() ?? 0))
            }
            for i in boxes.indices { for j in boxes.indices where j > i { XCTAssertFalse(HKLLabelPlacement.meet(boxes[i], boxes[j])) } }
        }
    }

    /// The legend keys what is drawn and only that, the table is the readout's rows in the POSIX locale, and both sit under the
    /// picture in a scene grown to hold them. Mutation: an entry for a kind not drawn, the table's d in the person's locale, or the
    /// scene's height left the picture's - red.
    func testAPatternFigureCarriesItsLegendAndSpotTable() throws {
        let spot = FigureExport.PatternOverlay.Measured(points: [ImagePoint(x: 300, y: 100)], label: "d 2.039 Å")
        let simulated = [ZoneAxisOverlay.Spot(hkl: MillerIndex(2, 0, 0), row: 128, column: 340, intensity: 1, relative: 1)]
        let overlay = FigureExport.PatternOverlay(centre: nil, rings: [], spots: [spot], simulated: simulated, labelMode: .off)
        XCTAssertEqual(FigureExport.legendEntries(overlay, pointsPerPixel: 0.5).map(\.label), ["Found spot", "Predicted spot"], "no ring drawn, none keyed")
        var stray = spot
        stray.isUnexplained = true
        let mixed = FigureExport.PatternOverlay(centre: nil, rings: [], spots: [spot, stray], simulated: [], labelMode: .off)
        XCTAssertEqual(FigureExport.legendEntries(mixed, pointsPerPixel: 0.5).map(\.label), ["Found spot", "Unexplained spot"])

        let readout = [DiffractionReadoutRow(id: UUID(), kind: .spot, number: 1, radiusPx: 82.1, q: 1.0262, d: 0.97448, family: "{200}",
                                             dListed: 0.97, deltaPercent: 0.4618, oddsText: nil, verdict: "accepted", validation: ""),
                       DiffractionReadoutRow(id: UUID(), kind: .ring, number: 2, radiusPx: nil, q: nil, d: nil, family: nil, dListed: nil,
                                             deltaPercent: nil, oddsText: nil, verdict: "no ring", validation: "")]
        let rows = FigureExport.tableRows(readout)
        XCTAssertEqual(rows, [["1", "{200}", "0.974", "0.970", "0.46"], ["2", "", "", "", ""]])

        let plain = try FigureExport.patternScene(source: source(), display: display(), overlay: overlay, scaleBar: false, labels: false,
                                                  width: .mm90)
        let full = try FigureExport.patternScene(source: source(), display: display(), overlay: overlay, scaleBar: false, labels: false,
                                                 width: .mm90, extras: FigureExport.PatternExtras(legend: true, table: rows))
        let legends = full.scene.layers.compactMap { layer -> FigureLegend? in if case .legend(let l) = layer { l } else { nil } }
        let tables = full.scene.layers.compactMap { layer -> FigureTable? in if case .table(let t) = layer { t } else { nil } }
        XCTAssertEqual(legends.map { $0.entries.count }, [2])
        XCTAssertEqual(tables.map(\.header), [FigureExport.tableHeader])
        XCTAssertEqual(tables.first?.rows, rows)
        let picture = plain.scene.heightPoints, type = full.scene.style.typeSize, row = FigureTable.rowHeightFactor * type
        XCTAssertEqual(legends.first?.origin.y ?? 0, picture + type, accuracy: 1e-9, "under the picture")
        XCTAssertEqual(full.scene.heightPoints, picture + type + 2 * row + type + 3 * row, accuracy: 1e-9, "grown to hold both")
        XCTAssertFalse(plain.scene.layers.contains { if case .legend = $0 { true } else if case .table = $0 { true } else { false } })
    }

    /// The table of a pattern without a phase has the numbers and the d, no column of blanks (#1502). Mutation: the header, the widths or
    /// the anchors left whole over the shorter rows.
    func testTheTableLeavesOutAColumnWithoutAValue() throws {
        let spots = [(300.0, "d 2.039 Å"), (340.0, "d 1.442 Å")].map { x, label in
            FigureExport.PatternOverlay.Measured(points: [ImagePoint(x: x, y: 100)], label: label)
        }
        let overlay = FigureExport.PatternOverlay(centre: nil, rings: [], spots: spots, simulated: [], labelMode: .all)
        let made = try FigureExport.patternScene(source: source(), display: display(), overlay: overlay, scaleBar: false, labels: true, width: .mm90,
                                                 extras: FigureExport.PatternExtras(legend: false, table: [["1", "", "2.039", "", ""], ["2", "", "1.442", "", ""]]))
        let table = try XCTUnwrap(made.scene.layers.compactMap { layer -> FigureTable? in if case .table(let t) = layer { t } else { nil } }.first)
        XCTAssertEqual(table.header, ["#", "d (Å)"])
        XCTAssertEqual(table.rows, [["1", "2.039"], ["2", "1.442"]])
        let widths = FigureExport.tableColumnWidths(typeSize: made.scene.style.typeSize)
        XCTAssertEqual(table.columnWidths, [widths[0], widths[2]])
        XCTAssertEqual(table.anchors, [.start, .end])
    }

    /// The legend lists what is drawn: a prediction that lies on its found spot has no dot, so no "Predicted spot"; one that Index did not
    /// take for the spot it is near has. Red before: the entry came with every simulated pattern.
    func testTheLegendNamesAPredictionOnlyWhereItsDotIsDrawn() throws {
        let predicted = ZoneAxisOverlay.Spot(hkl: MillerIndex(2, 0, 0), row: 100, column: 301, intensity: 1, relative: 1)
        for (isUnexplained, entries) in [(false, ["Found spot"]), (true, ["Unexplained spot", "Predicted spot"])] {
            let spot = FigureExport.PatternOverlay.Measured(points: [ImagePoint(x: 300, y: 100)], label: "", isUnexplained: isUnexplained)
            let overlay = FigureExport.PatternOverlay(centre: nil, rings: [], spots: [spot], simulated: [predicted], labelMode: .all)
            XCTAssertTrue(FigureExport.hasLegend(overlay))
            let scene = try FigureExport.patternScene(source: source(), display: display(), overlay: overlay, scaleBar: false, labels: false,
                                                      width: .mm90, extras: FigureExport.PatternExtras(legend: true)).scene
            let legends = scene.layers.compactMap { layer -> FigureLegend? in if case .legend(let l) = layer { l } else { nil } }
            XCTAssertEqual(legends.flatMap { $0.entries.map(\.label) }, entries)
            let dots = scene.layers.contains { layer in if case .markers(let m) = layer { m.fill == FigureExport.simulatedColor } else { false } }
            XCTAssertEqual(dots, isUnexplained, "the picture and its legend agree")
        }
    }

    /// Every mark has a dark edge under it, wider than the ink and at the same place, and every word a dark plate, so both read on a light
    /// spot (cyan on white is 1.7 to 1). Red before: bare inks and bare white words; the bar's plate was 45 % black, 3.4 to 1 over white.
    func testEveryMarkAndWordOfAFigureReadsOnWhite() throws {
        XCTAssertEqual(FigureExport.plateColor, FigureColor(gray: 0, alpha: PictureLook.plateOpacity), "the screen's plate")
        XCTAssertEqual(FigureExport.edgeColor, FigureColor(gray: 0, alpha: PictureLook.edgeOpacity), "and its edge")
        XCTAssertEqual(ImageExport.plateOpacity, PictureLook.plateOpacity)
        let ring = FigureExport.PatternOverlay.Measured(points: [ImagePoint(x: 200, y: 60), ImagePoint(x: 260, y: 60), ImagePoint(x: 230, y: 90)],
                                                        label: "d 2.355 Å")
        let overlay = FigureExport.PatternOverlay(
            centre: ImagePoint(x: 256, y: 128), rings: [ring],
            spots: [.init(points: [ImagePoint(x: 300, y: 100)], label: "d 2.039 Å"), .init(points: [ImagePoint(x: 100, y: 60)], label: "", isUnexplained: true)],
            simulated: [ZoneAxisOverlay.Spot(hkl: MillerIndex(2, 0, 0), row: 180, column: 340, intensity: 1, relative: 1),
                        ZoneAxisOverlay.Spot(hkl: MillerIndex(1, 0, 0), row: 200, column: 400, intensity: 0, relative: 0, isDoubleDiffraction: true)],
            labelMode: .all)
        let layers = try FigureExport.patternScene(source: source(), display: display(), overlay: overlay, scaleBar: true, labels: true, width: .mm90).scene.layers
        let markers = layers.compactMap { layer -> FigureMarkers? in if case .markers(let m) = layer { m } else { nil } }
        let edges = markers.filter { $0.stroke == FigureExport.edgeColor || $0.fill == FigureExport.edgeColor }
        let inks = markers.filter { $0.stroke != FigureExport.edgeColor && $0.fill != FigureExport.edgeColor }
        XCTAssertEqual(inks.count, 5, "a dot, a hollow dot, the found ring, the cross, the centre")
        for ink in inks {
            XCTAssertTrue(edges.contains { edge in
                edge.shape == ink.shape && edge.centers == ink.centers
                    && (ink.fill == nil ? edge.size == ink.size && edge.lineWidth > ink.lineWidth : edge.size > ink.size)
            }, "\(ink.shape) of \(ink.size)")
        }
        let paths = layers.compactMap { layer -> FigurePath? in if case .path(let p) = layer { p } else { nil } }
        XCTAssertTrue(paths.contains { $0.stroke == FigureExport.edgeColor && $0.closed && $0.points.count == 3 }, "the fitted ring's")
        for (before, layer) in zip(layers, layers.dropFirst()) {
            guard case .text(let text) = layer, !text.bold else { continue }
            guard case .path(let plate) = before else { return XCTFail("\(text.string) has no plate") }
            XCTAssertEqual(plate.fill, FigureExport.plateColor, text.string)
        }
        let bold = layers.compactMap { layer -> String? in if case .text(let text) = layer, text.bold { text.string } else { nil } }
        XCTAssertEqual(bold.count, 1, "the bar's length, as heavy as on screen")
    }

    /// The words of a dense indexed pattern, each spot found with its d and predicted with its hkl: no plate covers another or a found
    /// ring; the d's without room are the table's. Red before: 24 values of 9 characters 17 points apart, one over the next.
    func testTheWordsOfADensePatternNeverMeet() throws {
        var spots: [FigureExport.PatternOverlay.Measured] = [], simulated: [ZoneAxisOverlay.Spot] = []
        for h in -2 ... 2 {
            for k in -2 ... 2 where (h, k) != (0, 0) {
                let column = 256 + 34 * Double(h), row = 128 + 34 * Double(k), strength = 1 / Double(h * h + k * k)
                spots.append(.init(points: [ImagePoint(x: column, y: row)], label: "d 2.039 Å"))
                simulated.append(ZoneAxisOverlay.Spot(hkl: MillerIndex(h, k, 0), row: row, column: column + 1, intensity: strength, relative: strength))
            }
        }
        let overlay = FigureExport.PatternOverlay(centre: ImagePoint(x: 256, y: 128), rings: [], spots: spots, simulated: simulated, labelMode: .all)
        let scene = try FigureExport.patternScene(source: source(), display: display(), overlay: overlay, scaleBar: false, labels: true, width: .mm90).scene
        let plates = scene.layers.compactMap { layer -> (low: SIMD2<Double>, high: SIMD2<Double>)? in
            guard case .path(let p) = layer, p.fill == FigureExport.plateColor else { return nil }
            let xs = p.points.map(\.x), ys = p.points.map(\.y)
            return (low: SIMD2(xs.min() ?? 0, ys.min() ?? 0), high: SIMD2(xs.max() ?? 0, ys.max() ?? 0))
        }
        XCTAssertGreaterThan(plates.count, 4)
        for i in plates.indices { for j in plates.indices where j > i { XCTAssertFalse(HKLLabelPlacement.meet(plates[i], plates[j]), "\(i) and \(j)") } }
        let k = scene.widthPoints / Double(Self.w)
        for plate in plates {
            for spot in spots {
                let at = SIMD2((spot.points[0].x + 0.5) * k, (spot.points[0].y + 0.5) * k)
                let d = pointwiseMin(pointwiseMax(at, plate.low), plate.high) - at
                XCTAssertGreaterThan((d * d).sum().squareRoot(), 3, "a found ring's radius")
            }
        }
    }

    /// Each found spot of a pattern has its hkl once and its d beside it, each word nearest to the spot it names; over the spot table, which
    /// lists every d, the hkl alone. A spot whose hkl does not find its row has its d there too: without one, with a family that other spots or a
    /// ring share (found, not indexed), and with the mode None, which writes no hkl. Red before: "113" over a ring and "d 1.706 Å · 113" under
    /// it, some between two rings.
    func testEveryWordOfAPatternNamesOneSpotOnce() throws {
        typealias Measured = FigureExport.PatternOverlay.Measured
        func figureWords(_ spots: [Measured], _ simulated: [ZoneAxisOverlay.Spot], _ mode: HKLLabelMode, rings: [Measured] = [],
                         table: [[String]]) throws -> [String] {
            let overlay = FigureExport.PatternOverlay(centre: nil, rings: rings, spots: spots, simulated: simulated, labelMode: mode)
            let scene = try FigureExport.patternScene(source: source(), display: display(), overlay: overlay, scaleBar: false, labels: true,
                                                      width: .mm140, extras: FigureExport.PatternExtras(legend: true, table: table)).scene
            let k = scene.widthPoints / Double(Self.w)
            return zip(scene.layers, scene.layers.dropFirst()).compactMap { before, layer -> String? in
                guard case .path(let plate) = before, case .text(let text) = layer, !rings.contains(where: { text.string.hasPrefix($0.label) }) else { return nil }
                let xs = plate.points.map(\.x), ys = plate.points.map(\.y)
                let box: HKLLabelPlacement.Box = (low: SIMD2(xs.min() ?? 0, ys.min() ?? 0), high: SIMD2(xs.max() ?? 0, ys.max() ?? 0))
                func distance(_ spot: Measured) -> Double {
                    let x: Double = (spot.points[0].x + 0.5) * k, y: Double = (spot.points[0].y + 0.5) * k
                    return HKLLabelPlacement.distance(box, SIMD2(x, y))
                }
                // A name that no found spot has is a prediction's own.
                guard spots.contains(where: { [$0.label, $0.family].contains(text.string) }) else { return text.string }
                let nearest = spots.min { distance($0) < distance($1) }
                XCTAssertTrue([nearest?.label, nearest?.family].contains(text.string), "\(mode): \(text.string) stands at \(nearest?.label ?? "")")
                return text.string
            }
        }
        var spots: [Measured] = [], simulated: [ZoneAxisOverlay.Spot] = []
        for h in -4 ... 4 {
            for k in -2 ... 2 where (h, k) != (0, 0) {
                let column: Double = 256 + 52 * Double(h) + 6 * Double(k), row: Double = 128 + 48 * Double(k), strength = 1 / Double(h * h + k * k)
                let spot = ZoneAxisOverlay.Spot(hkl: MillerIndex(h, k, 0), row: row, column: column + 1, intensity: strength, relative: strength)
                simulated.append(spot)
                spots.append(Measured(points: [ImagePoint(x: column, y: row)], label: "d 2.\(100 + spots.count) Å", family: spot.label))
            }
        }
        spots.append(Measured(points: [ImagePoint(x: 285, y: 152)], label: "d 2.144 Å", isUnexplained: true))
        for mode in [HKLLabelMode.strongest, .all, .off] {
            for table in [[], [["1", "{200}", "2.039", "2.039", "0.00"]]] {
                let words = try figureWords(spots, simulated, mode, table: table)
                let names = words.filter { !$0.hasPrefix("d ") }, spacings = words.count - names.count
                XCTAssertEqual(Set(words).count, words.count, "\(mode): each once")
                XCTAssertEqual(names.count, mode == .off ? 0 : 44, "\(mode): every ring its hkl")
                XCTAssertTrue(words.contains("d 2.144 Å"), "\(mode): the unexplained spot's")
                let isListed = !table.isEmpty && mode != .off
                if isListed { XCTAssertEqual(spacings, 1, "\(mode): the table has the others") } else { XCTAssertGreaterThan(spacings, 30, "\(mode)") }
            }
        }
        let family = [(48.0, 0.0), (0, 48), (-48, 0), (0, -48)].enumerated().map { i, at in
            Measured(points: [ImagePoint(x: 256 + at.0, y: 128 + at.1)], label: "d 2.04\(i) Å", family: "{200}")
        }
        let words = try figureWords(family, [], .strongest, table: [["1", "{200}", "2.040", "2.039", "0.05"]])
        XCTAssertEqual(words.filter { $0.hasPrefix("d ") }.count, 4, "the table has four rows of {200}: \(words)")
        let circle = (0 ..< 72).map { i in ImagePoint(x: 256 + 90 * cos(Double(i) * .pi / 36), y: 128 + 90 * sin(Double(i) * .pi / 36)) }
        let ring = Measured(points: circle, label: "d 2.055 Å", family: "{200}")
        XCTAssertEqual(try figureWords([family[0]], [], .strongest, rings: [ring], table: [["1", "{200}", "2.040", "2.039", "0.05"]]).sorted(),
                       ["d 2.040 Å", "{200}"], "a row for the ring, one for the spot")
        // Flipped since Index: the prediction at the spot of the row 111 writes another name.
        let flipped = ZoneAxisOverlay.Spot(hkl: MillerIndex(-1, -1, -1), row: 128, column: 305, intensity: 1, relative: 1)
        let indexed = Measured(points: [ImagePoint(x: 304, y: 128)], label: "d 3.264 Å", family: "111")
        XCTAssertEqual(try Set(figureWords([indexed], [flipped], .strongest, table: [["1", "111", "3.264", "3.264", "0.00"]])),
                       ["d 3.264 Å", flipped.label])
        // The upper right of the first is free, but nearer to the second.
        let pair = [Measured(points: [ImagePoint(x: 200, y: 100)], label: "d 1.111 Å"), Measured(points: [ImagePoint(x: 226, y: 105.5)], label: "d 1.222 Å")]
        XCTAssertEqual(try figureWords(pair, [], .all, table: []).count, 2)
        // Its own prediction, off the middle of its ring, is no neighbour: at the picture's edge every place is nearer to the dot, or as near.
        let atEdge = Measured(points: [ImagePoint(x: 5, y: 128)], label: "d 1.333 Å")
        let own = ZoneAxisOverlay.Spot(hkl: MillerIndex(1, 1, 3), row: 128, column: 8, intensity: 1, relative: 1)
        XCTAssertEqual(try figureWords([atEdge], [own], .off, table: []), ["d 1.333 Å"])
    }

    /// The plate holds the whole of its word: the ring of an "Å" at the top, the tail of a bracket below. Red before: in a dense pattern the
    /// plate of the word over it cut the ring off.
    func testAPlateHoldsTheRingOfItsAngstrom() throws {
        let font = try XCTUnwrap(DrawnFont(name: "Helvetica", size: 7))
        for word in ["d 1.638 \u{C5}", "d 1.638 A\u{030A}", "{220}", "113"] {
            let plate = CGRect(origin: CGPoint(x: 10, y: 20), size: FigureExport.plateSize(word, typeSize: 7))
            let layers = FigureExport.wordLayers(word, on: plate, typeSize: 7, color: .white)
            guard case .text(let text) = layers[1] else { return XCTFail("no word on its plate") }
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: word, attributes: [.font: font]))
            let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            XCTAssertGreaterThanOrEqual(text.origin.y - ink.maxY, plate.minY, word)
            XCTAssertLessThanOrEqual(text.origin.y - ink.minY, plate.maxY, word)
        }
    }

    /// A plate is as wide as its word and a point at each side: the width is Helvetica's own, an index's bar rides on its digit. Red before:
    /// every character counted as a digit, so "d 1.638 Å · 222" stood at the left of a plate a quarter too wide.
    func testAPlateIsAsWideAsItsWord() throws {
        let font = try XCTUnwrap(DrawnFont(name: "Helvetica", size: 7))
        for word in ["d 1.638 Å · 222", "d 2.355 Å · {200}", "1347 nm · 819.2 px", "90.0°", "12", "-0.75 mrad", "0.5 µm"] {
            let measured = Double((word as NSString).size(withAttributes: [.font: font, .kern: 0]).width)
            XCTAssertEqual(FigureExport.wordWidth(word, typeSize: 7), measured, accuracy: 0.4, word)
            XCTAssertEqual(Double(FigureExport.plateSize(word, typeSize: 7).width), measured + 2, accuracy: 0.4, word)
        }
        XCTAssertEqual(FigureExport.wordWidth("1\u{0304}1\u{0304}3", typeSize: 7), FigureExport.wordWidth("113", typeSize: 7))
        XCTAssertGreaterThan(FigureExport.wordWidth("5 nm", typeSize: 7, bold: true), FigureExport.wordWidth("5 nm", typeSize: 7))
    }

    /// Every word of a pattern's figure stands whole inside the picture, beside the others and beside the scale bar's plate: the hkl of spots
    /// at the edges, the d of two rings close together, of one that leaves the picture and of a spot beside the centre, whose cross is drawn
    /// over the words. Red before: the hkl of a spot in the top rows was
    /// cut by the edge, the d of the second ring lay on the first's, the third's stood on the page beside the picture, and the bar's plate
    /// covered what was at the bottom left.
    func testNoWordOfAPatternIsCutOrCovered() throws {
        func ring(_ radius: Double, _ label: String) -> FigureExport.PatternOverlay.Measured {
            .init(points: (0 ..< 72).map { i in
                let phi = Double(i) / 72 * 2 * .pi
                return ImagePoint(x: 256 + radius * cos(phi), y: 128 + radius * sin(phi))
            }, label: label)
        }
        let edges = [(100.0, 3.0), (300, 6), (4, 60), (508, 200), (200, 252), (30, 236), (12, 246), (60, 228)]
        let simulated = edges.enumerated().map { i, at in
            ZoneAxisOverlay.Spot(hkl: MillerIndex(i + 1, 1, 0), row: at.1, column: at.0, intensity: 1 - Double(i) / 20, relative: 1 - Double(i) / 20)
        }
        let rings = [ring(80, "d 2.355 Å · {111}"), ring(92, "d 2.039 Å · {200}"), ring(270, "d 0.695 Å · {333}")]
        let found = [ImagePoint(x: 40, y: 232), ImagePoint(x: 236, y: 134)].map { FigureExport.PatternOverlay.Measured(points: [$0], label: "d 1.442 Å") }
        let overlay = FigureExport.PatternOverlay(centre: ImagePoint(x: 256, y: 128), rings: rings, spots: found, simulated: simulated, labelMode: .all)
        let scene = try FigureExport.patternScene(source: source(), display: display(), overlay: overlay, scaleBar: true, labels: true, width: .mm90).scene
        let texts = scene.layers.compactMap { layer -> String? in if case .text(let text) = layer { text.string } else { nil } }
        for ring in rings { XCTAssertTrue(texts.contains(ring.label), ring.label) }
        for spot in simulated.prefix(4) { XCTAssertTrue(texts.contains(spot.label), spot.label) }
        let plates = scene.layers.compactMap { layer -> HKLLabelPlacement.Box? in
            guard case .path(let p) = layer, p.fill == FigureExport.plateColor else { return nil }
            let xs = p.points.map(\.x), ys = p.points.map(\.y)
            return (low: SIMD2(xs.min() ?? 0, ys.min() ?? 0), high: SIMD2(xs.max() ?? 0, ys.max() ?? 0))
        }
        XCTAssertEqual(plates.count, texts.count, "a plate for each word and for the bar")
        for (plate, word) in zip(plates, texts) {
            XCTAssertTrue(plate.low.x >= 0 && plate.low.y >= 0 && plate.high.x <= scene.widthPoints && plate.high.y <= scene.heightPoints, "\(word) is cut")
            let centre = SIMD2(256.5, 128.5) * (scene.widthPoints / Double(Self.w))
            XCTAssertGreaterThan(HKLLabelPlacement.distance(plate, centre), 4, "\(word) under the centre's cross")
        }
        for i in plates.indices {
            for j in plates.indices where j > i { XCTAssertFalse(HKLLabelPlacement.meet(plates[i], plates[j]), "\(texts[i]) and \(texts[j])") }
        }
    }

    /// A distance's and a profile's value stand beside the line whatever its direction, inside the picture, as on the screen.
    /// Red before: the value started 2 points right of the middle, 2 above it, so a line rising at 15° ran under 19 of its 27 points.
    func testAValueNeverLiesOnItsLineInAFigure() throws {
        for kind in [ImageExport.MarkKind.distance, .profile] {
            for degrees in stride(from: 0.0, to: 360, by: 15) {
                let a = degrees * .pi / 180
                let ends = [-60.0, 60].map { ImagePoint(x: 256 + $0 * cos(a), y: 128 + $0 * sin(a)) }
                let mark = ImageExport.Mark(kind: kind, points: ends, width: 1, label: "50.0 nm")
                let scene = try FigureExport.scene(source: source(), display: display(), marks: [mark],
                                                   options: ImageExport.Options(scaleBar: false, marks: true), width: .mm90).scene
                let k = scene.widthPoints / Double(Self.w)
                let plate = try XCTUnwrap(scene.layers.compactMap { layer -> FigurePath? in
                    if case .path(let p) = layer, p.fill == FigureExport.plateColor { p } else { nil }
                }.first)
                let across = (x: -sin(a), y: cos(a)), middle = (x: 256.5 * k, y: 128.5 * k)
                let off = plate.points.map { (corner: FigurePoint) -> Double in
                    let dx: Double = corner.x - middle.x, dy: Double = corner.y - middle.y
                    return dx * across.x + dy * across.y
                }
                XCTAssertTrue(off.allSatisfy { $0 > 1 } || off.allSatisfy { $0 < -1 }, "\(kind) at \(degrees)°: \(off)")
                XCTAssertTrue(plate.points.allSatisfy { $0.x >= 0 && $0.x <= scene.widthPoints && $0.y >= 0 && $0.y <= scene.heightPoints })
            }
        }
        let corner = ImageExport.Mark(kind: .distance, points: [ImagePoint(x: 480, y: 1), ImagePoint(x: 510, y: 1)], width: 1, label: "15.0 nm")
        let scene = try FigureExport.scene(source: source(), display: display(), marks: [corner],
                                           options: ImageExport.Options(scaleBar: false, marks: true), width: .mm90).scene
        let plate = try XCTUnwrap(scene.layers.compactMap { layer -> FigurePath? in
            if case .path(let p) = layer, p.fill == FigureExport.plateColor { p } else { nil }
        }.first)
        XCTAssertTrue(plate.points.allSatisfy { $0.x <= scene.widthPoints && $0.y >= 0 }, "a value at the corner stays in the picture")
    }

    /// An indexed pattern's figure tabulates and labels Index's answer, not the ring readout's nearest family (#1148, nanowire demo:
    /// 7 of 29 spots disagreed): an explained spot takes Index's hkl, d, expected d and misfit; an unexplained one is blank though
    /// the readout named a family; a ring keeps the readout's. The number starts its column so "1" and "{111}" never run together.
    /// Red before: the figure took `readout` alone. Mutation: unexplained spots keep the readout's family; Index's d left out.
    func testAnIndexedFigureTakesIndexsRows() {
        let explained = UUID(), unexplained = UUID(), ring = UUID()
        let readout = [
            DiffractionReadoutRow(id: ring, kind: .ring, number: 1, radiusPx: 40, q: 0.3, d: 3.3, family: "{111}", dListed: 3.26,
                                  deltaPercent: 1.2, oddsText: nil, verdict: "accepted", validation: ""),
            DiffractionReadoutRow(id: explained, kind: .spot, number: 1, radiusPx: 50, q: 0.36, d: 2.78, family: "{200}", dListed: 2.83,
                                  deltaPercent: -1.8, oddsText: "odds", verdict: "accepted", validation: ""),
            DiffractionReadoutRow(id: unexplained, kind: .spot, number: 2, radiusPx: 60, q: 0.45, d: 2.2, family: "{220}", dListed: 2.0,
                                  deltaPercent: -1.37, oddsText: nil, verdict: "accepted", validation: "")]
        let index = [
            PatternIndexing.SpotRow(id: explained, number: 1, hkl: MillerIndex(-1, -1, 1), radiusPx: 50, q: 0.3, d: 3.42, dExpected: 3.26,
                                    deltaPercent: 4.86, phase: "GaAs"),
            PatternIndexing.SpotRow(id: unexplained, number: 2, hkl: nil, radiusPx: 60, q: 0.45, d: 2.21, dExpected: nil,
                                    deltaPercent: nil, phase: "")]
        let rows = DiffractionReadoutRow.takingIndex(readout, spots: index)
        XCTAssertEqual(rows[0], readout[0], "a ring keeps the readout")
        XCTAssertEqual(rows[1].family, ZoneAxisText.label(MillerIndex(-1, -1, 1)))
        XCTAssertEqual(rows[1].d, 3.42)
        XCTAssertEqual(rows[1].dListed, 3.26)
        XCTAssertEqual(rows[1].deltaPercent, 4.86)
        XCTAssertNil(rows[2].family, "Index left it unexplained")
        XCTAssertNil(rows[2].dListed)
        XCTAssertNil(rows[2].deltaPercent)
        XCTAssertEqual(FigureExport.tableRows(rows)[2], ["2", "", "2.210", "", ""])
        XCTAssertEqual(Array(FigureExport.tableAnchors.prefix(2)), [FigureTextAnchor.start, .start], "the number and the hkl both start their columns")
    }

    /// The Diffraction room's snapshot is the pattern on screen as the room displays it, with the room's scale on its axes.
    /// Mutation: the snapshot taken outside the room, or the axes left the file's - red.
    @MainActor func testTheDiffractionRoomsSnapshotIsThePatternOnScreen() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.openDemo(.diffraction)?.value
        let item = try XCTUnwrap(state.openItems.selected)
        let image = try XCTUnwrap(item.session.image)
        await item.diffractionView.show(image: image, generation: item.session.generation, analysis: item.diffraction)
        state.navigation.workspaceArea = .image
        XCTAssertNil(ExportSnapshot.diffractionFigureSnapshot(of: state), "the Image room has its own figure")
        state.navigation.workspaceArea = .diffraction
        XCTAssertTrue(ExportSnapshot.diffractionFigureAvailable(in: state))
        let snapshot = try XCTUnwrap(ExportSnapshot.diffractionFigureSnapshot(of: state))
        XCTAssertEqual(snapshot.display.width, image.width)
        XCTAssertEqual(snapshot.display.height, image.height)
        if let deltaQ = item.diffraction.exportHeader(image: image).deltaQ {
            XCTAssertEqual(snapshot.source.x?.unit, "Å⁻¹")
            XCTAssertEqual(snapshot.source.x?.scale, deltaQ)
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pattern-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try await snapshot.write(to: url, format: .pdf, width: .mm90, scaleBar: true, labels: true)
        XCTAssertNotNil(PDFDocument(url: url))

        // Copy Figure's two types and the door's PNG: the same figure, its table with the readout's rows (#823).
        XCTAssertEqual(snapshot.table, FigureExport.tableRows(item.diffraction.figureReadout(image: image)))
        let pictures = try await snapshot.pictures()
        let copied = try XCTUnwrap(PDFDocument(data: pictures.pdf))
        if !snapshot.table.isEmpty { XCTAssertTrue(copied.string?.contains("d listed (Å)") == true, copied.string ?? "") }
        let png = try XCTUnwrap(CGImageSourceCreateWithData(pictures.png as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        XCTAssertEqual(Double(png.width), FigureStyle.Width.mm90.rawValue / 25.4 * 300, accuracy: 2, "90 mm at 300 dpi")
        XCTAssertEqual(try snapshot.png().count > 0, true)

        // The bar follows Show Scale Bar (off on a render, whose own bar is in its pixels), as the Image room's figure does.
        // Red before: the panel started with the bar and the copy drew it, whatever the pattern showed.
        let plan = try XCTUnwrap(ImageExport.scaleBarPlan(x: snapshot.source.x, y: snapshot.source.y, width: image.width, height: image.height))
        XCTAssertTrue(snapshot.showsScaleBar)
        XCTAssertTrue(copied.string?.contains(plan.label) == true, copied.string ?? "")
        item.diffractionView.presentation.showsScaleBar = false
        let bare = try XCTUnwrap(ExportSnapshot.diffractionFigureSnapshot(of: state))
        XCTAssertFalse(bare.showsScaleBar)
        let withoutBar = try await bare.pictures()
        XCTAssertFalse(PDFDocument(data: withoutBar.pdf)?.string?.contains(plan.label) == true)
    }

    /// The PDF and the SVG carry the labels as text and the methods record as their metadata. Mutation: the labels drawn as
    /// outlines, or the record not handed to the renderer - red.
    func testThePDFAndTheSVGHoldTheLabelsAsText() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("figure-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let record = MethodsRecord(app: MethodsRecord.Software(name: "Electron Microscopy Studio", version: "2.4.0 (1)"), room: "image",
                                   exportKind: "image-figure-pdf", kits: [], sources: [], steps: [], drawn: ["scale bar", "marks"])
        let options = ImageExport.Options(scaleBar: true, marks: true)
        let plan = try XCTUnwrap(ImageExport.scaleBarPlan(x: source().x, y: source().y, width: Self.w, height: Self.h))

        let pdfURL = folder.appendingPathComponent("lattice.pdf")
        _ = try await FigureExport.export(source: source(), display: display(), marks: [distance], options: options, width: .mm90,
                                          format: .pdf, methods: record, to: pdfURL)
        let pdf = try XCTUnwrap(PDFDocument(url: pdfURL))
        let text = pdf.string ?? ""
        XCTAssertTrue(text.contains("50.0 nm"), text)
        XCTAssertTrue(text.contains(plan.label), text)
        let subject = pdf.documentAttributes?[PDFDocumentAttribute.subjectAttribute] as? String
        XCTAssertEqual(try subject.map { try MethodsRecord.decode($0) }, record)

        let svgURL = folder.appendingPathComponent("lattice.svg")
        _ = try await FigureExport.export(source: source(), display: display(), marks: [distance], options: options, width: .mm90,
                                          format: .svg, methods: record, to: svgURL)
        let svg = try String(contentsOf: svgURL, encoding: .utf8)
        XCTAssertTrue(svg.hasPrefix("<?xml") || svg.hasPrefix("<svg"), String(svg.prefix(80)))
        XCTAssertTrue(svg.contains(">50.0 nm<"))
        XCTAssertTrue(svg.contains(">\(plan.label)<"))
    }

    /// A Simulation document with no phase has no figure: Export Figure is off and no snapshot carries simulated spots (#1224). Red
    /// before: the figure was offered and drew the calibration standard's Au spots with hkl labels over the empty state.
    @MainActor func testASimulationWithNoPhaseHasNoDiffractionFigure() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.newSimulation()?.value
        let simulation = try XCTUnwrap(state.openItems.selected)
        state.navigation.workspaceArea = .diffraction
        XCTAssertTrue(SimulationEmptyState.isShown(for: simulation))
        XCTAssertFalse(ExportSnapshot.diffractionFigureAvailable(in: state))
        XCTAssertEqual(ExportSnapshot.diffractionFigureSnapshot(of: state)?.overlay.simulated.count ?? 0, 0)
    }
}
