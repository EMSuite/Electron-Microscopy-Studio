//
//  DiffractionResultLineTests.swift
//  #1113: Calibrate on Ring and Index write an Output line, and the pattern's header has its scale in a few words. Each calibration on a
//  ring and each Index answer that lands is told to the app (`DiffractionAnalysis.onEvent`, through `OpenItems.onDiffractionEvent`), which
//  writes it as the EBSD rooms write their runs. Red before: no event and no line.
//

import XCTest
import DiffractoCore
import DiffractoOrientation
import DiffractoScattering
import FormatoCore
import TEMCore
import TEMSession
import ShellLayout
@testable import EMStudio

/// What the list's callback heard, kept on the main actor.
@MainActor private final class HeardLines {
    var lines: [String] = []
}

nonisolated final class DiffractionResultLineTests: XCTestCase {
    private let german = Locale(identifier: "de_DE")

    private func outcome(_ verdict: PatternIndexing.Verdict, spread: Double? = nil, clicked: Bool = false,
                         offset: Double? = nil) -> PatternIndexing.Outcome {
        PatternIndexing.Outcome(phase: "Al", verdict: verdict, spots: [], explained: 22, indexed: 24,
                                orientation: try? CrystalOrientation(zoneAxis: SIMD3(0, 0, 1), cell: CrystalPresets.aluminum.cell), alternatives: [],
                                zoneAxis: SIMD3(0, 0, 1), zoneAxisAngle: 2.1 * .pi / 180, scale: 1.0004, misfitPercent: 0.0712, zoneAxisOnly: clicked,
                                tiltSpread: spread, centreOffset: offset)
    }

    // MARK: The header

    /// The header has Δq alone; the beam energy and where the scale came from are in the line of its tooltip.
    func testTheHeadersScaleIsDeltaQ() {
        let calibration = DiffractionCalibration(source: .typed, deltaQ: 0.032, ring: nil)
        let scale = DiffractionHeaderText.scale(calibration)
        XCTAssertTrue(scale.hasPrefix("Δq 0") && scale.hasSuffix("3200 Å⁻¹/px"), scale)
        let whole = DiffractionHeaderText.levels(width: 144, height: 144, volts: 300_000, voltsFromFile: true, calibration: calibration)[0]
        XCTAssertTrue(whole.hasPrefix("144 × 144 px · 300 kV (file) · scale: typed · ") && whole.contains(scale), whole)
        XCTAssertEqual(DiffractionHeaderText.scale(nil), "no scale yet")
    }

    /// What to check about an answer is a word in the step list, beside the pattern in every step; the whole line is Index's.
    func testWhatToCheckIsAWord() {
        XCTAssertNil(PatternIndexing.tiltWord(outcome(.found)))
        // A find whose tilt is not known says so, and not by its colour alone. Red before: the plain place, in orange.
        XCTAssertEqual(PatternIndexing.tiltWord(outcome(.found, spread: 0.03)), "tilt uncertain")
        XCTAssertEqual(PatternIndexing.tiltWord(outcome(.found, clicked: true)), "zone axis only")
        XCTAssertEqual(PatternIndexing.checkWord(outcome(.poor, offset: 1.2)), "check the centre")
        XCTAssertEqual(PatternIndexing.header(outcome(.found)), "Al · 2.1° from [001] · 22 of 24 spots explained · misfit 0.07 %")
    }

    // MARK: The Output lines

    func testCalibrateOnRingsLineNamesTheRingTheScaleAndTheFilesAxis() {
        let event = DiffractionEvent.calibrated(standard: "Au", family: "{111}", radius: 33.9612, deltaQ: 0.0125004, versusFilePercent: -1.0012)
        XCTAssertEqual(DiffractionEventLine.line(event, fileName: "au.dm4", locale: german),
                       "Calibrated au.dm4 on the Au {111} ring: R 33,96 px, Δq 0,01250 Å⁻¹/px, -1,00 % from the file's axis")
        let noAxis = DiffractionEvent.calibrated(standard: "Si", family: "{220}", radius: 51.5, deltaQ: 0.01, versusFilePercent: nil)
        XCTAssertEqual(DiffractionEventLine.line(noAxis, fileName: "si.tif", locale: UnitDisplay.point),
                       "Calibrated si.tif on the Si {220} ring: R 51.50 px, Δq 0.01000 Å⁻¹/px")
        XCTAssertEqual(DiffractionEventLine.line(.calibrationRefused("annulus holds no ring"), fileName: "si.tif"),
                       "Calibrate on Ring set no scale on si.tif: annulus holds no ring")
    }

    func testIndexsLineNamesThePhaseTheZoneAxisTheMisfitAndTheSpots() {
        XCTAssertEqual(DiffractionEventLine.line(.indexed(outcome(.found), solutions: 1), fileName: "al.dm4", locale: german),
                       "Index on al.dm4: Al · 2,1° from [001] · 22 of 24 spots explained · misfit 0,07 % · 1 solution")
        XCTAssertEqual(DiffractionEventLine.line(.indexed(outcome(.found), solutions: 2), fileName: "al.dm4", locale: UnitDisplay.point),
                       "Index on al.dm4: Al · 2.1° from [001] · 22 of 24 spots explained · misfit 0.07 % · 2 solutions")
    }

    /// Index's line reaches Output (walk of 26 Nov 2026: the infobar showed it, Output did not). The shell's log keeps out a line
    /// ending in "%" as a progress tick, and the header ends on the misfit; the line now ends on the count of solutions.
    /// Red before: the one-solution line ended "misfit 0,07 %" and the log stayed empty.
    @MainActor func testIndexsLineIsKeptByTheOutputLog() {
        let log = ActivityLog(announce: { _ in })
        log.record(DiffractionEventLine.line(.indexed(outcome(.found), solutions: 1), fileName: "al.dm4", locale: german))
        XCTAssertEqual(log.lines.count, 1)
    }

    /// A calibration on the Au demo pattern's {111} ring, on an item of the list: the list's callback hears it once, with the scale
    /// the ring set and the file's axis 1 % large. A plain Fit Ring says nothing.
    @MainActor func testACalibrationThatLandsIsToldToTheApp() async throws {
        let url = URL(fileURLWithPath: "/data/au.dm4")
        let items = OpenItems(identify: { FileIdentity(path: $0.path) }, reader: { request in
            let image = DemoDocuments.diffractionPattern()
            return OpenedImage(image: image, canvas: AppState.canvas(for: image), metadata: AcquisitionMetadata(), url: request.url,
                               thumbnail: nil, bookmark: nil)
        })
        let heard = HeardLines()
        items.onDiffractionEvent = { item, event in
            heard.lines.append(DiffractionEventLine.line(event, fileName: item.url.lastPathComponent, locale: UnitDisplay.point))
        }
        items.open(urls: [url])
        await items.settled()
        let item = try XCTUnwrap(items.items.first)
        let image = try XCTUnwrap(item.session.image)
        let analysis = item.diffraction
        analysis.bind(image)
        await analysis.fitRing(image: image, inner: 37, outer: 41.5)?.value
        XCTAssertEqual(heard.lines, [], "Fit Ring alone writes no line")
        let family = try XCTUnwrap(analysis.standardFamilies().first { $0.name == "{111}" })
        await analysis.fitRing(image: image, inner: 29, outer: 37, calibrateOn: family.family)?.value
        XCTAssertEqual(heard.lines.count, 1, "\(heard.lines)")
        let line = try XCTUnwrap(heard.lines.first)
        XCTAssertTrue(line.hasPrefix("Calibrated au.dm4 on the Au {111} ring: R 33."), line)
        XCTAssertTrue(line.contains("Δq 0.012"), line)
        XCTAssertTrue(line.hasSuffix(" % from the file's axis"), line)
    }
}
