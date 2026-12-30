//
//  STEMField.swift
//  Role: where the atom columns of a STEM simulation stand on its picture, also before there is one: the size and scale the picture of the
//        settings now will have, and the columns in its pixels. The iPad's room draws them until the first positions land.
//

import Foundation
import TEMCore

package nonisolated struct STEMField: Equatable, Sendable {
    /// The picture's size in pixels, one for each position of the beam, with the unit repeated to the field of view.
    package let width: Int
    package let height: Int
    /// nm for one pixel, across and down.
    package let scale: SIMD2<Double>
    /// Whole numbers at pixel centres.
    package let columns: [SlabDrawing.Column]
}

extension STEMDocument {
    /// The field of the settings now; nil while they give no run.
    package func field() -> STEMField? {
        guard case .success(let run) = run(),
              let size = try? STEMImage.fieldSize(run.built, settings: stem.settings, volts: run.key.volts, fieldOfViewNM: multislice.optics.fieldOfViewNM)
        else { return nil }
        let columns = SlabDrawing.columns(run.built, rows: size.height, columns: size.width, rowSampling: size.rowSampling, columnSampling: size.columnSampling)
        return STEMField(width: size.width, height: size.height, scale: SIMD2(size.columnSampling, size.rowSampling) / 10, columns: columns)
    }
}
