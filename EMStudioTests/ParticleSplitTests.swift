//
//  ParticleSplitTests.swift
//  Splitting touching particles, leaving out the edge particles, and the databar in Particles' words (#1315).
//
//  WHAT IS PINNED (D12, D17): the labels of `ParticleCompute.split` are scikit-image 0.26.0's, exactly, on the drawn mask of
//  `Fixtures/particle-split.json` (`tools/parity/particle-split/particle_split.py`), 4- and 8-connected and at two centre distances.
//

import FormatoCore
import Foundation
import XCTest
import ImagoCore
import ShellExport
import TEMCore
import TEMSession
@testable import EMStudio

nonisolated final class ParticleSplitTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable {
            let connectivity: Int
            let minimum_distance: Int
            let components: Int
            let objects: Int
            let labels: [String]
        }
        let rows: Int
        let columns: Int
        let mask: [String]
        let cases: [Case]
    }

    private func reference() throws -> Reference {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/particle-split.json")
        return try JSONDecoder().decode(Reference.self, from: Data(contentsOf: url))
    }

    /// 0 to 9, then a, b, c...: the script's digits.
    private func labels(_ rows: [String]) -> [Int32] {
        rows.flatMap { row in row.map { Int32($0.wholeNumberValue ?? Int($0.asciiValue ?? 0) - 87) } }
    }

    private func analyse(_ pixels: [Float], databarRows: Int = 0, _ edit: (inout ParticleSettings) -> Void = { _ in }) throws -> ParticleReport {
        var settings = ParticleSettings()
        edit(&settings)
        return try ParticleCompute.analyse(pixels: pixels, width: DatabarPicture.width, height: pixels.count / DatabarPicture.width,
                                           settings: settings, databarRows: databarRows)
    }

    /// Red before: there was no split. Mutations (each red): the border excluded from the peaks; the watershed 4-connected for an
    /// 8-connected mask; the peaks looked for in the whole mask instead of in each component.
    func testTheSplitLabelsAreScikitImages() throws {
        let truth = try reference()
        let mask = labels(truth.mask).map { $0 > 0 }
        XCTAssertEqual(mask.count, truth.rows * truth.columns)
        XCTAssertEqual(truth.cases.count, 4)
        for c in truth.cases {
            let connectivity = try XCTUnwrap(Segmentation.Connectivity(rawValue: c.connectivity))
            let components = try Segmentation.label(mask, width: truth.columns, height: truth.rows, connectivity: connectivity)
            XCTAssertEqual(components.count, c.components)
            let split = try ParticleCompute.split(components, mask: mask, minimumCentreDistance: c.minimum_distance, connectivity: connectivity)
            XCTAssertEqual(split.count, c.objects)
            XCTAssertTrue(split.labels == labels(c.labels), "\(c.connectivity)-connected, \(c.minimum_distance) px: the labels differ")
        }
    }

    /// Eight discs in four connected objects are eight with the split, on by default, and four without it.
    func testTouchingDiscsAreCountedOneByOne() throws {
        let split = try analyse(DatabarPicture.scan())
        XCTAssertEqual(split.summary.counted, DatabarPicture.discs.count)
        XCTAssertEqual(split.objects.count, DatabarPicture.discs.count)
        for disc in DatabarPicture.discs {
            XCTAssertTrue(split.objects.contains { hypot($0.centroidCol - Double(disc.x), $0.centroidRow - Double(disc.y)) < 1 }, "\(disc)")
        }
        let whole = try analyse(DatabarPicture.scan()) { $0.splitsTouching = false }
        XCTAssertEqual(whole.summary.counted, DatabarPicture.connectedObjects)
    }

    /// One noisy disc is one object (#1375): the noise leaves pinholes in it, and each moved the maxima the split takes as centres.
    /// Red before: 6 pinholes gave several objects. The disc's area is its own pixels', the pinholes left out.
    func testPinholesInADiscAreNotCentres() throws {
        let side = 100, radius = 30
        var pixels = (0..<side * side).map { i -> Float in
            let y = i / side - 50, x = i % side - 50
            return x * x + y * y <= radius * radius ? 100 : 0
        }
        let area = pixels.count { $0 > 0 }
        let holes = [(38, 40), (60, 42), (45, 62), (52, 50), (66, 60), (34, 55)]
        for (row, column) in holes { pixels[row * side + column] = 0 }
        let report = try ParticleCompute.analyse(pixels: pixels, width: side, height: side, settings: ParticleSettings())
        XCTAssertEqual(report.objects.count, 1)
        XCTAssertEqual(report.objects.first?.moments.area, area - holes.count)
        XCTAssertEqual(report.summary.total, 1)
    }

    /// The gaps of a packed cluster are not pinholes, whatever the minimum area: nineteen touching discs stay nineteen. Mutation: holes
    /// closed up to the minimum area join some of them.
    func testAPackedClusterKeepsItsGapsAtALargeMinimumArea() throws {
        let side = 160, radius = 15.0
        var centres: [(x: Double, y: Double)] = []
        for q in -2...2 { for p in -2...2 where abs(p + q) <= 2 {
            centres.append((80 + 2 * radius * (Double(p) + Double(q) / 2), 80 + 2 * radius * Double(q) * 0.75.squareRoot()))
        } }
        let pixels = (0..<side * side).map { i -> Float in
            let y = Double(i / side), x = Double(i % side)
            return centres.contains { ($0.x - x) * ($0.x - x) + ($0.y - y) * ($0.y - y) <= radius * radius } ? 100 : 0
        }
        var settings = ParticleSettings()
        settings.minimumArea = 50
        XCTAssertEqual(centres.count, 19)
        XCTAssertEqual(try ParticleCompute.analyse(pixels: pixels, width: side, height: side, settings: settings).objects.count, 19)
    }

    /// Small packed particles, counted with the distance lowered for them: gaps of up to 3 px between discs of radius 4 stay open. Mutation:
    /// pinholes closed at every distance leave 10 of the 19 (scikit-image 0.26.0 on the same mask).
    func testSmallPackedParticlesKeepTheirGapsAtASmallDistance() throws {
        let side = 160, radius = 4.0
        var centres: [(x: Double, y: Double)] = []
        for q in -2...2 { for p in -2...2 where abs(p + q) <= 2 {
            centres.append((80 + 2 * radius * (Double(p) + Double(q) / 2), 80 + 2 * radius * Double(q) * 0.75.squareRoot()))
        } }
        let pixels = (0..<side * side).map { i -> Float in
            let y = Double(i / side), x = Double(i % side)
            return centres.contains { ($0.x - x) * ($0.x - x) + ($0.y - y) * ($0.y - y) <= radius * radius } ? 100 : 0
        }
        var settings = ParticleSettings()
        settings.minimumArea = 4
        settings.minimumCentreDistance = 5
        XCTAssertEqual(try ParticleCompute.analyse(pixels: pixels, width: side, height: side, settings: settings).objects.count, 19)
    }

    /// The whole path of a file whose databar no record names: the strip is cut, eight discs are counted and nothing in the strip is.
    /// Left in, its strokes are objects.
    func testNothingInTheDatabarIsCounted() throws {
        let whole = DatabarPicture.image(DatabarPicture.pixels())
        let cut = try XCTUnwrap(ImageDatabar.cut(from: whole, sem: nil))
        let report = try analyse(cut.scan.pixels, databarRows: cut.databar.rows)
        XCTAssertEqual(report.summary.total, DatabarPicture.discs.count)
        XCTAssertEqual(ParticleFormat.databar(report), "Databar left out (30 px)")
        XCTAssertGreaterThan(try analyse(whole.pixels).summary.total, DatabarPicture.discs.count)
        XCTAssertNil(ParticleFormat.databar(try analyse(whole.pixels)))
    }

    /// A mask with no background, one with no object, and an object with one centre: nothing to split.
    func testAMaskWithNothingToSplitIsReturnedAsItIs() throws {
        for mask in [[Bool](repeating: true, count: 20), [Bool](repeating: false, count: 20), (0..<20).map { $0 == 7 || $0 == 8 }] {
            let components = try Segmentation.label(mask, width: 5, height: 4, connectivity: .eight)
            XCTAssertEqual(try ParticleCompute.split(components, mask: mask, minimumCentreDistance: 2, connectivity: .eight).labels, components.labels)
        }
    }

    /// Two pixels equally far from the background are two centres at a distance of 1, as in scikit-image 0.26.0 (`peak_local_max` and
    /// `watershed` on this mask give labels 1 and 2), and one at 2.
    func testTwoEqualPixelsAreTwoCentresOnlyAtADistanceOfOne() throws {
        let mask = (0..<20).map { $0 == 7 || $0 == 8 }
        let components = try Segmentation.label(mask, width: 5, height: 4, connectivity: .eight)
        let parted = try ParticleCompute.split(components, mask: mask, minimumCentreDistance: 1, connectivity: .eight).labels
        XCTAssertEqual(parted, (0..<20).map { $0 == 7 ? 1 : $0 == 8 ? 2 : 0 })
    }

    /// An object cut by the edge is listed and not counted; left out, it is neither, and the labels run from 1 again.
    func testEdgeParticlesAreLeftOutWhenAsked() throws {
        var pixels = DatabarPicture.scan()
        for y in 70..<80 { for x in 0..<10 { pixels[y * DatabarPicture.width + x] = 200 } }
        let listed = try analyse(pixels)
        XCTAssertEqual(listed.summary.edge, 1)
        XCTAssertEqual(listed.objects.count, 9)
        let without = try analyse(pixels) { $0.leavesOutEdge = true }
        XCTAssertEqual(without.summary.edge, 0)
        XCTAssertEqual(without.summary.edgeLeftOut, 1)
        XCTAssertEqual(without.summary.total, 8)
        XCTAssertEqual(without.summary.counted, listed.summary.counted)
        XCTAssertEqual(without.summary.medianLengthPx, listed.summary.medianLengthPx)
        XCTAssertEqual(without.objects.map(\.id), Array(1...8))
        XCTAssertEqual(without.labels.labels[75 * DatabarPicture.width + 5], 0)
        XCTAssertEqual(ParticleFormat.counts(without.summary), "8 objects · 8 counted · 1 edge left out · 0 small")
    }

    /// The CSV's provenance and the methods record name the three choices.
    func testTheCSVAndTheRecordNameTheChoices() throws {
        let scale = ParticleScale(perPixel: 1, unit: "px")
        let report = try analyse(DatabarPicture.scan(), databarRows: 30)
        let csv = ParticleFormat.csv(report, scale: scale, fileName: "discs.tif")
        XCTAssertTrue(csv.contains("# split touching particles: on, smallest distance between centres 10 px"), csv)
        XCTAssertTrue(csv.contains("edge particles left out: no; databar left out: 30 px"), csv)
        let off = try analyse(DatabarPicture.scan()) { $0.splitsTouching = false; $0.leavesOutEdge = true }
        XCTAssertTrue(ParticleFormat.csv(off, scale: scale, fileName: "discs.tif")
            .contains("# split touching particles: off; edge particles left out: yes; databar left out: none"))

        let source = MethodsRecord.Source(fileName: "discs.tif", byteCount: 1, fingerprint: String(repeating: "ab", count: 32), kind: "image",
                                          shape: [160, 200])
        let record = ExportMethods.particleRecord(app: MethodsRecord.Software(name: "x", version: "1"), source: source, settings: report.settings,
                                                  thresholdValue: report.thresholdValue, summary: report.summary, databarRows: report.databarRows)
        let objects = try XCTUnwrap(record.steps.first { $0.name == "Objects" }).settings
        XCTAssertEqual(objects.first { $0.name == "split touching particles" }?.value, .flag(true))
        XCTAssertEqual(objects.first { $0.name == "smallest distance between centres" }?.value, .number(10))
        XCTAssertEqual(objects.first { $0.name == "edge particles left out" }?.value, .flag(false))
        XCTAssertEqual(objects.first { $0.name == "databar left out" }?.value, .number(30))
    }
}
