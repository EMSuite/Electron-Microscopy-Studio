//
//  VeloxDetectorsTests.swift
//  A Velox file of several detectors (#1202): every image opens as an item of its own, named by its detector and with its own
//  calibration and session file, a frame series one frame at a time at the stored depth, and what is left out is named in words.
//
//  THE TRUTH: Fixtures/velox-detectors.emd, planted with h5py. In key order, each 4 × 3 px with v(r, c) = 10 r + c:
//    SuperXG1  an EDS map without a DetectorIndex
//    DF4       3 frames of uint16, 40000 + 1000 f + v, 2 × 4 nm
//    HAADF     3 frames of uint16, 1000 (f + 1) + v, 0.15 × 0.2 nm
//    BF        uint8, 200 + v, 0.3 nm
//    DF4       a second image of that detector, uint16, 700 + v, 0.5 nm
//    DF4       a reconstruction the file's Operations call iDPC, float32, -2.5 + 0.25 v, 0.6 nm
//    DF4       half an FFT, stored as complex numbers and called DPC by the file's Operations
//
//  Fixtures/velox-dpc.emd is FormatoKit 0.26.1's velox-complex/planted.emd, unchanged: a DPC stack of 3 frames of 5 × 3 px, two half
//  FFTs, a DPC image of 3 × 2 px with special values and a plain uint16 image; the kit pins it to RosettaSciIO 0.16.0's reading.
//

