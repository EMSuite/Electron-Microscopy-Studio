//
//  PadPatternIndexTests.swift
//  Index on iPad: what it asks for and in which order, its answer in the bottom line, a touch on a found spot, and, opt-in, that the table the
//  iPad exported is the one the Mac app makes of the same file. $EMS_PAD_INDEXED is a folder with one folder for each pattern played: the
//  pattern, the work the iPad kept of it (image.json) and its CSV of the indexed spots.
//

import CoreGraphics
import FormatoCore
import Foundation
import ImagoCore
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class PadPatternIndexTests: XCTestCase {
    /// Opt-in (see above). The Mac finds the beam and the spots itself, with the scale, the voltage and the crystal of the iPad.
    @MainActor func testEveryIndexTheIPadWroteIsTheMacsOwn() async throws {
        guard let root = ProcessInfo.processInfo.environment["EMS_PAD_INDEXED"] else { throw XCTSkip("$EMS_PAD_INDEXED names no folder") }
        struct Kept: Decodable { let work: ImageWork }
        let folders = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: root), includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        XCTAssertFalse(folders.isEmpty)
        for folder in folders {
            let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            let table = try XCTUnwrap(files.first { $0.pathExtension == "csv" }, folder.lastPathComponent)
            let pattern = try XCTUnwrap(files.first { !["csv", "json"].contains($0.pathExtension) }, folder.lastPathComponent)
            let work = try XCTUnwrap(try JSONDecoder().decode(Kept.self, from: Data(contentsOf: folder.appending(path: "image.json"))).work.diffraction)

            let image = try AppState.decode(pattern).0, analysis = DiffractionAnalysis()
            analysis.bind(image)
            await analysis.findCentreOnOpen(image)?.value
            analysis.typedDeltaQ = work.typedDeltaQ
            analysis.typedBeamKV = work.typedBeamKV
            analysis.setTolerance(percent: work.tolerancePercent)
            analysis.setCrystal(try XCTUnwrap(work.crystal?.crystal))
            await analysis.index(image: image)?.value
            XCTAssertNotNil(analysis.indexOutcome?.orientation)

            // The methods record names the app's build and the time; the numbers are in the other lines.
            func lines(_ text: String) -> [String] { text.components(separatedBy: "\n").filter { !$0.hasPrefix("# methods") } }
            XCTAssertEqual(lines(try String(contentsOf: table, encoding: .utf8)), lines(analysis.spotsExportText(image: image)), pattern.lastPathComponent)
        }
    }
}

#if os(iOS)
import ShellCanvas

extension PadPatternIndexTests {
    /// Red under: a need named after one the Mac names first, or the verb Index offered while one is open.
    @MainActor func testIndexAsksForWhatIsMissing() async throws {
        let items = OpenItems(identify: { FileIdentity(path: $0.path) }, reader: { request in
            let image = DemoDocuments.diffractionPattern()
            return OpenedImage(image: image, canvas: AppState.canvas(for: image), metadata: AcquisitionMetadata(), url: request.url,
                               thumbnail: nil, bookmark: nil)
        })
        items.open(urls: [URL(fileURLWithPath: "/data/au.dm4")])
        await items.settled()
        let item = try XCTUnwrap(items.items.first), image = try XCTUnwrap(item.session.image), room = PadImages(workStore: nil)
        let page = PadPatternPage(item: item, image: image, room: room)
        page.step = .index
        await page.analysis.findCentreOnOpen(image)?.value
        XCTAssertTrue(page.canvas.marks.isEmpty, "no mark a finger could drag")
        if page.calibration == nil { XCTAssertEqual(page.indexNeed, .scale); page.setPixelSize(0.0125) }
        if page.analysis.volts(for: image) == nil { XCTAssertEqual(page.indexNeed, .voltage); page.setVoltage(200) }
        XCTAssertEqual(page.indexNeed, .phase)
        page.use(.preset(try XCTUnwrap(StandardCrystals.named("Au"))))
        XCTAssertNil(page.indexNeed)
        XCTAssertNil(page.analysis.indexBlocker(image: image))
    }

    /// Red under: the place said twice, or what the answer rests on left out.
    func testTheAnswerIsTheMacsLineInTwoParts() {
        let outcome = PatternIndexing.Outcome(phase: "GaAs", verdict: .found, spots: [], explained: 58, indexed: 60, orientation: nil, alternatives: [],
                                              zoneAxis: SIMD3(1, 1, 0), zoneAxisAngle: 0, scale: 1, misfitPercent: 0.4)
        let words = PadIndexWords.answer(outcome, line: "GaAs [110] \u{00B7} 58 of 60 spots explained \u{00B7} misfit 0.40 %", byHand: nil, locale: UnitDisplay.point)
        XCTAssertEqual(words.title, "GaAs [110]")
        XCTAssertEqual(words.detail, "58 of 60 spots explained \u{00B7} misfit 0.40 %")
        XCTAssertFalse(PadIndexWords.isDoubtful(outcome))
        let none = PatternIndexing.Outcome(phase: "Si", verdict: .notFound("no zone axis fits"), spots: [], explained: 0, indexed: 0, orientation: nil,
                                           alternatives: [], zoneAxis: nil, zoneAxisAngle: nil, scale: nil, misfitPercent: nil)
        let refused = PadIndexWords.answer(none, line: PatternIndexing.header(none), byHand: nil, locale: UnitDisplay.point)
        XCTAssertEqual(refused.title, "Si")
        XCTAssertEqual(refused.detail, "Not found: no zone axis fits")
        XCTAssertTrue(PadIndexWords.isDoubtful(none))
    }
}
#endif
