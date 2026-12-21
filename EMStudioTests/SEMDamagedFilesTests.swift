//
//  SEMDamagedFilesTests.swift
//  A damaged EBSD file is refused in words, never a crash (macEM 2.1.0 bundle B, #607). The damaged EDS files of #606 are
//  FormatoKit's, with its readers, since #853; the flat-pattern runs are in PatternErrorTextTests and IndexingRefineTests.
//  Red before: a saved binning of 0 divided by zero; an EMsoft npx that is no number or whose square overflows trapped.
//

import Foundation
import FormatoCore
import TEMCore
import XCTest

nonisolated final class SEMDamagedFilesTests: XCTestCase {

    func testASavedBinningOutsideTheOfferedSetIsRefusedNotDividedBy() throws {
        let side = 4
        let dataset = EBSDDataset(format: .generated, manufacturer: "test", version: "", scanGroup: "s", scanGroups: ["s"], scanRows: 1,
                                  scanColumns: 1, patternRows: side, patternColumns: side, dataType: .uint8, stepY: 1, stepX: 1,
                                  detector: EBSDDetectorGeometry(rows: side, columns: side, projectionCenters: []),
                                  patterns: EBSDPatternSource(url: URL(fileURLWithPath: "/planted"), datasetPath: "",
                                                              fileShape: [1, 1, side, side], dataType: .uint8))
        let access = try EBSDMemoryPatterns(dataset: dataset, bytes: Data((0..<(side * side)).map { UInt8($0) }))
        for factor in [0, -2, 3] {
            var pipeline = PatternPipeline()
            pipeline.staticStage.isOn = false
            pipeline.dynamicStage.isOn = false
            pipeline.binning = factor
            XCTAssertEqual(pipeline.refusal(for: dataset, background: nil)?.stage, .size, "bin \(factor)")
            XCTAssertThrowsError(try pipeline.process(access, background: nil), "bin \(factor)")
            XCTAssertThrowsError(try pipeline.apply(access.pattern(row: 0, column: 0), rows: side, columns: side, background: nil))
            XCTAssertEqual(pipeline.processedDataset(dataset).patternRows, side, "bin \(factor)")
        }
    }

    /// EMsoft's npx gives the pattern side 2 npx + 1; an npx that is not a number, infinite, or whose side's square overflows is
    /// refused before anything is sized from it (before, Int(_:) or the square trapped).
    func testAMasterPatternNpxThatCannotBeASideIsRefused() throws {
        XCTAssertEqual(try EMsoftMasterPatternReader.patternSide(npx: 500, path: "npx"), 1001)
        for npx in [Double.nan, Double.infinity, 2_147_483_648, 1e30] {
            XCTAssertThrowsError(try EMsoftMasterPatternReader.patternSide(npx: npx, path: "npx"), "\(npx)") { error in
                XCTAssertNotNil(error as? EBSDReadError, "\(error)")
            }
        }
    }
}
