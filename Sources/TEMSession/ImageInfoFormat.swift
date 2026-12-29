//
//  ImageInfoFormat.swift
//  Role: how an image's calibration, its source and its value range read in the Image room, on the Mac and on iPad. Pure, so a test pins it.
//

import Foundation
import ImagoCore
import TEMBase
import TEMCore

package enum ImageInfoFormat {
    /// "12.3 pm/px", or "Not calibrated" (no unit, or a scale that is not a positive length per pixel). Three figures in the
    /// unit that reads best (`UnitDisplay.pixelSize`, #1314).
    package static func sampling(_ axis: AxisCalibration?) -> String {
        if let q = UnitDisplay.reciprocalAngstromsPerPixel(axis) { return "\(UnitDisplay.number(q)) Å⁻¹/px" }
        guard let axis, axis.isCalibrated else { return "Not calibrated" }
        let size = UnitDisplay.pixelSize(axis.scale, unit: axis.unit)
        return "\(size.number) \(size.unit)/px"
    }

    /// The scale in the line under a file's name: a TIA file read without the .emi beside it has units nobody wrote down, and says so.
    package static func sampling(of image: CalibratedImage, hand: HandScale?) -> String {
        let isAssumed = hand == nil && image.x?.isCalibrated == true && image.notes.contains(TIAImageReader.unitsAssumedNote)
        return sampling(image.x) + (isAssumed ? ", unit assumed" : "")
    }

    /// Where the room's calibration comes from: "Set by hand", "The file (Thermo PixelWidth)", "The file", or "None in the file".
    /// An image the app made keeps the source of the one it was made from.
    package static func calibrationSource(_ image: CalibratedImage, hand: HandScale?, semSource: String?, made: MadeImage? = nil) -> String {
        if hand != nil || made?.handScale != nil { return "Set by hand" }
        guard image.x?.isCalibrated == true || image.y?.isCalibrated == true else { return "None in the file" }
        return semSource.map { "The file (\($0))" } ?? "The file"
    }

    /// Said of a picture without a scale whose text file the app may not read (`OpenItem.closedScaleFile`); nil once it has a scale, from
    /// wherever. The system does not tell whether the file is there, so the sentence does not claim it. Not a note of the image: those go into
    /// exports.
    package static func closedScaleFile(_ name: String?, image: CalibratedImage) -> String? {
        guard let name, image.x?.isCalibrated != true else { return nil }
        return "A Hitachi or JEOL SEM saves a picture's scale in a text file beside it. If there is a \(name), \(AppName.display) may not read it."
    }

    /// "0.0123 nm/px · origin 12 px": the scale and the DM origin (the pixel index of the physical zero).
    package static func axis(_ axis: AxisCalibration?) -> String {
        if let q = UnitDisplay.reciprocalAngstromsPerPixel(axis), let axis {
            return "\(UnitDisplay.number(q)) Å⁻¹/px · origin \(UnitDisplay.number(axis.origin)) px"
        }
        guard let axis else { return "No calibration" }
        let size = UnitDisplay.pixelSize(axis.scale, unit: axis.unit)
        return "\(size.number) \(axis.unit.isEmpty ? "(no unit)" : size.unit)/px · origin \(UnitDisplay.number(axis.origin)) px"
    }

    /// "−12000 … 11039": 9 significant digits, so every integer a Float32 holds exactly (up to 2^24) prints exactly.
    package static func range(_ low: Float, _ high: Float) -> String {
        "\(UnitDisplay.number(Double(low), digits: 9)) … \(UnitDisplay.number(Double(high), digits: 9))"
    }
}
