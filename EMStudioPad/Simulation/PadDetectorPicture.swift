//
//  PadDetectorPicture.swift
//  Role: the detector beside the STEM image: how bright each angle is on average, the ring that collects, and its two edges, which a finger
//        or the Pencil moves. The image follows at once, without a new run.
//

import ShellControls
import ShellPad
import ShellUndo
import SwiftUI
import TEMCore
import TEMSession

struct PadDetectorPicture: View {
    let page: PadSimulationPage
    let context: PadPictureContext
    @GestureState private var isDragging = false
    @State private var drag = Drag.none

    /// What a finger holds from its first touch to its last.
    private enum Drag: Equatable {
        case none
        /// It came down in the open: it moves nothing.
        case nothing
        case edge(STEMDial.Edge, from: STEMBand)
    }

    var body: some View {
        let side = min(context.fit.width, context.fit.height), dial = page.dial(side: side), band = page.stem.band
        ZStack(alignment: .topLeading) {
            PadDialDrawing(dial: dial, band: band, probeMrad: page.stem.scan?.settings.semiangleMrad ?? page.stem.settings.semiangleMrad,
                           profile: page.hasImage ? page.stem.scan?.radialProfile() : nil)
                .contentShape(Rectangle())
                .gesture(ringDrag(on: dial))
            ForEach(STEMDial.Edge.allCases, id: \.self) { edge in
                PadDialHandle(edge: edge, mrad: edge == .inner ? band.inner : band.outer) { page.setBand(dial.moving(edge, of: band, by: $0)) }
                    .position(dial.handle(edge, of: band))
            }
        }
        .frame(width: side, height: side)
        .offset(x: context.fit.midX - side / 2, y: context.fit.midY - side / 2)
        .frame(width: context.size.width, height: context.size.height, alignment: .topLeading)
        .padPictureCorner(context, .topLeading) { Text(page.hasImage ? "Mean pattern, log scale" : "Detector").picturePlate() }
        .padPictureCorner(context) { ScaleBar(unitsPerPoint: 1 / dial.pointsPerMrad, unitLabel: "mrad") }
        .onChange(of: isDragging) { if !isDragging { drag = .none } }
        .endsUndoDrag(of: page.stem.steps, whenNoLonger: isDragging)
    }

    private func ringDrag(on dial: STEMDial) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .updating($isDragging) { _, isDragging, _ in isDragging = true }
            .onChanged { value in
                if drag == .none {
                    let band = page.stem.band
                    drag = dial.edge(at: value.startLocation, of: band, reach: PadMetrics.target / 2).map { .edge($0, from: band) } ?? .nothing
                }
                guard case .edge(let edge, let band) = drag else { return }
                page.dragBand(dial.dragging(edge, of: band, from: value.startLocation, to: value.location))
            }
    }
}

/// The disc of angles, the ring on it and the edge of the bright disk.
private struct PadDialDrawing: View {
    let dial: STEMDial
    let band: STEMBand
    let probeMrad: Double
    let profile: (angles: [Double], intensities: [Double])?

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
            if let profile { shade(profile, in: context) }
            var ring = circle(band.outer)
            if band.inner > 0 { ring.addPath(circle(band.inner)) }
            context.fill(ring, with: .color(.yellow.opacity(0.16)), style: FillStyle(eoFill: true))
            // The mean pattern shows the bright disk itself.
            if profile == nil { context.strokeOnPicture(circle(probeMrad), with: .gray, width: 1, dash: [4, 3]) }
            context.strokeOnPicture(ring, with: .yellow)
        }
        .pictureMarks()
        .accessibilityHidden(true)
    }

    private func circle(_ mrad: Double) -> Path {
        let r = dial.radius(mrad)
        return Path(ellipseIn: CGRect(x: dial.centre.x - r, y: dial.centre.y - r, width: 2 * r, height: 2 * r))
    }

    /// Only the mean over all directions is kept of a run, so it is drawn evenly round the beam.
    private func shade(_ profile: (angles: [Double], intensities: [Double]), in context: GraphicsContext) {
        let shades = STEMDial.shades(angles: profile.angles, intensities: profile.intensities)
        let stops = zip(profile.angles, shades).map { angle, shade in Gradient.Stop(color: Color(white: shade), location: min(angle / dial.collectedMrad, 1)) }
        context.fill(circle(dial.collectedMrad), with: .radialGradient(Gradient(stops: stops), center: dial.centre, startRadius: 0,
                                                                      endRadius: dial.radius(dial.collectedMrad)))
    }
}

/// An edge of the ring to take hold of. The finger is followed by the picture under it, which knows both edges; VoiceOver has this one.
private struct PadDialHandle: View {
    let edge: STEMDial.Edge
    let mrad: Double
    let move: (Double) -> Void
    private static let step = 5.0

    var body: some View {
        Circle()
            .fill(.yellow)
            .stroke(.white, lineWidth: 2)
            .frame(width: 14, height: 14)
            .shadow(color: .black.opacity(0.6), radius: 1)
            .frame(width: PadMetrics.target, height: PadMetrics.target)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel(edge == .inner ? "Detector, inner edge" : "Detector, outer edge")
            .accessibilityValue("\(Int(mrad)) mrad")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: move(Self.step)
                case .decrement: move(-Self.step)
                @unknown default: break
                }
            }
            .accessibilityIdentifier(edge == .inner ? "pad.stem.ring.inner" : "pad.stem.ring.outer")
    }
}
