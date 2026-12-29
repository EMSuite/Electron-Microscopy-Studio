//
//  NPYImageReaderTests.swift
//  A NumPy array opens as an image, or as a series one frame at a time, on the Mac and the iPad; an array that is neither is refused in
//  words. The files are written here as `numpy.save` lays them out; FormatoKit's tests hold real ones and the values against NumPy.
//

import Foundation
import FormatoCore
import ImagoCore
import TEMBase
import TEMCore
import TEMImages
import XCTest

nonisolated final class NPYImageReaderTests: XCTestCase {

    /// An array file of format 1.0 with `values` as they lie in the file.
    private func file<T>(_ name: String, _ shape: [Int], _ values: [T], type: String, fortran: Bool = false) throws -> String {
        let tuple = shape.map(String.init).joined(separator: ", ") + (shape.count == 1 ? "," : "")
        var header = "{'descr': '\(type)', 'fortran_order': \(fortran ? "True" : "False"), 'shape': (\(tuple)), }"
        header += String(repeating: " ", count: 63 - (10 + header.utf8.count) % 64) + "\n"
        let start: [UInt8] = [0x93] + Array("NUMPY".utf8) + [1, 0, UInt8(header.utf8.count & 0xFF), UInt8(header.utf8.count >> 8)]
        return try DM4TestFile.write(Data(start) + Data(header.utf8) + values.withUnsafeBytes { Data($0) }, named: name, for: self)
    }

    private static func ramp(_ count: Int) -> [UInt16] { (0..<count).map { UInt16($0) } }

    private func refusal(_ path: String) -> String? { FileRouting.inventory(path: path).refusal }

    // MARK: One image

    /// Red before: "map.npy is a .npy file. Electron Microscopy Studio opens …".
    func testAnArrayOfTwoDimensionsOpensAsAnImageWithoutAScale() throws {
        let path = try file("map.npy", [2, 3], [1.5, -2, .nan, 4, 5, 6] as [Double], type: "<f8")
        XCTAssertEqual(FileRouting.inventory(path: path), FileInventory(image: true))
        XCTAssertNil(try ImageStackSource.open(path: path), "one image is no stack")
        let image = try ImageOpening.openNow(path: path)
        XCTAssertEqual([image.width, image.height], [3, 2])
        XCTAssertEqual(Array(image.pixels.prefix(2)) + image.pixels.suffix(3), [1.5, -2, 4, 5, 6])
        XCTAssertTrue(image.pixels[2].isNaN, "a gap in a map stays one")
        XCTAssertNil(image.x)
        XCTAssertNil(image.y)
        XCTAssertEqual(image.notes, [NPYImageReader.Note.noScale])
        XCTAssertTrue(AcquisitionMetadata.read(path: path).isEmpty)
        XCTAssertEqual(try ImageFile.open(path: path).scan.notes, image.notes, "the iPad opens it too")
    }

    func testCountsKeepTheirStoredDepth() throws {
        XCTAssertEqual(try ImageOpening.openNow(path: try file("a.npy", [2, 3], Self.ramp(6), type: "<u2")).stored, .uint16(Self.ramp(6)))
        XCTAssertEqual(try ImageOpening.openNow(path: try file("b.NPY", [2, 2], [7, 0, 255, 1] as [UInt8], type: "|u1")).stored, .uint8([7, 0, 255, 1]))
    }

    /// Dimensions of length 1 say nothing: a script leaves them where it took one frame out of a series.
    func testDimensionsOfLengthOneAreLeftOut() throws {
        for shape in [[1, 2, 3], [2, 3, 1], [1, 1, 2, 3], [2, 1, 3]] {
            let image = try ImageOpening.openNow(path: try file("one.npy", shape, Self.ramp(6), type: "<u2"))
            XCTAssertEqual([image.width, image.height], [3, 2], "\(shape)")
            XCTAssertEqual(image.stored, .uint16(Self.ramp(6)), "\(shape)")
        }
    }

    /// In Fortran order the first index runs fastest. NumPy gives [[0, 2, 4], [1, 3, 5]] for these values, with or without a dimension of 1.
    func testAnImageInFortranOrderStandsAsNumPyGivesIt() throws {
        for shape in [[2, 3], [1, 2, 3], [2, 3, 1]] {
            let image = try ImageOpening.openNow(path: try file("f.npy", shape, Self.ramp(6), type: "<u2", fortran: true))
            XCTAssertEqual([image.width, image.height], [3, 2], "\(shape)")
            XCTAssertEqual(image.stored, .uint16([0, 2, 4, 1, 3, 5]), "\(shape)")
        }
    }

    // MARK: A series

    /// Red before: the file did not open.
    func testAnArrayOfThreeDimensionsOpensAFrameAtATime() throws {
        let path = try file("series.npy", [5, 2, 6], Self.ramp(60), type: "<u2")
        let stack = try XCTUnwrap(try ImageStackSource.open(path: path))
        XCTAssertEqual([stack.frameCount, stack.width, stack.height, stack.framesRead], [5, 6, 2, 0])
        XCTAssertEqual(try stack.frame(3).stored, .uint16(Array(Self.ramp(60)[36..<48])))
        XCTAssertEqual(try stack.frame(3).notes, ["frame 4 of 5", NPYImageReader.Note.noScale])
        XCTAssertEqual(try ImageOpening.openNow(path: path).notes.first, "frame 1 of 5")
        XCTAssertEqual(try ImageFile.open(path: path).scan.notes.last, ImageFile.firstFrameNote)
        let size = try XCTUnwrap((try FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.uint64Value)
        XCTAssertEqual(RoomSizeRule.readBytes(path: path), size / 5, "an open reads one frame")
    }

    /// The frames of a series in Fortran order are in the last dimension, each in one piece in the file.
    func testASeriesInFortranOrderHasItsFramesLast() throws {
        let stack = try XCTUnwrap(try ImageStackSource.open(path: try file("f.npy", [6, 2, 5], Self.ramp(60), type: "<u2", fortran: true)))
        XCTAssertEqual([stack.frameCount, stack.width, stack.height], [5, 6, 2])
        XCTAssertEqual(try stack.frame(1).stored, .uint16(Array(Self.ramp(60)[12..<24])))
        XCTAssertEqual(try stack.frame(1).notes.last, NPYImageReader.Note.framesLast)
    }

    // MARK: Refusals

    func testAnArrayThatIsNoImageIsRefusedForWhatItIs() throws {
        XCTAssertEqual(refusal(try file("scan.npy", [2, 2, 3, 4], Self.ramp(48), type: "<u2")),
                       "scan.npy is not read: it is a 4D-STEM scan (2 × 2 × 3 × 4); open it in 4DSTEM Studio.")
        XCTAssertEqual(refusal(try file("rgb.npy", [4, 5, 3], Self.ramp(60), type: "<u2")),
                       "rgb.npy is not read: its shape 4 × 5 × 3 is a colour picture's, or that of 3 images in the last dimension. "
                           + "Save each image as its own array, or the frames in the first dimension.")
        XCTAssertEqual(refusal(try file("five.npy", [2, 2, 2, 2, 3], Self.ramp(48), type: "<u2")),
                       "five.npy is not read: it is an array of 5 dimensions (2 × 2 × 2 × 2 × 3), not an image.")
        XCTAssertEqual(refusal(try file("wave.npy", [1, 2], [1, 0, 0, 1] as [Float], type: "<c8")), "wave.npy is not read: it holds complex numbers.")
        for (name, shape) in [("list.npy", [6]), ("row.npy", [1, 6])] {
            XCTAssertNotNil(refusal(try file(name, shape, Self.ramp(6), type: "<u2")), name)
        }
        XCTAssertThrowsError(try ImageOpening.openNow(path: try file("row.npy", [1, 6], Self.ramp(6), type: "<u2"))) {
            XCTAssertEqual($0.localizedDescription, "row.npy is not read: it is a list of numbers, not an image.")
        }
    }

    func testADamagedFileIsRefusedInWords() throws {
        let cut = try file("cut.npy", [3, 3], Self.ramp(8), type: "<u2")
        XCTAssertEqual(refusal(cut), "cut.npy is not read: the file ends before its array does.")
        XCTAssertThrowsError(try ImageFile.open(path: cut)) {
            XCTAssertEqual(ImageFile.words($0, file: "cut.npy"), "cut.npy could not be opened: the file ends before its array does.")
        }
        XCTAssertEqual(refusal(try DM4TestFile.write(Data("no array".utf8), named: "note.npy", for: self)),
                       "note.npy is not read: it is not a NumPy array file.")
    }

    // MARK: Memory

    /// A large single image is held to this Mac's memory before it is read; a series is not.
    func testTheSizeRuleHoldsForAWholeImage() {
        XCTAssertTrue(RoomSizeRule.wholeImageExtensions.contains("npy"))
        XCTAssertNotNil(RoomSizeRule.refusal(fileName: "big.npy", inventory: FileInventory(image: true), storedBytes: 4 << 30, memory: 8 << 30))
    }
}
