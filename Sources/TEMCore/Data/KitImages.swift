//
//  KitImages.swift
//  Role: a Velox axis (`VeloxImageSelection.Axis`) as the app's `AxisCalibration`; nothing is converted, rounded or guessed here.
//        A Velox image has no kit image type, so `VeloxImageReader` builds its `CalibratedImage` from the kit's axes through
//        `AxisCalibration(_:)` here. The TIFF and MRC readings are `TEMImages/KitImages.swift`'s, which builds for iPadOS (#1302).
//

import FormatoCore
import FormatoEMD
import ImagoCore
import TEMBase

extension AxisCalibration {
    package init(_ axis: VeloxImageSelection.Axis) { self.init(scale: axis.scale, unit: axis.units, origin: axis.origin) }
}
