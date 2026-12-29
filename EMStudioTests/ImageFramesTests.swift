//
//  ImageFramesTests.swift
//  A stack of images opens a frame at a time with its scale: a DigitalMicrograph image stack (#536) and a stack saved by Fiji in nm or µm
//  (#1424), read by the Mac app (`ImageStackSource`) and, its first frame, by the iPad app (`ImageFile`). The files are written here; the
//  reading of real ones against RosettaSciIO is FormatoKit's.
//

import Foundation
import FormatoCore
import ImagoCore
import TEMBase
import TEMCore
import TEMImages
import XCTest

nonisolated final class ImageFramesTests: XCTestCase {

    private static let nm = DM4TestFile.Axis(origin: 0, scale: 0.5, units: "nm")
    private static let seconds = DM4TestFile.Axis(origin: 0, scale: 0.1, units: "s")

    /// Frame `f` holds `100 f + pixel`.
    private static func planted(frames: Int, pixels: Int) -> [Int16] { (0..<frames).flatMap { f in (0..<pixels).map { Int16(100 * f + $0) } } }

    /// A stack of three 4 × 2 frames with a thumbnail before it, as GMS writes an in-situ series.
    private func series(named name: String = "in situ.dm4", voltage: Double? = 200_000, more: [DM4TestFile.Node] = []) throws -> String {
        try DM4TestFile.write(DM4TestFile.file([
            DM4TestFile.object(name: "Image Of run", dims: [8, 6], axes: [Self.nm, Self.nm], rgba: true),
            DM4TestFile.object(name: "In situ", dims: [4, 2, 3], axes: [Self.nm, Self.nm, Self.seconds],
                               pixels: Self.planted(frames: 3, pixels: 8), voltage: voltage),
        ] + more), named: name, for: self)
    }

    // MARK: DigitalMicrograph

    /// Red before: "in situ.dm4 holds no 2D image … Image stacks … in DM files … are not read yet."
    func testADMImageStackOpensAFrameAtATimeWithItsScale() throws {
        for name in ["in situ.dm4", "in situ.dm3"] {
            let path = try series(named: name)
            let stack = try XCTUnwrap(try ImageStackSource.open(path: path), name)
            XCTAssertEqual([stack.frameCount, stack.width, stack.height, stack.framesRead], [3, 4, 2, 0])
            XCTAssertEqual(stack.x, AxisCalibration(scale: 0.5, unit: "nm", origin: 0))
            XCTAssertEqual(stack.y, stack.x)
            XCTAssertEqual(stack.acquisition.highTensionKV?.value, 200, "said of every frame")
            for f in 0..<3 {
                let frame = try stack.frame(f)
                XCTAssertEqual(frame.pixels, (0..<8).map { Float(100 * f + $0) }, "frame \(f + 1)")
                XCTAssertEqual(frame.x, stack.x)
                XCTAssertEqual(frame.source, "ImageList.2 · In situ")
                XCTAssertEqual(frame.notes, ["frame \(f + 1) of 3"])
            }
            XCTAssertEqual(stack.framesRead, 3)
            XCTAssertThrowsError(try stack.frame(3))
            XCTAssertEqual(AcquisitionMetadata.read(path: path).highTensionKV?.value, 200)
            XCTAssertEqual(try ImageOpening.openNow(path: path), try stack.frame(0), "read as one image, it is the first frame")
        }
    }

    /// Red under: a stack taken before the image of the same file, which opened on the image before.
    func testAFileWithAnImageStillOpensOnTheImage() throws {
        let path = try series(more: [DM4TestFile.object(name: "HAADF", dims: [3, 2], axes: [Self.nm, Self.nm])])
        XCTAssertNil(try ImageStackSource.open(path: path))
        XCTAssertEqual(try ImageOpening.openNow(path: path).source, "ImageList.3 · HAADF")
    }

    /// A stack next to an EELS spectrum image goes to the Image room, the cube to the EELS room. Red before: the cube alone.
    func testAStackBesideASpectrumImageIsRoutedToBothRooms() throws {
        let eV = DM4TestFile.Axis(origin: 0, scale: 1, units: "eV")
        let cube = DM4TestFile.object(name: "EELS Spectrum Image", dims: [3, 2, 16], axes: [Self.nm, Self.nm, eV])
        let both = FileRouting.inventory(path: try series(more: [cube]))
        XCTAssertTrue(both.image)
        XCTAssertTrue(both.eelsSpectrumImage)
        let alone = FileRouting.inventory(path: try series())
        XCTAssertTrue(alone.image)
        XCTAssertFalse(alone.eelsSpectrumImage)
    }

    /// Red under: the kit's own words, which name neither the file nor what is wrong with it.
    func testAStackCutShortIsRefusedInWords() throws {
        // It names nine frames and holds the pixels of three.
        guard case .group(let label, let parts) = DM4TestFile.object(name: "In situ", dims: [4, 2, 3], axes: [Self.nm, Self.nm, Self.seconds])
        else { return XCTFail("not an object") }
        let damaged = DM4TestFile.Node.group(label, parts.map { part in
            guard case .group("ImageData", let data) = part else { return part }
            return .group("ImageData", data.map { tag in
                guard case .group("Dimensions", _) = tag else { return tag }
                return .group("Dimensions", [.int("", 4), .int("", 2), .int("", 9)])
            })
        })
        let path = try DM4TestFile.write(DM4TestFile.file([damaged]), named: "cut.dm4", for: self)
        XCTAssertThrowsError(try ImageStackSource.open(path: path)) {
            XCTAssertEqual($0.localizedDescription, "cut.dm4 is not read: the file ends before its image stack does.")
        }
        XCTAssertThrowsError(try ImageFile.open(path: path)) {
            XCTAssertEqual(ImageFile.words($0, file: "cut.dm4"), "cut.dm4 could not be opened: the file ends before its image stack does.")
        }
    }

    /// An open reads one frame of a stack, so the size rule counts one. Red under: the whole file counted (a 20 GB series refused).
    func testTheSizeRuleCountsOneFrame() throws {
        let path = try series()
        let size = try XCTUnwrap((try FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.uint64Value)
        XCTAssertEqual(RoomSizeRule.readBytes(path: path), size - 2 * 4 * 2 * 2, "two of the three frames of 4 × 2 int16 are read later")
    }

    // MARK: Fiji

    /// Red before: a stack in nm had no scale where a single picture had one.
    func testAFijiStackHasTheScaleItsUnitNames() throws {
        for (written, unit) in [("nm", "nm"), ("\\u00B5m", "\u{00B5}m"), ("micron", "\u{00B5}m"), ("1/nm", "1/nm")] {
            let path = try fijiStack(unit: written)
            let stack = try XCTUnwrap(try ImageStackSource.open(path: path), written)
            XCTAssertEqual(stack.frameCount, 3)
            for axis in [stack.x, stack.y] {
                XCTAssertEqual(axis?.unit, unit, written)
                XCTAssertEqual(axis?.scale ?? 0, 0.026, accuracy: 1e-9, written)
            }
            XCTAssertEqual(try stack.frame(2).pixels, (0..<8).map { Float(200 + $0) })
            XCTAssertEqual(try stack.frame(2).x, stack.x)
            let pad = try ImageFile.open(path: path)
            XCTAssertEqual(pad.scan.x, stack.x, "the iPad's first frame has it too")
        }
        XCTAssertNil(try XCTUnwrap(try ImageStackSource.open(path: try fijiStack(unit: "pixel"))).x, "no unit, no scale")
        XCTAssertNil(try XCTUnwrap(try ImageStackSource.open(path: try fijiStack(unit: "nm", resolutionUnit: 2))).x,
                     "an editor wrote its print size over the scale")
    }

    // MARK: iPad

    /// Red before: "stack.tif could not be opened: it holds more than one page, and image stacks are not read on iPad yet."
    func testTheIPadShowsTheFirstFrameAndSaysSo() throws {
        for path in [try series(), try fijiStack(unit: "nm")] {
            let pad = try ImageFile.open(path: path)
            let first = try XCTUnwrap(try ImageStackSource.open(path: path)).frame(0)
            XCTAssertEqual(pad.scan.pixels, first.pixels)
            XCTAssertEqual(pad.scan.x, first.x)
            XCTAssertEqual(pad.scan.notes, ["frame 1 of 3", ImageFile.firstFrameNote])
            XCTAssertNil(pad.databar)
        }
    }

    /// Three 4 × 2 pages of 8 bits as ImageJ's TiffEncoder writes them: big-endian, one directory a page, the unit in the description and
    /// the pixels per unit in the resolution tags. Pixel `i` of page `p` holds `100 p + i`, 0.026 units wide.
    private func fijiStack(unit: String, resolutionUnit: Int = 1) throws -> String {
        func big(_ v: Int, _ n: Int) -> [UInt8] { (0..<n).map { UInt8(v >> (8 * (n - 1 - $0)) & 0xFF) } }
        let text = Array("ImageJ=1.54f\nimages=3\nslices=3\nunit=\(unit)\nloop=false\n\0".utf8)
        let shared = 8, resolution = shared + text.count + text.count % 2, pixels = resolution + 8, directories = pixels + 24
        let directoryBytes = 2 + 12 * 12 + 4
        var file: [UInt8] = [0x4D, 0x4D] + big(42, 2) + big(directories, 4) + text + [UInt8](repeating: 0, count: text.count % 2)
        file += big(1_000_000, 4) + big(26_000, 4)
        for page in 0..<3 { file += (0..<8).map { UInt8(100 * page + $0) } }
        for page in 0..<3 {
            let short = { (tag: Int, value: Int) in big(tag, 2) + big(3, 2) + big(1, 4) + big(value, 2) + [0, 0] }
            let long = { (tag: Int, value: Int) in big(tag, 2) + big(4, 2) + big(1, 4) + big(value, 4) }
            file += big(12, 2) + short(256, 4) + short(257, 2) + short(258, 8) + short(259, 1) + short(262, 1)
            file += big(270, 2) + big(2, 2) + big(text.count, 4) + big(shared, 4)
            file += long(273, pixels + 8 * page) + short(278, 2) + long(279, 8)
            file += [282, 283].flatMap { big($0, 2) + big(5, 2) + big(1, 4) + big(resolution, 4) }
            file += short(296, resolutionUnit) + big(page == 2 ? 0 : directories + directoryBytes * (page + 1), 4)
        }
        return try DM4TestFile.write(Data(file), named: "stack.tif", for: self)
    }
}
