//
//  IndexingResultArchive.swift
//  Role: a run's numbers as bytes, to keep them with the scan's file (#1378): every value of an `IndexingResult` bit for bit, so a run
//        read back draws, exports and refines as the run it was. A run is minutes of work and a million points hold some hundred
//        megabytes, so it is a flat file and not JSON.
//
//  THE BYTES, all little-endian: `magic`, the length of the header (UInt64), the header (`Header`, JSON), then the arrays in the order
//  `IndexingResult.write` writes them, each as its count (UInt64) and its elements. Only the rows landed are kept. A refinement holds its
//  own points and not the Dictionary run's matches, which it is read back with (`base`).
//
//  Anything that does not fit (another version, a cut file, counts that disagree) reads as nil: the file then opens without that run.
//

import Foundation

/// Writes arrays one after the other.
nonisolated struct ArchiveWriter {
    private(set) var data = Data()

    mutating func write<T: BitwiseCopyable>(_ values: [T]) {
        write(count: values.count)
        values.withUnsafeBytes { data.append(contentsOf: $0) }
    }

    mutating func write(count: Int) {
        withUnsafeBytes(of: UInt64(count).littleEndian) { data.append(contentsOf: $0) }
    }

    mutating func write(raw bytes: Data) { data.append(bytes) }
}

/// Reads them back; nil past the end.
nonisolated struct ArchiveReader {
    private let data: Data
    private var offset = 0

    init(_ data: Data) { self.data = data }

    var isAtEnd: Bool { offset == data.count }

    mutating func count() -> Int? {
        guard let value = take(8)?.withUnsafeBytes({ $0.loadUnaligned(as: UInt64.self) }) else { return nil }
        return Int(exactly: UInt64(littleEndian: value))
    }

    mutating func raw(_ count: Int) -> Data? { take(count) }

    mutating func array<T: BitwiseCopyable>(of type: T.Type, count expected: Int) -> [T]? {
        guard let count = count(), count == expected else { return nil }
        let (bytes, overflow) = count.multipliedReportingOverflow(by: MemoryLayout<T>.stride)
        guard !overflow, let slice = take(bytes) else { return nil }
        return [T](unsafeUninitializedCapacity: count) { buffer, filled in
            slice.withUnsafeBytes { UnsafeMutableRawBufferPointer(buffer).copyMemory(from: $0) }
            filled = count
        }
    }

    private mutating func take(_ count: Int) -> Data? {
        guard count >= 0, count <= data.count - offset else { return nil }
        defer { offset += count }
        let start = data.startIndex + offset
        return data[start..<(start + count)]
    }
}

