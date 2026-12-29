import Foundation
import SpectroEELS
@testable import EMStudio
import TEMCore
import TEMSession
import XCTest

/// A level under the whole low loss counts into the total and into I₀ and makes t/λ wrong: the room says so beside it (#1479).
nonisolated final class EELSDarkLevelTests: XCTestCase {
    private static let posix = Locale(identifier: "en_US_POSIX")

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

    /// The level is found, and what it adds is the difference between this map and the same map without a level. Red before: nothing said it.
    @MainActor func testALevelUnderTheSpectraIsSaidBesideTheThickness() async throws {
        let clean = try await room(level: 0), session = try await room(level: 5)
        XCTAssertNil(clean.darkLevel); XCTAssertNil(clean.mapWarning)
        let level = try XCTUnwrap(session.darkLevel), map = try XCTUnwrap(session.map), without = try XCTUnwrap(clean.map)
        XCTAssertEqual(level.countsPerChannel, 5, accuracy: 1e-9)
        let added = try zip(map.pixels, without.pixels).map { try XCTUnwrap($0.tOverLambda) - XCTUnwrap($1.tOverLambda) }.sorted()
        XCTAssertEqual(try XCTUnwrap(level.addsToTOverLambda), (added[added.count / 2 - 1] + added[added.count / 2]) / 2, accuracy: 1e-9)

        let words = try XCTUnwrap(session.mapWarning(locale: Self.posix))
        XCTAssertTrue(words.contains("a count of about 5,") && words.contains("too high"), words)
        XCTAssertEqual(session.settledThickness?.warnings.first, session.mapWarning)
        XCTAssertTrue(session.diagnosticsCSV?.contains(words) ?? false)
        XCTAssertTrue(session.methodJSON?.contains("\"counts_per_channel_before_the_peak\" : 5") ?? false, session.methodJSON ?? "")
        XCTAssertFalse(clean.methodJSON?.contains("before_the_peak") ?? true)
    }

    /// Too much subtracted lowers t/λ; a level too small to matter is not said, nor is the tail of the peak itself, which climbs towards it.
    @MainActor func testWhatIsSaidAndWhatIsNot() async throws {
        let below = try await room(level: -2)
        XCTAssertLessThan(try XCTUnwrap(below.darkLevel?.addsToTOverLambda), 0)
        XCTAssertTrue(below.mapWarning(locale: Self.posix)?.contains("about 2 below zero in every channel") ?? false, below.mapWarning ?? "none")
        let small = try await room(level: 0.05), tail = try await room(level: 0, tail: 400)
        XCTAssertNil(small.mapWarning); XCTAssertNil(tail.mapWarning)
    }

    /// The flat stretch before the peak, and the axes that have none.
    func testThePlateauBeforeThePeak() {
        func sums(_ before: [Double]) -> [Double] { before + [400, 1000, 400] + [Double](repeating: 7, count: 40) }
        XCTAssertEqual(try XCTUnwrap(EELSDarkLevel.plateau(sums([Double](repeating: 7, count: 20)))), 7, accuracy: 1e-12)
        XCTAssertNil(EELSDarkLevel.plateau(sums([Double](repeating: 7, count: 7))), "too few channels before the rise")
        XCTAssertNil(EELSDarkLevel.plateau(sums([Double](repeating: 0, count: 20))), "no counts, no level")
        XCTAssertNil(EELSDarkLevel.plateau(sums((0..<20).map { 400 / pow(Double(21 - $0), 2) })), "the peak's tail")
        XCTAssertNil(EELSDarkLevel.plateau(sums((0..<20).map { $0 % 2 == 0 ? 9 : -8 })), "scatter about zero")
        XCTAssertNil(EELSDarkLevel.plateau([])); XCTAssertNil(EELSDarkLevel.plateau([3, 3, 3]))
    }

    /// The regions' rows, the results table and the agent door carry it, their numbers with a point in every language.
    @MainActor func testTheRegionsAndTheirFileSayItToo() async throws {
        let session = try await room(level: 5)
        XCTAssertNotNil(session.drawRegion(.rectangle(PixelRect(x0: 0, y0: 0, x1: 2, y1: 2))))
        await session.settled()
        let words = try XCTUnwrap(session.mapWarning(locale: Self.posix))
        XCTAssertEqual(session.pinRowsWarning, words)
        XCTAssertTrue(session.regionsCSV?.contains(words) ?? false)
    }
}
