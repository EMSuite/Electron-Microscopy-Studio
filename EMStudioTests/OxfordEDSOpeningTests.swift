//
//  OxfordEDSOpeningTests.swift
//  An Oxford `.h5oina`'s EDS part at the app's doors (#521). FormatoKit reads it and holds it to the H5OINA specification; here its spectra
//  open in the EDS room with their counts, energy axis, step, beam and detector, beside the EBSD map of the same file in Maps.
//  Red before: a file of EDS alone was refused, and of a file of both only the EBSD part opened.
//

import FormatoEBSD
import Foundation
import SpectroCore
import TEMCore
import TEMSEM
import XCTest
@testable import EMStudio

nonisolated final class OxfordEDSOpeningTests: XCTestCase {
    private static func fixture(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/" + name)
    }

    /// Mutation: keV and eV exchanged, radians taken as degrees, rows and columns exchanged, a count lost.
    func testTheSpectrumImageOpensInTheEDSRoom() throws {
        let url = Self.fixture("h5oina-eds-spectrum.h5oina")
        XCTAssertEqual(FileRouting.inventory(path: url.path), FileInventory(edsSpectrumImage: true))
        XCTAssertTrue(EDXOpening.isSpectrumImage(at: url))
        let loaded = try EDXOpening.open(url: url)
        XCTAssertEqual(loaded.nx, 4); XCTAssertEqual(loaded.ny, 3); XCTAssertEqual(loaded.channels, 32)
        XCTAssertEqual(loaded.sum(mask: nil), [55, 58, 61, 64, 56, 605, 62, 65, 57, 60, 63, 55, 58, 61, 64, 56,
                                               59, 62, 65, 57, 60, 63, 55, 58, 61, 64, 56, 59, 62, 65, 57, 60])
        XCTAssertEqual(loaded.metadata.energyOffsetEV, -20.5)
        XCTAssertEqual(loaded.metadata.energyDispersionEV, 10)
        XCTAssertEqual(loaded.energyAxis.offset, -0.0205, accuracy: 1e-15)
        XCTAssertEqual(loaded.energyAxis.scale, 0.01, accuracy: 1e-15)
        XCTAssertEqual(loaded.metadata.scanPixelSize, 0.5)
        XCTAssertEqual(loaded.metadata.scanPixelUnit, "µm")
        XCTAssertEqual(loaded.metadata.beamEnergyKeV, 15)
        XCTAssertEqual(loaded.metadata.instrument, "Oxford AZtec (SEM)")
        XCTAssertTrue(SEMEDSOpening.isSEM(loaded.metadata), "line intensities only, as exspy gives for an SEM spectrum")
        let detector = try XCTUnwrap(loaded.metadata.detectors.first)
        XCTAssertEqual(detector.name, "Xmax")
        XCTAssertEqual(try XCTUnwrap(detector.elevationDegrees), 0.5 * 180 / .pi, accuracy: 1e-12)
        // Σ (0.5 + i/32) and Σ (0.625 + i/32) over the 12 pixels.
        XCTAssertEqual(try XCTUnwrap(detector.liveTime), 8.0625, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(detector.realTime), 9.5625, accuracy: 1e-12)
    }

    /// A file of both: the map for Maps and the first detector's line scan for the EDS room; the map is where the Open lands. Mutation: either part dropped.
    func testAFileOfEBSDAndEDSOpensInBothRooms() throws {
        let url = Self.fixture("h5oina-eds-ebsd.h5oina")
        let found = FileRouting.inventory(path: url.path)
        XCTAssertEqual(found, FileInventory(edsSpectrumImage: true, orientationMap: true))
        XCTAssertEqual(found.landing, .maps)
        let loaded = try EDXOpening.open(url: url)
        XCTAssertEqual(loaded.nx, 5); XCTAssertEqual(loaded.ny, 1)
        XCTAssertEqual(loaded.sum(mask: nil), [20, 24, 28, 32, 25, 228, 22, 26, 30, 23, 27, 20, 24, 28, 32, 25])
    }

    /// Too large for the Mac: refused before a spectrum is read, in words that say the EBSD part opens (#1375). Red before: read whatever
    /// its size, with three copies in memory at once.
    func testASpectrumImageTooLargeForTheMacIsRefusedInWords() throws {
        let url = Self.fixture("h5oina-eds-spectrum.h5oina")   // 4 x 3 x 32 counts, 1536 bytes
        XCTAssertNoThrow(try OxfordEDSOpening.open(url: url, physicalMemory: 4 * 1536))
        XCTAssertThrowsError(try OxfordEDSOpening.open(url: url, physicalMemory: 4 * 1536 - 4)) { error in
            let text = (error as? EBSDReadError)?.text ?? ""
            XCTAssertTrue(text.contains("too large") && text.contains("open without it"), text)
        }
    }

    /// Element maps alone hold no spectrum: refused in words, no spectrum made up from them.
    func testElementMapsAloneAreRefused() {
        let url = Self.fixture("h5oina-eds-maps.h5oina")
        XCTAssertFalse(EDXOpening.isSpectrumImage(at: url))
        XCTAssertThrowsError(try EDXOpening.open(url: url)) { error in
            XCTAssertEqual((error as? EBSDReadError)?.text,
                           "h5oina-eds-maps.h5oina holds no EDS spectra: the EDS room fits spectra, and element maps alone have none.")
        }
    }
}
