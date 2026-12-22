//
//  DiffractionPatternFile.swift
//  Role: whether a file says it is a diffraction pattern, so an Open lands it in the Diffraction workspace (#1312). Read from what the
//        microscope wrote, never guessed from the pixels: a file that says nothing is an image.
//

import FormatoCore
import Foundation
import ImagoCore
import TEMBase

package nonisolated enum DiffractionPatternFile {
    /// A reciprocal-length axis (1/nm, 1/Å), or a DM or TIFF image of TEM mode with a camera length and no length scale. Those two readers
    /// give a TEM-mode image a camera length only when the projector was in diffraction (`AcquisitionMetadata`); in STEM every image has
    /// one, and so has every Velox `.emd`, whose patterns carry a reciprocal axis.
    package static func isPattern(_ image: CalibratedImage, metadata: AcquisitionMetadata) -> Bool {
        if UnitDisplay.reciprocalAngstromsPerPixel(image.x) != nil { return true }
        guard image.x?.isCalibrated != true,
              ["dm3", "dm4", "tif", "tiff"].contains((image.fileName as NSString).pathExtension.lowercased()) else { return false }
        // A TIFF states the operating mode alone; DM joins its illumination and imaging modes.
        return ["TEM", "TEM · DIFFRACTION"].contains(metadata.mode?.value) && metadata.cameraLengthMM != nil
    }
}
