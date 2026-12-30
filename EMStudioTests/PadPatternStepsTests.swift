//
//  PadPatternStepsTests.swift
//  Tilt Plan, Powder and Thickness on iPad: what each asks for, what it says of its answer, that work done in them is kept, and, opt-in, that
//  the files the iPad exported are the ones the Mac app makes of the same pattern. $EMS_PAD_STEPS is a folder with one folder for each pattern
//  played: the pattern, the work the iPad kept of it (image.json) and what it exported ("… tilt list.csv", "… powder.csv", "… powder Au.xy",
//  "… thickness.csv").
//

import DiffractoCore
import DiffractoGeometry
import DiffractoScattering
import FormatoCore
import Foundation
import ImagoCore
import Observation
import TEMBase
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class PadPatternStepsTests: XCTestCase {
    /// Opt-in (see above). The Mac finds the beam and the spots itself, with the scale, the voltage, the crystal and the holder of the iPad.
    @MainActor func testEveryFileTheIPadWroteIsTheMacsOwn() async throws {
        guard let root = ProcessInfo.processInfo.environment["EMS_PAD_STEPS"] else { throw XCTSkip("$EMS_PAD_STEPS names no folder") }
        struct Kept: Decodable { let work: ImageWork }
        let folders = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: root), includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        XCTAssertFalse(folders.isEmpty)
        for folder in folders {
            let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            let pattern = try XCTUnwrap(files.first { !["csv", "json", "xy"].contains($0.pathExtension) }, folder.lastPathComponent)
            let kept = try JSONDecoder().decode(Kept.self, from: Data(contentsOf: folder.appending(path: "image.json"))).work
            let image = try AppState.decode(pattern).0, analysis = DiffractionAnalysis()
            analysis.bind(image)
            await analysis.findCentreOnOpen(image)?.value
            if let work = kept.diffraction {
                analysis.setStandard(try XCTUnwrap(StandardCrystals.named(work.standard)))
                analysis.typedDeltaQ = work.typedDeltaQ
                analysis.typedBeamKV = work.typedBeamKV
                analysis.setTolerance(percent: work.tolerancePercent)
                if let crystal = work.crystal?.crystal { analysis.setCrystal(crystal) }
                if let centre = work.centre, centre.source != .beam { analysis.setCentre(row: centre.centre.row, column: centre.centre.column) }
            }
            // The methods record names the app's build and the time; the numbers are in the other lines.
            func lines(_ text: String) -> [String] { text.components(separatedBy: "\n").filter { !$0.hasPrefix("# methods") } }
            func written(_ url: URL) throws -> [String] { lines(try String(contentsOf: url, encoding: .utf8)) }
            var compared = 0
            for file in files where ["csv", "xy"].contains(file.pathExtension) {
                let name = file.deletingPathExtension().lastPathComponent
                if name.hasSuffix(" tilt list") {
                    await analysis.index(image: image)?.value
                    let holder = DiffractionHolder()
                    holder.restore(kept.holder)
                    let plan = try XCTUnwrap(holder.plan(analysis: analysis, image: image), name)
                    XCTAssertEqual(try written(file), lines(plan.csv()), name)
                } else if name.contains(" powder") {
                    let powder = DiffractionPowder()
                    if let work = kept.powder { powder.restore(work) }
                    let others = StandardCrystals.all.map { PowderPhase(name: $0.name, structure: $0.structure) }
                    let table = powder.table(phases: powder.phases(crystal: analysis.crystal, others: others), volts: analysis.volts(for: image))
                    XCTAssertEqual(try written(file), lines(file.pathExtension == "xy" ? try XCTUnwrap(table.xy(phase: 0)) : table.csv()), name)
                } else if name.hasSuffix(" thickness") {
                    let model = CBEDThicknessModel()
                    await model.measure(CBEDThicknessModel.inputs(image: image, contentVersion: 0, analysis: analysis))
                    let measured = try XCTUnwrap(model.outcome).get(), fitted = measured.fittedCurve, text = try written(file)
                    let profile = measured.discs.offsets.indices.map { index in
                        [measured.discs.offsets[index], measured.discs.intensities[index], fitted[index]].map(CSVText.number).joined(separator: ",")
                    }
                    XCTAssertEqual(text.filter { !$0.hasPrefix("#") && !$0.isEmpty }.dropFirst().map(\.self), profile, name)
                    XCTAssertTrue(text.contains { $0.hasPrefix("# thickness: \(CSVText.number(measured.fit.thickness / 10)) nm") }, name)
                } else {
                    continue
                }
                compared += 1
            }
            XCTAssertGreaterThan(compared, 0, folder.lastPathComponent)
        }
    }
}

