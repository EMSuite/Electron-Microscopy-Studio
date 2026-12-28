//
//  LengthReadingTests.swift
//  A distance reads the same on the iPad (`LengthReading`, the shared words) and in the Mac's Image room (`MarkFormat.value`), and the grey
//  picture the iPad draws maps its window's edges to black and white.
//

import CoreGraphics
import ImagoCore
import TEMBase
import TEMCore
import TEMImages
import XCTest
@testable import EMStudio
import TEMSession

nonisolated final class LengthReadingTests: XCTestCase {
    func testTheSharedWordsAreTheMacRoomsWords() {
        let axes: [(AxisCalibration?, AxisCalibration?)] = [
            (AxisCalibration(scale: 0.0123, unit: "nm"), AxisCalibration(scale: 0.0123, unit: "nm")),
            (AxisCalibration(scale: 0.5, unit: "µm"), AxisCalibration(scale: 0.7, unit: "µm")),
            (AxisCalibration(scale: 0.9e-6, unit: "m"), AxisCalibration(scale: 1.1e-6, unit: "m")),
            (AxisCalibration(scale: 1.6e-10, unit: "m"), AxisCalibration(scale: 1.6e-10, unit: "m")),
            (AxisCalibration(scale: 0.02, unit: "1/nm"), AxisCalibration(scale: 0.02, unit: "1/nm")),
            (AxisCalibration(scale: 1, unit: "nm"), AxisCalibration(scale: 1, unit: "µm")),
            (AxisCalibration(scale: 1, unit: ""), AxisCalibration(scale: 1, unit: "")), (nil, nil),
        ]
        let ends = [(PixelPoint(x: 3.25, y: 4.5), PixelPoint(x: 903.75, y: 512)), (PixelPoint(x: -0.5, y: 0), PixelPoint(x: 1, y: 0.25))]
        for locale in [Locale(identifier: "en_US"), Locale(identifier: "de_DE")] {
            for (x, y) in axes {
                for (a, b) in ends {
                    XCTAssertEqual(LengthReading.words(from: a, to: b, x: x, y: y, locale: locale),
                                   MarkFormat.value(ImageMark(kind: .distance, points: [ImagePoint(x: a.x, y: a.y), ImagePoint(x: b.x, y: b.y)]), x: x, y: y, locale: locale))
                }
            }
        }
    }

    /// The iPad workflow played on a public file (Zenodo 10609594, EMSuite tools/runner/plans/ipad-image-workflow.json), done again with the
    /// Mac app's own open and its own words: the same size, the same pixel size and the same length for the line the iPad drew.
    func testAPublicDM4ReadsOnTheMacAsItDidOnTheIPad() throws {
        let path = RealDataFolder.path + "/public/zenodo-10609594/HAADF Image (SI Survey).dm4"
        try XCTSkipUnless(FileManager.default.fileExists(atPath: path), "zenodo-10609594 is not in the data folder ($MACEM_DATA)")
        let mac = try AppState.decode(URL(fileURLWithPath: path)).0
        let pad = ScanOnly.of(try DMImageReader.read(path: path), path: path)
        XCTAssertEqual([mac.width, mac.height], [256, 256])
        XCTAssertEqual(mac.x, pad.x)
        XCTAssertEqual(mac.y, pad.y)
        XCTAssertEqual(mac.pixels, pad.pixels)
        XCTAssertTrue(AppState.openedLine(mac).hasSuffix("256 × 256 px, \(UnitDisplay.pixelSize(try XCTUnwrap(mac.x).scale, unit: try XCTUnwrap(mac.x).unit).number) pm/px"), AppState.openedLine(mac))
        // The iPad's line, as its picture's accessibility value stated it.
        let line = ImageMark(kind: .distance, points: [ImagePoint(x: 76.26, y: 97.84), ImagePoint(x: 178.74, y: 165.25)])
        XCTAssertEqual(MarkFormat.value(line, x: mac.x, y: mac.y, locale: Locale(identifier: "de_DE")), "5,509 nm \u{00B7} 122,7 px")
    }

    /// An SEM picture opens as the scan alone on both, with the pixel size the microscope recorded: Zenodo 7497682's is 2560 × 1920 px with a databar.
    /// Red under: the iPad opened all 1920 rows, databar included.
    func testAPublicSEMPictureOpensAsTheSameScanOnBoth() throws {
        let path = RealDataFolder.path + "/sem-public/zenodo-7497682-ni-gain/backscatter_electron_image.tif"
        try XCTSkipUnless(FileManager.default.fileExists(atPath: path), "zenodo-7497682 is not in the data folder ($MACEM_DATA)")
        let mac = try AppState.decode(URL(fileURLWithPath: path)).0
        let pad = ScanOnly.of(try TIFFImageReader.read(path: path), path: path)
        XCTAssertLessThan(mac.height, 1920)
        XCTAssertEqual([pad.width, pad.height], [mac.width, mac.height])
        XCTAssertEqual(pad.x, mac.x)
        XCTAssertEqual(pad.y, mac.y)
        XCTAssertEqual(pad.pixels, mac.pixels)
    }

    func testTheGreyPictureRunsFromBlackToWhiteOverItsWindow() throws {
        let image = CalibratedImage(width: 5, height: 1, pixels: [-10, 0, 50, 100, .nan], x: nil, y: nil, fileName: "a", source: "", voltage: nil)
        XCTAssertEqual(GreyPicture.range(of: image), -10...100)
        let picture = try XCTUnwrap(GreyPicture.make(image, window: 0...100))
        let bytes = try XCTUnwrap(picture.dataProvider?.data) as Data
        XCTAssertEqual([UInt8](bytes), [0, 0, 128, 255, 0])
    }

    func testAutoLeavesOutOneHotPixel() throws {
        var pixels = (0..<10_000).map { Float($0 % 100) }
        pixels[5_000] = 1e6
        let image = CalibratedImage(width: 100, height: 100, pixels: pixels, x: nil, y: nil, fileName: "a", source: "", voltage: nil)
        let window = try XCTUnwrap(GreyPicture.autoWindow(of: image))
        XCTAssertEqual(window.lowerBound, 1, accuracy: 1)
        XCTAssertLessThanOrEqual(window.upperBound, 99)
    }
}
