import Foundation
import ShellEDXModel
import SpectroEDX
import SpectroEELS
@testable import EMStudio
import TEMCore
import TEMSession
import XCTest

/// A level under the whole low loss counts into the total and into I₀ and makes t/λ wrong: the room says so beside it (#1479).
nonisolated final class EELSDarkLevelTests: XCTestCase {
    /// The planted map of `EELSRoomTests` (0.5 eV a channel, the peak at channel 10 after `lead` more channels) on a level of `level` counts a channel.
    private static func image(level: Double, lead: Int = 0, tail: Double = 0) throws -> LowLossSpectrumImage {
        let planted = try EELSRoomTests.image(), n = planted.channels, wide = n + lead
        var counts = [Double](repeating: level, count: planted.pixelCount * wide)
        for p in 0..<planted.pixelCount {
            planted.storedCounts.withRow(start: p * n, count: n) { row in for c in 0..<n { counts[p * wide + lead + c] += row[c] } }
            // The peak's own tail, falling with the square of the distance.
            for c in 0..<(lead + 9) { counts[p * wide + c] += tail / pow(Double(lead + 10 - c), 2) }
        }
        return try LowLossSpectrumImage(nx: planted.nx, ny: planted.ny, channels: wide, counts: counts,
                                        energyOffsetEV: planted.energyOffsetEV - Double(lead) * planted.energyScaleEV, energyScaleEV: planted.energyScaleEV)
    }

    @MainActor private func room(level: Double, tail: Double = 0) async throws -> EELSSession {
        let session = EELSSession()
        await session.bind(LoadedEELS(fileName: "planted.dm4", image: try Self.image(level: level, lead: 20, tail: tail), beamEnergyKeV: nil,
                                      convergenceMrad: 0, collectionMrad: 10, origin: "planted")).value
        session.setThreshold(.fixed(2.5))
        await session.settled()
        return session
    }

    /// The level is found, and what it adds is what this map's t/λ has over the same map's without a level: too high in the thin pixels, too low in the
    /// thick ones. Red before: nothing said it.
    @MainActor func testALevelUnderTheSpectraIsSaidBesideTheThickness() async throws {
        let clean = try await room(level: 0), session = try await room(level: 5)
        XCTAssertNil(clean.darkLevel); XCTAssertNil(clean.mapWarning)
        let level = try XCTUnwrap(session.darkLevel), map = try XCTUnwrap(session.map), without = try XCTUnwrap(clean.map)
        XCTAssertEqual(level.countsPerChannel, 5, accuracy: 1e-9)
        let added = try zip(map.pixels, without.pixels).map { try XCTUnwrap($0.tOverLambda) - XCTUnwrap($1.tOverLambda) }.sorted()
        let adds = try XCTUnwrap(level.addsToTOverLambda)
        XCTAssertEqual(adds.lowerBound, EELSThicknessStats.quantile(sorted: added, 0.05), accuracy: 1e-9)
        XCTAssertEqual(adds.upperBound, EELSThicknessStats.quantile(sorted: added, 0.95), accuracy: 1e-9)

        let words = try XCTUnwrap(session.mapWarning(locale: UnitDisplay.point))
        XCTAssertTrue(words.contains("a count of about 5 in every channel") && words.contains("too high and up to") && words.contains("too low"), words)
        XCTAssertEqual(session.settledThickness?.warnings.first, session.mapWarning)
        XCTAssertTrue(session.diagnosticsCSV?.contains(words) ?? false)
        XCTAssertEqual(ResultsLedger.EELSResults.settled(session)?.thicknessCaveat, words, "a results file has a point in every language")
        XCTAssertTrue(session.methodJSON?.contains("\"counts_per_channel_before_the_peak\" : 5") ?? false, session.methodJSON ?? "")
        XCTAssertFalse(clean.methodJSON?.contains("before_the_peak") ?? true)

        session.close()
        XCTAssertNil(session.darkLevel); XCTAssertNil(session.mapWarning)
    }

    /// Too much subtracted lowers t/λ, and much too much takes it away. A level too small to matter is not said, nor is the tail of the peak itself,
    /// which climbs towards it.
    @MainActor func testWhatIsSaidAndWhatIsNot() async throws {
        let below = try await room(level: -2)
        XCTAssertLessThan(try XCTUnwrap(below.darkLevel?.addsToTOverLambda).lowerBound, 0)
        XCTAssertTrue(below.mapWarning(locale: UnitDisplay.point)?.contains("about 2 below zero in every channel") ?? false, below.mapWarning ?? "none")
        let far = try await room(level: -200)
        XCTAssertNil(try XCTUnwrap(far.map).pixels.compactMap(\.tOverLambda).first)
        XCTAssertNil(try XCTUnwrap(far.darkLevel).addsToTOverLambda)
        XCTAssertEqual(far.settledThickness?.warnings.first, far.mapWarning, "said although there is no t/λ to stand beside")
        let small = try await room(level: 0.05), tail = try await room(level: 0, tail: 400)
        XCTAssertNil(small.mapWarning); XCTAssertNil(tail.mapWarning)
    }

    /// The flat stretch before the peak, and the axes that have none.
    func testThePlateauBeforeThePeak() {
        func sums(_ before: [Double]) -> [Double] { before + [400, 1000, 400] + [Double](repeating: 7, count: 40) }
        func flat(_ channels: Int) -> [Double] { [Double](repeating: 7, count: channels) }
        XCTAssertEqual(try XCTUnwrap(EELSDarkLevel.plateau(sums(flat(20)))), 7, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(EELSDarkLevel.plateau(sums([0, 0, 0] + flat(20)))), 7, accuracy: 1e-12, "after dead channels")
        XCTAssertNil(EELSDarkLevel.plateau(sums(flat(7))), "too few channels before the rise")
        XCTAssertNil(EELSDarkLevel.plateau(sums([Double](repeating: 0, count: 20))), "no counts, no level")
        XCTAssertNil(EELSDarkLevel.plateau(sums((0..<20).map { 400 / pow(Double(21 - $0), 2) })), "the peak's tail")
        XCTAssertNil(EELSDarkLevel.plateau(sums((0..<20).map { $0 % 2 == 0 ? 9 : -8 })), "scatter about zero")
        XCTAssertNil(EELSDarkLevel.plateau([])); XCTAssertNil(EELSDarkLevel.plateau([3, 3, 3]))
    }

    /// Each sentence for what a level does to t/λ.
    func testTheWords() {
        func words(_ counts: Double, _ adds: ClosedRange<Double>?) -> String {
            EELSDarkLevel(countsPerChannel: counts, addsToTOverLambda: adds).warning(locale: UnitDisplay.point)
        }
        XCTAssertEqual(words(12, 0.31...0.35), "Before the zero-loss peak each pixel has a count of about 12 in every channel, where there should be none. "
            + "If that is the detector's dark level, t/λ comes out 0.31 to 0.35 too high, depending on the pixel: correct it in the file and open it again.")
        XCTAssertTrue(words(12, 0.351...0.352).contains("t/λ comes out about 0.35 too high:"))
        XCTAssertTrue(words(12, -0.01...0.35).contains("t/λ comes out up to 0.35 too high:"))
        XCTAssertTrue(words(12, -0.4 ... -0.1).contains("t/λ comes out 0.1 to 0.4 too low, depending on the pixel:"))
        XCTAssertTrue(words(12, -0.4...1.4).contains("t/λ comes out up to 1.4 too high and up to 0.4 too low, depending on the pixel:"))
        XCTAssertTrue(words(-300, nil).contains("If too much dark level was subtracted, t/λ says nothing about the thickness:"))
    }

    /// The regions' rows and their file say it too.
    @MainActor func testTheRegionsAndTheirFileSayItToo() async throws {
        let session = try await room(level: 5)
        XCTAssertNotNil(session.drawRegion(.rectangle(PixelRect(x0: 0, y0: 0, x1: 2, y1: 2))))
        await session.settled()
        let words = try XCTUnwrap(session.mapWarning(locale: UnitDisplay.point))
        XCTAssertEqual(session.pinRowsWarning, words)
        XCTAssertTrue(session.regionsCSV?.contains(words) ?? false)
    }
}
