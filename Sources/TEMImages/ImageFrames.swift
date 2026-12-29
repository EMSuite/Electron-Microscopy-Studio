//
//  ImageFrames.swift
//  Role: the frames of a file whose picture is a stack, one read at a time as a `CalibratedImage`: a TIFF of several pages (or an ImageJ
//        stack) through FormatoKit's `TIFFSignals`, a DigitalMicrograph image stack (an in-situ, focal or tilt series) through its
//        `DM4ImageStack` (#536), a NumPy array of three dimensions (`NPYImageReader`). Opening reads headers only; a frame reads that frame's bytes. The Mac app steps through them
//        (`ImageStackSource`, TEMCore), the iPad app shows the first (`ImageFile`).
//

import Foundation
import FormatoCore
import FormatoDM
import FormatoTIFF
import ImagoCore
import TEMBase

package nonisolated struct ImageFrames: Sendable {
    package let frameCount: Int
    package let width: Int
    package let height: Int
    package let x: AxisCalibration?
    package let y: AxisCalibration?
    /// What the file records about the acquisition, for every frame; empty for a TIFF series, whose record is the file's.
    package let acquisition: AcquisitionMetadata
    /// The bytes one frame takes in the file; nil where the reader does not say (a TIFF, whose pages may be compressed; a NumPy array).
    package let frameBytes: Int?
    private let read: @Sendable (Int) throws -> CalibratedImage

    init(frameCount: Int, width: Int, height: Int, x: AxisCalibration?, y: AxisCalibration?, acquisition: AcquisitionMetadata, frameBytes: Int?,
         read: @escaping @Sendable (Int) throws -> CalibratedImage) {
        self.frameCount = frameCount; self.width = width; self.height = height; self.x = x; self.y = y
        self.acquisition = acquisition; self.frameBytes = frameBytes; self.read = read
    }

    /// Frame `index`, from 0, at the bit depth the file stores it.
    package func frame(_ index: Int) throws -> CalibratedImage {
        guard index >= 0, index < frameCount else {
            throw FormatoReadError.unsupported("The stack has \(frameCount) frames; there is no frame \(index + 1).")
        }
        return try read(index)
    }

    /// "frame 3 of 20": what a frame says of itself (`CalibratedImage.notes`).
    package static func note(_ index: Int, of count: Int) -> String { "frame \(index + 1) of \(count)" }

    /// The stack the file at `path` opens on, by its extension; nil for a single image and for a format without stacks.
    package static func open(path: String) throws -> ImageFrames? {
        switch (path as NSString).pathExtension.lowercased() {
        case "tif", "tiff": try tiff(path: path)
        case "dm3", "dm4": try digitalMicrograph(path: path)
        // One image, and a file the reader refuses, are the single-image reader's to answer for.
        case "npy": (try? NPYImageReader.frames(path: path)).flatMap { $0.frameCount > 1 ? $0 : nil }
        default: nil
        }
    }

    /// The first series when it is grey frames of one size (axes of three dimensions, more than one frame); nil for a single image, a colour
    /// series or anything else the single-image reader should answer for, a page layout or series the kit refuses among them (a compression
    /// it does not read): the single-image reader then refuses the file in a sentence that names it (#531), where the kit's own error would
    /// carry neither the name nor plain words. The scale is read in every length unit a Fiji file names, as a single picture's is (#1424).
    ///
    /// A file with the tags of a maker whose own reading FormatoKit does not port (Zeiss SEM, TVIPS, Olympus SIS, JEOL, Hamamatsu) is read as any
    /// TIFF; the kit's default refuses it. (An Olympus SIS file that begins with a JPEG thumbnail stays refused, for its layout.) The SEM record gives
    /// a Zeiss file its pixel size, stack or single image (`SEMImageMetadata.calibrated`).
    private static func tiff(path: String) throws -> ImageFrames? {
        let signals: TIFFSignals
        let options = TIFFReadOptions(vendorBranches: .readAsGeneric, imageJUnits: true)
        do { signals = try TIFFSignals(path: path, options: options) } catch is TIFFError { return nil }
        guard let series = signals.series.first, series.shape.count == 3, series.shape[0] > 1, series.dataType.components == 1 else { return nil }
        let signal = try signals.signal(series: 0)
        guard signal.axes.count == 3 else { return nil }
        func calibration(_ a: FormatoAxis) -> AxisCalibration? {
            guard a.scale.isFinite, a.scale > 0, !a.units.isEmpty else { return nil }
            return AxisCalibration(offset: a.offset, scale: a.scale, unit: a.units)
        }
        let frameCount = series.shape[0], width = series.shape[2], height = series.shape[1]
        let x = calibration(signal.axes[2]), y = calibration(signal.axes[1])
        let fileName = formatoDisplayFileName(path)
        return ImageFrames(frameCount: frameCount, width: width, height: height, x: x, y: y, acquisition: AcquisitionMetadata(),
                           frameBytes: nil) { index in
            let slab = try signal.array.read(start: [index, 0, 0], count: [1, height, width])
            let note = note(index, of: frameCount)
            return CalibratedImage(width: width, height: height, stored: StoredPixels(slab), x: x, y: y, fileName: fileName,
                                   source: note, voltage: nil, notes: [note])
        }
    }

    /// The stack a DigitalMicrograph file opens on (`DMImageReader.imageStackObject`); nil for a file with an image to show, and for one
    /// without a stack. A stack the kit cannot read (complex or colour frames, a file cut short) is thrown with its reason.
    private static func digitalMicrograph(path: String) throws -> ImageFrames? {
        guard let object = DMImageReader.imageStackObject(in: try DM4Experiment.list(path: path)) else { return nil }
        let stack: DM4ImageStack
        do { stack = try DM4Experiment.imageStack(path: path, index: object.index) } catch let error as DM4Error {
            throw DMImageReader.StackNotRead(error)
        }
        let axes = DMImageReader.axes(x: stack.xAxis, y: stack.yAxis)
        let frameCount = stack.frameCount, fileName = formatoDisplayFileName(path)
        return ImageFrames(frameCount: frameCount, width: stack.width, height: stack.height, x: axes.x, y: axes.y,
                           acquisition: AcquisitionMetadata.dm(numbers: object.imageTagNumbers, strings: object.imageTagStrings, convention: .app),
                           frameBytes: stack.width * stack.height * stack.dataType.byteSize) { index in
            DMImageReader.calibratedImage(try stack.frame(index), fileName: fileName, notes: [note(index, of: frameCount)])
        }
    }
}
