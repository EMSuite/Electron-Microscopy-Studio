//
//  HyperSpyStoreTests.swift
//  HyperSpy's .zspy: the same signals as a .hspy in a Zarr store, which is a folder of small files unless HyperSpy is told to pack it
//  in one zip. It opens in the same rooms (`HyperSpyOpening`), is taken for one file by its size and its fingerprint (`LinkedFile`), and
//  the size rule counts what its cubes hold (`RoomSizeRule`). Red before: "is not a file format Electron Microscopy Studio opens".
//

import Foundation
import ImagoCore
import SpectroCore
import SpectroEELS
import TEMCore
import XCTest

nonisolated final class HyperSpyStoreTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("zspy-open-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// One signal of a store: its axes in the file's order, the values 0, 1, 2, … as uint16.
    private struct Signal {
        var title = "signal", type = "", navigates = 0
        var axes: [(size: Int, scale: Double, offset: Double, units: String)]
        /// The shape the file states, when it is another than the values written.
        var claims: [Int]?
        var count: Int { axes.reduce(1) { $0 * $1.size } }
    }

    private static let image = Signal(title: "survey", axes: [(2, 0.25, 0, "nm"), (3, 0.5, -0.5, "nm")])
    private static let eels = Signal(title: "core loss", type: "EELS", navigates: 2, axes: [(2, 2, 0, "nm"), (3, 2, 0, "nm"), (4, 0.25, -5, "eV")])
    private static let eds = Signal(title: "map", type: "EDS_TEM", navigates: 2, axes: [(2, 1, 0, "nm"), (3, 1, 0, "nm"), (8, 10, -100, "eV")])

    /// A store as `rsciio.zspy` lays it out (Zarr 2, no compressor, one block a signal).
    private func write(_ name: String, _ signals: [Signal]) throws -> URL {
        let store = folder.appendingPathComponent(name)
        func write(_ path: String, _ json: [String: Any]) throws {
            let url = store.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: json, options: .sortedKeys).write(to: url)
        }
        try write(".zattrs", ["file_format": "ZSpy", "file_format_version": "3.3"])
        for signal in signals {
            let at = "Experiments/\(signal.title)/", shape = signal.claims ?? signal.axes.map(\.size)
            for (index, axis) in signal.axes.enumerated() {
                try write(at + "axis-\(index)/.zattrs", [
                    "_type": "UniformDataAxis", "name": "axis \(index)", "size": shape[index], "scale": axis.scale, "offset": axis.offset,
                    "units": axis.units, "navigate": index < signal.navigates,
                ])
            }
            try write(at + "metadata/General/.zattrs", ["title": signal.title])
            try write(at + "metadata/Signal/.zattrs", ["signal_type": signal.type])
            try write(at + "metadata/Acquisition_instrument/TEM/.zattrs", ["beam_energy": 200])
            try write(at + "data/.zarray", ["zarr_format": 2, "shape": shape, "chunks": shape, "dtype": "<u2",
                                            "compressor": NSNull(), "filters": NSNull(), "fill_value": 0, "order": "C"])
            let values = (0..<signal.count).map { UInt16($0).littleEndian }
            try values.withUnsafeBytes { Data($0) }.write(to: store.appendingPathComponent(at + "data/" + shape.map { _ in "0" }.joined(separator: ".")))
        }
        // Every folder that is no array is a group.
        for path in [""] + (try FileManager.default.subpathsOfDirectory(atPath: store.path)) {
            let url = path.isEmpty ? store : store.appendingPathComponent(path)
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue, url.lastPathComponent != "data" else { continue }
            try Data("{\"zarr_format\": 2}".utf8).write(to: url.appendingPathComponent(".zgroup"))
        }
        return store
    }

    /// Mutation: .zspy left out of a room's extensions, or its folder not taken for a HyperSpy file - red.
    func testAStoreOfAnImageAndTwoCubesOpensEachInItsRoom() throws {
        let url = try write("run.zspy", [Self.image, Self.eels, Self.eds])
        XCTAssertTrue(FileRouting.openableExtensions.contains("zspy"))
        XCTAssertEqual(FileRouting.dropped([url]).accepted, [url])
        XCTAssertEqual(FileRouting.inventory(path: url.path), FileInventory(image: true, edsSpectrumImage: true, eelsSpectrumImage: true))

        let image = try ImageOpening.openNow(path: url.path)
        XCTAssertEqual(image.stored, .uint16([0, 1, 2, 3, 4, 5]))
        XCTAssertEqual(image.width, 3)
        XCTAssertEqual(image.x, AxisCalibration(scale: 0.5, unit: "nm", origin: 1))
        XCTAssertEqual(image.y?.scale, 0.25)
        XCTAssertEqual(image.voltage, 200_000)
        XCTAssertEqual(image.fileName, "run.zspy")

        let eels = try EELSOpening.open(url: url)
        XCTAssertEqual([eels.image.ny, eels.image.nx, eels.image.channels], [2, 3, 4])
        XCTAssertEqual(eels.image.storedCounts.doubles, (0..<24).map(Double.init))
        XCTAssertEqual(eels.image.energyOffsetEV, -5)
        XCTAssertEqual(eels.image.energyScaleEV, 0.25)
        XCTAssertEqual(eels.scanPixelSize, 2)
        XCTAssertEqual(eels.beamEnergyKeV, 200)

        XCTAssertTrue(EDXOpening.isSpectrumImage(at: url))
        let eds = try EDXOpening.open(url: url)
        XCTAssertEqual([eds.ny, eds.nx, eds.channels], [2, 3, 8])
        XCTAssertEqual(eds.image.sum(mask: nil), (0..<8).map { c in (0..<6).reduce(UInt64(0)) { $0 + UInt64($1 * 8 + c) } })
        XCTAssertEqual(eds.energyAxis.offset, -0.1, accuracy: 1e-12)
        XCTAssertEqual(eds.energyAxis.scale, 0.01, accuracy: 1e-12)
    }

    func testAStoreOfOneSpectrumOpensInTheEDSRoom() throws {
        let url = try write("point.zspy", [Signal(title: "point", type: "EDS_SEM", axes: [(5, 0.01, 0, "keV")])])
        XCTAssertEqual(FileRouting.inventory(path: url.path), FileInventory(singleSpectrum: true))
        XCTAssertEqual(try HyperSpySpectrumFile.read(path: url.path).counts, [0, 1, 2, 3, 4])
    }

    /// A store packed in one zip by HyperSpy's own writer, its blocks compressed with Blosc and Zstandard as by default.
    /// Fixture: tools/parity/sem-readers/make_zspy_zip_fixture.py. Mutation: a zip not taken for a store - red.
    func testAPackedStoreOpensToo() throws {
        let packed = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/hspy/hyperspy-packed.zspy")
        XCTAssertFalse(FileRouting.isFolderFile(packed))
        XCTAssertEqual(FileRouting.inventory(path: packed.path), FileInventory(image: true, eelsSpectrumImage: true))
        let image = try ImageOpening.openNow(path: packed.path)
        XCTAssertEqual([image.width, image.height], [32, 48])
        XCTAssertEqual(image.stored, .uint16((0..<1536).map { UInt16($0) }))
        XCTAssertEqual(image.x, AxisCalibration(scale: 0.5, unit: "nm", origin: 0))
        let eels = try EELSOpening.open(url: packed)
        XCTAssertEqual([eels.image.ny, eels.image.nx, eels.image.channels], [4, 3, 64])
        XCTAssertEqual(eels.image.storedCounts.doubles, (0..<768).map { 0.5 * Double($0) })
        XCTAssertEqual(eels.image.energyOffsetEV, -1)
        XCTAssertEqual(eels.beamEnergyKeV, 200)
        XCTAssertEqual(try LinkedFile.fingerprint(ofFileAt: packed).byteCount, LinkedFile.byteCount(ofFileAt: packed))
        XCTAssertEqual(RoomSizeRule.readBytes(path: packed.path), UInt64(1536 * 2 + 768 * 4))
    }

    /// An image series, an EELS line scan and an EDS line scan in one store (#1529): each in its room, the series an image at a time, a line
    /// scan as one row. Red before: the store opened in no room.
    func testAStoreOfASeriesAndTwoLineScansOpens() throws {
        let series = Signal(title: "series", navigates: 1, axes: [(3, 2, -2, "s"), (2, 0.5, 0, "nm"), (4, 0.5, 0, "nm")])
        let eels = Signal(title: "interface", type: "EELS", navigates: 1, axes: [(3, 2, 0, "nm"), (4, 0.25, -5, "eV")])
        let eds = Signal(title: "profile", type: "EDS_TEM", navigates: 1, axes: [(3, 4, 0, "nm"), (8, 10, -100, "eV")])
        let url = try write("run.zspy", [series, eels, eds])
        XCTAssertEqual(FileRouting.inventory(path: url.path), FileInventory(image: true, edsSpectrumImage: true, eelsSpectrumImage: true))
        XCTAssertEqual(RoomSizeRule.readBytes(path: url.path), UInt64((8 + 12 + 24) * 2), "an open reads one image of the series")

        let stack = try XCTUnwrap(ImageStackSource.openHyperSpy(path: url.path))
        XCTAssertEqual([stack.frameCount, stack.width, stack.height], [3, 4, 2])
        XCTAssertEqual(try stack.frame(2).stored, .uint16((16..<24).map(UInt16.init)))
        XCTAssertEqual(try stack.frame(2).notes, ["frame 3 of 3, axis 0 2 s"])
        let line = try EELSOpening.open(url: url)
        XCTAssertEqual([line.image.ny, line.image.nx, line.image.channels], [1, 3, 4])
        XCTAssertEqual(line.scanPixelSize, 2)
        let profile = try EDXOpening.open(url: url)
        XCTAssertEqual([profile.ny, profile.nx, profile.channels], [1, 3, 8])
        XCTAssertEqual(profile.metadata.scanPixelSize, 4)
    }

    /// Mutation: a scan refused without the app that opens it, or a folder of another kind read as a store - red.
    func testWhatNoRoomOpensIsRefusedInWords() throws {
        let scan = Signal(title: "scan", navigates: 2, axes: [(2, 1, 0, "nm"), (2, 1, 0, "nm"), (3, 1, 0, "nm"), (3, 1, 0, "nm")])
        let refusal = FileRouting.inventory(path: try write("scan.zspy", [scan]).path).refusal ?? ""
        XCTAssertTrue(refusal.hasPrefix("scan.zspy holds a 4-dimensional signal (a 4D-STEM or EBSD dataset)"), refusal)
        XCTAssertTrue(refusal.hasSuffix("Open a 4D-STEM file in 4DSTEM Studio."), refusal)

        let empty = folder.appendingPathComponent("empty.zspy")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        let text = folder.appendingPathComponent("text.zspy")
        try Data("no store".utf8).write(to: text)
        for url in [empty, text] {
            let inventory = FileRouting.inventory(path: url.path)
            XCTAssertNil(inventory.landing, url.lastPathComponent)
            XCTAssertTrue(inventory.refusal?.hasPrefix(url.lastPathComponent) == true, inventory.refusal ?? "nothing said")
        }
    }

    /// The work kept for a file is found by its fingerprint, and a folder has one too. Mutation: the folder refused, only the sizes or
    /// only the first file read, a folder's `.DS_Store` counted - red.
    func testAStoreHasOneFingerprint() throws {
        let url = try write("run.zspy", [Self.image, Self.eels])
        XCTAssertTrue(FileRouting.isFolderFile(url))
        XCTAssertFalse(FileRouting.isFolderFile(folder))
        let print = try LinkedFile.fingerprint(ofFileAt: url)
        XCTAssertEqual(print.fingerprint.count, 64)
        XCTAssertEqual(print.byteCount, LinkedFile.byteCount(ofFileAt: url))
        XCTAssertGreaterThan(print.byteCount, 12 + 48, "all its files together")

        let copy = folder.appendingPathComponent("elsewhere.zspy")
        try FileManager.default.copyItem(at: url, to: copy)
        try Data("Finder".utf8).write(to: copy.appendingPathComponent(".DS_Store"))
        XCTAssertTrue(try LinkedFile(describing: url).matches(try LinkedFile.fingerprint(ofFileAt: copy)), "the same store at another place")

        // One count of the last signal by path, at the same size.
        let block = copy.appendingPathComponent("Experiments/survey/data/0.0")
        var bytes = try Data(contentsOf: block)
        bytes[0] = 9
        try bytes.write(to: block)
        XCTAssertNotEqual(try LinkedFile.fingerprint(ofFileAt: copy).fingerprint, print.fingerprint, "another count")
        // The same bytes under another name.
        let renamed = folder.appendingPathComponent("renamed.zspy")
        try FileManager.default.copyItem(at: url, to: renamed)
        try FileManager.default.moveItem(at: renamed.appendingPathComponent("Experiments/survey"), to: renamed.appendingPathComponent("Experiments/surveys"))
        XCTAssertNotEqual(try LinkedFile.fingerprint(ofFileAt: renamed).fingerprint, print.fingerprint, "another tree")
        // A block that is a link counts as the block it leads to.
        let linked = folder.appendingPathComponent("linked.zspy"), link = linked.appendingPathComponent("Experiments/survey/data/0.0")
        try FileManager.default.copyItem(at: url, to: linked)
        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: block)
        XCTAssertEqual(try LinkedFile.fingerprint(ofFileAt: linked).fingerprint, try LinkedFile.fingerprint(ofFileAt: copy).fingerprint)
    }

    /// A block written anew inside an open store is another state of the file, though neither the store's folder nor its size changed: an Open
    /// reads it again. HyperSpy puts block 0, 1, 2 at `data/0/1/2`, other writers at `data/0.1.2`. Mutation: the store's own date alone, or
    /// only the folders above the blocks - red.
    func testABlockWrittenAnewChangesTheStamp() throws {
        for block in ["0.0.0", "0/0/0"] {
            let url = try write("run-\(block.count)\(block.contains("/")).zspy", [Self.eels]), file = url.appendingPathComponent("Experiments/core loss/data/" + block)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(count: 48).write(to: file)
            let past = Date(timeIntervalSinceReferenceDate: 700_000_000)
            for path in [""] + (try FileManager.default.subpathsOfDirectory(atPath: url.path)) {
                try FileManager.default.setAttributes([.modificationDate: past], ofItemAtPath: path.isEmpty ? url.path : url.appendingPathComponent(path).path)
            }
            let before = LinkedFile.stamp(ofFileAt: url), link = folder.appendingPathComponent("link-" + url.lastPathComponent)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
            let linked = LinkedFile.stamp(ofFileAt: link)
            XCTAssertNotNil(before)
            XCTAssertEqual(LinkedFile.stamp(ofFileAt: url), before)
            // As Zarr writes a block: a new file put in the old one's place.
            try Data(count: 48).write(to: file, options: .atomic)
            XCTAssertNotEqual(LinkedFile.stamp(ofFileAt: url), before, block)
            XCTAssertNotEqual(LinkedFile.stamp(ofFileAt: link), linked, "a store opened over a link")
        }
    }

    /// At most one MiB is read from either end, across the files. Mutation: each file's own ends read (a store has thousands) - red.
    func testTheFingerprintReadsBothEndsAlone() throws {
        let store = folder.appendingPathComponent("big.zspy")
        try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        for name in ["a", "b", "c"] { try Data(count: LinkedFile.edgeBytes * 3 / 4).write(to: store.appendingPathComponent(name)) }
        let base = try LinkedFile.fingerprint(ofFileAt: store).fingerprint
        func changed(_ name: String, at offset: Int) throws -> String {
            let url = store.appendingPathComponent(name), old = try Data(contentsOf: url)
            var bytes = old
            bytes[offset] = 1
            try bytes.write(to: url)
            defer { try? old.write(to: url) }
            return try LinkedFile.fingerprint(ofFileAt: store).fingerprint
        }
        let last = LinkedFile.edgeBytes * 3 / 4 - 1
        XCTAssertNotEqual(try changed("a", at: 0), base)
        XCTAssertNotEqual(try changed("b", at: 0), base, "the head goes on in the second file")
        XCTAssertNotEqual(try changed("b", at: last), base, "the tail begins in the second file")
        XCTAssertNotEqual(try changed("c", at: last), base)
        XCTAssertEqual(try changed("b", at: last / 2), base, "the middle is not read")
    }

    /// A folder's own size says nothing, and HyperSpy packs its blocks. Mutation: the size on disk taken, or the image left out (a store
    /// of a few bytes may state one no Mac holds) - red.
    func testTheSizeRuleCountsWhatTheSignalsHold() throws {
        let url = try write("run.zspy", [Self.image, Self.eels, Self.eds])
        XCTAssertEqual(RoomSizeRule.readBytes(path: url.path), UInt64((6 + 24 + 48) * 2))
        var huge = Self.image
        huge.claims = [600_000, 600_000]
        let path = try write("huge.zspy", [huge]).path
        XCTAssertNotNil(RoomSizeRule.refusal(fileName: "huge.zspy", inventory: FileRouting.inventory(path: path), storedBytes: RoomSizeRule.readBytes(path: path),
                                             memory: 512 << 30))
        var large = Self.eels
        large.claims = [4096, 4096, 2048]
        let bytes = RoomSizeRule.readBytes(path: try write("large.zspy", [large]).path)
        XCTAssertEqual(bytes, 64 << 30)
        let refusal = RoomSizeRule.refusal(fileName: "large.zspy", inventory: FileInventory(eelsSpectrumImage: true), storedBytes: bytes, memory: 64 << 30)
        XCTAssertTrue(refusal?.hasPrefix("large.zspy holds a 64 GB spectrum image. The EELS room needs about 192 GB") == true, refusal ?? "none")
    }
}