nonisolated extension IndexingResult {
    private static let magic = Data("EMSINDX1".utf8)

    /// What the arrays are of.
    struct Header: Codable {
        var scanRows, scanColumns, rowsDone: Int
        var phases: [IndexingPhase]
        var metric: DictionaryIndexing.Metric?
        var isRefined: Bool
        /// A Dictionary run's matches: how many a point, and the shape they are of.
        var keepN: Int?
        var navigationShape: [Int]?
        var hasProjectionCenters: Bool
    }

    /// This run's numbers, to read back with `init(archive:base:)`.
    package func archived() throws -> Data {
        var out = ArchiveWriter()
        let matches = isRefined ? nil : dictionary
        let header = Header(scanRows: scanRows, scanColumns: scanColumns, rowsDone: rowsDone, phases: phases, metric: metric,
                            isRefined: isRefined, keepN: matches?.keepN, navigationShape: matches?.navigationShape,
                            hasProjectionCenters: !projectionCenters.isEmpty)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let head = try encoder.encode(header)
        out.write(raw: Self.magic)
        out.write(count: head.count)
        out.write(raw: head)

        let points = rowsDone * scanColumns
        let landed = solutions[0..<points].map { $0 ?? HoughIndexer.Solution() }
        out.write(landed.map(\.quaternion))
        out.write(landed.map(\.fit))
        out.write(landed.map(\.confidence))
        out.write(landed.map(\.patternQuality))
        out.write(landed.map(\.imageQuality))
        out.write(landed.map { Int32(clamping: $0.phase) })
        out.write(landed.map { Int32(clamping: $0.matchedBands) })
        out.write(landed.map { SIMD4<Int32>(clamping: $0.matchAttempts) })
        out.write(landed.map { Int32(clamping: $0.totalVotes) })
        // The bands of every point, one point after the other.
        out.write(landed.map { Int32(clamping: $0.bandMatch.count) })
        out.write(landed.flatMap { $0.bandMatch.map { Int32(clamping: $0) } })
        out.write(landed.map { Int32(clamping: $0.bandFit.count) })
        out.write(landed.flatMap(\.bandFit))
        out.write(landed.map { Int32(clamping: $0.bandMatched.count) })
        out.write(landed.flatMap { $0.bandMatched.map { $0 ? UInt8(1) : 0 } })

        if let matches {
            out.write(matches.isInData.map { $0 ? UInt8(1) : 0 })
            out.write(matches.scores)
            out.write(matches.simulationIndices.map { Int32(clamping: $0) })
            out.write(matches.rotations)
            out.write(count: phaseSimulationIndices.count)
            for indices in phaseSimulationIndices { out.write(indices.map { Int32(clamping: $0) }) }
            out.write(Array(similarity[0..<points]))
        }
        if isRefined {
            out.write(evaluations[0..<points].map { Int32(clamping: $0) })
            if !projectionCenters.isEmpty { out.write(projectionCenters[0..<points].map { SIMD4($0, 0) }) }
        }
        return out.data
    }

    /// How many bytes `archived()` takes, without making them: the arrays, and room for the header.
    package var archivedBytes: Int {
        func size<T>(_ type: T.Type, _ count: Int) -> Int { count * MemoryLayout<T>.stride }
        let points = rowsDone * scanColumns
        var bytes = 1 << 16
        bytes += size(SIMD4<Double>.self, points) + 4 * size(Double.self, points) + size(SIMD4<Int32>.self, points) + 6 * size(Int32.self, points)
        for case let solution? in solutions[0..<points] {
            bytes += size(Int32.self, solution.bandMatch.count) + size(Double.self, solution.bandFit.count) + solution.bandMatched.count
        }
        if !isRefined, let matches = dictionary {
            let kept = points * matches.keepN
            bytes += points + size(Double.self, kept) + size(SIMD4<Double>.self, kept) + size(Float.self, points)
            bytes += (1 + phaseSimulationIndices.count) * size(Int32.self, kept)
        }
        if isRefined { bytes += size(Int32.self, points) + (projectionCenters.isEmpty ? 0 : size(SIMD4<Double>.self, points)) }
        return bytes
    }

    /// The run `archive` holds of a scan of `rows` by `columns`; nil when it does not hold a whole one of it. A refinement needs `base`,
    /// the Dictionary run it refined.
    package init?(archive: Data, rows: Int, columns: Int, base: IndexingResult? = nil) {
        var input = ArchiveReader(archive)
        guard input.raw(Self.magic.count) == Self.magic, let size = input.count(), let head = input.raw(size),
              let header = try? JSONDecoder().decode(Header.self, from: head),
              header.scanRows == rows, header.scanColumns == columns, (0...rows).contains(header.rowsDone),
              header.navigationShape.map({ $0 == [header.rowsDone, columns] }) ?? true else { return nil }
        let points = header.rowsDone * columns
        guard points <= archive.count else { return nil }

        guard let quaternions = input.array(of: SIMD4<Double>.self, count: points), let fits = input.array(of: Double.self, count: points),
              let confidences = input.array(of: Double.self, count: points), let patternQualities = input.array(of: Double.self, count: points),
              let imageQualities = input.array(of: Double.self, count: points), let phaseIndices = input.array(of: Int32.self, count: points),
              let matchedBands = input.array(of: Int32.self, count: points), let attempts = input.array(of: SIMD4<Int32>.self, count: points),
              let votes = input.array(of: Int32.self, count: points),
              let bandMatch = Self.lists(of: Int32.self, points: points, from: &input),
              let bandFit = Self.lists(of: Double.self, points: points, from: &input),
              let bandMatched = Self.lists(of: UInt8.self, points: points, from: &input),
              phaseIndices.allSatisfy({ $0 < header.phases.count }) else { return nil }
        var landed: [HoughIndexer.Solution] = []
        landed.reserveCapacity(points)
        for i in 0..<points {
            var s = HoughIndexer.Solution()
            s.quaternion = quaternions[i]; s.fit = fits[i]; s.confidence = confidences[i]
            s.patternQuality = patternQualities[i]; s.imageQuality = imageQualities[i]
            s.phase = Int(phaseIndices[i]); s.matchedBands = Int(matchedBands[i]); s.totalVotes = Int(votes[i])
            s.matchAttempts = SIMD4<Int>(clamping: attempts[i])
            s.bandMatch = bandMatch[i].map(Int.init); s.bandFit = Array(bandFit[i]); s.bandMatched = bandMatched[i].map { $0 != 0 }
            landed.append(s)
        }

        var matches: DictionaryIndexing.Result?
        var phaseIndicesOfRun: [[Int]] = [], similarity: [Float] = []
        if header.metric != nil, !header.isRefined, let keep = header.keepN, let shape = header.navigationShape {
            let (kept, tooMany) = points.multipliedReportingOverflow(by: keep)
            guard keep >= 1, !tooMany, let inData = input.array(of: UInt8.self, count: points),
                  let scores = input.array(of: Double.self, count: kept), let indices = input.array(of: Int32.self, count: kept),
                  let rotations = input.array(of: SIMD4<Double>.self, count: kept),
                  let lists = input.count(), lists == 0 || lists == header.phases.count else { return nil }
            for _ in 0..<lists {
                guard let one = input.array(of: Int32.self, count: kept) else { return nil }
                phaseIndicesOfRun.append(one.map(Int.init))
            }
            guard let osm = input.array(of: Float.self, count: points) else { return nil }
            similarity = osm
            matches = DictionaryIndexing.Result(navigationShape: shape, keepN: keep, isInData: inData.map { $0 != 0 }, scores: scores,
                                                simulationIndices: indices.map(Int.init), rotations: rotations)
        }
        var evaluations: [Int] = [], centers: [SIMD3<Double>] = []
        if header.isRefined {
            guard let base, base.scanRows == header.scanRows, base.scanColumns == header.scanColumns, base.rowsDone >= header.rowsDone,
                  let counts = input.array(of: Int32.self, count: points) else { return nil }
            evaluations = counts.map(Int.init)
            if header.hasProjectionCenters {
                guard let found = input.array(of: SIMD4<Double>.self, count: points) else { return nil }
                centers = found.map { SIMD3($0.x, $0.y, $0.z) }
            }
        }
        guard input.isAtEnd else { return nil }
        self.init(scanRows: header.scanRows, scanColumns: header.scanColumns, phases: header.phases, metric: header.metric,
                  refining: header.isRefined ? base : nil, landed: landed, rowsDone: header.rowsDone, matches: matches,
                  phaseSimulationIndices: phaseIndicesOfRun, similarity: similarity, evaluations: evaluations, projectionCenters: centers)
    }

    /// One list per point: their lengths, then their elements.
    private static func lists<T: BitwiseCopyable>(of type: T.Type, points: Int, from input: inout ArchiveReader) -> [ArraySlice<T>]? {
        guard let lengths = input.array(of: Int32.self, count: points), lengths.allSatisfy({ $0 >= 0 }),
              let all = input.array(of: T.self, count: lengths.reduce(0) { $0 + Int($1) }) else { return nil }
        var start = 0
        return lengths.map { length in
            defer { start += Int(length) }
            return all[start..<(start + Int(length))]
        }
    }
}