import Foundation
import ImagoCore
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class VeloxDetectorsTests: XCTestCase {

    // MARK: Fixtures

    /// The planted file as `scan.emd` in a folder of its own, removed after the test (a session file is written beside it).
    private func scan() throws -> URL {
        let source = try XCTUnwrap(Bundle(for: VeloxDetectorsTests.self).url(forResource: "velox-detectors", withExtension: "emd"),
                                   "velox-detectors.emd is in the test bundle")
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("VeloxDetectorsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("scan.emd")
        try FileManager.default.copyItem(at: source, to: url)
        return url
    }

    /// The 4 × 3 pixels `base + step · (10 r + c)`.
    private func planted(_ base: Double, step: Double = 1) -> [Float] {
        (0..<12).map { Float(base + step * Double(10 * ($0 / 4) + $0 % 4)) }
    }

    private func part(_ name: String, of url: URL) throws -> VeloxImagePart {
        try XCTUnwrap(VeloxImageReader.images(path: url.path).parts.first { $0.name == name }, "the file lists \(name)")
    }

    @MainActor private func item(_ name: String, in state: AppState) throws -> OpenItem {
        try XCTUnwrap(state.openItems.items.first { $0.part?.name == name }, "\(name) is open")
    }

    // MARK: The list

    /// Red under: only the object rule's choice listed; a second image of one detector named like the first; the DPC image or the
    /// map dropped without a word.
    func testEveryDetectorIsListedAndWhatIsLeftOutIsNamed() throws {
        let images = VeloxImageReader.images(path: try scan().path)
        XCTAssertEqual(images.parts.map(\.name), ["HAADF", "DF4", "BF", "DF4 2", "iDPC"], "the image it opens on first, then key order")
        XCTAssertEqual(images.parts.map(\.isMain), [true, false, false, false, false])
        XCTAssertEqual(images.notRead, "Not opened as images: SuperXG1 (EDS map); "
                       + "DPC (stored as complex numbers, half an FFT; the FFT room computes it from the image).")
    }

    /// A file of one image lists no parts, and one that is not Velox lists nothing. Red under: a file of one image shown as several.
    func testAFileOfOneImageHasNoParts() throws {
        let bundle = Bundle(for: VeloxDetectorsTests.self)
        for name in ["velox-frames", "velox-berkeley"] {
            let path = try XCTUnwrap(bundle.url(forResource: name, withExtension: "emd")).path
            XCTAssertEqual(VeloxImageReader.images(path: path), VeloxImages(), name)
        }
    }

    // MARK: The pixels

    /// Each image has its own pixels, its own calibration and the depth the file stores. Red under: the HAADF read for every part,
    /// one image's pixel size given to another, or a uint8 or uint16 image widened to Float32.
    func testEachImageHasItsOwnPixelsCalibrationAndDepth() throws {
        let url = try scan()
        let truth: [(name: String, pixels: [Float], x: Double, y: Double)] = [
            ("HAADF", planted(1000), 1.5e-10, 2e-10), ("DF4", planted(40000), 2e-9, 4e-9), ("BF", planted(200), 3e-10, 3e-10),
            ("DF4 2", planted(700), 5e-10, 5e-10), ("iDPC", planted(-2.5, step: 0.25), 6e-10, 6e-10),
        ]
        for expected in truth {
            let image = try ImageOpening.openNow(path: url.path, veloxImage: try part(expected.name, of: url).id)
            XCTAssertEqual([image.width, image.height], [4, 3], expected.name)
            XCTAssertEqual(image.pixels, expected.pixels, expected.name)
            XCTAssertEqual(image.x?.scale, expected.x, expected.name)
            XCTAssertEqual(image.y?.scale, expected.y, expected.name)
            XCTAssertEqual(image.x?.unit, "m", expected.name)
            switch (expected.name, image.stored) {
            case ("BF", .uint8), ("HAADF", .uint16), ("DF4", .uint16), ("DF4 2", .uint16), ("iDPC", .float32): break
            default: XCTFail("\(expected.name) is not kept at its stored depth")
            }
        }
        XCTAssertEqual(try ImageOpening.openNow(path: url.path).pixels, planted(1000), "without a name the file opens on its HAADF")
    }

    /// The frames of the detector named, one read each. Red under: another detector's frames, or the whole series read for one.
    func testAFrameSeriesReadsOneFrameAtATime() throws {
        let url = try scan()
        let stack = try XCTUnwrap(ImageStackSource.openVelox(path: url.path, image: try part("DF4", of: url).id), "DF4 is a series")
        XCTAssertEqual(stack.frameCount, 3)
        XCTAssertEqual(stack.framesRead, 0, "listing the series reads no frame")
        let last = try stack.frame(2)
        XCTAssertEqual(last.pixels, planted(42000))
        XCTAssertEqual(last.notes, ["frame 3 of 3"])
        XCTAssertEqual(last.x?.scale, 2e-9, "a frame has the series' calibration")
        XCTAssertEqual(stack.framesRead, 1)
        XCTAssertThrowsError(try stack.frame(3), "there is no frame 4")
        XCTAssertNil(ImageStackSource.openVelox(path: url.path, image: try part("BF", of: url).id), "one frame is no stack")
    }

    /// A DPC image opens as its two stored parts, each with the image's calibration and its own frames, beside the plain image the file
    /// opens on; a half FFT stays named. Red before: both left out as "not read yet". Red under: one part's values given to the other,
    /// frame 1 for every frame, or a DPC image opened before the plain one.
    func testADPCImageOpensAsItsTwoParts() throws {
        let path = try XCTUnwrap(Bundle(for: VeloxDetectorsTests.self).url(forResource: "velox-dpc", withExtension: "emd")).path
        let images = VeloxImageReader.images(path: path)
        XCTAssertEqual(images.parts.map(\.name), ["det-e-counts", "det-a-dpc-stack real part", "det-a-dpc-stack imaginary part",
                                                  "det-d-special real part", "det-d-special imaginary part"])
        XCTAssertEqual(images.parts.map(\.isMain), [true, false, false, false, false])
        XCTAssertEqual(images.notRead, "Not opened as images: det-b-fft-even, det-c-fft-odd (stored as complex numbers, half an FFT; "
                       + "the FFT room computes it from the image).")
        // Element k of the file's (y, x, frame) array, as FormatoKit's fixture plants it.
        func real(_ k: Int) -> Float { Float((Double(k + 1) * 0.3 - 1.7) * 1e3) }
        func imaginary(_ k: Int) -> Float { Float(0.01 - Double(k + 1) * 0.7) }
        for (id, planted) in [("a-dpc-stack/real", real), ("a-dpc-stack/imaginary", imaginary)] {
            let first = try ImageOpening.openNow(path: path, veloxImage: id)
            XCTAssertEqual([first.width, first.height], [5, 3], id)
            XCTAssertEqual(first.pixels, (0..<15).map { planted(3 * $0) }, id)
            XCTAssertEqual(first.x?.scale, 2.5e-10, id)
            XCTAssertEqual(first.y?.scale, 4e-10, id)
            XCTAssertEqual(first.source, "Data/Image/\(id) · det-a-dpc-stack")
            let stack = try XCTUnwrap(ImageStackSource.openVelox(path: path, image: id), id)
            XCTAssertEqual(stack.frameCount, 3, id)
            XCTAssertEqual(try stack.frame(1).pixels, (0..<15).map { planted(3 * $0 + 1) }, id)
        }
        let special = try ImageOpening.openNow(path: path, veloxImage: "d-special/real").pixels
        XCTAssertEqual(special[1], 1.5)
        XCTAssertTrue(special[3].isNaN, "a value that is no number stays none")
        XCTAssertThrowsError(try ImageOpening.openNow(path: path, veloxImage: "b-fft-even"), "half an FFT is not opened")
        XCTAssertThrowsError(try ImageOpening.openNow(path: path, veloxImage: "a-dpc-stack"), "a DPC image has no pixels of its own")
    }

    // MARK: Through the app

    /// The app's own open: an item a detector, the HAADF shown, its series steppable; opening the file again adds none, and
    /// closing it closes every image. Red under: one item for the file; the last detector shown; a second set of items.
    @MainActor func testOpeningTheFileOpensEveryDetector() async throws {
        let url = try scan()
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.open(urls: [url])?.value
        XCTAssertEqual(state.openItems.items.map { $0.part?.name }, ["HAADF", "DF4", "BF", "DF4 2", "iDPC"])
        XCTAssertNil(state.errorMessage)
        let haadf = try XCTUnwrap(state.openItems.selected)
        XCTAssertEqual(haadf.part?.name, "HAADF")
        XCTAssertEqual(haadf.session.image?.pixels, planted(1000))
        XCTAssertTrue(state.statusText.contains("5 images: HAADF, DF4, BF, DF4 2, iDPC"), state.statusText)
        XCTAssertTrue(state.statusText.contains("DPC (stored as complex numbers"), state.statusText)
        XCTAssertEqual(state.openItems.displayTitles[haadf.id], "scan.emd · HAADF")
        XCTAssertEqual(state.heldFiles.count, 1, "one file, however many images")

        let df4 = try item("DF4", in: state)
        state.openItems.select(df4.id)
        XCTAssertEqual(df4.stack?.frameCount, 3)
        state.openItems.showFrame(df4, to: 1)
        try await waitUntil("frame 2 to land") { df4.frame == 1 }
        XCTAssertEqual(df4.session.image?.pixels, planted(41000))
        XCTAssertEqual(haadf.session.image?.pixels, planted(1000), "the other detector keeps its frame")
        XCTAssertNil(try item("BF", in: state).stack)

        await state.open(urls: [url])?.value
        XCTAssertEqual(state.openItems.items.count, 5, "the file is open already")
        state.requestCloseSelected()
        XCTAssertTrue(state.openItems.items.isEmpty, "Close File closes the file")
    }

    /// The step chosen in Imaging is the file's, not the detector's (#1375). Red before: another detector went back to Measure.
    @MainActor func testAnotherDetectorKeepsTheStep() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.open(urls: [try scan()])?.value
        state.navigation.workspaceArea = .image
        state.selectImagingStep(.particles)
        let df4 = try item("DF4", in: state)
        state.openItems.select(df4.id)
        XCTAssertEqual(state.imageRoomStep, .particles)
        for item in state.openItems.items { state.openItems.close(item.id) }
    }

    /// Marks belong to the detector they were drawn on: the HAADF's session file keeps the file's name, another's has the
    /// detector's, and each is restored on its own image. Red under: one session file for every image of the file.
    @MainActor func testEachDetectorKeepsItsOwnSessionFile() async throws {
        let url = try scan()
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.open(urls: [url])?.value
        let names = ["HAADF": "scan.emd.mactem.h5", "DF4": "scan.emd.DF4.mactem.h5"]
        let points = ["HAADF": [ImagePoint(x: 0, y: 0), ImagePoint(x: 2, y: 0)], "DF4": [ImagePoint(x: 1, y: 0), ImagePoint(x: 1, y: 2)]]
        for (name, file) in names {
            let item = try item(name, in: state)
            XCTAssertEqual(item.sessionFileName, file)
            let image = try XCTUnwrap(item.session.image, name)
            XCTAssertNil(item.measurements.add(ImageMark(kind: .distance, points: try XCTUnwrap(points[name])), on: image), name)
            let sidecar = try SessionSidecarFile.sidecarURL(forSource: item.sessionSource)
            XCTAssertEqual(sidecar.lastPathComponent, file)
            let saved = try await SessionSaving.save(item, to: .url(sidecar))
            XCTAssertEqual(saved.marks, 1, name)
        }
        for item in state.openItems.items { state.openItems.close(item.id) }

        await state.open(urls: [url])?.value
        for name in names.keys {
            let again = try item(name, in: state)
            XCTAssertEqual(again.measurements.sidecar, .restored, name)
            XCTAssertEqual(again.measurements.marks.map(\.points), [try XCTUnwrap(points[name])], name)
        }
        XCTAssertEqual(try item("BF", in: state).measurements.marks.count, 0, "no other image takes them")
        for item in state.openItems.items { state.openItems.close(item.id) }
    }
}
