//
//  ParticleNoiseTests.swift
//  Particles as the view starts (plan 3.1, #1375): objects told from the image's own noise, bright or dark read from the image, a long
//  particle in one piece. On planted images; the method's counts on public images are in ImagoKit's docs/parity.md.
//

import Foundation
import ImagoCore
import TEMCore
import TEMSession
import XCTest

nonisolated final class ParticleNoiseTests: XCTestCase {
    private static let side = 256
    private static let discs: [(x: Int, y: Int, radius: Int)] = [(50, 50, 10), (130, 60, 14), (205, 55, 9), (60, 150, 12), (140, 150, 16), (210, 190, 11)]

    private static func isInDisc(_ x: Int, _ y: Int) -> Bool {
        discs.contains { ($0.x - x) * ($0.x - x) + ($0.y - y) * ($0.y - y) <= $0.radius * $0.radius }
    }

    private func analyse(_ pixels: [Float], _ edit: (inout ParticleSettings) -> Void = { _ in }) throws -> ParticleReport {
        var settings = ParticleSettings()
        edit(&settings)
        return try ParticleCompute.analyse(pixels: pixels, width: Self.side, height: pixels.count / Self.side, settings: settings)
    }

    /// Red before: half the range of noise alone, or Otsu's level of it, gave hundreds of objects.
    func testNoiseAloneHasNoObjects() throws {
        for seed in UInt64(1)...8 {
            let report = try analyse(PlantedNoise.image(Self.side, seed: seed, height: 0) { _, _ in false })
            XCTAssertEqual(report.summary.total, 0, "seed \(seed)")
            XCTAssertNil(report.thresholdValue)
            XCTAssertEqual(ParticleFormat.sizes(report.summary, scale: ParticleScale(perPixel: 1, unit: "px")), ParticleFormat.nothingAboveNoise)
        }
        XCTAssertGreaterThan(try analyse(PlantedNoise.image(Self.side, seed: 1, height: 0) { _, _ in false }) { $0 = .byLevel; $0.method = .otsu }.summary.total, 100)
    }

    /// Bright and dark discs four times as high as the noise are all found, on the side they lie on, at their planted sizes, and nothing else.
    /// Red before: the side had to be set, and the noise was counted with them.
    func testTheSideIsReadFromTheImage() throws {
        for (height, side) in [(Float(4), ParticleSettings.Polarity.bright), (-4, .dark)] {
            let report = try analyse(PlantedNoise.image(Self.side, seed: 11, height: height, where: Self.isInDisc))
            XCTAssertEqual(report.side, side)
            XCTAssertEqual(report.objects.count, Self.discs.count, "\(side)")
            for disc in Self.discs {
                let object = try XCTUnwrap(report.objects.first { hypot($0.centroidCol - Double(disc.x), $0.centroidRow - Double(disc.y)) < 1.5 }, "\(disc)")
                let area = Double.pi * Double(disc.radius * disc.radius)
                XCTAssertEqual(Double(object.moments.area), area, accuracy: 0.15 * area, "\(disc)")
            }
            XCTAssertEqual(ParticleFormat.side(report), "\(side.rawValue) (from the image)")
            XCTAssertTrue(try XCTUnwrap(ParticleFormat.chosen(report)).hasPrefix(side == .dark ? "Dark objects" : "Bright objects"))
            let other = try analyse(PlantedNoise.image(Self.side, seed: 11, height: height, where: Self.isInDisc)) { $0.polarity = side == .dark ? .bright : .dark }
            XCTAssertNotEqual(other.side, side, "a side asked for is kept")
        }
    }

    /// A level's side, left to the image: the discs cover less of it than what they lie on.
    func testALevelFindsItsSideToo() throws {
        for (height, side) in [(Float(40), ParticleSettings.Polarity.bright), (-40, .dark)] {
            for method in [ParticleSettings.Method.manual, .otsu] {
                let report = try analyse(PlantedNoise.image(Self.side, seed: 3, height: height, where: Self.isInDisc)) { $0.method = method }
                XCTAssertEqual(report.side, side, method.title)
                XCTAssertEqual(report.objects.count, Self.discs.count, method.title)
                XCTAssertNotNil(report.thresholdValue)
            }
        }
    }

    /// Long particles stay whole (#1375). Red before: the split by distance cut the 40 × 50 rectangle in 2, the 40 × 80 one in 5 and the needle
    /// in more, which the split by distance still does.
    func testALongParticleIsOneObject() throws {
        let shapes: [(String, (Int, Int) -> Bool)] = [
            ("40 × 50", { x, y in (100..<140).contains(x) && (100..<150).contains(y) }),
            ("40 × 80", { x, y in (100..<140).contains(x) && (90..<170).contains(y) }),
            ("a needle at 30°", { x, y in
                let dx = Double(x - 128), dy = Double(y - 128)
                return abs(dx * 0.866 + dy * 0.5) <= 80 && abs(dy * 0.866 - dx * 0.5) <= 4
            }),
        ]
        for (name, inside) in shapes {
            let pixels = PlantedNoise.image(Self.side, seed: 5, height: 8, where: inside)
            let report = try analyse(pixels)
            XCTAssertEqual(report.objects.count, 1, name)
            XCTAssertGreaterThan(try analyse(pixels) { $0.split = .centres }.objects.count, 1, "\(name), by distance")
        }
    }

    /// Two discs that touch are two, joined with the split off; a 4-connected part never holds two objects that meet at a corner.
    func testTouchingDiscsAreParted() throws {
        let pixels = PlantedNoise.image(Self.side, seed: 9, height: 8) { x, y in
            (x - 100) * (x - 100) + (y - 128) * (y - 128) <= 400 || (x - 138) * (x - 138) + (y - 128) * (y - 128) <= 400
        }
        XCTAssertEqual(try analyse(pixels).objects.count, 2)
        XCTAssertEqual(try analyse(pixels) { $0.splitsTouching = false }.objects.count, 1)

        let corner = (0..<100).map { i in (i / 10 < 5) == (i % 10 < 5) }
        let four = try Segmentation.label(corner, width: 10, height: 10, connectivity: .four)
        XCTAssertEqual(four.count, 2)
        XCTAssertEqual(try ParticleCompute.splitAtNecks(four, mask: corner).count, 2)
    }

    /// A slope of ten times the noise across the image: levelled on request, the discs are found on it.
    func testAnUnevenBackgroundIsLevelledOnRequest() throws {
        var pixels = PlantedNoise.image(Self.side, seed: 21, height: 6, where: Self.isInDisc)
        for i in pixels.indices { pixels[i] += 10 * Float(i % Self.side) / Float(Self.side) }
        let report = try analyse(pixels) { $0.unevenBackground = true }
        XCTAssertEqual(report.objects.count, Self.discs.count)
        XCTAssertNotNil(report.limit?.backgroundScale)
        XCTAssertNil(try analyse(pixels).limit?.backgroundScale)
    }

    /// What is under half as high as the rest is counted and left out, or kept on request.
    func testWeakerParticlesAreCountedOrKept() throws {
        var pixels = PlantedNoise.image(Self.side, seed: 31, height: 20, where: Self.isInDisc)
        for y in 215..<240 { for x in 90..<115 { pixels[y * Self.side + x] += 5 } }
        let report = try analyse(pixels)
        XCTAssertEqual(report.objects.count, Self.discs.count)
        XCTAssertEqual(report.summary.weakerLeftOut, 1)
        XCTAssertTrue(ParticleFormat.counts(report.summary).hasSuffix("1 weaker left out"))
        let all = try analyse(pixels) { $0.leavesOutWeaker = false }
        XCTAssertEqual(all.objects.count, Self.discs.count + 1)
        XCTAssertEqual(all.summary.weakerLeftOut, 0)
    }

    /// Dead pixels are no dark object, and with a region only its pixels are searched. Red under: a pixel that is no number read as the lowest.
    func testDeadPixelsAndTheRegion() throws {
        var pixels = PlantedNoise.image(Self.side, seed: 41, height: 6, where: Self.isInDisc)
        for y in 100..<106 { for x in 20..<26 { pixels[y * Self.side + x] = .nan } }
        let report = try analyse(pixels)
        XCTAssertEqual(report.side, .bright)
        XCTAssertEqual(report.objects.count, Self.discs.count)
        XCTAssertEqual(try analyse(pixels) { $0.polarity = .dark }.objects.count, 0)
        let region = try analyse(pixels) { $0.region = PixelCrop(row: 0, col: 0, height: 100, width: 100) }
        XCTAssertEqual(region.objects.count, 1)
        XCTAssertEqual(try XCTUnwrap(region.objects.first).centroidCol, 50, accuracy: 1)
        XCTAssertThrowsError(try analyse([Float](repeating: .nan, count: Self.side * 4)))
    }

    /// An image without noise says what to do instead of guessing.
    func testAnImageWithoutNoiseAsksForALevel() throws {
        let pixels = (0..<Self.side * Self.side).map { Self.isInDisc($0 % Self.side, $0 / Self.side) ? Float(100) : 0 }
        let report = try analyse(pixels)
        XCTAssertEqual(report.objects.count, 0)
        XCTAssertEqual(ParticleFormat.sizes(report.summary, scale: ParticleScale(perPixel: 1, unit: "px")), ParticleFormat.nothingAboveNoise)
    }

    /// The file a script reads says how the objects were found.
    func testTheCSVSaysHowTheObjectsWereFound() throws {
        let report = try analyse(PlantedNoise.image(Self.side, seed: 11, height: -4, where: Self.isInDisc))
        let csv = ParticleFormat.csv(report, scale: ParticleScale(perPixel: 1, unit: "px"), fileName: "p.tif")
        let limit = try XCTUnwrap(report.limit)
        XCTAssertTrue(csv.contains("# threshold: dark (from the image) objects, above the noise at 1 false object expected in 100 images of noise"), csv)
        XCTAssertTrue(csv.contains("smoothing sigma \(ParticleFormat.csvNumber(limit.smoothing)) px"), csv)
        XCTAssertTrue(csv.contains("# split touching particles: on, at necks"), csv)
    }

    /// Work kept before this reopens as it was counted: by its level and side, parted by distance. Red under: the new settings read as the
    /// new defaults from an old record.
    func testAnOldRecordKeepsItsMethod() throws {
        let old = Data(#"{"polarity":"dark","method":"otsu","thresholdFraction":0.4,"sigma":1.5,"connectivity":4,"minimumArea":7,"splitsTouching":true,"minimumCentreDistance":12,"leavesOutEdge":true,"showsObjects":true}"#.utf8)
        var expected = ParticleSettings.byLevel
        expected.polarity = .dark
        expected.method = .otsu
        expected.thresholdFraction = 0.4
        expected.sigma = 1.5
        expected.connectivity = .four
        expected.minimumArea = 7
        expected.minimumCentreDistance = 12
        expected.leavesOutEdge = true
        XCTAssertEqual(try JSONDecoder().decode(ImageWork.Particles.self, from: old).settings, expected)
        var new = ParticleSettings()
        new.unevenBackground = true
        new.leavesOutWeaker = false
        let kept = try JSONDecoder().decode(ImageWork.Particles.self, from: JSONEncoder().encode(ImageWork.Particles(new)))
        XCTAssertEqual(kept.settings, new)
    }
}
