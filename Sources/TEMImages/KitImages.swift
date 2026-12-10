//
//  KitImages.swift
//  Role: the one place a FormatoKit TIFF or MRC image becomes the app's `CalibratedImage` and its axis an `AxisCalibration`
//        (`TIFFAppImage.StoredImage`, `MRCAppImage.StoredImage`). Each carries the same fields (width, height, pixels,
//        origin/scale/units per axis, file name, source, notes); nothing is converted, rounded or guessed here.
//

import FormatoCore
import FormatoMRC
import FormatoTIFF
import ImagoCore
import TEMBase

extension AxisCalibration {
    package init(_ axis: TIFFAppImage.Axis) { self.init(scale: axis.scale, unit: axis.units, origin: axis.origin) }
    package init(_ axis: MRCAppImage.Axis) { self.init(scale: axis.scale, unit: axis.units, origin: axis.origin) }
}

extension CalibratedImage {
    /// A TIFF reading at the stored bit depth (#566), its pixels as the file keeps them (voltage: a TIFF image carries none).
    package init(_ image: TIFFAppImage.StoredImage) {
        self.init(width: image.width, height: image.height, stored: StoredPixels(image.pixels),
                  x: image.x.map(AxisCalibration.init), y: image.y.map(AxisCalibration.init),
                  fileName: image.fileName, source: image.source, voltage: nil, notes: image.notes)
    }

    /// An MRC reading at the stored bit depth (#566).
    package init(_ image: MRCAppImage.StoredImage) {
        self.init(width: image.width, height: image.height, stored: StoredPixels(image.pixels),
                  x: image.x.map(AxisCalibration.init), y: image.y.map(AxisCalibration.init),
                  fileName: image.fileName, source: image.source, voltage: nil, notes: image.notes)
    }
}
