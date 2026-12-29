//
//  IndexingArchiveTests.swift
//  An indexing run written as bytes and read back is the run it was (#1378): every value bit for bit, the counts and means kept with it,
//  and the points not reached still empty. The runs are landed through the room's own calls, so their arrays are as a run leaves them.
//  Red before: a run lived only as long as its scan was open.
//

import XCTest
import TEMCore
@testable import EMStudio

nonisolated final class IndexingArchiveTests: XCTestCase {

    private func phase(_ name: String) -> IndexingPhase {
        IndexingPhase(name: name, spaceGroup: 225, lattice: [3.524, 3.524, 3.524, 90, 90, 90], source: .preset)
    }

    private func solution(_ k: Int, phase: Int) -> HoughIndexer.Solution {
        var s = HoughIndexer.Solution()
        s.quaternion = SIMD4(0.1 * Double(k), 1 / 3, -0.5, 0.25)
        s.fit = 0.3 + Double(k) / 7; s.confidence = phase < 0 ? 0 : 0.8; s.patternQuality = Double(k) * 1.1; s.imageQuality = 0.2
        s.phase = phase; s.matchedBands = 7; s.matchAttempts = SIMD4(1, 2, 3, -1); s.totalVotes = 12
        // The point not indexed has no bands: the lists are not all of one length.
        s.bandMatch = phase < 0 ? [] : [k, -1, 4]; s.bandFit = phase < 0 ? [] : [0.1, 180, 0.4]; s.bandMatched = phase < 0 ? [] : [true, false, true]
        return s
    }

    /// The size told beforehand is the bytes' own, but for the header it leaves 64 KB for. Mutation: an array left out of the count.
    private func assertSize(_ run: IndexingResult, _ data: Data, line: UInt = #line) {
        let spare = run.archivedBytes - data.count
        XCTAssertTrue((1 << 15...1 << 16).contains(spare), "\(spare)", line: line)
    }

    /// Mutation: the rows not reached written as not indexed points; a band list read with its neighbour's length.
    func testAStoppedHoughRunComesBack() throws {
        var run = IndexingResult(scanRows: 3, scanColumns: 2, phases: [phase("Ni"), phase("Cu")])
        run.land([solution(0, phase: 0), solution(1, phase: -1)], at: 0)
        run.land([solution(2, phase: 1), solution(3, phase: 0)], at: 1)
        let data = try run.archived()
        let back = try XCTUnwrap(IndexingResult(archive: data, rows: 3, columns: 2))
        XCTAssertEqual(back.solutions, run.solutions)
        XCTAssertNil(back.solutions[4], "row 2 was not reached")
        XCTAssertEqual(back.phases, run.phases)
        XCTAssertEqual(back.method, .hough)
        XCTAssertEqual(back.rowsDone, 2)
        XCTAssertEqual([back.reachedCount, back.indexedCount], [4, 3])
        XCTAssertEqual(back.countsByPhase, [2, 1])
        XCTAssertEqual(back.meanFitDegrees, run.meanFitDegrees)
        XCTAssertEqual(try back.archived(), data)
        assertSize(run, data)
    }

    private func block(rows: Range<Int>, columns: Int, seed: Double) -> DictionaryIndexing.Result {
        let points = rows.count * columns, keep = 2, first = Int(seed * 100)
        let scores: [Double] = (0..<(points * keep)).map { $0 == 2 ? .nan : 0.9 - seed * Double($0) }
        let indices: [Int] = (0..<(points * keep)).map { $0 * 3 + first }
        let rotations: [SIMD4<Double>] = (0..<(points * keep)).map { SIMD4(1, Double($0) * seed, 0, 0) }
        return DictionaryIndexing.Result(navigationShape: [rows.count, columns], keepN: keep, isInData: Array(repeating: true, count: points),
                                         scores: scores, simulationIndices: indices, rotations: rotations)
    }

    /// Against two phases, with a point whose score is not a number: the matches, each phase's indices and the OSM come back, and the
    /// next block lands on what was read as on the run itself. Mutation: the phases' own indices left out, so the OSM is another map's.
    func testADictionaryRunComesBack() throws {
        var run = IndexingResult(scanRows: 3, scanColumns: 3, phases: [phase("Ni"), phase("Al")], metric: .ndp)
        run.land([block(rows: 0..<2, columns: 3, seed: 0.01), block(rows: 0..<2, columns: 3, seed: 0.02)], rows: 0..<2)
        XCTAssertEqual(run.rowsDone, 2)
        let data = try run.archived()
        var back = try XCTUnwrap(IndexingResult(archive: data, rows: 3, columns: 3))
        XCTAssertEqual(back.metric, .ndp)
        XCTAssertEqual(try back.archived(), data)
        XCTAssertEqual(back.dictionary?.simulationIndices, run.dictionary?.simulationIndices)
        XCTAssertEqual(back.dictionary?.navigationShape, [2, 3])
        let last = [block(rows: 2..<3, columns: 3, seed: 0.03), block(rows: 2..<3, columns: 3, seed: 0.01)]
        run.land(last, rows: 2..<3)
        back.land(last, rows: 2..<3)
        XCTAssertEqual(try back.archived(), try run.archived())
        XCTAssertTrue(back.isComplete)
        assertSize(run, try run.archived())
    }

    /// A refinement is read back with the run it refined, whose matches it does not repeat. Mutation: its refined centres lost, so Best
    /// match simulates at the mean one.
    func testARefinementComesBackWithItsRun() throws {
        var base = IndexingResult(scanRows: 2, scanColumns: 2, phases: [phase("Ni")], metric: .ncc)
        base.land(block(rows: 0..<2, columns: 2, seed: 0.01), rows: 0..<2)
        var refined = IndexingResult(refining: base)
        refined.landRefined(IndexingRefinedBlock(rows: 0..<1, solutions: [solution(5, phase: 0), solution(6, phase: 0)], evaluations: [40, 41],
                                                 projectionCenters: [SIMD3(0.5, 0.25, 0.6), SIMD3(0.51, 0.26, 0.61)]))
        XCTAssertEqual(refined.rowsDone, 1)
        let data = try refined.archived()
        XCTAssertNil(IndexingResult(archive: data, rows: 2, columns: 2), "without its run")
        let back = try XCTUnwrap(IndexingResult(archive: data, rows: 2, columns: 2, base: base))
        XCTAssertTrue(back.isRefined)
        XCTAssertEqual(back.solutions, refined.solutions)
        XCTAssertEqual(back.evaluations, refined.evaluations)
        XCTAssertEqual(back.refinedProjectionCenters, refined.refinedProjectionCenters)
        XCTAssertNil(back.refinedProjectionCenter(at: EBSDPosition(row: 1, column: 0)))
        XCTAssertEqual(back.simulationIndex(at: EBSDPosition(row: 1, column: 1)), base.simulationIndex(at: EBSDPosition(row: 1, column: 1)))
        XCTAssertEqual(try back.archived(), data)
        assertSize(refined, data)
    }

    /// A cut, lengthened or changed file is no run, wherever it is cut. Mutation: a length read from the file and trusted.
    func testADamagedArchiveIsNoRun() throws {
        var run = IndexingResult(scanRows: 2, scanColumns: 2, phases: [phase("Ni")], metric: .ncc)
        run.land(block(rows: 0..<2, columns: 2, seed: 0.01), rows: 0..<2)
        let data = try run.archived()
        for length in 0..<data.count { XCTAssertNil(IndexingResult(archive: data.prefix(length), rows: 2, columns: 2), "cut at \(length)") }
        XCTAssertNil(IndexingResult(archive: data + [0], rows: 2, columns: 2))
        var huge = data
        huge.replaceSubrange(8..<16, with: [UInt8](repeating: 0xff, count: 8))
        XCTAssertNil(IndexingResult(archive: huge, rows: 2, columns: 2))
        XCTAssertNil(IndexingResult(archive: data, rows: 2, columns: 3), "a run of another scan")
        XCTAssertNil(IndexingResult(archive: data, rows: 1 << 31, columns: 1 << 31))
    }
}
