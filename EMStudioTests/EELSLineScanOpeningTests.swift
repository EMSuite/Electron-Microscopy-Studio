//
//  EELSLineScanOpeningTests.swift
//  An EELS line scan and single spectra from GMS open in the EELS room (#535, #1424): a line scan as one row of pixels with its step, in
//  either order of its axes, from .dm4 and .dm3. The files are written here; the reading of real ones against RosettaSciIO is FormatoKit's.
//

import Foundation
import ImagoCore
import SpectroEELS
import TEMBase
import TEMCore
import XCTest

nonisolated final class EELSLineScanOpeningTests: XCTestCase {

    private static let eV = DM4TestFile.Axis(origin: 10, scale: 0.5, units: "eV")   // from -5 eV
    private static let nm = DM4TestFile.Axis(origin: 0, scale: 2, units: "nm")
    private static let channels = 16, positions = 5
    private static func count(_ position: Int, _ channel: Int) -> Int16 { Int16(100 * position + channel) }

    /// The spectra one after the other, as GMS writes a line scan (`energyFirst`), or one channel of every position after the other.
    private static func line(_ name: String = "EELS Line Scan", energyFirst: Bool = true, position: DM4TestFile.Axis = nm) -> DM4TestFile.Node {
        energyFirst
            ? DM4TestFile.object(name: name, dims: [Int32(channels), Int32(positions)], axes: [eV, position],
                                 pixels: (0..<positions).flatMap { p in (0..<channels).map { count(p, $0) } }, voltage: 300_000)
            : DM4TestFile.object(name: name, dims: [Int32(positions), Int32(channels)], axes: [position, eV],
                                 pixels: (0..<channels).flatMap { c in (0..<positions).map { count($0, c) } }, voltage: 300_000)
    }

    private func open(_ objects: [DM4TestFile.Node], named name: String) throws -> LoadedEELS {
        try EELSOpening.open(url: URL(fileURLWithPath: try DM4TestFile.write(DM4TestFile.file(objects), named: name, for: self)))
    }

    /// Red before: "line.dm4 holds an EELS line scan (5 positions of 16 channels): the EELS room opens a spectrum image …"
    func testALineScanOpensAsOneRowWithItsStep() throws {
        for (energyFirst, name) in [(true, "line.dm4"), (false, "line.dm4"), (true, "line.dm3")] {
            let loaded = try open([Self.line(energyFirst: energyFirst)], named: name)
            XCTAssertEqual([loaded.image.nx, loaded.image.ny, loaded.image.channels], [Self.positions, 1, Self.channels])
            XCTAssertEqual(loaded.image.counts, (0..<Self.positions).flatMap { p in (0..<Self.channels).map { Double(Self.count(p, $0)) } },
                           "each position's own spectrum")
            XCTAssertEqual(loaded.image.energyOffsetEV, -5, accuracy: 1e-12)
            XCTAssertEqual(loaded.image.energyScaleEV, 0.5, accuracy: 1e-12)
            XCTAssertEqual(loaded.scanPixelSize ?? 0, 2, accuracy: 1e-12)
            XCTAssertEqual(loaded.scanPixelUnit, "nm")
            XCTAssertEqual(loaded.beamEnergyKeV, 300)
            XCTAssertEqual(loaded.origin, "GMS \(name.suffix(3).uppercased()) object 1 (EELS line scan)")
        }
    }

    /// A line whose positions carry no unit has no scale, and says none.
    func testALineScanWithoutAUnitHasNoStep() throws {
        let loaded = try open([Self.line(position: DM4TestFile.Axis(origin: 0, scale: 1, units: ""))], named: "line.dm4")
        XCTAssertEqual(loaded.image.nx, Self.positions)
        XCTAssertNil(loaded.scanPixelSize)
    }

    /// GMS writes no signal on a spectrum copied out of another, so the axis in eV says what it is. Red before: "holds no EELS spectrum".
    func testASpectrumWithoutASignalOpensUnlessTheFileHoldsNamedOnes() throws {
        let bare = DM4TestFile.object(name: "Spectrum 1", dims: [Int32(Self.channels)], axes: [Self.eV])
        let alone = try open([bare], named: "spectrum.dm4")
        XCTAssertEqual([alone.image.nx, alone.image.ny, alone.image.channels], [1, 1, Self.channels])
        XCTAssertEqual(alone.origin, "GMS DM4 object 1 (EELS spectrum)")
        let beside = try open([bare, Self.line()], named: "both.dm4")
        XCTAssertEqual(beside.image.nx, Self.positions, "the line the file names EELS, not the spectrum picked from it")
    }

    /// A line profile kept beside its spectrum image: the room shows the image whatever the order, with the image's own pixel size.
    func testASpectrumImageIsShownBeforeALineScanBesideIt() throws {
        func cube(from origin: Float, voltage: Double? = 80_000) -> DM4TestFile.Node {
            let half = DM4TestFile.Axis(origin: 0, scale: 0.5, units: "nm")
            return DM4TestFile.object(name: "EELS Spectrum Image", dims: [4, 3, 16],
                                      axes: [half, half, DM4TestFile.Axis(origin: origin, scale: 0.5, units: "eV")], voltage: voltage)
        }
        for objects in [[Self.line(), cube(from: 4)], [cube(from: 4), Self.line()], [cube(from: -400), Self.line()], [Self.line(), cube(from: -400)]] {
            let loaded = try open(objects, named: "both.dm4")
            XCTAssertEqual([loaded.image.nx, loaded.image.ny, loaded.image.channels], [4, 3, 16])
            XCTAssertEqual(try XCTUnwrap(loaded.scanPixelSize), 0.5, accuracy: 1e-9)
            XCTAssertEqual(loaded.beamEnergyKeV, 80)
        }
        // The image's low loss starts at 4 eV and is stored behind its core loss; the line beside them holds 0 eV.
        for objects in [[Self.line(), cube(from: -400), cube(from: -8)], [cube(from: -8), Self.line(), cube(from: -400)]] {
            let loaded = try open(objects, named: "both.dm4")
            XCTAssertEqual([loaded.image.nx, loaded.image.ny], [4, 3])
            XCTAssertEqual(loaded.image.energyOffsetEV, 4, accuracy: 1e-9, "the image's own low loss, not its core loss")
            XCTAssertEqual(try XCTUnwrap(loaded.coreLoss).energyOffsetEV, 200, accuracy: 1e-9)
        }
        // What the image does not state is the line's.
        XCTAssertEqual(try open([cube(from: 4, voltage: nil), Self.line()], named: "both.dm4").beamEnergyKeV, 300)
    }

    /// A thickness map keeps the EELS signal of the spectra it came from (Zenodo 18016957). Red before: the EELS room took the file and
    /// refused it for its axes, and the Image room was never asked.
    func testAMapComputedFromSpectraOpensAsAnImage() throws {
        let um = DM4TestFile.Axis(origin: 0, scale: 0.005, units: "µm")
        let map = DM4TestFile.object(name: "EELS thickness", dims: [4, 3], axes: [um, um])
        let path = try DM4TestFile.write(DM4TestFile.file([map]), named: "thickness.dm4", for: self)
        let inventory = FileRouting.inventory(path: path)
        XCTAssertTrue(inventory.image)
        XCTAssertFalse(inventory.eelsSpectrumImage)
        let image = try ImageOpening.openNow(path: path)
        XCTAssertEqual([image.width, image.height], [4, 3])
        XCTAssertEqual(try XCTUnwrap(image.x).scale, 0.005, accuracy: 1e-9)
        XCTAssertEqual(image.y?.unit, "µm")

        // Beside the spectra it came from, the file goes to both rooms; beside a survey image, the image is the survey.
        let both = try DM4TestFile.write(DM4TestFile.file([Self.line(), map]), named: "both.dm4", for: self)
        XCTAssertTrue(FileRouting.inventory(path: both).image)
        XCTAssertTrue(FileRouting.inventory(path: both).eelsSpectrumImage)
        let survey = DM4TestFile.object(name: "HAADF", dims: [5, 5], axes: [Self.nm, Self.nm])
        let all = try DM4TestFile.write(DM4TestFile.file([map, survey]), named: "all.dm4", for: self)
        XCTAssertEqual(try ImageOpening.openNow(path: all).width, 5)
    }

    /// Red under: a cathodoluminescence or X-ray spectrum in eV opened as an energy loss.
    func testASpectrumOfAnotherSignalIsNotTakenForEELS() throws {
        guard case .group(let label, let parts) = DM4TestFile.object(name: "Spectrum 1", dims: [Int32(Self.channels)], axes: [Self.eV])
        else { return XCTFail("not an object") }
        for signal in ["X-ray", "CL"] {
            let tagged = DM4TestFile.Node.group(label, parts.map { part in
                guard case .group("ImageTags", let tags) = part else { return part }
                return .group("ImageTags", tags + [.group("Meta Data", [.text("Signal", signal)])])
            })
            XCTAssertThrowsError(try open([tagged], named: "other.dm4")) {
                XCTAssertEqual($0.localizedDescription, "other.dm4 holds no EELS spectrum or spectrum image.", signal)
            }
        }
    }
}
