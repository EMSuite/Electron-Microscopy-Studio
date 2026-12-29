//
//  DiffractionMarks.swift
//  Role: the marks on the diffraction pattern, one per spot as in the whole suite (EMSuiteUI's `SpotMark`). A found spot is a ring about
//        its own place; one that Index left unexplained is the same ring dashed and orange; a predicted spot is a dot at its place, left
//        out where the ring of a found spot already stands there. The dot's size keeps the spot's intensity, a spot that double
//        diffraction adds is a hollow dot, a precipitate's variants are pink diamonds. `DiffractionMarks` is the policy, pure, so the
//        tests read it as data; EMSuiteUI draws every mark (`drawSpots`), so the key and both apps show the same ones.
//

import Foundation
import ShellControls
import SwiftUI
import TEMCore

nonisolated enum DiffractionMarks {
    /// A found spot as the pattern shows it: its place in points, and whether Index left it unexplained.
    nonisolated struct Found: Equatable, Sendable {
        let id: UUID
        let point: CGPoint
        let isUnexplained: Bool

        var mark: SpotMark { isUnexplained ? .unexplained : .found }
    }

    /// The found spots that have a centre, where `point` (column, row) puts them. A click that found nothing has no mark.
    static func found(_ spots: [MeasuredSpot], unexplained: Set<UUID>, point: (Double, Double) -> CGPoint) -> [Found] {
        spots.compactMap { spot in
            guard let row = spot.row, let column = spot.column else { return nil }
            return Found(id: spot.id, point: point(column, row), isUnexplained: unexplained.contains(spot.id))
        }
    }

    /// Whether the dot of a prediction at `point` is drawn: not where a found ring stands within `SpotMark`'s visible offset, for the
    /// ring says both there. Beside an unexplained ring it always is: Index did not take that prediction for that spot, and the two so
    /// near each other are what the person has to see.
    static func showsDot(at point: CGPoint, found: [Found]) -> Bool {
        found.allSatisfy { $0.isUnexplained || SpotMark.showsPrediction(point, foundAt: $0.point) }
    }

    /// A predicted spot's dot in points: by its intensity against the strongest, or the one size of a hollow dot, for the intensity of a spot
    /// that double diffraction adds is not computed.
    static func radius(_ spot: ZoneAxisOverlay.Spot) -> CGFloat {
        spot.isDoubleDiffraction ? SpotMark.hollowRadius : SpotMark.dotRadius(strength: spot.relative)
    }

    /// How far a label keeps from the place of a predicted spot (`HKLLabelPlacement`'s `radius`): past the ring of the found spot it
    /// explains, else past the dot, each with its dark edge.
    static func labelClearance(_ spot: ZoneAxisOverlay.Spot, at point: CGPoint, found: [Found]) -> Double {
        let isRinged = found.contains { !$0.isUnexplained && hypot($0.point.x - point.x, $0.point.y - point.y) < SpotMark.ringRadius }
        return Double((isRinged ? SpotMark.ringRadius : radius(spot)) + PictureLook.edge)
    }

    /// The width of a fitted ring's line and of the centre's cross: the selected row's is heavier, and Increase Contrast thickens both (#799).
    static func width(selected: Bool = false, increasedContrast: Bool) -> CGFloat {
        OverlaySignal.width(selected ? PictureLook.selectedMarkWidth : PictureLook.markWidth, increasedContrast: increasedContrast)
    }

    /// The type of the words on the pattern, the hkl and the d.
    static var labelFont: Font { PictureLook.labelFont.weight(.semibold) }
}

/// The pattern's scale bar: the room's reciprocal unit per point on screen.
nonisolated enum DiffractionScaleBar {
    static let unit = "Å⁻¹"

    /// Å⁻¹ per point where a pixel of `deltaQ` is `pointsPerPixel` wide; nil without a scale, and before the pane has a size.
    static func unitsPerPoint(deltaQ: Double?, pointsPerPixel: CGFloat) -> Double? {
        guard let deltaQ, pointsPerPixel > 0 else { return nil }
        let perPoint = deltaQ / Double(pointsPerPixel)
        return perPoint.isFinite && perPoint > 0 ? perPoint : nil
    }
}
