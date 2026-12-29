//
//  DiffractionMarks.swift
//  Role: the marks on the diffraction pattern, one per spot as in the whole suite (EMSuiteUI's `SpotMark`). A found spot is a ring about
//        its own place; one that Index left unexplained is the same ring dashed and orange; a predicted spot is a dot at its place, left
//        out where the ring of a found spot already stands there. The dot's size keeps the spot's intensity, a spot that double
//        diffraction adds is a hollow dot, a precipitate's variants are pink diamonds. `DiffractionMarks` is the policy, pure, so the
//        tests read it as data; the drawing under it keeps every mark's dark edge (`PictureLook`), in the canvas's own points.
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

    /// The share of the strongest spot's amplitude, held to 0...1.
    private static func amplitude(_ relative: Double) -> CGFloat { CGFloat(min(max(relative, 0), 1).squareRoot()) }

    /// A predicted spot's dot in points, by the square root of its intensity against the strongest: 1.2 for the weakest, 3.4 for the
    /// strongest.
    static func dotRadius(relative: Double) -> CGFloat { 1.2 + 2.2 * amplitude(relative) }

    /// The hollow dot of a spot that double diffraction adds. One size, for its intensity is not computed, and wide enough to stay open.
    static let hollowRadius: CGFloat = 2.6
    /// The line of a hollow dot, thinner than a ring's so its middle stays open.
    static let hollowWidth: CGFloat = 1.2

    /// A predicted spot's dot, hollow or filled.
    static func radius(_ spot: ZoneAxisOverlay.Spot) -> CGFloat {
        spot.isDoubleDiffraction ? hollowRadius : dotRadius(relative: spot.relative)
    }

    /// A variant's diamond in points, middle to corner: 3 for the weakest, 9 for the strongest, by the square root of the intensity.
    static func diamondRadius(relative: Double) -> CGFloat { 3 + 6 * amplitude(relative) }

    /// How far a label keeps from the place of a predicted spot (`HKLLabelPlacement`'s `radius`): past the ring of the found spot it
    /// explains, else past the dot, each with its dark edge.
    static func labelClearance(_ spot: ZoneAxisOverlay.Spot, at point: CGPoint, found: [Found]) -> Double {
        let isRinged = found.contains { !$0.isUnexplained && hypot($0.point.x - point.x, $0.point.y - point.y) < SpotMark.ringRadius }
        return Double((isRinged ? SpotMark.ringRadius : radius(spot)) + PictureLook.edge)
    }

    /// A line's width on the pattern: the selected row's mark is heavier, and Increase Contrast thickens every line (#799).
    static func width(selected: Bool = false, increasedContrast: Bool) -> CGFloat {
        OverlaySignal.width(selected ? PictureLook.selectedMarkWidth : PictureLook.markWidth, increasedContrast: increasedContrast)
    }

    /// The type of the words on the pattern, the hkl and the d.
    static var labelFont: Font { PictureLook.labelFont.weight(.semibold) }
}

/// One dot, hollow dot or diamond to draw.
nonisolated struct SizedMark: Equatable, Sendable {
    let point: CGPoint
    let radius: CGFloat
}

// Delete when EMSuiteUI's `drawSpots` knows a selected mark and Increase Contrast; its dots have these sizes already.
extension GraphicsContext {
    /// The rings of found spots, each kind in one pass.
    nonisolated func drawFound(_ mark: SpotMark, at points: [CGPoint], width: CGFloat) {
        guard !points.isEmpty else { return }
        strokeOnPicture(Self.circles(points.map { SizedMark(point: $0, radius: SpotMark.ringRadius) }), with: mark.ink.color, width: width,
                        dash: mark.dash)
    }

    /// Filled dots of their own sizes, all in one pass: the dark edge, then the ink.
    nonisolated func drawDots(_ dots: [SizedMark]) {
        guard !dots.isEmpty else { return }
        let path = Self.circles(dots)
        stroke(path, with: .color(.black.opacity(PictureLook.edgeOpacity)), lineWidth: 2 * PictureLook.edge)
        fill(path, with: .color(SpotMark.predicted.ink.color))
    }

    /// Hollow dots: small open rings in the predicted spots' ink.
    nonisolated func drawHollowDots(_ dots: [SizedMark], increasedContrast: Bool) {
        guard !dots.isEmpty else { return }
        strokeOnPicture(Self.circles(dots), with: SpotMark.predicted.ink.color,
                        width: OverlaySignal.width(DiffractionMarks.hollowWidth, increasedContrast: increasedContrast))
    }

    /// Diamonds of their own sizes in `color`, dashed or solid over one solid dark edge.
    nonisolated func drawDiamonds(_ marks: [SizedMark], color: Color, width: CGFloat, dash: [CGFloat]) {
        guard !marks.isEmpty else { return }
        let path = Path { path in
            for mark in marks { path.addPath(Path(OverlaySignal.diamond(centre: mark.point, radius: mark.radius))) }
        }
        strokeOnPicture(path, with: color, width: width, dash: dash, join: .miter)
    }

    private nonisolated static func circles(_ marks: [SizedMark]) -> Path {
        Path { path in
            for mark in marks {
                path.addEllipse(in: CGRect(x: mark.point.x - mark.radius, y: mark.point.y - mark.radius,
                                           width: 2 * mark.radius, height: 2 * mark.radius))
            }
        }
    }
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
