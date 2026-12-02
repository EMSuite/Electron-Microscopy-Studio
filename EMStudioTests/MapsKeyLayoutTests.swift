//
//  MapsKeyLayoutTests.swift
//  The Maps room's IPF key: no corner label covers the key (EMSuite/Electron-Microscopy-Studio#725: "[1̄11]" sat on the m-3m triangle's top). Red
//  before: `MapsKeyLayout` did not exist and the labels sat 8 pt below their corner, inside the key for a corner on its top edge.
//

import CoreGraphics
import DiffractoOrientation
import TEMCore
import XCTest
@testable import EMStudio

nonisolated final class MapsKeyLayoutTests: XCTestCase {
    /// Every m-3m corner label's line (caption2, about 13 pt) lies wholly above or below the key and inside the cell.
    @MainActor func testNoCornerLabelCoversTheKey() throws {
        let (image, labels) = OrientationMaps.keyImage(for: try XCTUnwrap(PointGroup.named("m-3m")))
        XCTAssertEqual(labels.count, 3)
        let layout = MapsKeyLayout(imageWidth: image.width, imageHeight: image.height)
        let top = layout.keyOrigin.y, bottom = layout.keyOrigin.y + layout.keySize.height
        let half: CGFloat = 6.5
        for label in labels {
            let centre = layout.labelCentre(column: label.column, row: label.row)
            let outside = centre.y + half <= top || centre.y - half >= bottom
            XCTAssertTrue(outside, "\(label.text) at y \(centre.y) overlaps the key \(top)...\(bottom)")
            XCTAssertGreaterThanOrEqual(centre.y - half, 0, label.text)
            XCTAssertLessThanOrEqual(centre.y + half, layout.cellSize.height, label.text)
            XCTAssertGreaterThanOrEqual(centre.x, 0, label.text)
            XCTAssertLessThanOrEqual(centre.x, layout.cellSize.width, label.text)
        }
        XCTAssertTrue(labels.contains { layout.labelCentre(column: $0.column, row: $0.row).y < top }, "the top corner's label is above")
    }

    /// #1187 (the 2.6.1 walk, the Maps map figure): the figure drew each corner label at its corner, so "[111]" sat on the m-3m triangle's
    /// dark blue tip. Every label's 10 pt line now lies wholly above or below the key, inside the band the legend's height counts. Red under
    /// the label at the corner (x - 12, y + 2).
    func testTheFigureKeysCornerLabelsLieOffTheKey() throws {
        let (image, labels) = OrientationMaps.keyImage(for: try XCTUnwrap(PointGroup.named("m-3m")))
        XCTAssertEqual(labels.count, 3)
        let w: CGFloat = 200, h = w * CGFloat(image.height) / CGFloat(image.width)
        let key = CGRect(x: 300, y: 50 + MapsFigure.figureKeyLabelBand, width: w, height: h)
        let line = MapsFigure.figureKeyLabelSize + 2
        for label in labels {
            let origin = MapsFigure.figureKeyLabelOrigin(column: label.column, row: label.row, imageWidth: image.width,
                                                         imageHeight: image.height, key: key)
            let outside = origin.y + line <= key.minY || origin.y >= key.maxY
            XCTAssertTrue(outside, "\(label.text) at y \(origin.y) overlaps the key \(key.minY)...\(key.maxY)")
            XCTAssertGreaterThanOrEqual(origin.y, key.minY - MapsFigure.figureKeyLabelBand, label.text)
            XCTAssertLessThanOrEqual(origin.y + line, key.maxY + 22, label.text)
        }
        XCTAssertTrue(labels.contains { $0.text == "[111]" && MapsFigure.figureKeyLabelOrigin(column: $0.column, row: $0.row, imageWidth: image.width,
                                                                                              imageHeight: image.height, key: key).y < key.minY })
    }
}
