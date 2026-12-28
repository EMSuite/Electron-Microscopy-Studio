//
//  ImageFileTests.swift
//  The iPad's open (`ImageFile`) gives the scan the Mac app's own open gives, hands over the databar it cut off, and says why a file does
//  not open.
//

import Foundation
import ImagoCore
import TEMBase
import TEMCore
import TEMImages
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class ImageFileTests: XCTestCase {
    private func file(_ name: String, _ data: Data) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("image-file-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    /// Red under: the iPad opened the databar's rows as part of the scan, or cut them off without handing them over.
    func testAPictureWithADatabarOpensAsTheMacsScanAndCanBeMadeWholeAgain() throws {
        for top in [false, true] {
            let pixels = DatabarPicture.pixels(top: top)
            let url = try file("discs.tif", DatabarPicture.tiff(pixels))
            let mac = try AppState.decode(url).0
            let pad = try ImageFile.open(path: url.path)
            XCTAssertEqual(pad.scan, mac)
            XCTAssertEqual(pad.scan.pixels, DatabarPicture.scan())
            let databar = try XCTUnwrap(pad.databar)
            XCTAssertEqual(databar.rows, DatabarPicture.barRows)
            XCTAssertEqual(databar.whole(with: pad.scan).pixels, pixels)
        }
    }

    func testAPictureWithoutADatabarOpensWhole() throws {
        let url = try file("scan.TIF", DatabarPicture.tiff(DatabarPicture.scan()))
        let pad = try ImageFile.open(path: url.path)
        XCTAssertNil(pad.databar)
        XCTAssertEqual(pad.scan.pixels, DatabarPicture.scan())
    }

    func testAFileThatDoesNotOpenSaysWhy() throws {
        let broken = try file("broken.tif", Data("no image".utf8))
        XCTAssertThrowsError(try ImageFile.open(path: broken.path)) {
            XCTAssertEqual(ImageFile.words($0, file: "broken.tif"), "broken.tif could not be opened: it is not a TIFF file.")
        }
        XCTAssertThrowsError(try ImageFile.open(path: "/tmp/scan.emd")) {
            XCTAssertEqual(ImageFile.words($0, file: "scan.emd"), "scan.emd could not be opened: this kind of file is not read on iPad yet.")
        }
        XCTAssertEqual(ImageFile.words(TIFFImageReader.Refusal.multiPage, file: "stack.tif"),
                       "stack.tif could not be opened: it holds more than one page, and image stacks are not read on iPad yet.")
    }

    /// The iPad workflow played on a public file (Zenodo 10609594, EMSuite tools/runner/plans/ipad-image-workflow.json), done again with the
    /// Mac app's own open and its own words: the same size, the same pixel size and the same length for the line the iPad drew.
    func testAPublicDM4ReadsOnTheMacAsItDidOnTheIPad() throws {
        let path = RealDataFolder.path + "/public/zenodo-10609594/HAADF Image (SI Survey).dm4"
        try XCTSkipUnless(FileManager.default.fileExists(atPath: path), "zenodo-10609594 is not in the data folder ($MACEM_DATA)")
        let mac = try AppState.decode(URL(fileURLWithPath: path)).0
        let pad = try ImageFile.open(path: path).scan
        XCTAssertEqual([mac.width, mac.height], [256, 256])
        XCTAssertEqual(mac.x, pad.x)
        XCTAssertEqual(mac.y, pad.y)
        XCTAssertEqual(mac.pixels, pad.pixels)
        XCTAssertTrue(AppState.openedLine(mac).hasSuffix("256 × 256 px, \(UnitDisplay.pixelSize(try XCTUnwrap(mac.x).scale, unit: try XCTUnwrap(mac.x).unit).number) pm/px"), AppState.openedLine(mac))
        // The iPad's line, as its picture's accessibility value stated it.
        let line = ImageMark(kind: .distance, points: [ImagePoint(x: 76.26, y: 97.84), ImagePoint(x: 178.74, y: 165.25)])
        XCTAssertEqual(MarkFormat.value(line, x: mac.x, y: mac.y, locale: Locale(identifier: "de_DE")), "5,509 nm \u{00B7} 122,7 px")
    }

    /// An SEM picture of 2560 × 1920 px with a databar opens as the scan alone on both; this one records no pixel size (Zenodo 7497682).
    func testAPublicSEMPictureOpensAsTheSameScanOnBoth() throws {
        let path = RealDataFolder.path + "/sem-public/zenodo-7497682-ni-gain/backscatter_electron_image.tif"
        try XCTSkipUnless(FileManager.default.fileExists(atPath: path), "zenodo-7497682 is not in the data folder ($MACEM_DATA)")
        let mac = try AppState.decode(URL(fileURLWithPath: path)).0
        let pad = try ImageFile.open(path: path).scan
        XCTAssertLessThan(mac.height, 1920)
        XCTAssertEqual([pad.width, pad.height], [mac.width, mac.height])
        XCTAssertNil(mac.x)
        XCTAssertNil(pad.x)
        XCTAssertEqual(pad.pixels, mac.pixels)
    }
}
