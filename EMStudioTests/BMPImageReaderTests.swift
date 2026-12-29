//
//  BMPImageReaderTests.swift
//  A BMP opens on the Mac and the iPad, with the scale of the text file a Hitachi or JEOL SEM writes beside it (#1424). The files are
//  written here in the makers' own layout; FormatoKit's tests hold real ones.
//

import Foundation
import FormatoCore
import FormatoTIFF
import ImagoCore
import TEMBase
import TEMCore
import TEMImages
import TEMSession
import XCTest

nonisolated final class BMPImageReaderTests: XCTestCase {

    private static let width = 1280, height = 4
    private static func value(_ column: Int, _ row: Int) -> UInt8 { UInt8((column + 50 * row) % 251) }

    /// The text of a Hitachi SEM: 1280 pixels of 9.921875 nm at 10 000 times, 127 mm on the photograph.
    private static let hitachi = "[SemImageFile]\r\nInstructName=S-4800\r\nImageName=steel.bmp\r\nDataSize=1280x4\r\nPixelSize=9.921875\r\n"
        + "Magnification=10000\r\nAcceleratingVoltage=5000 Volt\r\nWorkingDistance=8100 um\r\n"

    private static func little(_ v: Int, _ n: Int) -> [UInt8] { (0..<n).map { UInt8(v >> (8 * $0) & 0xFF) } }

    /// An 8-bit bitmap with the grey ramp for a colour table, its rows bottom up, as these SEMs write it.
    private static func bitmap(bits: Int = 8) -> Data {
        let row = { (y: Int) -> [UInt8] in (0..<width).flatMap { [UInt8](repeating: value($0, y), count: bits / 8) } }
        let table: [UInt8] = bits == 8 ? (0..<256).flatMap { [UInt8($0), UInt8($0), UInt8($0), 0] } : []
        let start = 54 + table.count, pixels = (0..<height).reversed().flatMap(row)
        let header: [(value: Int, bytes: Int)] = [
            (0x4D42, 2), (start + pixels.count, 4), (0, 4), (start, 4),
            (40, 4), (width, 4), (height, 4), (1, 2), (bits, 2), (0, 4), (pixels.count, 4), (10_000, 4), (10_000, 4), (bits == 8 ? 256 : 0, 4), (0, 4),
        ]
        return Data(header.flatMap { little($0.value, $0.bytes) } + table + pixels)
    }

    /// A folder with `files`, and the path of the first.
    private func folder(_ files: (String, Data)...) throws -> String {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bmp-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        for (name, data) in files { try data.write(to: folder.appendingPathComponent(name)) }
        return folder.appendingPathComponent(files[0].0).path
    }

    /// Red before: "steel.bmp is a .bmp file. Electron Microscopy Studio opens …".
    func testABMPOpensWithTheScaleOfTheTextFileBesideIt() throws {
        let path = try folder(("steel.bmp", Self.bitmap()), ("steel.txt", Data(Self.hitachi.utf8)))
        XCTAssertEqual(FileRouting.inventory(path: path), FileInventory(image: true))
        let image = try ImageOpening.openNow(path: path)
        XCTAssertEqual([image.width, image.height], [Self.width, Self.height])
        XCTAssertEqual(image.stored, .uint8((0..<Self.height).flatMap { y in (0..<Self.width).map { Self.value($0, y) } }), "the top row first")
        XCTAssertEqual(image.x, AxisCalibration(scale: 9.921875, unit: "nm", origin: 0))
        XCTAssertEqual(image.y, image.x)
        XCTAssertTrue(image.source.contains("scale from the text file beside it"), image.source)
        XCTAssertFalse(image.notes.contains(PictureImageReader.Note.picture), "its scale is known")
        let recorded = AcquisitionMetadata.read(path: path)
        XCTAssertEqual(recorded.highTensionKV?.value, 5)
        XCTAssertEqual(recorded.magnification?.value, 10_000)
    }

    func testABMPAloneIsAPictureWithoutAScale() throws {
        for beside in [nil, Data("Notes on the sample".utf8)] {
            let path = try beside.map { try folder(("steel.BMP", Self.bitmap(bits: 24)), ("steel.txt", $0)) } ?? folder(("steel.BMP", Self.bitmap(bits: 24)))
            let image = try ImageOpening.openNow(path: path)
            XCTAssertNil(image.x)
            XCTAssertEqual(image.notes.first, PictureImageReader.Note.picture)
            XCTAssertEqual(image.value(at: Self.width + 3), Float(Self.value(3, 1)))
            XCTAssertTrue(AcquisitionMetadata.read(path: path).isEmpty)
        }
    }

    /// On an iPad the app may read the picked file alone, and is not told whether another lies beside it.
    func testATextFileTheAppMayNotReadIsNamed() {
        func closed(_ picture: String, _ answers: [String: Int32]) -> String? {
            SEMTextFile.closed(beside: URL(fileURLWithPath: "/scans/" + picture)) { answers[($0 as NSString).lastPathComponent] ?? ENOENT }
        }
        XCTAssertEqual(closed("steel.bmp", ["steel.txt": EPERM, "steel.TXT": EPERM]), "steel.txt")
        XCTAssertEqual(closed("STEEL.TIF", ["STEEL.txt": EPERM, "STEEL.TXT": EPERM]), "STEEL.TXT")
        XCTAssertEqual(closed("steel.tiff", ["steel.TXT": EACCES]), "steel.TXT")
        XCTAssertNil(closed("steel.bmp", [:]), "there is none")
        XCTAssertNil(closed("steel.bmp", ["steel.txt": 0, "steel.TXT": EPERM]), "it was read")
        XCTAssertNil(closed("steel.dm4", ["steel.txt": EPERM]), "no SEM writes this kind with a text file")
    }

    /// Red before: the picture opened without a scale and without a word about it.
    @MainActor func testAPictureKnowsThatItsTextFileIsClosed() async throws {
        XCTAssertNotEqual(geteuid(), 0, "root reads a mode-000 file; run this as a user")
        let path = try folder(("steel.bmp", Self.bitmap()), ("steel.txt", Data(Self.hitachi.utf8)))
        let text = (path as NSString).deletingPathExtension + ".txt"
        let request = ReadRequest(url: URL(fileURLWithPath: path), bookmark: nil)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: text)
        let closed = try await ImageFileReading.read(request)
        XCTAssertNil(closed.image.x)
        XCTAssertEqual(closed.closedScaleFile, "steel.txt")
        XCTAssertEqual(closed.image.notes, [PictureImageReader.Note.picture], "exports carry the notes, not advice for the screen")
        let sentence = try XCTUnwrap(ImageInfoFormat.closedScaleFile(closed.closedScaleFile, image: closed.image))
        XCTAssertTrue(sentence.contains("If there is a steel.txt"), sentence)
        let scale = try XCTUnwrap(HandScale(pixels: 100, length: 1, unit: "µm"))
        XCTAssertNil(ImageInfoFormat.closedScaleFile("steel.txt", image: closed.image.withHandScale(scale)), "it has a scale now")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: text)
        let opened = try await ImageFileReading.read(request)
        XCTAssertEqual(opened.image.x?.scale, 9.921875)
        XCTAssertNil(opened.closedScaleFile)
    }

    /// These SEMs save TIFF as well, with the same text file. Red before: the picture opened without a scale.
    func testATIFFWithoutAScaleTakesTheTextFilesToo() throws {
        let tiff = DatabarPicture.tiff([Float](repeating: 7, count: DatabarPicture.width * DatabarPicture.scanRows))
        let text = Self.hitachi.replacingOccurrences(of: "1280x4", with: "\(DatabarPicture.width)x\(DatabarPicture.scanRows)")
            .replacingOccurrences(of: "9.921875", with: "\(12_700.0 / Double(DatabarPicture.width))")
        let path = try folder(("steel.tif", tiff), ("steel.txt", Data(text.utf8)))
        let image = try ImageOpening.openNow(path: path)
        XCTAssertEqual(image.x?.unit, "nm")
        XCTAssertEqual(image.x?.scale ?? 0, 12_700 / Double(DatabarPicture.width), accuracy: 1e-9)
        XCTAssertEqual(AcquisitionMetadata.read(path: path).highTensionKV?.value, 5)
        let alone = try folder(("steel.tif", tiff))
        XCTAssertNil(try ImageOpening.openNow(path: alone).x)
    }

    func testADamagedBMPIsRefusedInWords() throws {
        let cut = try folder(("cut.bmp", Self.bitmap().dropLast(1)))
        XCTAssertThrowsError(try ImageOpening.openNow(path: cut)) {
            XCTAssertEqual($0.localizedDescription, "cut.bmp is not read: the file ends before its image does.")
        }
        let other = try folder(("note.bmp", Data("no picture".utf8)))
        XCTAssertThrowsError(try ImageOpening.openNow(path: other)) {
            XCTAssertEqual($0.localizedDescription, "note.bmp is not read: it is not a BMP file.")
        }
    }
}
