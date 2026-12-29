//
//  NPYImageReader.swift
//  Role: open NumPy's own array file (`.npy`) as the app's `CalibratedImage`: how a processed image, a map or an image series leaves a
//        Python script. The file is read by FormatoKit's `NPYReader`, value for value what `numpy.load` returns.
//
//        THE FILE STATES A SHAPE AND NOTHING ELSE, no scale and no meaning, so the shape decides. Dimensions of length 1 are left out, as
//        HyperSpy does. Two that are left are an image; three are images one after another, the first dimension the frames (`ImageFrames`);
//        four are a 4D-STEM scan, which 4DSTEM Studio opens. An array with 3 or 4 values in its last dimension is refused: it can be a colour
//        picture or three images, and read as a stack it would show slices of them.
//        A series in Fortran order has its frames in the last dimension (`NPYReader.isTransposed`), and says so.
//

import Foundation
import FormatoCore
import FormatoNPY
import TEMBase

package nonisolated enum NPYImageReader {
    /// The extension read here, lower case.
    package static let extensions = ["npy"]

    package static func isNPY(path: String) -> Bool {
        extensions.contains((path as NSString).pathExtension.lowercased())
    }

    package enum Refusal: Error, Equatable {
        /// Four dimensions: a 4D-STEM scan.
        case scan(shape: [Int])
        /// 3 or 4 values in the last dimension.
        case colour(shape: [Int])
        case dimensions(shape: [Int])
        case list
        case notNumPy
        case truncated
        /// Values or a header the kit does not read, in its words.
        case holds(String)
        case header(String)

        init(_ error: NPYError) {
            switch error {
            case .notAnNPYFile: self = .notNumPy
            case .malformed(let why): self = .header(why)
            case .unsupported(let what): self = .holds(what)
            case .scanMismatch(let rows, let columns, let images): self = .dimensions(shape: [rows, columns, images])   // no scan is asked for here
            }
        }

        package var reason: String {
            switch self {
            case .scan(let shape): "it is a 4D-STEM scan (\(Self.sizes(shape))); open it in 4DSTEM Studio."
            case .colour(let shape):
                "its shape \(Self.sizes(shape)) is a colour picture's, or that of \(shape.last ?? 0) images in the last dimension. "
                    + "Save each image as its own array, or the frames in the first dimension."
            case .dimensions(let shape): "it is an array of \(shape.count) dimensions (\(Self.sizes(shape))), not an image."
            case .list: "it is a list of numbers, not an image."
            case .notNumPy: "it is not a NumPy array file."
            case .truncated: "the file ends before its array does."
            case .holds(let what): "it holds \(what)."
            case .header(let why): "its header cannot be read (\(why))."
            }
        }

        static func sizes(_ shape: [Int]) -> String { shape.map(String.init).joined(separator: " × ") }
    }

    package enum Note {
        package static let noScale = "a NumPy array: the file states no scale"
        package static let framesLast = "the frames are in the file's last dimension (Fortran order)"
    }

    /// The image at `path`; of a series, its first frame. Throws `Refusal`.
    package static func read(path: String) throws -> CalibratedImage { try frames(path: path).frame(0) }

    /// Why no room opens the file at `path`, from its header; nil for an image and for a series.
    package static func refusal(path: String) -> Refusal? {
        do { _ = try frames(path: path); return nil } catch { return error as? Refusal }
    }

    /// The images of the file, one read at a time; a single image is a series of one. Only the header is read here.
    package static func frames(path: String) throws -> ImageFrames {
        let file: NPYReader
        do { file = try NPYReader(path: path) } catch let error as NPYError { throw Refusal(error) } catch FormatoReadError.truncated {
            throw Refusal.truncated
        }
        let stored = file.storedShape.filter { $0 > 1 }
        let array = file.signal.array, shape = array.shape
        let long = shape.indices.filter { shape[$0] > 1 }
        switch long.count {
        case 2: break
        case 3: if !file.isTransposed, let last = stored.last, last == 3 || last == 4 { throw Refusal.colour(shape: stored) }
        case 4: throw Refusal.scan(shape: stored)
        default: throw long.count < 2 ? Refusal.list : Refusal.dimensions(shape: stored)
        }
        // The kit gives an array of more than two dimensions in Fortran order in reverse. One image among them is given as NumPy does.
        let turned = file.isTransposed && long.count == 2
        let first = shape[long[long.count - 2]], second = shape[long[long.count - 1]]
        let width = turned ? first : second, height = turned ? second : first
        let frameCount = long.count == 3 ? shape[long[0]] : 1
        let fileName = formatoDisplayFileName(path)
        return ImageFrames(frameCount: frameCount, width: width, height: height, x: nil, y: nil, acquisition: AcquisitionMetadata(),
                           frameBytes: nil) { index in
            var start = shape.map { _ in 0 }, count = shape
            if long.count == 3 { start[long[0]] = index; count[long[0]] = 1 }
            let slab: FormatoArray
            do { slab = try array.read(start: start, count: count) } catch FormatoReadError.truncated { throw Refusal.truncated }
            let place = frameCount > 1 ? [ImageFrames.note(index, of: frameCount)] : []
            let pixels = StoredPixels(slab)
            return CalibratedImage(width: width, height: height, stored: turned ? pixels.turned(rows: first, columns: second) : pixels, x: nil, y: nil,
                                   fileName: fileName, source: place.first ?? "NumPy array", voltage: nil,
                                   notes: place + [Note.noScale] + (frameCount > 1 && file.isTransposed ? [Note.framesLast] : []))
        }
    }
}

private nonisolated extension StoredPixels {
    /// The pixels of `rows` × `columns` with rows and columns exchanged.
    func turned(rows: Int, columns: Int) -> StoredPixels {
        func turn<T>(_ v: [T]) -> [T] { (0..<columns).flatMap { column in (0..<rows).map { v[$0 * columns + column] } } }
        return switch self {
        case .uint8(let v): .uint8(turn(v))
        case .uint16(let v): .uint16(turn(v))
        case .float32(let v): .float32(turn(v))
        }
    }
}
