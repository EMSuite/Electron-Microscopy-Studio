//
//  PatternNamesTests.swift
//  Whose names a pattern's rings and spots carry on screen, in its figure and in the door's picture (#1502): Index's answer, else the
//  families of the phase the person chose or of the standard that a ring of this very pattern calibrates on. The readout compares with the
//  standard before there is either. Red before: with a scale typed or read from the file, a figure wrote gold's {200} beside spots of
//  gallium arsenide, and its methods said they were indexed against gold.
//

import DiffractoCore
import DiffractoGeometry
import DiffractoScattering
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class PatternNamesTests: XCTestCase {
    /// A dark 128 px pattern with a spot 40 px right of its centre, 2.039 Å at the scale typed: what gold lists as {200}.
    @MainActor private func spotted() -> (DiffractionAnalysis, CalibratedImage) {
        var pixels = [Float](repeating: 1, count: 128 * 128)
        for (dy, dx, value) in [(0, 0, 90.0), (0, 1, 40.0), (0, -1, 40.0), (1, 0, 40.0), (-1, 0, 40.0)] {
            pixels[(64 + dy) * 128 + 104 + dx] = Float(value)
        }
        let image = CalibratedImage(width: 128, height: 128, pixels: pixels, x: nil, y: nil, fileName: "spot", source: "test", voltage: nil)
        let analysis = DiffractionAnalysis()
        analysis.bind(image)
        analysis.typedDeltaQ = 1 / (2.0391 * 40)
        analysis.addSpot(image: image, row: 64, column: 104)
        return (analysis, image)
    }

    /// Mutation: the families kept without a phase, or dropped with one.
    @MainActor func testTheStandardNamesNothingUntilItIsChosen() throws {
        let (analysis, image) = spotted()
        let read = try XCTUnwrap(analysis.readout(image: image).first)
        XCTAssertEqual(read.family, "{200}", "the readout compares with the standard, \(read.verdict)")
        XCTAssertFalse(analysis.familiesNameThePattern)
        let named = analysis.figureReadout(image: image)
        XCTAssertEqual(named.map(\.d), [read.d], "what was measured stays")
        XCTAssertEqual(named, [read.withoutFamily])
        XCTAssertEqual(FigureExport.tableRows(named), [["1", "", "2.039", "", ""]])

        analysis.setCrystal(.preset(analysis.standard))
        XCTAssertTrue(analysis.familiesNameThePattern, "the person says the specimen is gold")
        XCTAssertEqual(analysis.figureReadout(image: image), analysis.readout(image: image))
        XCTAssertEqual(analysis.figureReadout(image: image).first?.family, "{200}")
    }

    /// A pattern of the standard itself, its first ring the scale: every ring and spot keeps its family, as long as that ring is there.
    /// Mutation: only a chosen phase names.
    @MainActor func testTheStandardNamesThePatternItCalibratesOn() async throws {
        let image = DemoDocuments.diffractionPattern()
        let analysis = DiffractionAnalysis()
        analysis.bind(image)
        await analysis.fitRing(image: image, inner: 37, outer: 41.5)?.value
        XCTAssertEqual(analysis.readout(image: image).map(\.family), ["{200}"], "at the file's scale")
        XCTAssertEqual(analysis.figureReadout(image: image).map(\.family), [nil])
        let first = try XCTUnwrap(analysis.standardFamilies().first { $0.name == "{111}" })
        await analysis.fitRing(image: image, inner: 29, outer: 37, calibrateOn: first.family)?.value
        XCTAssertEqual(analysis.figureReadout(image: image).map(\.family), ["{200}", "{111}"])
        XCTAssertEqual(analysis.figureReadout(image: image), analysis.readout(image: image))
        analysis.remove(try XCTUnwrap(analysis.rings.last).id)
        XCTAssertEqual(analysis.figureReadout(image: image).map(\.family), [nil], "the scale is the file's again")
    }

    /// The row as measured keeps its place, its d and what the readout said of it. Mutation: any one of the five left in, or d taken out.
    func testARowWithoutItsFamilyKeepsWhatWasMeasured() {
        let row = DiffractionReadoutRow(id: UUID(), kind: .spot, number: 7, radiusPx: 40, q: 0.4904, d: 2.039, family: "{200}", dListed: 2.0391,
                                        deltaPercent: -0.01, oddsText: "odds", verdict: "accepted", validation: "v", isCalibrating: true,
                                        listedIntensity: 46, verdictDetail: "detail")
        XCTAssertEqual(row.withoutFamily, DiffractionReadoutRow(id: row.id, kind: .spot, number: 7, radiusPx: 40, q: 0.4904, d: 2.039, family: nil,
                                                                dListed: nil, deltaPercent: nil, oddsText: nil, verdict: "accepted", validation: "v",
                                                                isCalibrating: true, listedIntensity: nil, verdictDetail: "detail"))
    }
}
