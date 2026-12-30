//
//  PadPatternTests.swift
//  Diffraction patterns on iPad: the ring a finger drags gives the fit the annulus it shows, a pattern of known numbers is calibrated from
//  there to those numbers, and what the iPad app wrote is what the Mac app measures itself on the same file. The last is opt-in:
//  $EMS_PAD_PATTERNS is a folder with one folder for each pattern played (tools/runner): the pattern, the work the iPad kept of it
//  (image.json) and the CSV it exported.
//

import CoreGraphics
import Foundation
import ImagoCore
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class PadPatternTests: XCTestCase {
    /// Red under: the point moved with the centre, an angle measured the other way round, or a fit reading other radii than the ones shown.
    func testARingGoesThroughThePointHeld() {
        var ring = RingInHand(in: CGSize(width: 512, height: 400))
        XCTAssertEqual(ring.radius, 80)
        let centre = CGPoint(x: 257.8, y: 255.2), held = CGPoint(x: 281.8, y: 223.2)
        ring = ring.through(held, about: centre)
        XCTAssertEqual(ring.radius, 40, accuracy: 1e-9)
        XCTAssertEqual(ring.point(about: centre).x, held.x, accuracy: 1e-9)
        XCTAssertEqual(ring.point(about: centre).y, held.y, accuracy: 1e-9)
        XCTAssertEqual([ring.annulus.inner, ring.annulus.outer], [36.7, 43.3], "a twelfth of the radius to each side")
        // The centre's end moved: the point stays where it is on the picture.
        let dragged = ring.following([CGPoint(x: 261.8, y: 253.2), held], from: [centre, held])
        XCTAssertEqual(dragged.centre, CGPoint(x: 261.8, y: 253.2))
        XCTAssertEqual(dragged.ring.radius, 1300.0.squareRoot(), accuracy: 1e-9)
        // An arrow key moves the whole line: the beam's centre is not meant, the ring's point goes.
        let nudged = ring.following([CGPoint(x: 258.8, y: 255.2), CGPoint(x: 282.8, y: 223.2)], from: [centre, held])
        XCTAssertEqual(nudged.centre, centre)
        XCTAssertEqual(nudged.ring.radius, 1649.0.squareRoot(), accuracy: 1e-9)
        ring.reach = 6
        XCTAssertEqual([ring.annulus.inner, ring.annulus.outer], [34, 46])
        XCTAssertEqual(ring.through(centre, about: centre).radius, 2, "no ring inside the beam")
        XCTAssertEqual(ring.through(centre, about: centre).annulus.inner, 1)
    }

    /// Red under: a ring made large by the slider keeps its point outside the picture, where no finger reaches it.
    func testALargeRingIsHeldInsideThePicture() {
        let size = CGSize(width: 512, height: 512), centre = CGPoint(x: 256, y: 300)
        var ring = RingInHand(in: size)
        XCTAssertEqual(ring.reachable(about: centre, in: size), ring, "within reach already")
        ring.radius = 350
        XCTAssertFalse(CGRect(origin: .zero, size: size).contains(ring.point(about: centre)))
        let held = ring.reachable(about: centre, in: size)
        XCTAssertTrue(CGRect(origin: .zero, size: size).contains(held.point(about: centre)))
        XCTAssertEqual(held.radius, 350)
        ring.radius = 900
        XCTAssertEqual(ring.reachable(about: centre, in: size), ring, "no part of it is in the picture")
    }

    /// The app's computed gold pattern (0.0125 Å⁻¹ per pixel, a 4.0782 Å, the centre at 256, 256) by the iPad's steps: the ring is dragged
    /// about a pixel beside {111}, calibrates the scale, and is then dragged beside {200}.
    @MainActor func testARingDraggedNearGoldCalibratesThePattern() async throws {
        let image = DemoDocuments.diffractionPattern(), analysis = DiffractionAnalysis()
        analysis.bind(image)
        await analysis.findCentreOnOpen(image)?.value
        let found = try XCTUnwrap(analysis.centre)
        XCTAssertEqual(found.row, 256, accuracy: 0.1)
        XCTAssertEqual(found.column, 256, accuracy: 0.1)
        let centre = PictureCorner.canvasPoint(ImagePoint(x: found.column, y: found.row))
        let opened = RingInHand(in: CGSize(width: image.width, height: image.height))
        func annulus(at radius: Double) -> (inner: Double, outer: Double) {
            opened.through(CGPoint(x: centre.x + radius * 0.6, y: centre.y + radius * 0.8), about: centre).annulus
        }
        let gold = try XCTUnwrap(analysis.standardFamilies().first { $0.name == "{111}" }).family
        let first = annulus(at: 33), second = annulus(at: 39.8)
        await analysis.fitRing(image: image, inner: first.inner, outer: first.outer, calibrateOn: gold)?.value
        XCTAssertNil(analysis.failure)
        await analysis.fitRing(image: image, inner: second.inner, outer: second.outer)?.value
        XCTAssertNil(analysis.failure)
        XCTAssertEqual(try XCTUnwrap(analysis.calibration(for: image)).deltaQ, 0.0125, accuracy: 0.0125 * 0.002)
        let rows = analysis.readout(image: image)
        XCTAssertEqual(rows.map(\.family), ["{111}", "{200}"])
        XCTAssertEqual(try XCTUnwrap(rows.last?.d), 4.0782 / 2, accuracy: 2.0391 * 0.002)
    }

    /// Moves the centre the way the iPad did: one taken from a fitted ring is taken from the Mac's own fit of that ring, any other is typed.
    @MainActor private func moveCentre(of analysis: DiffractionAnalysis, to centre: DiffractionCentre) throws {
        guard centre != analysis.centre else { return }
        guard centre.source == .ring else { return analysis.setCentre(row: centre.row, column: centre.column) }
        let ring = try XCTUnwrap(analysis.rings.last { ring in
            guard let fit = ring.fit?.fit else { return false }
            return abs(fit.centerQX - centre.row) < 1e-6 && abs(fit.centerQY - centre.column) < 1e-6
        }, "no ring the Mac fitted has the centre the iPad took from one")
        analysis.useCentre(ofRing: ring.id)
    }

    /// Opt-in (see above). Nothing the iPad measured is taken over: the Mac finds the beam, fits every ring between the same radii and every
    /// spot from the same touch, and writes the same table, every number to the last digit.
    @MainActor func testEveryPatternTheIPadWroteIsTheMacsOwn() async throws {
        guard let root = ProcessInfo.processInfo.environment["EMS_PAD_PATTERNS"] else { throw XCTSkip("$EMS_PAD_PATTERNS names no folder") }
        struct Kept: Decodable { let work: ImageWork }
        let folders = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: root), includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        XCTAssertFalse(folders.isEmpty)
        for folder in folders {
            let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            let table = try XCTUnwrap(files.first { $0.pathExtension == "csv" }, folder.lastPathComponent)
            let pattern = try XCTUnwrap(files.first { !["csv", "json"].contains($0.pathExtension) }, folder.lastPathComponent)
            let pad = try String(contentsOf: table, encoding: .utf8).components(separatedBy: "\n")
            let work = try XCTUnwrap(try JSONDecoder().decode(Kept.self, from: Data(contentsOf: folder.appending(path: "image.json"))).work.diffraction)
            let centre = try XCTUnwrap(work.centre)

            let image = try AppState.decode(pattern).0, analysis = DiffractionAnalysis()
            analysis.bind(image)
            await analysis.findCentreOnOpen(image)?.value
            if centre.source == .beam {
                XCTAssertEqual(analysis.centre, centre.centre, "the beam, \(pattern.lastPathComponent)")
            }
            analysis.setStandard(try XCTUnwrap(StandardCrystals.named(work.standard)))
            if let crystal = work.crystal?.crystal { analysis.setCrystal(crystal) }
            analysis.setTolerance(percent: work.tolerancePercent)
            analysis.typedDeltaQ = work.typedDeltaQ
            analysis.typedBeamKV = work.typedBeamKV
            analysis.pitchMM = work.pitchMM
            for ring in work.rings {
                if let about = ring.centre?.centre { try moveCentre(of: analysis, to: about) }
                let family = ring.family.flatMap { name in analysis.standardFamilies().first { $0.name == name }?.family }
                XCTAssertEqual(family == nil, ring.family == nil)
                await analysis.fitRing(image: image, inner: ring.inner, outer: ring.outer, calibrateOn: family)?.value
                XCTAssertNil(analysis.failure, pattern.lastPathComponent)
            }
            for spot in work.spots { analysis.addSpot(image: image, row: spot.clickRow, column: spot.clickColumn) }
            try moveCentre(of: analysis, to: centre.centre)

            let mac = analysis.exportText(image: image).components(separatedBy: "\n")
            // The methods record names the app's build and the time; the numbers are in the other lines.
            XCTAssertEqual(pad.filter { !$0.hasPrefix("# methods") }, mac.filter { !$0.hasPrefix("# methods") }, pattern.lastPathComponent)
            XCTAssertEqual(mac.count { $0.hasPrefix("ring,") || $0.hasPrefix("spot,") }, work.rings.count + work.spots.count)
        }
    }
}
