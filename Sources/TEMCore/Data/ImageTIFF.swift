//
//  ImageTIFF.swift
//  Role: an image, or a series of frames of one size, written as a TIFF that keeps its counts and its scale: the values at the bit
//        depth they are held in (8 and 16 bit unsigned, 32 bit float), never the contrast on screen. The PNG (`ImageExport`) is the picture;
//        this is the data, for ImageJ, HyperSpy, GMS and this app.
//
//  THE FILE: TIFF 6.0 baseline, little-endian, no compression, one strip a page. Every directory stands before the first pixel and the
//  frames follow each other without a gap, so a series is written one frame at a time (`write(_:to:)`) and needs the memory of one.
//  A TIFF's offsets are 32 bit: a file past 4 GB is refused.
//
//  THE SCALE is written the two ways the readers know, as RosettaSciIO's writer does:
//    - ImageJ: `unit=` in the description and pixels per unit in XResolution and YResolution (ResolutionUnit none), when both axes are
//      calibrated in one unit. ImageJ's own word for µm is "micron" and for Å "angstrom";
//    - Gatan's tags 65003 to 65010: each axis's unit, offset and scale.
//  Both state the same unit, because readers take the unit from one and the number from the other. Metres (Velox) become nm or µm: a
//  pixel of 1e-11 m is no use as a ratio of two 32-bit numbers. An axis without a calibration gets none.
//
//  THE METHODS RECORD goes where ImageJ keeps an image's info text (tags 50838 and 50839, Image > Show Info), read back by
//  `info(in:)`.
//
//  INTERIM: delete at the FormatoKit version that writes TIFF; the kit reads this format and is where a writer belongs.
//

import Foundation
import ImagoCore
import TEMBase

