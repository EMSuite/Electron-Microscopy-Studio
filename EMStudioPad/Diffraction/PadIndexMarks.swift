//
//  PadIndexMarks.swift
//  Role: Index's answer on the pattern: the found spots as rings, dashed where unexplained, and the predicted ones as dots with their hkl.
//        Which mark, how large and where a label has room are the Mac's rules (`DiffractionMarks`, `HKLLabelPlacement`).
//

import DiffractoGeometry
import ImagoCore
import ShellCanvas
import ShellControls
import ShellPad
import SwiftUI
import TEMCore
import TEMSession

struct PadIndexMarks: View {
    let page: PadPatternPage
    let context: PadPictureContext
    let geometry: CanvasGeometry
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let analysis = page.analysis, isHigh = contrast == .increased
        let found = DiffractionMarks.found(analysis.spots, unexplained: DiffractionLegend.unexplained(in: analysis.indexSpotRows), point: point)
        let selected = found.first { $0.id == page.view.selection }
        let spots = predicted
        let beam = analysis.centre.map { point($0.column, $0.row) }
        let labels = labels(for: spots, found: found, beam: beam)
        let drawn = spots.filter { DiffractionMarks.showsDot(at: point($0.column, $0.row), found: found) }
        func sized(hollow: Bool) -> [SizedMark] {
            drawn.filter { $0.isDoubleDiffraction == hollow }.map { SizedMark(point: point($0.column, $0.row), radius: DiffractionMarks.radius($0)) }
        }
        let dots = sized(hollow: false), hollowDots = sized(hollow: true)
        return Canvas { ctx, _ in
            ctx.drawDots(dots)
            ctx.drawHollowDots(hollowDots, increasedContrast: isHigh)
            for mark in [SpotMark.found, .unexplained] {
                ctx.drawFound(mark, at: found.filter { $0.mark == mark && $0.id != selected?.id }.map(\.point),
                              width: DiffractionMarks.width(increasedContrast: isHigh))
            }
            if let selected { ctx.drawFound(selected.mark, at: [selected.point], width: DiffractionMarks.width(selected: true, increasedContrast: isHigh)) }
            if let beam {
                ctx.strokeOnPicture(Path { path in
                    path.move(to: CGPoint(x: beam.x - 6, y: beam.y)); path.addLine(to: CGPoint(x: beam.x + 6, y: beam.y))
                    path.move(to: CGPoint(x: beam.x, y: beam.y - 6)); path.addLine(to: CGPoint(x: beam.x, y: beam.y + 6))
                }, with: .white, width: 1)
            }
            ctx.labelsOnPicture { layer in
                for label in labels {
                    layer.draw(Text(label.text).font(DiffractionMarks.labelFont).foregroundStyle(.white), at: label.middle, anchor: .center)
                }
            }
        }
        .pictureMarks()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var predicted: [ZoneAxisOverlay.Spot] {
        guard let image = page.image, case .success(let spots)? = page.item.simulatedSpots(image: image) else { return [] }
        return spots
    }

    private func point(_ column: Double, _ row: Double) -> CGPoint {
        geometry.point(ofPixel: PictureCorner.canvasPoint(ImagePoint(x: column, y: row)))
    }

    /// The labels that have room in the part of the pattern nothing lies over.
    private func labels(for spots: [ZoneAxisOverlay.Spot], found: [DiffractionMarks.Found], beam: CGPoint?) -> [(text: String, middle: CGPoint)] {
        let corners = [CGPoint.zero, CGPoint(x: page.size.width, y: page.size.height)].map(geometry.point(ofPixel:))
        let picture = CGRect(x: corners[0].x, y: corners[0].y, width: corners[1].x - corners[0].x, height: corners[1].y - corners[0].y)
        let free = picture.intersection(context.clear)
        guard !free.isNull, free.width > 0, free.height > 0 else { return [] }
        func local(_ p: CGPoint) -> SIMD2<Double> { SIMD2(Double(p.x - free.minX), Double(p.y - free.minY)) }
        var taken = context.covered
        if let deltaQ = page.calibration?.deltaQ, let perPoint = DiffractionScaleBar.unitsPerPoint(deltaQ: deltaQ, pointsPerPixel: geometry.pointsPerPixel) {
            taken.append(PicturePlates.scaleBar(unitsPerPoint: perPoint, unit: DiffractionScaleBar.unit, in: free.size)
                .offsetBy(dx: free.minX, dy: free.minY))
        }
        return HKLLabelPlacement.place(
            spots, mode: page.analysis.simulation.labelMode,
            point: { local(point($0.column, $0.row)) },
            radius: { DiffractionMarks.labelClearance($0, at: point($0.column, $0.row), found: found) },
            beam: beam.map(local),
            found: found.map {
                HKLLabelPlacement.FoundRing(centre: local($0.point), radius: Double(SpotMark.ringRadius + PictureLook.edge), isExplained: !$0.isUnexplained)
            },
            circles: [],
            taken: taken.map { (low: local($0.origin), high: local(CGPoint(x: $0.maxX, y: $0.maxY))) },
            picture: SIMD2(Double(free.width), Double(free.height)))
            .map { ($0.spot.label, CGPoint(x: $0.middle.x + free.minX, y: $0.middle.y + free.minY)) }
    }
}
