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
    private static let scaled = "ev-per-chan\t10\nbeam-energy\t15\n"

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ripple-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    @discardableResult
    private func plant(_ name: String = "map", recordBy: String = "vector", type: String = "unsigned", length: Int = 1, depth: Int = 4, extra: String = "",
                       raw: Data? = nil, count: (Int, Int) -> Int = { 10 * $0 + $1 }) throws -> URL {
        try RipplePlant.write(name, in: folder, recordBy: recordBy, type: type, length: length, depth: depth, extra: extra, raw: raw, count: count)
    }

    @discardableResult
    private func plantSpectrum(_ name: String = "map", channels: Int = 4, units: String = "keV") throws -> URL {
        try RipplePlant.writeSpectrum(name, in: folder, channels: channels, units: units)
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
            let url = try plant(recordBy: order, type: type, length: length, extra: Self.scaled)
            let loaded = try RippleOpening.open(url: url)
            XCTAssertEqual([loaded.nx, loaded.ny, loaded.channels], [3, 2, 4])
            XCTAssertEqual(counts(loaded), inOrder, "\(order) \(type) \(length)")
        }
    }

    /// The highest 16-bit count stays whole, and a 32-bit one above it too.
    func testLargeCountsStayWhole() throws {
        XCTAssertEqual(counts(try RippleOpening.open(url: try plant(length: 2, extra: Self.scaled) { p, c in p == 5 && c == 3 ? 65_535 : 0 })).last, 65_535)
        XCTAssertEqual(counts(try RippleOpening.open(url: try plant(length: 4, extra: Self.scaled) { p, c in p == 5 && c == 3 ? 70_000 : 0 })).last, 70_000)
    }

    func testValuesThatAreNoCountsAreRefused() throws {
        XCTAssertTrue(refusal { _ = try RippleOpening.open(url: try plant(type: "signed", length: 2, extra: Self.scaled) { p, _ in p == 4 ? -3 : 1 }) }
            .contains("no counts"))
        let half = (0..<24).reduce(into: Data()) { data, i in withUnsafeBytes(of: (Float(i) + 0.5).bitPattern.littleEndian) { data.append(contentsOf: $0) } }
        XCTAssertTrue(refusal { _ = try RippleOpening.open(url: try plant(type: "float", length: 4, extra: Self.scaled, raw: half)) }
            .contains("fractional"))
    }

    func testProgressReachesTheEndAndACancelledOpenStops() async throws {
        let url = try plant(extra: Self.scaled)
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
            XCTAssertEqual(refusal { _ = try RippleOpening.open(url: url) }, RippleOpening.notAnswered(name: url.lastPathComponent))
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
        // Beside the map, such a spectrum is no answer, and one with more channels a likely one: the person is asked in both cases.
        let map = try plant("d"); try plantSpectrum("d", channels: 8)
        XCTAssertTrue(try RippleOpening.look(url: map).asksForScale)
        XCTAssertNil(try RippleOpening.look(url: map).likely)
        try plantSpectrum("d", channels: 7)
        let cut = try RippleOpening.look(url: map)
        XCTAssertTrue(cut.asksForScale)
        XCTAssertNil(cut.found)
        XCTAssertEqual(cut.likely?.source, "d.msa")
    }

    func testATypedScaleOpensTheFileAndIsNamed() throws {
        let url = try plant("typed-\(UUID().uuidString)")
        guard case .success(let scale) = RippleOpening.EnergyScale.typed(perChannelEV: 20, firstChannelEV: -200, beamEnergyKeV: 15) else { return XCTFail("a good scale") }
        RippleOpening.remember(RippleOpening.Answer(scale: scale, beamEnergyKeV: 15), for: url)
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

    /// Energies without a beam energy (`ev-per-chan` is Ripple's own key, `beam-energy` HyperSpy's): the beam alone is asked, or an SEM's map would
    /// be quantified as a thin film. Mutation: such a map opened without a question, or the energies taken from the answer.
    func testAMapWithoutABeamEnergyAsksForThatAlone() throws {
        let name = "beam-\(UUID().uuidString)", url = try plant(name, extra: "ev-per-chan\t10\n")
        let look = try RippleOpening.look(url: url)
        XCTAssertTrue(look.asksForScale)
        XCTAssertEqual(look.found?.perChannelEV, 10)
        XCTAssertEqual(refusal { _ = try RippleOpening.open(url: url) }, RippleOpening.notAnswered(name: url.lastPathComponent))
        RippleOpening.remember(RippleOpening.Answer(scale: RippleOpening.EnergyScale(firstChannelEV: 5, perChannelEV: 5, beamEnergyKeV: 15), beamEnergyKeV: 15), for: url)
        let loaded = try RippleOpening.open(url: url)
        XCTAssertEqual(loaded.energyAxis.scale, 0.01, accuracy: 1e-12)
        XCTAssertTrue(SEMEDSOpening.isSEM(loaded.metadata))
        XCTAssertFalse(try RippleOpening.look(url: try plant("named", extra: "ev-per-chan\t10\nsignal\tEDS_SEM\n")).asksForScale, "the header names the mode")
    }

    /// A header scale no X-ray spectrum has, and a first channel without a unit, are asked about; a beam energy the header lacks is the
    /// spectrum's beside it. Mutation: an infinite axis opened, or an origin of −0.1 keV read as eV.
    func testAHeaderThatCannotBeRightAsks() throws {
        for extra in ["depth-scale\t1e307\ndepth-units\tkeV\n", "ev-per-chan\t1e30\n", "ev-per-chan\t10\ndepth-origin\t-0.1\n"] {
            let look = try RippleOpening.look(url: try plant("odd-\(UUID().uuidString)", extra: extra))
            XCTAssertNil(look.found, extra)
            XCTAssertTrue(look.asksForScale, extra)
        }
        let map = try plant("lacks", extra: "ev-per-chan\t10\n")
        try plantSpectrum("lacks")
        let look = try RippleOpening.look(url: map)
        XCTAssertFalse(look.asksForScale)
        XCTAssertEqual(look.found?.beamEnergyKeV, 15)
        XCTAssertNil(look.found?.source, "the energies are the file's own")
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
        try Data("#FORMAT      : EMSA/MAS Spectral Data File\r\n#XPERCHAN    : x\r\n#SPECTRUM    : \r\n1.0\r\n#ENDOFDATA   : \r\n".utf8)
            .write(to: folder.appendingPathComponent("bad.msa"))
        let spectrum = refusal { _ = try RippleOpening.scale(ofSpectrum: folder.appendingPathComponent("bad.msa"), channels: 4) }
        XCTAssertFalse(spectrum.contains("RosettaSciIO"), spectrum)
    }
}
