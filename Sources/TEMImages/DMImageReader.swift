//
//  DMImageReader.swift
//  Role: a Digital Micrograph file's image as the app's `CalibratedImage`: which object of the file the open shows
//        (`primaryImageObject`, else the first image stack, #536), the image with its axes carried over unchanged, and the words for a
//        file that holds none (`describe`). Moved out of `TEMCore/Data/ImageOpening.swift` unchanged (#1302), so the iPad app reads DM3 and DM4 with the
//        same rule; `ImageOpening` forwards here.
//

import Foundation
import FormatoCore
import FormatoDM
import ImagoCore
import TEMBase

package nonisolated enum DMImageReader {
    /// A file with no object the open shows; `objects` says what it holds (`describe`).
    package struct NoImage: Error, Equatable {
        package let objects: String
    }

    /// An image stack the open would show and cannot read.
    package struct StackNotRead: Error, Equatable {
        /// One sentence for the person who opened the file.
        package let reason: String

        init(_ error: DM4Error) {
            reason = switch error {
            case .unsupportedDataType: "its image stack holds complex, colour or packed pixels, which are not read."
            case .truncated: "the file ends before its image stack does."
            case .cannotOpen(let detail): "its image stack is not read: \(detail)"
            default: "its image stack is not read: \(error.localizedDescription)"
            }
        }
    }

    /// The image of the DM3 or DM4 file at `path`, at its stored bit depth; the first frame of a file that holds a stack and no image.
    package static func read(path: String) throws -> CalibratedImage {
        let objects = try DM4Experiment.list(path: path)
        if let object = primaryImageObject(in: objects) {
            return calibratedImage(try DM4Experiment.readStoredImage(path: path, index: object.index), fileName: formatoDisplayFileName(path))
        }
        guard let stack = try ImageFrames.open(path: path) else { throw NoImage(objects: describe(objects)) }
        return try stack.frame(0)
    }

    /// The object a DM file's open shows: the first that is an image (two dimensions larger than one, one unit, no energy axis), not a
    /// thumbnail, an EELS object or a spectrum image; in a file with none, the first map GMS computed from spectra (`isMap`).
    package static func primaryImageObject(in objects: [DM4ImageObject]) -> DM4ImageObject? {
        objects.first { $0.role != .thumbnail && $0.role != .eels && imageAxes($0) != nil
            && !hasMixedUnits($0) && !isSpectrumImage($0) && !hasEnergyAxis($0) } ?? objects.first(where: isMap)
    }

    /// An EELS object that is a picture, not spectra: two dimensions, both a length in the same unit. GMS leaves the EELS signal on a map it
    /// computes from a spectrum image, a thickness map for one (Zenodo 18016957 holds two), and only the axes tell it from a line scan.
    package static func isMap(_ object: DM4ImageObject) -> Bool {
        guard object.role == .eels, let (x, y) = imageAxes(object), let unit = x?.units, unit == y?.units else { return false }
        return ["pm", "Å", "nm", "µm", "μm", "um", "mm"].contains(unit)
    }

    /// The image stack a DM file's open shows: the first (`DM4ImageObject.isImageStack`, the kit's rule) of a file with no image to show, so
    /// a file that opened on an image before stacks were read (#536) still opens on it.
    package static func imageStackObject(in objects: [DM4ImageObject]) -> DM4ImageObject? {
        primaryImageObject(in: objects) == nil ? objects.first(where: \.isImageStack) : nil
    }

    /// The object a DM file's open shows: its image, else its image stack; nil for a file that holds neither.
    package static func shownObject(in objects: [DM4ImageObject]) -> DM4ImageObject? {
        primaryImageObject(in: objects) ?? imageStackObject(in: objects)
    }

    /// One of the two image axes is in eV or keV: a line scan (positions × channels), whose other axis may carry no unit, so `hasMixedUnits`
    /// does not see it. Drawn as an image it would be a picture of spectra, opened beside the EELS room's refusal (#559).
    private static func hasEnergyAxis(_ object: DM4ImageObject) -> Bool {
        guard let (x, y) = imageAxes(object) else { return false }
        return [x, y].contains { isEnergy($0?.units ?? "") }
    }

    /// The axes of an object's two dimensions larger than one, in file order (x first); nil unless exactly two.
    private static func imageAxes(_ object: DM4ImageObject) -> (DM4Axis?, DM4Axis?)? {
        let big = object.dimensions.indices.filter { object.dimensions[$0] > 1 }
        guard big.count == 2 else { return nil }
        func axis(_ i: Int) -> DM4Axis? { object.axes.indices.contains(i) ? object.axes[i] : nil }
        return (axis(big[0]), axis(big[1]))
    }

    /// GMS's own tag (`ImageTags.Meta Data.Format`, read by DM4Experiment) names the object a spectrum image.
    private static func isSpectrumImage(_ object: DM4ImageObject) -> Bool {
        object.metaDataFormat == "Spectrum image"
    }

    /// Both axes state a unit, and not the same one. An axis with no unit is uncalibrated, not different.
    private static func hasMixedUnits(_ object: DM4ImageObject) -> Bool {
        guard let (x, y) = imageAxes(object), let ux = x?.units, let uy = y?.units,
              !ux.isEmpty, !uy.isEmpty else { return false }
        return ux != uy
    }

    /// A `DM4Image` as macTEM's image; the axes are carried over unchanged.
    package static func calibratedImage(_ image: DM4Image, fileName: String) -> CalibratedImage {
        calibratedImage(width: image.width, height: image.height, stored: .float32(image.pixels), object: image.object,
                        xAxis: image.xAxis, yAxis: image.yAxis, fileName: fileName)
    }

    /// A DM image at its stored bit depth (#566), as `calibratedImage(_: DM4Image, fileName:)` reads it otherwise.
    package static func calibratedImage(_ image: DM4StoredImage, fileName: String, notes: [String] = []) -> CalibratedImage {
        calibratedImage(width: image.width, height: image.height, stored: StoredPixels(image.pixels), object: image.object,
                        xAxis: image.xAxis, yAxis: image.yAxis, fileName: fileName, notes: notes)
    }

    /// The axes as the file states them, nil where it wrote none.
    static func axes(x: DM4Axis?, y: DM4Axis?) -> (x: AxisCalibration?, y: AxisCalibration?) {
        func axis(_ a: DM4Axis?) -> AxisCalibration? {
            a.map { AxisCalibration(scale: $0.scale, unit: $0.units, origin: $0.origin) }
        }
        return (axis(x), axis(y))
    }

    private static func calibratedImage(width: Int, height: Int, stored: StoredPixels, object: DM4ImageObject,
                                        xAxis: DM4Axis?, yAxis: DM4Axis?, fileName: String, notes: [String] = []) -> CalibratedImage {
        let (x, y) = axes(x: xAxis, y: yAxis)
        let name = object.name.isEmpty ? "" : " · \(object.name)"
        return CalibratedImage(width: width, height: height, stored: stored,
                               x: x, y: y, fileName: fileName,
                               source: "ImageList.\(object.index)\(name)",
                               voltage: object.voltage, notes: notes)
    }

    /// What a refused file holds, in words for the message (#532): "an image stack of 3 frames of 2020 × 2020 and 3 profiles of
    /// 2020 points". Identical objects are counted once; a thumbnail is named only when it is all the file holds. Units decide
    /// between a spectrum (an energy axis) and a profile, and between a spectrum image and a stack.
    package static func describe(_ objects: [DM4ImageObject]) -> String {
        let content = objects.filter { $0.role != .thumbnail }
        guard !content.isEmpty else { return objects.isEmpty ? "no image objects" : "only a thumbnail" }
        var order: [String] = []
        var counts: [String: Int] = [:]
        for object in content {
            let words = phrase(object)
            if counts[words] == nil { order.append(words) }
            counts[words, default: 0] += 1
        }
        let listed = order.map { words -> String in
            let n = counts[words] ?? 1
            return n == 1 ? singular(words) : "\(n) \(plural(words))"
        }
        guard listed.count > 1 else { return listed[0] }
        return listed.dropLast().joined(separator: ", ") + " and " + listed[listed.count - 1]
    }

    /// One object's noun phrase without its article: "image stack of 3 frames of 16 × 2", "spectrum of 2048 channels".
    private static func phrase(_ object: DM4ImageObject) -> String {
        let big = object.dimensions.indices.filter { object.dimensions[$0] > 1 }
        let sizes = big.map { object.dimensions[$0] }
        let units = big.map { i in object.axes.indices.contains(i) ? object.axes[i]?.units ?? "" : "" }
        let energy = units.map(isEnergy)
        func by(_ values: [Int]) -> String { values.map(String.init).joined(separator: " × ") }
        switch sizes.count {
        case 0: return "single value"
        case 1: return energy[0] ? "spectrum of \(sizes[0]) channels" : "profile of \(sizes[0]) points"
        case 2:
            if let e = energy.firstIndex(of: true), energy.filter({ $0 }).count == 1 {
                return "line scan of \(sizes[1 - e]) positions with spectra of \(sizes[e]) channels"
            }
            if isSpectrumImage(object) { return "spectrum image of \(by(sizes)) positions" }
            if hasMixedUnits(object) { return "\(by(sizes)) object with its axes in \(units[0]) and \(units[1])" }
            return "\(by(sizes)) object"
        case 3:
            if let e = energy.firstIndex(of: true), energy.filter({ $0 }).count == 1 {
                let positions = sizes.indices.filter { $0 != e }.map { sizes[$0] }
                return "spectrum image of \(by(positions)) positions with spectra of \(sizes[e]) channels"
            }
            if object.isImageStack { return "image stack of \(sizes[2]) frames of \(sizes[0]) × \(sizes[1])" }
            // A spectrum image whose third axis is no energy loss: cathodoluminescence, say, in nm.
            if isSpectrumImage(object) { return "spectrum image of \(by(Array(sizes[..<2]))) positions with spectra of \(sizes[2]) channels" }
            return "\(by(sizes)) object"
        default: return "\(by(sizes)) object"
        }
    }

    private static func isEnergy(_ unit: String) -> Bool { ["ev", "kev"].contains(unit.lowercased()) }

    private static func singular(_ phrase: String) -> String {
        let vowel = phrase.first.map { "aeiou".contains($0) } ?? false
        return (vowel ? "an " : "a ") + phrase
    }

    /// The phrase's head noun in the plural: "image stacks of …", "spectra of …", "170 × 1 objects".
    private static func plural(_ phrase: String) -> String {
        for (one, many) in [("image stack", "image stacks"), ("spectrum image", "spectrum images"), ("spectrum", "spectra"),
                            ("profile", "profiles"), ("line scan", "line scans"), ("single value", "single values")]
        where phrase.hasPrefix(one) { return many + phrase.dropFirst(one.count) }
        if let range = phrase.range(of: " object") { return phrase.replacingCharacters(in: range, with: " objects") }
        return phrase
    }
}
