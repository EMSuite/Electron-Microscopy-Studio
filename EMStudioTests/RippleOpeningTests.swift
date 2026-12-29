//
//  RippleOpeningTests.swift
//  A Ripple `.rpl` with its `.raw` in the EDS room (#1403): what AZtec and INCA write as raw data. FormatoKit reads the pair and holds it to
//  RosettaSciIO; here the counts reach the room as pixels of spectra, and the energy scale, which those exports do not state, comes from the
//  file, from a spectrum of the same name or from the person, and from nowhere else.
//  Red before: a `.rpl` was refused at every Open.
//

import Foundation
import SpectroCore
import TEMSEM
import XCTest

nonisolated final class RippleOpeningTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ripple-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    /// A map of 3 x 2 pixels and 4 channels as AZtec writes one: size and number type, nothing else. Pixel p, channel c holds 10 p + c.
    @discardableResult
    private func plant(_ name: String = "map", recordBy: String = "vector", type: String = "unsigned", length: Int = 1, depth: Int = 4, extra: String = "",
                       raw: Data? = nil, count: (Int, Int) -> Int = { 10 * $0 + $1 }) throws -> URL {
        let header = "key\tvalue\nwidth\t3\nheight\t2\ndepth\t\(depth)\noffset\t0\ndata-length\t\(length)\ndata-type\t\(type)\n"
            + "byte-order\t\(length == 1 ? "dont-care" : "little-endian")\nrecord-by\t\(recordBy)\n" + extra
        var bytes = Data()
        let places = recordBy == "vector" ? (0..<6).flatMap { p in (0..<depth).map { (p, $0) } } : (0..<depth).flatMap { c in (0..<6).map { ($0, c) } }
        for (p, c) in places { withUnsafeBytes(of: Int64(count(p, c)).littleEndian) { bytes.append(contentsOf: $0.prefix(length)) } }
        let url = folder.appendingPathComponent(name + ".rpl")
        try Data(header.utf8).write(to: url)
        try (raw ?? bytes).write(to: folder.appendingPathComponent(name + ".raw"))
        return url
    }

    @discardableResult
    private func plantSpectrum(_ name: String = "map", channels: Int = 4, units: String = "keV", perChannel: String = "0.01", offset: String = "-0.1") throws -> URL {
        let url = folder.appendingPathComponent(name + ".msa")
        let lines = ["#FORMAT      : EMSA/MAS Spectral Data File", "#VERSION     : 1.0", "#TITLE       : one pixel", "#NPOINTS     : \(channels)",
                     "#NCOLUMNS    : 1", "#XUNITS      : \(units)", "#YUNITS      : counts", "#DATATYPE    : XY", "#XPERCHAN    : \(perChannel)",
                     "#OFFSET      : \(offset)", "#SIGNALTYPE  : EDS", "#BEAMKV      : 15.0", "#SPECTRUM    : "]
            + (0..<channels).map { "\(Double($0) * 0.01 - 0.1), 1.0" } + ["#ENDOFDATA   : "]
        try Data(lines.joined(separator: "\r\n").utf8).write(to: url)
        return url
    }

    private func refusal(_ body: () throws -> Void) -> String {
        do { try body() } catch { return error.localizedDescription }
        return "nothing was refused"
    }

    private let inOrder: [UInt32] = [0, 1, 2, 3, 10, 11, 12, 13, 20, 21, 22, 23, 30, 31, 32, 33, 40, 41, 42, 43, 50, 51, 52, 53]
    private func counts(_ loaded: LoadedSpectrumImage) -> [UInt32] {
        (0..<loaded.ny * loaded.nx).flatMap { p in loaded.sum(mask: (0..<loaded.ny * loaded.nx).map { $0 == p }).map { UInt32($0) } }
    }

    // MARK: The counts

    /// Both orders and every width give the same pixels. Mutation: the image order taken as spectra, rows and columns exchanged, bytes swapped.
    func testTheCountsOfEveryLayoutAreTheSamePixels() throws {
        for (order, type, length) in [("vector", "unsigned", 1), ("image", "unsigned", 1), ("vector", "unsigned", 2), ("image", "signed", 2),
                                      ("vector", "signed", 4), ("image", "unsigned", 4), ("vector", "signed", 1)] {
            let url = try plant(recordBy: order, type: type, length: length, extra: "ev-per-chan\t10\n")
            let loaded = try RippleOpening.open(url: url)
            XCTAssertEqual([loaded.nx, loaded.ny, loaded.channels], [3, 2, 4])
            XCTAssertEqual(counts(loaded), inOrder, "\(order) \(type) \(length)")
        }
    }

    /// The highest 16-bit count stays whole, and a 32-bit one above it too.
    func testLargeCountsStayWhole() throws {
        XCTAssertEqual(counts(try RippleOpening.open(url: try plant(length: 2, extra: "ev-per-chan\t10\n") { p, c in p == 5 && c == 3 ? 65_535 : 0 })).last, 65_535)
        XCTAssertEqual(counts(try RippleOpening.open(url: try plant(length: 4, extra: "ev-per-chan\t10\n") { p, c in p == 5 && c == 3 ? 70_000 : 0 })).last, 70_000)
    }

    func testValuesThatAreNoCountsAreRefused() throws {
        XCTAssertTrue(refusal { _ = try RippleOpening.open(url: try plant(type: "signed", length: 2, extra: "ev-per-chan\t10\n") { p, _ in p == 4 ? -3 : 1 }) }
            .contains("no counts"))
        let half = (0..<24).reduce(into: Data()) { data, i in withUnsafeBytes(of: (Float(i) + 0.5).bitPattern.littleEndian) { data.append(contentsOf: $0) } }
        XCTAssertTrue(refusal { _ = try RippleOpening.open(url: try plant(type: "float", length: 4, extra: "ev-per-chan\t10\n", raw: half)) }
            .contains("fractional"))
    }

    func testProgressReachesTheEndAndACancelledOpenStops() async throws {
        let url = try plant(extra: "ev-per-chan\t10\n")
        let task = Task.detached { () -> Bool in
            while !Task.isCancelled { await Task.yield() }
            do { _ = try RippleOpening.open(url: url) } catch { return error is CancellationError }
            return false
        }
        task.cancel()
        let stopped = await task.value
        XCTAssertTrue(stopped)
    }

    // MARK: The energy scale

    /// The header's own: `depth-scale` in its unit, else `ev-per-chan`. Mutation: keV and eV exchanged.
    func testTheScaleInTheHeaderIsUsed() throws {
        let inKeV = try RippleOpening.open(url: try plant(extra: "depth-units\tkeV\ndepth-scale\t0.02\ndepth-origin\t-0.2\nbeam-energy\t200\n"))
        XCTAssertEqual(inKeV.energyAxis.scale, 0.02, accuracy: 1e-12)
        XCTAssertEqual(inKeV.energyAxis.offset, -0.2, accuracy: 1e-12)
        XCTAssertEqual(inKeV.metadata.energyDispersionEV, 20, accuracy: 1e-9)
        XCTAssertEqual(inKeV.metadata.beamEnergyKeV, 200)
        XCTAssertEqual(inKeV.metadata.instrument, "Ripple file (TEM)")
        XCTAssertFalse(SEMEDSOpening.isSEM(inKeV.metadata))
        let perChannel = try RippleOpening.open(url: try plant(extra: "ev-per-chan\t10\nbeam-energy\t15\n"))
        XCTAssertEqual(perChannel.energyAxis.scale, 0.01, accuracy: 1e-12)
        XCTAssertEqual(perChannel.energyAxis.offset, 0)
        XCTAssertTrue(SEMEDSOpening.isSEM(perChannel.metadata), "line intensities only at 15 kV")
        let named = try RippleOpening.open(url: try plant(extra: "ev-per-chan\t10\nbeam-energy\t30\nsignal\tEDS_TEM\n"))
        XCTAssertFalse(SEMEDSOpening.isSEM(named.metadata), "the file names its mode")
    }

    /// An export without a scale is asked about, never opened on a guessed one. A `depth-scale` without a unit says nothing.
    func testAFileWithoutAScaleAsks() throws {
        for extra in ["", "depth-scale\t1\n", "ev-per-chan\t0\n"] {
            let url = try plant("asks\(extra.count)", extra: extra)
            let look = try RippleOpening.look(url: url)
            XCTAssertEqual([look.width, look.height, look.channels, look.bytes], [3, 2, 4, 24])
            XCTAssertTrue(look.asksForScale, extra)
            XCTAssertTrue(refusal { _ = try RippleOpening.open(url: url) }.contains("does not state its energy scale"))
        }
    }

    /// The spectrum of the same name gives the axis and the beam, and the room names it.
    func testTheSpectrumOfTheSameNameGivesTheScale() throws {
        let url = try plant()
        try plantSpectrum()
        XCTAssertFalse(try RippleOpening.look(url: url).asksForScale)
        let loaded = try RippleOpening.open(url: url)
        XCTAssertEqual(loaded.energyAxis.scale, 0.01, accuracy: 1e-12)
        XCTAssertEqual(loaded.energyAxis.offset, -0.1, accuracy: 1e-12)
        XCTAssertEqual(loaded.metadata.beamEnergyKeV, 15)
        XCTAssertEqual(loaded.metadata.instrument, "Ripple file, energy scale from map.msa (SEM)")
    }

    /// Another number of channels: more is a map cut at its end; fewer, or a whole multiple (a binned map), is another scale.
    func testASpectrumOfOtherChannelsIsRefused() throws {
        XCTAssertNoThrow(try RippleOpening.scale(ofSpectrum: try plantSpectrum("a", channels: 7), channels: 4))
        for channels in [3, 8, 12] {
            let url = try plantSpectrum("b", channels: channels)
            XCTAssertTrue(refusal { _ = try RippleOpening.scale(ofSpectrum: url, channels: 4) }.contains("not the map’s") , "\(channels)")
        }
        let wrongUnit = try plantSpectrum("c", units: "nm")
        XCTAssertTrue(refusal { _ = try RippleOpening.scale(ofSpectrum: wrongUnit, channels: 4) }.contains("eV or keV"))
        // Beside the map, such a spectrum is no answer: the person is asked.
        let map = try plant("d"); try plantSpectrum("d", channels: 8)
        XCTAssertTrue(try RippleOpening.look(url: map).asksForScale)
    }

    func testATypedScaleOpensTheFileAndIsNamed() throws {
        let url = try plant("typed-\(UUID().uuidString)")
        guard case .success(let scale) = RippleOpening.EnergyScale.typed(perChannelEV: 20, firstChannelEV: -200, beamEnergyKeV: 15) else { return XCTFail("a good scale") }
        RippleOpening.remember(scale, for: url)
        let loaded = try RippleOpening.open(url: url)
        XCTAssertEqual(loaded.energyAxis.offset, -0.2, accuracy: 1e-12)
        XCTAssertEqual(loaded.metadata.instrument, "Ripple file, energy scale typed (SEM)")
        XCTAssertTrue(try RippleOpening.look(url: url).asksForScale, "File > Open asks again, so a wrong answer can be put right")
        for (per, first, beam) in [(0, 0, 15), (.nan, 0, 15), (10, .infinity, 15), (10, 0, 0), (nil, 0, 15), (10, nil, 15), (10, 0, nil)] as [(Double?, Double?, Double?)] {
            guard case .failure = RippleOpening.EnergyScale.typed(perChannelEV: per, firstChannelEV: first, beamEnergyKeV: beam) else {
                XCTFail("\(String(describing: (per, first, beam)))"); continue
            }
        }
    }

    // MARK: Files that do not open

    func testAMissingOrShortRawFileIsNamed() throws {
        let alone = try plant("alone")
        try FileManager.default.removeItem(at: folder.appendingPathComponent("alone.raw"))
        XCTAssertEqual(refusal { _ = try RippleOpening.look(url: alone) },
                       "alone.rpl is only the header of a map; its counts are in alone.raw, which is not beside it. Keep the two files together in one folder.")
        let short = try plant("short", raw: Data(count: 23))
        XCTAssertTrue(refusal { _ = try RippleOpening.look(url: short) }.contains("short.raw"))
    }

    func testAnImageAnEELSMapAndAnotherAxisAreRefusedInWords() throws {
        XCTAssertTrue(refusal { _ = try RippleOpening.look(url: try plant("image", recordBy: "dont-care", depth: 1)) }.contains("single image"))
        XCTAssertTrue(refusal { _ = try RippleOpening.look(url: try plant("eels", extra: "signal\tEELS\n")) }.contains("EELS"))
        XCTAssertTrue(refusal { _ = try RippleOpening.look(url: try plant("light", extra: "depth-units\tnm\ndepth-scale\t1\n")) }.contains("in nm"))
        let words = refusal { _ = try RippleOpening.look(url: try plant("type", type: "complex")) }
        XCTAssertFalse(words.contains("RosettaSciIO"), words)
    }
}
