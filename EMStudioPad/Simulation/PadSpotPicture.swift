//
//  PadSpotPicture.swift
//  Role: a simulated pattern as it fills: the spots of the crystal's orientation with their names, or the disks of a CBED run with theirs. A
//        drag tilts the crystal a little or goes through the thicknesses, by the tool in hand. Places and names are the Mac's.
//

import DiffractoCore
import DiffractoGeometry
import ShellControls
import ShellMetal
import ShellPad
import ShellUndo
import SwiftUI
import TEMCore
import TEMSession

struct PadSpotPicture: View {
    let page: PadSimulationPage
    let context: PadPictureContext
    @State private var base: CrystalOrientation?

    var body: some View {
        let analysis = page.item.diffraction, image = page.item.session.imageOrBlank
        PadPictureView(context) { zoom in
            let transform = MetalDisplayTransform(paneSize: context.pane.size, imageBox: context.fit.size, zoom: zoom.drawZoom, offset: zoom.effectiveOffset)
            ZStack {
                PadSpotMarks(item: page.item, transform: transform, hasGround: true)
            }
            .frame(width: context.pane.width, height: context.pane.height)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Simulated diffraction pattern")
            .accessibilityValue(page.spotPlate + DiffractionSimulationText.spoken(page.item.simulatedSpots(image: image), zoneAxis: analysis.simulation.zoneAxis))
        }
        .modifier(PadToolDrag(isInHand: page.tool == .tilt, zoom: context.zoom) {
            page.goOn()
            base = analysis.drawnOrientation
        } moved: { way in
            if let base { page.tilt(base, by: way) }
        } ended: { page.endTilt(isTakenBack: $0) })
        .padPictureCorner(context, .topLeading) { Text(page.spotPlate).picturePlate() }
        .padPictureCorner(context) { PadPatternBar(item: page.item, context: context) }
        .accessibilityIdentifier("pad.simulation.pattern")
    }
}

struct PadCBEDPicture: View {
    let page: PadSimulationPage
    let context: PadPictureContext
    @State private var base: CrystalOrientation?
    @State private var startIndex: Int?
    /// Points of a drag for one stored thickness.
    private static let pointsPerThickness = 12.0

    var body: some View {
        let view = page.cbedPicture.diffractionView
        PadPictureView(context) { zoom in
            let transform = MetalDisplayTransform(paneSize: context.pane.size, imageBox: context.fit.size, zoom: zoom.drawZoom, offset: zoom.effectiveOffset)
            ZStack {
                if page.hasCBED {
                    PadPresentedPixels(presentation: view.presentation, sampling: .linear, transform: transform)
                    if page.namesDisks { PadSpotMarks(item: page.cbedPicture, transform: transform, hasGround: false) }
                } else {
                    Path(PadPixelMap(transform: transform, width: 1, height: 1).frame).fill(.black)
                }
            }
            .frame(width: context.pane.width, height: context.pane.height)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Simulated CBED pattern")
            .accessibilityValue(page.item.cbedDocument.plate)
        }
        .modifier(PadToolDrag(isInHand: page.tool != .pan, zoom: context.zoom) {
            page.goOn()
            base = page.tool == .tilt ? page.item.diffraction.drawnOrientation : nil
            startIndex = page.tool == .thickness ? page.item.cbed.shownIndex : nil
        } moved: { way in
            if let base { page.tilt(base, by: way) }
            if let startIndex { page.showCBED(at: startIndex - Int((way.height / Self.pointsPerThickness).rounded())) }
        } ended: { isTakenBack in
            if base != nil { page.endTilt(isTakenBack: isTakenBack) }
            if isTakenBack, let startIndex { page.showCBED(at: startIndex) }
            base = nil
            startIndex = nil
        })
        .padPictureCorner(context, .topLeading) { Text(page.item.cbedDocument.plate).picturePlate() }
        .padPictureCorner(context) { if page.hasCBED { PadPatternBar(item: page.cbedPicture, context: context) } }
        .onChange(of: view.useLog) { page.showCanvas(of: page.cbedPicture) }
        .accessibilityIdentifier("pad.simulation.cbed")
    }
}

/// Å⁻¹ on a pattern.
private struct PadPatternBar: View {
    let item: OpenItem
    let context: PadPictureContext

    var body: some View {
        let image = item.session.imageOrBlank
        PadSimulationScaleBar(scale: item.diffraction.calibration(for: image)?.deltaQ, unit: "Å⁻¹", pixels: Double(image.width), width: context.fit.width,
                              zoom: context.zoom)
    }
}

/// The spots of an item's orientation, larger the stronger they are, with the names that have room, and the circles of the outer Laue zones.
private struct PadSpotMarks: View {
    let item: OpenItem
    let transform: MetalDisplayTransform
    /// Black, where the pattern has no pixels of its own.
    let hasGround: Bool
    @AppStorage(LaueZoneSettings.circlesKey) private var showsCircles = LaueZoneSettings.circlesDefault
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let image = item.session.imageOrBlank, analysis = item.diffraction
        let map = PadPixelMap(transform: transform, width: image.width, height: image.height)
        let spots: [ZoneAxisOverlay.Spot] = if case .success(let spots)? = item.simulatedSpots(image: image) { spots } else { [] }
        let middle = analysis.centre ?? .imageCentre(width: image.width, height: image.height)
        let beam = map.point(column: middle.column, row: middle.row)
        let isHigh = contrast == .increased
        ZStack {
            if hasGround { Path(map.frame).fill(.black) }
            if showsCircles { LaueZoneCircles(rings: item.laueZoneRings(image: image), centre: beam, scale: map.pointsPerPixel) }
            Canvas { context, size in
                func at(_ spot: ZoneAxisOverlay.Spot) -> CGPoint { map.point(column: spot.column, row: spot.row) }
                func marks(isHollow: Bool) -> [SizedMark] {
                    spots.filter { $0.isDoubleDiffraction == isHollow }.map { SizedMark(point: at($0), radius: DiffractionMarks.radius($0)) }
                }
                let labels = HKLLabelPlacement.place(spots, mode: analysis.simulation.labelMode, point: { SIMD2(at($0).x, at($0).y) },
                                                     radius: { DiffractionMarks.labelClearance($0, at: at($0), found: []) },
                                                     beam: SIMD2(beam.x, beam.y), picture: SIMD2(size.width, size.height))
                context.drawDots(marks(isHollow: false))
                context.drawHollowDots(marks(isHollow: true), increasedContrast: isHigh)
                if hasGround { context.drawPoint(at: beam, color: .white, reach: HKLLabelPlacement.beamMarkHalfSide) }
                context.labelsOnPicture { layer in
                    for label in labels {
                        layer.draw(Text(label.spot.label).font(DiffractionMarks.labelFont).foregroundStyle(.white),
                                   at: CGPoint(x: label.middle.x, y: label.middle.y), anchor: .center)
                    }
                }
            }
            .pictureMarks()
            // The names have the room the placement counted for them; a pinch makes more.
            .dynamicTypeSize(...DynamicTypeSize.large)
        }
        .allowsHitTesting(false)
    }
}
