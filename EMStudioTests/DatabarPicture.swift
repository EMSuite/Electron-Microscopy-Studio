//
//  DatabarPicture.swift
//  The picture the databar and the split are tested on (#1315): bright discs that touch, on a noisy ground, and a databar of drawn
//  strokes at one edge, with no vendor record. `tiff()` is the same picture as a plain 8-bit TIFF, for the tests that open a file.
//

import Foundation
import ImagoCore
import TEMCore

nonisolated enum DatabarPicture {
    static let width = 200, scanRows = 160, barRows = 30
    /// Two pairs and a row of three that touch, and one disc alone: eight discs in four connected objects.
    static let discs: [(x: Int, y: Int)] = [(30, 30), (51, 33), (100, 30), (100, 52), (150, 110), (171, 110), (171, 133), (40, 110)]
    static let connectedObjects = 4
    static let radius = 12

    /// The scan's pixels: 50 to 60, 200 on a disc.
    static func scan() -> [Float] {
        var out = [Float](repeating: 0, count: width * scanRows)
        for y in 0..<scanRows {
            for x in 0..<width {
                let onDisc = discs.contains { ($0.x - x) * ($0.x - x) + ($0.y - y) * ($0.y - y) <= radius * radius }
                out[y * width + x] = onDisc ? 200 : Float(50 + (x * 73 + y * 151 + x * y * 7) % 11)
            }
        }
        return out
    }

    /// The databar's pixels: `ink` strokes two pixels wide, as text has, on one level of `ground`.
    static func bar(ground: Float = 0, ink: Float = 255) -> [Float] {
        var out = [Float](repeating: ground, count: width * barRows)
        for y in 8..<20 {
            for x in 10..<(width - 20) where x % 6 < 2 { out[y * width + x] = ink }
        }
        return out
    }

    static func image(_ pixels: [Float], scale: Double? = nil) -> CalibratedImage {
        let axis = scale.map { AxisCalibration(scale: $0, unit: "nm") }
        return CalibratedImage(width: width, height: pixels.count / width, pixels: pixels, x: axis, y: axis, fileName: "discs.tif",
                               source: "page 1", voltage: nil)
    }

    /// The scan with its databar under it, or over it.
    static func pixels(top: Bool = false) -> [Float] { top ? bar() + scan() : scan() + bar() }

    /// `pixels` as a little-endian baseline TIFF: one strip of 8-bit grey, no vendor tag.
    static func tiff(_ pixels: [Float]) -> Data {
        func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)] }
        func le32(_ v: Int) -> [UInt8] { le16(v & 0xFFFF) + le16((v >> 16) & 0xFFFF) }
        let height = pixels.count / width
        // Tag, type (3 short, 4 long), value.
        let entries: [(Int, Int, Int)] = [(256, 4, width), (257, 4, height), (258, 3, 8), (259, 3, 1), (262, 3, 1),
                                          (273, 4, 8 + 2 + 9 * 12 + 4), (277, 3, 1), (278, 4, height), (279, 4, width * height)]
        var out: [UInt8] = [0x49, 0x49, 0x2A, 0x00] + le32(8) + le16(entries.count)
        for (tag, type, value) in entries { out += le16(tag) + le16(type) + le32(1) + le32(value) }
        out += le32(0)
        out += pixels.map { UInt8($0) }
        return Data(out)
    }
}
