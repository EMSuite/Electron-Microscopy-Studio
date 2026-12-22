//
//  SEMEDSMapReaderTests.swift
//  The SEM-EDS files (Bruker `.bcf`/`.spx`, EDAX `.spd`/`.lsd`/`.spc`, JEOL `.pts`/`.eds`/`.img`) at the app's doors. FormatoKit reads
//  them and holds them exact to RosettaSciIO 0.15.0 (`FormatoEDS` and its bundles, #853); here a .bcf, .spd, .lsd, .pts and .spx open in
//  the EDS room with their counts, energy axis, scan image and metadata, a JEOL .img opens in the Image room, and FileRouting sends
//  each to its room.
//

import Foundation
import ImagoCore
import SpectroCore
import TEMCore
import XCTest

nonisolated final class SEMEDSMapReaderTests: XCTestCase {

    static func fixture(_ path: String) -> URL { SEMParityReference.fixturesRoot.appendingPathComponent("rsciio/" + path) }

    /// A .bcf opens in the EDS room as its 2048-channel map with the image recorded on its grid as the scan image, keV axis in eV,
    /// pixel size in µm, the beam energy and the detector. Mutation: the scan image left out; the energy offset not scaled to eV.
    func testABrukerMapOpensInTheEDSRoomWithItsScanImage() throws {
        let url = Self.fixture("bruker/P45_the_default_job.bcf")
        let loaded = try EDXOpening.open(url: url)
        XCTAssertEqual(loaded.nx, 100); XCTAssertEqual(loaded.ny, 75); XCTAssertEqual(loaded.channels, 2048)
        XCTAssertEqual(loaded.metadata.energyOffsetEV, -0.472397235 * 1000, accuracy: 1e-9)
        XCTAssertEqual(loaded.metadata.energyDispersionEV, 0.010001 * 1000, accuracy: 1e-12)
        XCTAssertEqual(loaded.metadata.beamEnergyKeV, 20)
        XCTAssertEqual(loaded.metadata.scanPixelUnit, "µm")
        XCTAssertEqual(loaded.metadata.detectors.first?.name, "XFlash 6|10")
        XCTAssertEqual(loaded.scanImage?.count, 7500, "the BSE image on the scan grid")
        XCTAssertEqual(loaded.sum(mask: nil).reduce(0, +), 165_941, "every count of rsciio's map")
        XCTAssertEqual(FileRouting.inventory(path: url.path).landing, .eds)
    }

    /// An EDAX map opens with the .spc's calibration; without the .spc beside it the room refuses it in words.
    func testAnEDAXMapOpensWithItsSPCAndIsRefusedWithoutIt() throws {
        let url = Self.fixture("edax/spd_map_crop8.spd")
        let loaded = try EDXOpening.open(url: url)
        XCTAssertEqual(loaded.channels, 2500)
        XCTAssertEqual(loaded.metadata.energyDispersionEV, 5, accuracy: 1e-12)
        XCTAssertEqual(loaded.metadata.beamEnergyKeV, 22)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let alone = folder.appendingPathComponent("alone.spd")
        try FileManager.default.copyItem(at: url, to: alone)
        XCTAssertThrowsError(try EDXOpening.open(url: alone)) { error in
            XCTAssertTrue((error as? EDSReadError)?.text.contains(".spc") ?? false, "\(error)")
        }
    }

    /// `names` from the committed EDAX fixtures, copied into a fresh temporary folder that is removed after the test.
    private func copyEDAX(_ names: [String]) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("edax-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        for name in names { try FileManager.default.copyItem(at: Self.fixture("edax/" + name), to: folder.appendingPathComponent(name)) }
        return folder
    }

    /// `url` made mode 000 until the test ends: this process may not read it, as the sandboxed app may not read a companion it
    /// was not given.
    private func makeUnreadable(_ url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path) }
        XCTAssertFalse(FileManager.default.isReadableFile(atPath: url.path), "root reads a mode-000 file; run this as a user")
    }

    /// An .ipr beside an EDAX map that is there but cannot be read is left out as a missing one is, with the kit's note: the map
    /// opens with the same counts and the .spc's energy axis, and the EDS room shows it in pixels. Mutation: the kit's "" for no unit
    /// taken as a unit, which gives the room a scale of one.
    func testAnEDAXMapWhoseIPRCannotBeReadOpensWithoutItsPixelSize() throws {
        let folder = try copyEDAX(["spd_map_crop8.spd", "spd_map_crop8.spc", "Live Map 2_Img.ipr"])
        let map = folder.appendingPathComponent("spd_map_crop8.spd")
        let calibrated = try EDXOpening.open(url: map)
        XCTAssertEqual(calibrated.metadata.scanPixelUnit, "\u{B5}m")
        try makeUnreadable(folder.appendingPathComponent("Live Map 2_Img.ipr"))
        XCTAssertEqual(try EDSReader.read(url: map).notes,
                       ["Live Map 2_Img.ipr beside spd_map_crop8.spd could not be read: the map has no pixel size."])
        let loaded = try EDXOpening.open(url: map)
        XCTAssertNil(loaded.metadata.scanPixelUnit)
        XCTAssertNil(loaded.metadata.scanPixelSize)
        XCTAssertEqual(loaded.metadata.energyDispersionEV, 5, accuracy: 1e-12)
        XCTAssertEqual(loaded.sum(mask: nil), calibrated.sum(mask: nil), "the same counts")
    }

    /// An EDAX line scan opens as one row of pixels, their distance from the .csv beside it. Mutation: the energy axis taken for x.
    func testAnEDAXLineScanOpensAsOneRowWithItsDistances() throws {
        let loaded = try EDXOpening.open(url: Self.fixture("edax/line_scan_crop.lsd"))
        XCTAssertEqual(loaded.ny, 1)
        XCTAssertEqual(loaded.nx, 3)
        XCTAssertEqual(loaded.metadata.scanPixelUnit, "nm")
        XCTAssertEqual(loaded.metadata.scanPixelSize, 212)
    }

    /// A JEOL .pts opens as its 512 x 512 x 4096 map, held sparse; the S(T)EM image of a stream that has one is the scan image.
    func testAJEOLMapOpensSparseWithItsSTEMImage() throws {
        let loaded = try EDXOpening.open(url: Self.fixture("jeol/View000_0000006_4frames.pts"))
        XCTAssertEqual(loaded.nx, 512); XCTAssertEqual(loaded.channels, 4096)
        XCTAssertNil(loaded.scanImage, "this stream holds no image")
        let cube = try XCTUnwrap(loaded.image as? EDSSparseSpectrumImage)
        XCTAssertLessThan(cube.counts.count, 100_000, "only the recorded X-rays are held")
        let withImage = try EDXOpening.open(url: Self.fixture("jeol/InvalidFrame/Dummy-Data_0000015.pts"))
        XCTAssertEqual(withImage.scanImage?.count, 64 * 64)
    }

    /// Single spectra open as one pixel: a Bruker .spx, an EDAX .spc, a JEOL .eds.
    func testSingleSpectraOpenAsOnePixel() throws {
        for (path, channels) in [("bruker/bruker_nano.spx", 4096), ("edax/single_spect.spc", 4096), ("jeol/met03.EDS", 2048)] {
            let url = Self.fixture(path)
            XCTAssertTrue(FileRouting.inventory(path: url.path).singleSpectrum, path)
            let loaded = try EDXOpening.open(url: url)
            XCTAssertEqual(loaded.nx * loaded.ny, 1, path)
            XCTAssertEqual(loaded.channels, channels, path)
        }
    }

    /// The mode rsciio reads decides whether the room may give a composition (review 2026-11-26): an SEM map or spectrum from every
    /// vendor is SEM; Bruker's TEM file, its M6 Jetstream spectrum and the JEOL fixtures (200 kV) are TEM. Red before: no `isSEM`; only an SEM `.hspy` was marked.
    func testTheFilesModeSaysSEMAsRsciioReadsIt() throws {
        let sem = ["bruker/P45_the_default_job.bcf", "bruker/bruker_nano.spx", "edax/spd_map_crop8.spd", "edax/single_spect.spc"]
        for path in sem { XCTAssertTrue(SEMEDSOpening.isSEM(try EDXOpening.open(url: Self.fixture(path)).metadata), path) }
        for path in ["bruker/test_TEM.bcf", "bruker/bruker_m6_jetstream_file_example.spx", "jeol/View000_0000006_4frames.pts",
                     "jeol/met03.EDS"] {
            XCTAssertFalse(SEMEDSOpening.isSEM(try EDXOpening.open(url: Self.fixture(path)).metadata), path)
        }
    }

    /// A JEOL image opens in the Image room with its µm per pixel.
    func testAJEOLImageOpensInTheImageRoom() throws {
        let url = Self.fixture("jeol/InvalidFrame/Dummy-Data_0000000.img")
        XCTAssertEqual(FileRouting.inventory(path: url.path).landing, .image)
        let image = try ImageOpening.openNow(path: url.path)
        XCTAssertEqual(image.width, 256)
        XCTAssertEqual(image.x?.unit, "µm")
    }
}
