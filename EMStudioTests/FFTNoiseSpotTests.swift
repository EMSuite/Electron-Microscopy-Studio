//
//  FFTNoiseSpotTests.swift
//  Find Spots as the room starts (plan 3.4): the spots of a transform that the image's noise does not explain, under every window, and
//  none where there is only noise. The method's counts on public images are in ImagoKit's docs/parity.md.
//

import Foundation
import ImagoCore
import TEMCore
import TEMSession
import XCTest

nonisolated final class FFTNoiseSpotTests: XCTestCase {
    private static let side = 128

    private static func region(_ pixels: [Float]) throws -> Micrograph { try Micrograph(width: side, height: side, pixels: pixels, x: nil, y: nil) }

    /// Two waves of `height` times the noise, 9 and 7 px long, over a level of 100.
    private static func lattice(_ height: Double, seed: UInt64) -> [Float] {
        var pixels = PlantedNoise.image(side, seed: seed, height: 0) { _, _ in false }
        for y in 0..<side { for x in 0..<side {
            pixels[y * side + x] += Float(height * (cos(2 * .pi * 14 * Double(x) / Double(side)) + cos(2 * .pi * 18 * Double(y) / Double(side))))
        } }
        return pixels
    }

    /// 25 images of noise under each of the windows: about one spot is expected in all of them. Red before: six in nearly every one.
    /// Red under: the windows' taper left out (the neighbouring bins they make alike count as spots).
    func testNoiseAloneHasNoSpots() throws {
        var found = 0
        for window in FFTPreprocess.Window.allCases {
            for seed in UInt64(1)...25 {
                found += try FFTSpotFinder.aboveNoise(Self.region(PlantedNoise.image(Self.side, seed: seed, height: 0) { _, _ in false }),
                                                      window: window, settings: .init()).count
            }
        }
        XCTAssertLessThanOrEqual(found, 4)
    }

    /// A lattice a third as high as the noise: its two spots and nothing else, each with its chance. Red before: four of the six
    /// spots were noise.
    func testAWeakLatticeIsFoundAndNothingElse() throws {
        let c = Self.side / 2
        for window in FFTPreprocess.Window.allCases {
            let found = try FFTSpotFinder.aboveNoise(Self.region(Self.lattice(0.35, seed: 77)), window: window, settings: .init())
            XCTAssertEqual(found.count, 2, "\(window): \(found)")
            for spot in found {
                let row = abs(spot.row - c), column = abs(spot.column - c)
                XCTAssertTrue((row <= 1 && abs(column - 14) <= 1) || (column <= 1 && abs(row - 18) <= 1), "\(window): \(spot)")
                XCTAssertLessThan(try XCTUnwrap(spot.falseAlarms), 0.01)
                XCTAssertNil(spot.contrast)
            }
        }
    }

    /// Pixels that are no number are left out, an image without a finite one has no spot, and the count asked for is kept.
    func testDeadPixelsAndTheCount() throws {
        var pixels = Self.lattice(1, seed: 3)
        for i in 0..<20 { pixels[i * 611] = .nan }
        var settings = FFTSpotFinder.Settings()
        XCTAssertEqual(try FFTSpotFinder.aboveNoise(Self.region(pixels), window: .hann, settings: settings).count, 2)
        settings.count = 1
        XCTAssertEqual(try FFTSpotFinder.aboveNoise(Self.region(pixels), window: .hann, settings: settings).count, 1)
        XCTAssertEqual(try FFTSpotFinder.aboveNoise(Self.region([Float](repeating: .nan, count: Self.side * Self.side)), window: .none, settings: settings), [])
    }

    /// Work kept before this reopens with the finder it was made with, and a new one keeps each spot's chance. Red under: an old record read
    /// as the new default.
    func testAnOldRecordKeepsItsFinder() throws {
        let old = Data(#"{"minDistance":12,"count":4,"centreExclusion":6,"thresholdFraction":0.6}"#.utf8)
        let settings = try JSONDecoder().decode(FFTSavedWork.Finder.self, from: old).settings
        XCTAssertEqual(settings.method, .strongest)
        XCTAssertEqual(settings.thresholdFraction, 0.6)
        XCTAssertEqual(settings.minDistance, 12)
        let new = try JSONDecoder().decode(FFTSavedWork.Finder.self, from: JSONEncoder().encode(FFTSavedWork.Finder()))
        XCTAssertEqual(new.settings, FFTSpotFinder.Settings())
        XCTAssertEqual(new.settings.method, .noise)
    }
}
