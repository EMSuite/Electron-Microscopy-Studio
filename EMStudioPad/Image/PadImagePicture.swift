//
//  PadImagePicture.swift
//  Role: the picture with its marks and its scale bar: the canvas's touches, the image drawn by the Metal view of the Mac app with the same
//        window, gamma and colour map, and the buttons beside the selected mark.
//

import ImagoCore
import ShellCanvas
import ShellControls
import ShellPad
import SwiftUI
import TEMCore
import TEMSession
import UIKit

struct PadImagePicture: View {
    let page: PadImagePage
    let context: PadPictureContext

    var body: some View {
        let canvas = page.canvas, presentation = page.item.presentation
        PictureCanvas(canvas, fit: context.fit, clear: context.clear, covered: context.covered, label: page.spoken, value: page.value) { geometry in
            if let pixels = presentation.canvas {
                PadCanvasPixels(pixels: pixels, colormap: presentation.colormap, window: presentation.displayFractions, gamma: Float(presentation.gamma), geometry: geometry)
            }
            PadProfilePlaces(page: page, geometry: geometry)
        } actions: { mark in
            PadMarkButtons(page: page, mark: mark)
        }
        .padPictureCorner(context) {
            if presentation.showsScaleBar, let image = page.image {
                let sampling = ImageScaleBar.sampling(image)
                PadPictureScaleBar(perPixel: sampling.perPixel, unit: sampling.label, pixels: image.width, width: context.fit.width, zoom: canvas.zoom)
                    .padding(.bottom, page.item.databarHeight(in: context.fit))
            }
        }
        .modifier(PadCanvasHandles(canvas: canvas, context: context))
        .onChange(of: canvas.selection) { page.select($1) }
        .onChange(of: page.measurements.marks, initial: true) { page.refresh() }
        #if DEBUG
        .playsCanvasSeries(on: canvas)
        #endif
    }
}

/// Tells the frame where the selected mark's handles are, so the zoom buttons give way to them. A view of its own: a pinch moves them all.
struct PadCanvasHandles: ViewModifier {
    let canvas: CanvasModel
    let context: PadPictureContext

    func body(content: Content) -> some View {
        let geometry = canvas.geometry, mark = canvas.marks.first { $0.id == canvas.selection }
        content.padHandles((mark?.handles ?? []).map(geometry.point(ofPixel:)), isDrawing: canvas.touch.isActive, in: context)
    }
}

extension OpenItem {
    /// The height of a databar shown at the bottom of the picture, which lies in `fit`: the scale bar stands above its words.
    func databarHeight(in fit: CGRect) -> CGFloat {
        guard keepsDatabar, let cut = databarCut, cut.edge == .bottom, let height = session.image?.height, height > 0 else { return 0 }
        return fit.height * CGFloat(cut.strip.height) / CGFloat(height)
    }
}

/// Which end of the selected profile is 0, and the place on it that is read in the chart.
private struct PadProfilePlaces: View {
    let page: PadImagePage
    let geometry: CanvasGeometry
    @ScaledMetric(relativeTo: .footnote) private var gap = 20.0
    /// The canvas draws the line over it, so it is wide enough to show on both sides.
    private static let dot = 18.0

    var body: some View {
        if let ends = page.profileEnds {
            let start = geometry.point(ofPixel: ends.start), end = geometry.point(ofPixel: ends.end)
            let (dx, dy) = (end.x - start.x, end.y - start.y), length = hypot(dx, dy)
            ZStack {
                if length > 0 {
                    // Before the start, on the line's own course, where neither the line nor its handle lies.
                    Text(verbatim: "0")
                        .font(PictureLook.labelFont)
                        .foregroundStyle(.yellow)
                        .padding(.horizontal, PictureLook.labelPadding)
                        .background(.black.opacity(PictureLook.plateOpacity), in: .rect(cornerRadius: PictureLook.labelRadius))
                        .position(CGPoint(x: start.x - dx / length * gap, y: start.y - dy / length * gap))
                }
                if let at = page.profileReading {
                    Circle()
                        .fill(.blue)
                        .strokeBorder(.white, lineWidth: 3)
                        .frame(width: Self.dot, height: Self.dot)
                        .position(CGPoint(x: start.x + dx * at, y: start.y + dy * at))
                }
            }
            .frame(width: geometry.pane.width, height: geometry.pane.height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

private struct PadMarkButtons: View {
    let page: PadImagePage
    let mark: CanvasMark

    var body: some View {
        HStack(spacing: 0) {
            Button("Copy", systemImage: "document.on.document") { UIPasteboard.general.string = page.copied(mark) }
                .accessibilityIdentifier("pad.image.mark.copy")
            Button("Delete", systemImage: "trash", role: .destructive) { page.canvas.selection = mark.id; page.canvas.removeSelection() }
                .accessibilityIdentifier("pad.image.mark.delete")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(PadMarkButtonStyle())
        .glassEffect(.regular, in: .capsule)
    }
}

private struct PadMarkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.5 : 1)
            .hoverEffect(.highlight)
    }
}
