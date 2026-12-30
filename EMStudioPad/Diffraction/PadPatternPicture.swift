//
//  PadPatternPicture.swift
//  Role: the pattern with its rings and spots: the canvas's touches, the pixels drawn as the Mac app draws them, the ring in hand, the fitted
//        rings, and a scale bar in Å⁻¹.
//

import DiffractoGeometry
import ShellCanvas
import ShellControls
import ShellPad
import SwiftUI
import TEMCore
import TEMSession
import UIKit

struct PadPatternPicture: View {
    let page: PadPatternPage
    let context: PadPictureContext
    /// The calculated rings, in Powder.
    var powder: PowderTable?

    private struct Source: Equatable {
        let generation: Int
        let log: Bool
    }

    var body: some View {
        let canvas = page.canvas
        PictureCanvas(canvas, fit: context.fit, clear: context.clear, covered: context.covered, label: page.spoken, value: page.value) { geometry in
            let presentation = page.view.presentation
            if let pixels = presentation.canvas {
                PadCanvasPixels(pixels: pixels, colormap: presentation.colormap, window: presentation.displayFractions, gamma: Float(presentation.gamma), geometry: geometry)
            }
            PadPatternRings(page: page, geometry: geometry)
            switch page.step {
            case .calibrate: EmptyView()
            case .index, .tiltPlan: PadIndexMarks(page: page, context: context, geometry: geometry)
            case .powder: if let powder { PadPowderRings(page: page, table: powder, context: context, geometry: geometry) }
            case .thickness: PadThicknessMarks(page: page, geometry: geometry)
            }
        } actions: { mark in
            if !page.isRing(mark) { PadSpotButtons(page: page, mark: mark) }
        }
        // Index's spots are no marks of the canvas, so a touch on one is read here.
        .simultaneousGesture(SpatialTapGesture().onEnded { tap in
            let geometry = canvas.geometry
            guard geometry.pointsPerPixel > 0, let pixel = geometry.pixel(at: tap.location) else { return }
            let reach = 22 / geometry.pointsPerPixel
            if page.step == .index { page.select(page.indexSpot(at: pixel, reach: reach)) }
            if let powder { page.selectPowderPeak(page.powderPeak(at: pixel, reach: reach, in: powder)) }
        }, isEnabled: page.step == .index || page.step == .powder)
        .padPictureCorner(context) { PadPatternScaleBar(page: page, width: context.fit.width) }
        .modifier(PadCanvasHandles(canvas: canvas, context: context))
        .task(id: Source(generation: page.item.session.generation, log: page.view.useLog)) { await page.show() }
        .onChange(of: canvas.selection) { page.touched($1) }
        .onChange(of: page.analysis.centre, initial: true) { page.refresh() }
        .onChange(of: page.analysis.spots) { page.refresh() }
        .onChange(of: canvas.tool) { _, shape in page.tool = shape == .spot ? .spot : .adjust }
        #if DEBUG
        .playsCanvasSeries(on: canvas)
        #endif
    }
}

/// The ring in hand, yellow as everything a finger can move, and the fitted rings.
private struct PadPatternRings: View {
    let page: PadPatternPage
    let geometry: CanvasGeometry

    var body: some View {
        ZStack {
            ForEach(page.analysis.rings) { ring in
                if let ellipse = ring.ellipse {
                    // Dashed: the ring that set the scale, as on the Mac.
                    outline(ellipse).strokedOnPicture(.cyan, width: page.view.selection == ring.id ? PictureLook.selectedMarkWidth : PictureLook.markWidth,
                                                      dash: page.isScale(ring.isCalibrating) ? [6, 4] : [])
                }
            }
            if page.step == .calibrate, page.tool == .adjust, let shown = page.shownRing {
                if page.isCalibrating || page.ring.reach != nil {
                    // Where the fit looks for the ring.
                    let annulus = shown.ring.annulus
                    circle(annulus.inner, about: shown.centre).strokedOnPicture(.white, width: 1, dash: [4, 3])
                    circle(annulus.outer, about: shown.centre).strokedOnPicture(.white, width: 1, dash: [4, 3])
                }
                circle(shown.ring.radius, about: shown.centre).strokedOnPicture(.yellow)
            }
        }
        .frame(width: geometry.pane.width, height: geometry.pane.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func circle(_ radius: Double, about centre: CGPoint) -> Path {
        let at = geometry.point(ofPixel: centre), side = 2 * radius * geometry.pointsPerPixel
        return Path(ellipseIn: CGRect(x: at.x - side / 2, y: at.y - side / 2, width: side, height: side))
    }

    /// The kit counts from the middle of the first pixel, the canvas from the picture's corner.
    private func outline(_ ellipse: RingEllipse) -> Path {
        var path = Path()
        path.addLines(RingOverlay.polyline(ellipse).map { geometry.point(ofPixel: CGPoint(x: $0.x + 0.5, y: $0.y + 0.5)) })
        path.closeSubpath()
        return path
    }
}

private struct PadPatternScaleBar: View {
    let page: PadPatternPage
    /// The whole pattern's width on screen at 1x.
    let width: CGFloat

    var body: some View {
        if let deltaQ = page.calibration?.deltaQ, width > 0 {
            ScaleBar(unitsPerPoint: deltaQ * page.size.width / width / page.canvas.zoom.state.drawZoom, unitLabel: "Å⁻¹")
        }
    }
}

private struct PadSpotButtons: View {
    let page: PadPatternPage
    let mark: CanvasMark

    var body: some View {
        HStack(spacing: 0) {
            // A spot that was not fitted has no number.
            if let value = page.value(of: mark) {
                Button("Copy", systemImage: "document.on.document") { UIPasteboard.general.string = value }
                    .accessibilityIdentifier("pad.pattern.spot.copy")
            }
            Button("Delete", systemImage: "trash", role: .destructive) { page.remove(mark.id) }
                .accessibilityIdentifier("pad.pattern.spot.delete")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(PadMarkButtonStyle())
        .glassEffect(.regular, in: .capsule)
    }
}
