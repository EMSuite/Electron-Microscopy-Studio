//
//  NPYImageReader.swift
//  Role: open NumPy's own array file (`.npy`) as the app's `CalibratedImage`: how a processed image, a map or an image series leaves a
//        Python script. The file is read by FormatoKit's `NPYReader`, value for value what `numpy.load` returns.
//
//        THE FILE STATES A SHAPE AND NOTHING ELSE, no scale and no meaning, so the shape decides. Dimensions of length 1 are left out, as
//        HyperSpy does. Two that are left are an image; three are an image series (`ImageFrames`); four are a 4D-STEM scan, which 4DSTEM
//        Studio opens. An array with 3 or 4 values in its last dimension is refused: it can be a colour picture or three images, and read
//        as a series it would show slices of them.
//        WHICH DIMENSION IS THE FRAMES: the first, NumPy's habit, or the last, MATLAB's and Fortran's (`framesAreLast`); a series read
//        along its last dimension says so. A frame stands as NumPy gives it either way: `a[k]` or `a[:, :, k]`, rows by columns.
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
        /// 3 or 4 values in the last of three or four dimensions.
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
            case .colour(let shape) where shape.count > 3:
                "its shape \(Self.sizes(shape)) is that of a series of colour pictures. Save one colour as its own array."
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
        package static let framesFirst = "the array's first dimension is taken as the frames"
        package static let framesLast = "the array's last dimension is taken as the frames"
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
        // NumPy's dimensions, those of length 1 left out: `long` are their places in the array as saved.
        let saved = file.storedShape, long = saved.indices.filter { saved[$0] > 1 }, shape = long.map { saved[$0] }
        switch shape.count {
        case 2: break
        case 3, 4:
            if let last = shape.last, last == 3 || last == 4 { throw Refusal.colour(shape: shape) }
            if shape.count == 4 { throw Refusal.scan(shape: shape) }
        default: throw shape.count < 2 ? Refusal.list : Refusal.dimensions(shape: shape)
        }
        let isSeries = shape.count == 3, framesLast = isSeries && framesAreLast(shape, isFortran: file.isTransposed)
        let frames = isSeries ? (framesLast ? long[2] : long[0]) : nil
        // Said unless the array says it itself: a square image after the number of its frames.
        let taken = !isSeries || (shape[1] == shape[2] && shape[0] != shape[1]) ? [] : [framesLast ? Note.framesLast : Note.framesFirst]
        let picture = long.filter { $0 != frames }, height = saved[picture[0]], width = saved[picture[1]]
        let frameCount = frames.map { saved[$0] } ?? 1
        // An array of more than two dimensions in Fortran order comes from the kit with its dimensions in reverse, so each frame turned over.
        let array = file.signal.array, isReversed = file.isTransposed
        let frameAxis = frames.map { isReversed ? saved.count - 1 - $0 : $0 }
        let fileName = formatoDisplayFileName(path)
        return ImageFrames(frameCount: frameCount, width: width, height: height, x: nil, y: nil, acquisition: AcquisitionMetadata(),
                           frameBytes: nil) { index in
            var start = array.shape.map { _ in 0 }, count = array.shape
            if let frameAxis { start[frameAxis] = index; count[frameAxis] = 1 }
            let slab: FormatoArray
            do { slab = try array.read(start: start, count: count) } catch FormatoReadError.truncated { throw Refusal.truncated }
            let place = isSeries ? [ImageFrames.note(index, of: frameCount)] : []
            let pixels = StoredPixels(slab)
            return CalibratedImage(width: width, height: height, stored: isReversed ? pixels.turned(width: width, height: height) : pixels, x: nil, y: nil,
                                   fileName: fileName, source: place.first ?? "NumPy array", voltage: nil,
                                   notes: place + [Note.noScale] + taken)
        }
    }

    /// Whether the frames of a series of `shape` are its last dimension. Two equal dimensions beside a third are a square image's: the
    /// third is the frames. Otherwise the order of the values says it, in which a frame lies in one piece: a script's own series has its
    /// frames first, an array from MATLAB (`scipy.io.loadmat`) or a transposed one is in Fortran order and has them last. (Up to 4 in the
    /// first dimension are no image's rows: a transposed picture's colours, most likely, which are then the frames.)
    static func framesAreLast(_ shape: [Int], isFortran: Bool) -> Bool {
        let byOrder = isFortran && shape[0] > 4
        if shape[0] == shape[1] { return shape[1] != shape[2] || byOrder }
        return shape[1] != shape[2] && byOrder
    }
}

private nonisolated extension StoredPixels {
    /// The pixels of an image that lie column after column, row after row.
    func turned(width: Int, height: Int) -> StoredPixels {
        func turn<T>(_ v: [T]) -> [T] {
            [T](unsafeUninitializedCapacity: v.count) { rows, count in
                for y in 0..<height { for x in 0..<width { (rows.baseAddress! + y * width + x).initialize(to: v[x * height + y]) } }
                count = v.count
            }
        }
        return switch self {
        case .uint8(let v): .uint8(turn(v))
        case .uint16(let v): .uint16(turn(v))
        case .float32(let v): .float32(turn(v))
        }
    }
}