#if os(iOS)
import CoreGraphics
import ShellPad

extension PadPatternStepsTests {
    /// A two-beam pattern of silicon, 2 2 0, 250 nm thick, as `CBEDThicknessTests` has it: 0.004 Å⁻¹ per pixel at 200 kV.
    private static func twoBeam() throws -> CalibratedImage {
        let crystal = CrystalPresets.silicon, hkl = MillerIndex(2, 2, 0), deltaQ = 0.004, size = 400, radius = 38.0
        let g = crystal.cell.gLength(hkl), along = SIMD2(cos(0.52), sin(0.52)), middle = SIMD2(200.0, 200.0), disc = middle + g / deltaQ * along
        let extinction = try TwoBeamThickness.extinctionDistance(of: hkl, in: crystal, volts: 200_000), factor = ElectronWavelength.angstroms(volts: 200_000) * g * deltaQ
        var pixels = [Float](repeating: 0, count: size * size)
        for row in 0 ..< size {
            for column in 0 ..< size {
                let p = SIMD2(Double(row), Double(column)), fromBeam = p - middle, fromDisc = p - disc
                if (fromBeam * fromBeam).sum() <= radius * radius {
                    pixels[row * size + column] = 0.5
                } else if (fromDisc * fromDisc).sum() <= radius * radius {
                    pixels[row * size + column] = Float(TwoBeamThickness.intensity(deviation: (fromDisc * along).sum() * factor, thickness: 2500, extinctionDistance: extinction))
                }
            }
        }
        return CalibratedImage(width: size, height: size, pixels: pixels, x: nil, y: nil, fileName: "two-beam", source: "test", voltage: 200_000)
    }

    @MainActor private func opened(_ image: CalibratedImage, in room: PadImages) async throws -> PadPatternPage {
        let items = OpenItems(identify: { FileIdentity(path: $0.path) }, reader: { request in
            OpenedImage(image: image, canvas: AppState.canvas(for: image), metadata: AcquisitionMetadata(), url: request.url, thumbnail: nil, bookmark: nil)
        })
        items.open(urls: [URL(fileURLWithPath: "/data/two-beam.tif")])
        await items.settled()
        let item = try XCTUnwrap(items.items.first), read = try XCTUnwrap(item.session.image)
        let page = PadPatternPage(item: item, image: read, room: room)
        await page.analysis.findCentreOnOpen(read)?.value
        return page
    }

    /// Red under: a need the step does not name, a thickness still shown for another scale, an export left grey after it, or a standard taken for a crystal with atoms.
    @MainActor func testThicknessAsksMeasuresAndForgets() async throws {
        let image = try Self.twoBeam(), room = PadImages(workStore: nil), page = try await opened(image, in: room)
        page.step = .thickness
        page.analysis.setCentre(row: 200, column: 200)
        XCTAssertEqual(page.thicknessNeed, .phase)
        page.use(.preset(try XCTUnwrap(StandardCrystals.named("Si"))))
        XCTAssertEqual(page.thicknessNeed, .phase, "a standard only calibrates")
        page.use(.phase(PhaseCrystal(id: "si", name: "Si", structure: CrystalPresets.silicon)))
        XCTAssertEqual(page.thicknessNeed, .scale)
        page.setPixelSize(0.004)
        XCTAssertNil(page.thicknessNeed)
        let isTold = expectation(description: "a view that read no answer hears of the first")
        withObservationTracking { _ = page.thicknessMeasured } onChange: { isTold.fulfill() }
        await page.item.thickness.measure(page.item.thicknessInputs)
        await fulfillment(of: [isTold], timeout: 1)
        let measured = try XCTUnwrap(page.thicknessMeasured)
        XCTAssertEqual(try XCTUnwrap(measured.thicknessNM), 250, accuracy: 7.5)
        let said = page.thicknessSentence
        XCTAssertEqual(said.status, .result)
        XCTAssertTrue(String(said.title.characters).hasPrefix("Thickness 2"), "\(said.title)")
        XCTAssertFalse(try XCTUnwrap(said.detail).contains(")"), said.detail ?? "")
        let rows = PadThicknessExport.csv(measured).components(separatedBy: "\n").filter { !$0.hasPrefix("#") && !$0.isEmpty }
        XCTAssertEqual(rows.count, measured.discs.offsets.count + 1)
        page.setPixelSize(0.0042)
        XCTAssertNil(page.thicknessMeasured, "a thickness of another scale")
        XCTAssertEqual(page.thicknessSentence.status, .empty)
    }

