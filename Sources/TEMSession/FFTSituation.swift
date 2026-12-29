//
//  FFTSituation.swift
//  Role: what there is to say about the transform in one line, the most pressing first, for a bottom line that has room for one sentence.
//

import Foundation
import ImagoFFT
import TEMCore

package nonisolated enum FFTSituation {
    /// There is no transform, and why.
    case failed(String)
    case transforming
    case findingSpots
    /// The search listed nothing or came to no end, and why. A spot put there since takes the sentence away.
    case foundNone(String)
    /// The selected spot, measured or not.
    case spot(FFTSpot)
    case spots(Int)
    case empty
}

package extension FFTAnalysis {
    /// The spots of the transform on screen: one of another region belongs to a transform that is gone.
    var shownSpots: [FFTSpot] {
        guard let key = spectrum?.key else { return [] }
        return spots.filter { $0.spectrumKey == key }
    }

    var situation: FFTSituation {
        if let spectrumFailure { return .failed(spectrumFailure) }
        guard spectrum != nil else { return .transforming }
        if isFindingSpots { return .findingSpots }
        let shown = shownSpots
        if let spot = shown.first(where: { $0.id == selection }) { return .spot(spot) }
        if let findSpotsFailure { return .foundNone(findSpotsFailure) }
        return shown.isEmpty ? .empty : .spots(shown.count)
    }
}

package nonisolated extension FFTRoomFormat {
    /// Why a measured spacing is one to look at before it is used; nil when nothing speaks against it.
    static func doubt(_ measured: SpotMeasurement, width: Int, height: Int, locale: Locale = UnitDisplay.reader) -> String? {
        if FFTUnits.length(measured.d, unit: measured.units).label == "px" { return "The image has no scale, so this is in pixels." }
        if measured.neighbour { return neighbourNote }
        return accuracyNote(width: width, height: height, locale: locale)
    }
}
