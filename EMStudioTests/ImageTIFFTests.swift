//
//  ImageTIFFTests.swift
//  The TIFF export read back by the app's own readers: the values and the bit depth exactly, the scale to 1e-12 of itself, the methods
//  text, a series frame by frame. The same files were read with tifffile 2026.10.15 and RosettaSciIO 0.15.0, HyperSpy's reader, when this
//  was written (`docs/parity.md`).
//

import XCTest
import FormatoCore
import ImagoCore
import ShellExport
import TEMCore

nonisolated final class ImageTIFFTests: XCTestCase {
    private let header = ImageTIFF.Header(software: "Electron Microscopy Studio 1.0 (1)")

    private func scratch() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ImageTIFFTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    private static func image(_ stored: StoredPixels, x: AxisCalibration? = nil, y: AxisCalibration? = nil) -> CalibratedImage {
        CalibratedImage(width: 5, height: 3, stored: stored, x: x, y: y, fileName: "a.dm4", source: "", voltage: nil)
    }

    private func assertAxis(_ got: AxisCalibration?, _ expected: AxisCalibration?, line: UInt = #line) {
        guard let got, let expected else { return XCTAssertEqual(got, expected, line: line) }
        XCTAssertEqual(got.unit, expected.unit, line: line)
        XCTAssertEqual(got.scale, expected.scale, accuracy: expected.scale * 1e-12, line: line)
        XCTAssertEqual(got.origin, expected.origin, accuracy: 1e-9, line: line)
    }

    func testValuesAndBitDepthComeBack() throws {
        let stored: [StoredPixels] = [.uint8((0..<15).map { UInt8($0 * 17) }), .uint16((0..<15).map { UInt16($0 * 4681) }),
                                      .float32((0..<15).map { Float($0) * -1.25e7 + 0.1 })]
        for pixels in stored {
            let data = try ImageTIFF.data(Self.image(pixels), header: header)
            let back = try TIFFImageReader.read(data: data, fileName: "a.tif")
            XCTAssertEqual(back.stored.bytesPerPixel, pixels.bytesPerPixel)
            XCTAssertEqual(back.pixels, pixels.floats())
            XCTAssertNil(back.x, "no calibration is made up")
            XCTAssertNil(ImageTIFF.info(in: data))
        }
    }

    func testTheScaleComesBack() throws {
        func axis(_ scale: Double, _ unit: String, _ origin: Double = 0) -> AxisCalibration { AxisCalibration(scale: scale, unit: unit, origin: origin) }
        let cases: [(AxisCalibration, AxisCalibration, AxisCalibration, AxisCalibration)] = [
            (axis(0.0446179, "nm"), axis(0.0446179, "nm"), axis(0.0446179, "nm"), axis(0.0446179, "nm")),
            // Velox states metres; the file states nm, or µm from 1 µm a pixel.
            (axis(1.2345e-11, "m"), axis(1.2345e-11, "m"), axis(0.012345, "nm"), axis(0.012345, "nm")),
            (axis(2.5e-6, "m"), axis(2.5e-6, "m"), axis(2.5, "µm"), axis(2.5, "µm")),
            (axis(0.31, "µm"), axis(0.29, "µm"), axis(0.31, "µm"), axis(0.29, "µm")),
            (axis(0.5, "Å"), axis(0.5, "Å"), axis(0.5, "Å"), axis(0.5, "Å")),
            // A pattern with its centre, the unit in the text a TIFF can hold.
            (axis(0.02, "nm⁻¹", 2), axis(0.02, "nm⁻¹", 1.5), axis(0.02, "1/nm", 2), axis(0.02, "1/nm", 1.5)),
            // Axes of two units: Gatan's tags alone say it.
            (axis(0.5, "nm"), axis(2, "s"), axis(0.5, "nm"), axis(2, "s")),
        ]
        for (x, y, statedX, statedY) in cases {
            let back = try TIFFImageReader.read(data: ImageTIFF.data(Self.image(.uint8(Array(0..<15)), x: x, y: y), header: header), fileName: "a.tif")
            assertAxis(back.x, statedX)
            assertAxis(back.y, statedY)
        }
        let one = try TIFFImageReader.read(data: ImageTIFF.data(Self.image(.uint8(Array(0..<15)), x: axis(0.5, "nm")), header: header), fileName: "a.tif")
        assertAxis(one.x, axis(0.5, "nm"))
        XCTAssertNil(one.y)
    }

    /// The methods record travels in the file ("Image > Show Info" in ImageJ) and reads back as it was.
    func testTheMethodsRecordComesBack() throws {
        let record = MethodsRecord(app: .init(name: "Electron Microscopy Studio", version: "1.0"), room: "image", exportKind: "image-tiff", kits: [],
                                   steps: [.init(name: "Turned 90° left", method: "pixels moved, µm kept")])
        var header = header
        header.info = try record.json()
        let data = try ImageTIFF.data(Self.image(.uint16(Array(0..<15))), header: header)
        XCTAssertEqual(try ImageTIFF.info(in: data).map { try MethodsRecord.decode($0) }, record)
        XCTAssertNil(ImageTIFF.info(in: Data()))
        XCTAssertNil(ImageTIFF.info(in: data.prefix(40)))
    }

    func testASeriesComesBackFrameByFrame() throws {
        let directory = try scratch(), url = directory.appendingPathComponent("series.tif")
        let axis = AxisCalibration(scale: 0.2, unit: "nm")
        let frames = ImageTIFF.Frames(count: 4) { k in Self.image(.uint16((0..<15).map { UInt16($0 + 100 * k) }), x: axis, y: axis) }
        try ImageTIFF.write(frames, header: header, to: url)
        let stack = try XCTUnwrap(ImageStackSource.open(path: url.path))
        XCTAssertEqual([stack.frameCount, stack.width, stack.height], [4, 5, 3])
        assertAxis(stack.x, axis)
        for k in 0..<4 { XCTAssertEqual(try stack.frame(k).stored, .uint16((0..<15).map { UInt16($0 + 100 * k) })) }
    }

    /// Whatever stops an export, the file that was there stays, and nothing is left beside it.
    func testAStoppedExportLeavesTheOldFile() async throws {
        let directory = try scratch(), url = directory.appendingPathComponent("series.tif")
        try Data("old".utf8).write(to: url)
        let small = Self.image(.uint8(Array(0..<15))), other = Self.image(.uint16(Array(0..<15))), header = header
        XCTAssertThrowsError(try ImageTIFF.write(.init(count: 2) { $0 == 0 ? small : other }, header: header, to: url)) {
            XCTAssertEqual($0 as? ImageTIFF.Refusal, .frameDiffers(frame: 2))
        }
        let task = Task {
            try ImageTIFF.write(.init(count: 3) { _ in small }, header: header, to: url) { _ in withUnsafeCurrentTask { $0?.cancel() } }
        }
        do {
            try await task.value
            XCTFail("a cancelled export finished")
        } catch is CancellationError {}
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "old")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["series.tif"])
        XCTAssertThrowsError(try ImageTIFF.write(.init(count: 0) { _ in small }, header: header, to: url))
        // One image of 32768 × 32768 numbers of 4 bytes is past what a tag holds.
        XCTAssertThrowsError(try ImageTIFF.pixelBytes(page: 32768 * 32768 * 4, count: 1)) { XCTAssertEqual($0 as? ImageTIFF.Refusal, .tooLarge(bytes: 1 << 32)) }
        XCTAssertEqual(try ImageTIFF.pixelBytes(page: 32768 * 32767 * 4, count: 1), 32768 * 32767 * 4)
        // 300 million frames of 15 pixels: refused before a byte is written.
        XCTAssertThrowsError(try ImageTIFF.write(.init(count: 300_000_000) { _ in small }, header: header, to: url)) {
            guard case ImageTIFF.Refusal.tooLarge = $0 else { return XCTFail("\($0)") }
        }
    }

    /// The refusal is read on screen, so its numbers have the reader's decimal mark.
    func testTheRefusalHasTheReadersDecimalMark() {
        let refusal = ImageTIFF.Refusal.tooLarge(bytes: 5_100_000_000)
        UnitDisplay.$asked.withValue(Locale(identifier: "de_DE")) {
            XCTAssertTrue(refusal.localizedDescription.hasPrefix("The TIFF would be 5,1 GB; a TIFF holds at most 4,2 GB."), refusal.localizedDescription)
        }
    }
}