package nonisolated enum ImageTIFF {
    package enum Refusal: Error, Equatable, LocalizedError {
        case tooLarge(bytes: Int)
        case noFrames
        case frameDiffers(frame: Int)

        package var errorDescription: String? {
            switch self {
            case .tooLarge(let bytes):
                "The TIFF would be \(UnitDisplay.fixed(Double(bytes) / 1e9, places: 1)) GB; a TIFF holds at most \(UnitDisplay.fixed(4.2, places: 1)) GB. "
                    + "Bin or crop the images, or export fewer frames."
            case .noFrames: "There is no frame to export."
            case .frameDiffers(let frame): "Frame \(frame) has another size or bit depth than the first, so the series is not one TIFF."
            }
        }
    }

    /// What goes into the file beside the pixels.
    package struct Header: Sendable, Equatable {
        /// "Electron Microscopy Studio 2.7.0 (1)".
        package var software: String
        /// The text ImageJ shows as the image's info: the methods record's JSON.
        package var info: String?

        package init(software: String, info: String? = nil) {
            self.software = software
            self.info = info
        }
    }

    /// The frames of one file, asked for in order.
    package struct Frames: Sendable {
        package let count: Int
        package let frame: @Sendable (Int) throws -> CalibratedImage

        package init(count: Int, frame: @escaping @Sendable (Int) throws -> CalibratedImage) {
            self.count = count
            self.frame = frame
        }

        package init(_ image: CalibratedImage) { self.init(count: 1) { _ in image } }
    }

    // MARK: - Writing

    /// One image's file as bytes.
    package static func data(_ image: CalibratedImage, header: Header) throws -> Data {
        var out = Data()
        try write(Frames(image), header: header) { out.append($0) }
        return out
    }

    /// The file to `url`, a frame at a time, by the scratch file every export goes through (`ExportFile.write`). A cancelled task
    /// leaves `url` as it was. `progress` is told the fraction written.
    package static func write(_ frames: Frames, header: Header, to url: URL, progress: @Sendable (Double) -> Void = { _ in }) throws {
        try ExportFile.write(to: url) { handle in
            try write(frames, header: header, progress: progress) { try handle.write(contentsOf: $0) }
        }
    }

    /// The file's bytes, in order, handed to `put` a piece at a time.
    static func write(_ frames: Frames, header: Header, progress: @Sendable (Double) -> Void = { _ in }, put: (Data) throws -> Void) throws {
        guard frames.count > 0 else { throw Refusal.noFrames }
        let first = try frames.frame(0)
        try put(directories(of: first, count: frames.count, header: header))
        for k in 0..<frames.count {
            try Task.checkCancellation()
            let image = k == 0 ? first : try frames.frame(k)
            guard image.width == first.width, image.height == first.height, image.stored.bytesPerPixel == first.stored.bytesPerPixel else {
                throw Refusal.frameDiffers(frame: k + 1)
            }
            try put(bytes(image.stored))
            progress(Double(k + 1) / Double(frames.count))
        }
    }

    // MARK: - Directories

    /// The header and every page's directory, up to the first pixel.
    private static func directories(of image: CalibratedImage, count: Int, header: Header) throws -> Data {
        let page = image.width * image.height * image.stored.bytesPerPixel
        let size = try pixelBytes(page: page, count: count)
        let scale = Scale(image)
        let first = tags(of: image, scale: scale) + firstPageTags(count: count, scale: scale, header: header)
        let other = tags(of: image, scale: scale)
        // Directory sizes do not depend on the offsets in them, so the first pass with none gives the pixels' place.
        let firstSize = directory(first, at: 0, strip: 0, next: 0).count, otherSize = directory(other, at: 0, strip: 0, next: 0).count
        let head = 8 + firstSize + (count - 1) * otherSize
        let pixels = (head + 15) / 16 * 16
        guard size <= Int(UInt32.max) - pixels else { throw Refusal.tooLarge(bytes: size + pixels) }
        var out = Data([0x49, 0x49, 42, 0, 8, 0, 0, 0])
        for k in 0..<count {
            let at = out.count, size = k == 0 ? firstSize : otherSize
            out.append(directory(k == 0 ? first : other, at: at, strip: pixels + k * page, next: k == count - 1 ? 0 : at + size))
        }
        out.append(Data(count: pixels - out.count))
        return out
    }

    /// The bytes of `count` pages of `page` bytes, refused when a tag's 32 bits cannot hold them.
    package static func pixelBytes(page: Int, count: Int) throws -> Int {
        let (size, overflow) = page.multipliedReportingOverflow(by: count)
        guard !overflow, size <= Int(UInt32.max) else { throw Refusal.tooLarge(bytes: overflow ? .max : size) }
        return size
    }

    /// One tag: its TIFF type, how many values, and their bytes.
    private struct Tag {
        let code: UInt16
        let type: UInt16
        let count: Int
        let bytes: Data

        static func short(_ code: UInt16, _ value: Int) -> Tag { Tag(code: code, type: 3, count: 1, bytes: little(UInt16(value))) }
        static func long(_ code: UInt16, _ values: [Int]) -> Tag {
            Tag(code: code, type: 4, count: values.count, bytes: values.reduce(into: Data()) { $0.append(little(UInt32($1))) })
        }
        static func rational(_ code: UInt16, _ value: (UInt32, UInt32)) -> Tag {
            Tag(code: code, type: 5, count: 1, bytes: little(value.0) + little(value.1))
        }
        static func double(_ code: UInt16, _ value: Double) -> Tag { Tag(code: code, type: 12, count: 1, bytes: little(value.bitPattern)) }
        /// Latin-1 with its closing zero, as GMS and RosettaSciIO write "µm".
        static func text(_ code: UInt16, _ value: String) -> Tag {
            let bytes = (value.data(using: .isoLatin1, allowLossyConversion: true) ?? Data()) + [0]
            return Tag(code: code, type: 2, count: bytes.count, bytes: bytes)
        }
    }

    private static let stripOffsets: UInt16 = 273

    private static func tags(of image: CalibratedImage, scale: Scale) -> [Tag] {
        let bytes = image.stored.bytesPerPixel
        var float = false
        if case .float32 = image.stored { float = true }
        return [.long(256, [image.width]), .long(257, [image.height]), .short(258, bytes * 8), .short(259, 1), .short(262, 1),
                .long(stripOffsets, [0]), .short(277, 1), .long(278, [image.height]), .long(279, [image.width * image.height * bytes]),
                .rational(282, scale.perUnit.x), .rational(283, scale.perUnit.y), .short(296, 1), .short(339, float ? 3 : 1)]
    }

    private static func firstPageTags(count: Int, scale: Scale, header: Header) -> [Tag] {
        var lines = ["ImageJ=1.54f"]
        if count > 1 { lines += ["images=\(count)", "frames=\(count)", "loop=false"] }
        if let unit = scale.imageJUnit { lines.append("unit=\(unit)") }
        if let origin = scale.origin { lines += ["xorigin=\(origin.x)", "yorigin=\(origin.y)"] }
        var out: [Tag] = [.text(270, lines.joined(separator: "\n") + "\n"), .text(305, header.software)]
        for (axis, codes) in [(scale.x, (65003, 65006, 65009)), (scale.y, (65004, 65007, 65010))] as [(AxisCalibration?, (UInt16, UInt16, UInt16))] {
            guard let axis else { continue }
            out += [.text(codes.0, axis.unit), .double(codes.1, axis.origin == 0 ? 0 : axis.offset), .double(codes.2, axis.scale)]
        }
        if let info = header.info {
            var text = Data(capacity: info.utf16.count * 2)
            for unit in info.utf16 { text.append(little(unit)) }
            // ImageJ's metadata block: "IJIJ", then each entry's four letters and its number of values, then the values.
            let block = little(imageJMagic) + little(infoType) + little(UInt32(1)) + text
            out += [.long(50838, [12, text.count]), Tag(code: 50839, type: 1, count: block.count, bytes: block)]
        }
        return out
    }

    private static let imageJMagic: UInt32 = 0x494A_494A   // "IJIJ"
    private static let infoType: UInt32 = 0x696E_666F   // "info"

    /// A directory at `at`: its entries by tag number, then the values longer than four bytes, each at an even offset.
    private static func directory(_ tags: [Tag], at: Int, strip: Int, next: Int) -> Data {
        let tags = tags.sorted { $0.code < $1.code }
        var entries = little(UInt16(tags.count)), values = Data()
        let valuesAt = at + 2 + 12 * tags.count + 4
        for tag in tags {
            entries += little(tag.code) + little(tag.type) + little(UInt32(tag.count))
            let bytes = tag.code == stripOffsets ? little(UInt32(strip)) : tag.bytes
            if bytes.count <= 4 {
                entries += bytes + Data(count: 4 - bytes.count)
            } else {
                entries += little(UInt32(valuesAt + values.count))
                values += bytes + Data(count: bytes.count % 2)
            }
        }
        return entries + little(UInt32(next)) + values
    }

    private static func little<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }

    /// The pixels as they lie in memory: every Mac and iPad is little-endian.
    private static func bytes(_ stored: StoredPixels) -> Data {
        switch stored {
        case .uint8(let v): Data(v)
        case .uint16(let v): v.withUnsafeBytes { Data($0) }
        case .float32(let v): v.withUnsafeBytes { Data($0) }
        }
    }

    // MARK: - The scale

    /// The image's calibration as the file states it.
    private struct Scale {
        let x: AxisCalibration?
        let y: AxisCalibration?
        /// The unit in ImageJ's words, when both axes have the same one.
        let imageJUnit: String?
        /// Pixels a unit along each axis; 1 for an image ImageJ gets no scale for.
        let perUnit: (x: (UInt32, UInt32), y: (UInt32, UInt32))
        /// The physical zero's pixel, when it is not the first.
        let origin: (x: Double, y: Double)?

        init(_ image: CalibratedImage) {
            let x = ImageTIFF.stated(image.x), y = ImageTIFF.stated(image.y, like: x)
            self.x = x
            self.y = y
            if let x, let y, x.unit == y.unit {
                imageJUnit = ["µm": "micron", "Å": "angstrom", "1/Å": "1/angstrom"][x.unit] ?? x.unit
                perUnit = (ImageTIFF.ratio(1 / x.scale), ImageTIFF.ratio(1 / y.scale))
                origin = x.origin == 0 && y.origin == 0 ? nil : (x.origin, y.origin)
            } else {
                imageJUnit = nil
                perUnit = ((1, 1), (1, 1))
                origin = nil
            }
        }
    }

    /// An axis in a unit the file's text can hold: metres as nm, or as µm from 1 µm a pixel (or in the unit `like` has); the Greek mu
    /// as the micro sign; "Å⁻¹" and "nm⁻¹" as "1/Å" and "1/nm". Nil for an axis that is not calibrated.
    static func stated(_ axis: AxisCalibration?, like other: AxisCalibration? = nil) -> AxisCalibration? {
        guard let axis, axis.isCalibrated, axis.origin.isFinite else { return nil }
        if axis.unit == "m" {
            let micro = other.map { $0.unit == "µm" } ?? (axis.scale >= 1e-6)
            return AxisCalibration(scale: axis.scale * (micro ? 1e6 : 1e9), unit: micro ? "µm" : "nm", origin: axis.origin)
        }
        var unit = axis.unit.replacingOccurrences(of: "\u{3BC}", with: "\u{B5}").replacingOccurrences(of: "\u{212B}", with: "\u{C5}")
        if unit == "um" { unit = "µm" }
        if unit.hasSuffix("⁻¹") { unit = "1/" + unit.dropLast(2) }
        return AxisCalibration(scale: axis.scale, unit: unit, origin: axis.origin)
    }

    /// The ratio of two 32-bit numbers nearest `value`, by its continued fraction.
    static func ratio(_ value: Double) -> (UInt32, UInt32) {
        let limit = Double(UInt32.max)
        guard value.isFinite, value > 0 else { return (1, 1) }
        guard value < limit else { return (.max, 1) }
        guard value > 1 / limit else { return (1, .max) }
        var (n0, d0, n1, d1) = (0.0, 1.0, 1.0, 0.0), rest = value
        while true {
            let whole = rest.rounded(.down), n = whole * n1 + n0, d = whole * d1 + d0
            guard n <= limit, d <= limit else { break }
            (n0, d0, n1, d1) = (n1, d1, n, d)
            let fraction = rest - whole
            guard fraction > 0, abs(n / d - value) > value * 1e-16 else { break }
            rest = 1 / fraction
        }
        return d1 > 0 ? (UInt32(n1), UInt32(d1)) : (.max, 1)
    }

    // MARK: - Reading back

    /// The info text of a file this writer made; nil for any other file, or one without it.
    package static func info(in file: Data) -> String? {
        let file = file.startIndex == 0 ? file : Data(file)
        func number(_ at: Int, _ bytes: Int) -> Int? {
            guard at >= 0, at + bytes <= file.count else { return nil }
            return (0..<bytes).reduce(0) { $0 | Int(file[at + $1]) << (8 * $1) }
        }
        guard file.prefix(4) == Data([0x49, 0x49, 42, 0]), let at = number(4, 4), let count = number(at, 2) else { return nil }
        for k in 0..<count {
            let entry = at + 2 + 12 * k
            guard number(entry, 2) == 50839, let size = number(entry + 4, 4), let block = number(entry + 8, 4), size > 12, block + size <= file.count,
                  number(block, 4) == Int(imageJMagic), number(block + 4, 4) == Int(infoType) else { continue }
            return String(data: file[(block + 12)..<(block + size)], encoding: .utf16LittleEndian)
        }
        return nil
    }
}