    /// Red under: the ring that set the scale counted as evidence, a ring off every peak counted, or X-rays compared with rings.
    func testFittedRingsAreCountedOnThePeaksTheyLieOn() throws {
        var settings = PowderSettings()
        settings.kind = .rings
        let gold = PowderPhase(name: "Au", structure: try XCTUnwrap(StandardCrystals.named("Au")).structure)
        let table = PowderTable.make(phases: [gold], settings: settings), first = try XCTUnwrap(table.rows.first), second = table.rows[1]
        func ring(_ number: Int, _ q: Double, isScale: Bool = false) -> PadPowderMatch.Ring { .init(id: UUID(), number: number, q: q, isScale: isScale) }
        let rings = [ring(1, first.position, isScale: true), ring(2, second.position * 1.005), ring(3, (first.position + second.position) / 2)]
        let match = PadPowderMatch(table: table, rings: rings)
        XCTAssertEqual(match.telling.count, 2)
        XCTAssertEqual(match.count(phase: 0), 1)
        XCTAssertEqual(match.ring(on: second)?.number, 2)
        XCTAssertNil(match.peak(for: rings[2], phase: 0))
        let far = PadPowderMatch(table: table, rings: rings + [ring(4, settings.ringReach + 0.1)])
        XCTAssertEqual([far.telling.count, far.beyond.count], [2, 1], "no peak was calculated for a ring past q max")
        settings.kind = .xray
        XCTAssertTrue(PadPowderMatch(table: PowderTable.make(phases: [gold], settings: settings), rings: rings).rings.isEmpty)
    }

    /// Red under: a radius that is not the inverse of the q the readout gives.
    func testACalculatedRingStandsWhereItsQIs() {
        let calibration = DiffractionCalibration(source: .typed, deltaQ: 0.0125, ring: nil)
        XCTAssertEqual(calibration.radius(q: calibration.q(radius: 137.5)), 137.5, accuracy: 1e-9)
    }

    /// Red under: a name over a dot, over another name, or outside the map.
    func testANameStandsClearOfTheDots() throws {
        let area = CGRect(x: 0, y: 0, width: 300, height: 300), size = CGSize(width: 40, height: 20), dot = CGPoint(x: 150, y: 150)
        let right = CGRect(x: 160, y: 145, width: 9, height: 9)
        let place = try XCTUnwrap(PadZoneAxisMap.place(for: size, beside: dot, gap: 8, in: area, off: [right]))
        XCTAssertFalse(place.intersects(right))
        XCTAssertLessThan(place.maxX, dot.x)
        XCTAssertNil(PadZoneAxisMap.place(for: size, beside: dot, gap: 8, in: area, off: [area]))
    }

    /// Red under: the Mac's sentences cut in the wrong place.
    func testTheMacsSentencesInTwoParts() {
        let reached = PadTiltWords.parts("[1 1 2] is 35.3° from the beam. Set α +24.1°, β −26.6°: inside the holder's range.", at: ". ")
        XCTAssertEqual(reached.title, "[1 1 2] is 35.3° from the beam")
        XCTAssertEqual(reached.detail, "Set α +24.1°, β −26.6°: inside the holder's range.")
        XCTAssertEqual(PadTiltWords.parts("No cut.", at: ": ").title, "No cut")
    }

    /// Red under: the step opened on X-rays, a setup chosen before thrown away, or a powder setting not undone.
    @MainActor func testPowderOpensOnRingsAndItsSettingsAreUndone() async throws {
        let undo = UndoManager(), room = PadImages(workStore: nil), page = try await opened(try Self.twoBeam(), in: room)
        undo.groupsByEvent = false
        room.undoManager = undo
        page.step = .powder
        XCTAssertEqual(page.powder.settings.kind, .rings)
        undo.beginUndoGrouping()
        page.setPowderReach(2)
        undo.endUndoGrouping()
        XCTAssertEqual(page.powder.settings.ringReach, 2)
        page.setPowderReach(9)
        XCTAssertNotNil(page.refusal)
        XCTAssertEqual(page.powder.settings.ringReach, 2, "refused, not cut to 4")
        undo.undo()
        XCTAssertEqual(page.powder.settings.ringReach, 1.5)
        page.selectPowderPeak("0:1")
        XCTAssertEqual(page.powderPeakID, "0:1")
        page.use(.preset(try XCTUnwrap(StandardCrystals.named("Al"))))
        XCTAssertNil(page.powderPeakID, "the same number is another crystal's peak")
    }
}
#endif
