//
//  SEMEDSLineTableTests.swift
//  The EDS room's line table for an SEM spectrum on SpectroKit's window path (`EDSWindowPath`, #854): the shipped BAM TM002 spectrum gives
//  figure F16's lines, windows and counts, and its counts give figure F17's composition through the kit's raw Cliff-Lorimer route. The
//  numbers are exspy 0.3.2's, from the bundles `m7/eds-lines-tm002` and `m7/eds-quant-tm002` the kit now holds with their tests; rtol 1e-7.
//  The rest is what the app states itself: its sentences for the kit's refusals, a window without a channel, exspy's H_Ka, and an axis
//  the kit's `EnergyAxis` stops on. Red if the app's table were another call than the one the bundles hold, or a kit refusal reached the
//  inspector in Foundation's words.
//

import SpectroCore
import SpectroEDX
import TEMCore
import TEMSession
import XCTest

nonisolated final class SEMEDSLineTableTests: XCTestCase {
    private static let en = Locale(identifier: "en_US")

    private func tm002() throws -> HyperSpySpectrumFile.Spectrum {
        try HyperSpySpectrumFile.read(path: XCTUnwrap(DemoDocuments.Shipped.semEDSSpectrum.testURL).path)
    }

    private func rows(of spectrum: HyperSpySpectrumFile.Spectrum) throws -> [SEMEDSLineTable.Row] {
        try SEMEDSLineTable.rows(counts: spectrum.counts, offsetKeV: spectrum.offset, scaleKeV: spectrum.scale, elements: spectrum.elements,
                                 conditions: spectrum.conditions)
    }

    private func assertClose(_ actual: [Double], _ expected: [Double], _ what: String, line: UInt = #line) {
        XCTAssertEqual(actual.count, expected.count, what, line: line)
        for (a, e) in zip(actual, expected) { XCTAssertEqual(a, e, accuracy: 1e-7 * abs(e), what, line: line) }
    }

    func testTM002ConditionsAreTheFilesAndTheTakeOffAngleIsExspys() throws {
        let spectrum = try tm002()
        XCTAssertTrue(spectrum.isSEM)
        let c = spectrum.conditions
        XCTAssertEqual(c.beamEnergyKeV, 10.0)
        XCTAssertEqual(c.energyResolutionMnKaEV, 130.0)
        XCTAssertEqual(c.elevationAngleDeg, 37.0)
        XCTAssertEqual(c.azimuthAngleDeg, 0.0)
        XCTAssertEqual(c.tiltAlphaDeg, 0.0)
        XCTAssertEqual(c.tiltBetaDeg, 0.0)
        XCTAssertEqual(try XCTUnwrap(c.liveTimeS), 19.997292, accuracy: 1e-12)
        XCTAssertEqual(c.takeOffAngleDeg, 37.0, accuracy: 1e-7 * 37)
        let bare = EDSWindowPath.Conditions(beamEnergyKeV: nil)
        XCTAssertEqual([bare.energyResolutionMnKaEV, bare.elevationAngleDeg, bare.azimuthAngleDeg, bare.tiltAlphaDeg, bare.tiltBetaDeg],
                       [130, 35, 0, 0, 0], "exspy's defaults for what a file leaves out")
    }

    func testFigureF16LinesWindowsAndCounts() throws {
        let table = try rows(of: tm002())
        XCTAssertEqual(table.map(\.line), ["Al_Ka", "C_Ka", "Cu_La", "Mn_La", "Zr_La"])
        XCTAssertEqual(table.map(\.element), ["Al", "C", "Cu", "Mn", "Zr"])
        XCTAssertEqual(table.map(\.energyKeV), [1.4865, 0.2774, 0.9295, 0.63316, 2.0423])
        assertClose(table.map(\.fwhmKeV), [0.07661266213883969, 0.0533549435385326, 0.0669103878332804, 0.06112405418491152, 0.08519976525789258],
                    "FWHM")
        assertClose(table.flatMap(\.integrationWindow),
                    [1.4098873378611603, 1.5631126621388396, 0.22404505646146738, 0.3307549435385326, 0.8625896121667196, 0.9964103878332804,
                     0.5720359458150884, 0.6942840541849115, 1.9571002347421074, 2.1274997652578924], "integration windows")
        let left = [-0.042729661231195655, 0.010625282307336947]
        let right = [[2.2126995305157853, 2.2978992957736777], [0.755408108369823, 0.8165321625547345], [1.6397253242776793, 1.716337986416519],
                     [1.0633207756665608, 1.1302311634998412], [2.2126995305157853, 2.2978992957736777]]
        assertClose(table.flatMap { $0.backgroundWindows ?? [] }, right.flatMap { left + $0 }, "background windows")
        XCTAssertEqual(table.map(\.rawIntensity), [84163, 89063, 96117, 96700, 99075])
        assertClose(table.map(\.intensity), [69287.28571428571, 77683.0, 83885.30769230769, 85734.0, 82215.85714285714], "net counts")
    }

    /// The raw route refuses nothing, as exspy: the single line above the 0.1-count floor is the whole composition.
    func testFigureF17CompositionThroughTheKitsRawRoute() throws {
        let table = try rows(of: tm002())
        let sets: [(k: [Double], weight: [Double], atomic: [Double])] = [
            ([1, 1, 1, 1, 1], [17.37370580538099, 19.478921336950876, 21.0341427321857, 21.497700164799845, 20.615529960682583],
             [20.034495704449338, 50.46023254212954, 10.298862535986082, 12.175069916021483, 7.031339301413556]),
            ([1, 2.5, 1.5, 1.25, 2], [10.48342917112365, 29.38433147960968, 19.038247911382065, 16.214849291819682, 24.879142146064908],
             [10.493941061271086, 66.07686987069273, 8.091717758593417, 7.971529955156903, 7.365941354285858]),
        ]
        for set in sets {
            let weight = try EDSWindowPath.cliffLorimer(intensities: table.map(\.intensity), kFactors: set.k,
                                                        singleLine: .exspyHundredPercent).map { $0 * 100 }
            assertClose(weight, set.weight, "weight percent")
            assertClose(try EDXQuantification.weightToAtomic(weight, elements: table.map(\.element)), set.atomic, "atomic percent")
        }
        XCTAssertEqual(try EDSWindowPath.cliffLorimer(intensities: [0.05, 200, 0], kFactors: [1, 1, 1], singleLine: .exspyHundredPercent), [0, 1, 0])
    }

    /// The sentences the inspector shows, each through the table, as they were before the numbers came from the kit.
    func testTheRefusalsKeepTheAppsWords() {
        func refusal(_ elements: [String], offset: Double, scale: Double, channels: Int, resolution: Double = 130) -> String? {
            let conditions = EDSWindowPath.Conditions(beamEnergyKeV: nil, energyResolutionMnKaEV: resolution)
            do {
                _ = try SEMEDSLineTable.rows(counts: [Double](repeating: 1, count: channels), offsetKeV: offset, scaleKeV: scale,
                                             elements: elements, conditions: conditions, locale: Self.en)
                return nil
            } catch {
                return error.localizedDescription
            }
        }
        XCTAssertEqual(refusal(["C"], offset: 0, scale: 0.01, channels: 1024),
                       "A background window edge at -0.04273 keV is outside the spectrum.")
        XCTAssertEqual(refusal(["C"], offset: 0, scale: 1, channels: 20), "The window at 0.224 keV is narrower than one channel.")
        XCTAssertEqual(refusal(["C"], offset: -0.1, scale: 0.01, channels: 1024, resolution: 100),
                       "A background window edge at — keV is outside the spectrum.", "no width for C Kα at 100 eV")
        XCTAssertNil(refusal(["C"], offset: -0.1, scale: 0.01, channels: 1024))

        let axis = EnergyAxis(offset: 0, scale: 0.01, size: 100)
        XCTAssertEqual(SEMEDSLineTable.inAppWords(WindowIntensityError.emptyBackgroundWindows, axis: axis).localizedDescription,
                       "Both background windows of a line are narrower than one channel.")
        XCTAssertEqual(SEMEDSLineTable.inAppWords(WindowIntensityError.axis(.sliceBeyondAxis(start: -2, stop: -1.5)), axis: axis, locale: Self.en)
                        .localizedDescription, "A window ends at -1.5 keV, below the spectrum's start.")
    }

    /// exspy lists the ionisation energies of H and He as their Kα, and the table shows them where they lie on the axis; the kit does not
    /// choose them. An axis without a positive step or without a channel holds no line.
    func testHydrogenKeepsItsLineAndAnAxisWithoutAStepHoldsNone() throws {
        let conditions = EDSWindowPath.Conditions(beamEnergyKeV: 10)
        let counts = [Double](repeating: 1, count: 1124)
        let table = try SEMEDSLineTable.rows(counts: counts, offsetKeV: -1, scaleKeV: 0.01, elements: ["H", "C"], conditions: conditions)
        XCTAssertEqual(table.map(\.line), ["C_Ka", "H_Ka"])
        XCTAssertEqual(table.last?.energyKeV, 0.0013598)
        XCTAssertEqual(try SEMEDSLineTable.rows(counts: counts, offsetKeV: 0, scaleKeV: 0, elements: ["C"], conditions: conditions), [])
        XCTAssertEqual(try SEMEDSLineTable.rows(counts: [], offsetKeV: 0, scaleKeV: 0.01, elements: ["C"], conditions: conditions), [])
    }
}
