//
//  PadImagePicture.swift
//  Role: the picture with its marks and its scale bar: the canvas's touches, the image drawn by the Metal view of the Mac app with the same
//        window, gamma and colour map, and the buttons beside the selected mark.
//

import ImagoCore
import ShellCanvas
import ShellControls
import ShellMetal
import ShellPad
import SwiftUI
import TEMCore
import TEMSession
import UIKit

struct PadImagePicture: View {
    let page: PadImagePage
    let context: PadPictureContext

    var body: some View {
        let canvas = page.canvas
        PictureCanvas(canvas, fit: context.fit, clear: context.clear, label: page.spoken, value: page.value) { geometry in
            PadImagePixels(presentation: page.item.presentation, geometry: geometry)
            PadProfilePlaces(page: page, geometry: geometry)
        } actions: { mark in
            PadMarkButtons(page: page, mark: mark)
        }
        .padPictureCorner(context) { PadImageScaleBar(page: page, width: context.fit.width).padding(.bottom, databarHeight(in: context.fit)) }
        .onChange(of: canvas.selection) { page.select($1) }
        .onChange(of: page.measurements.marks, initial: true) { page.refresh() }
        #if DEBUG
        .playsCanvasSeries(on: canvas)
        #endif
    }

    /// The height of a databar shown under the picture: the scale bar stands above its words.
    private func databarHeight(in fit: CGRect) -> CGFloat {
        guard page.item.keepsDatabar, let cut = page.item.databarCut, cut.edge == .bottom, let height = page.image?.height, height > 0 else { return 0 }
        return fit.height * CGFloat(cut.strip.height) / CGFloat(height)
    }
}

/// The pixels as the item's display settings draw them.
private struct PadImagePixels: View {
    let presentation: ImagePresentation
    let geometry: CanvasGeometry

    var body: some View {
        if let canvas = presentation.canvas {
            let window = presentation.displayFractions
            // The Metal view counts from the pane's middle; the picture may stand beside it, clear of the tray and the settings.
            let offset = CGSize(width: geometry.offset.width + geometry.center.x - geometry.pane.width / 2,
                                height: geometry.offset.height + geometry.center.y - geometry.pane.height / 2)
            MetalImageView(pixels: canvas.values, width: canvas.width, height: canvas.height, contentVersion: canvas.contentVersion,
                           colormap: presentation.colormap, displayLo: window.low, displayHi: window.high, gamma: Float(presentation.gamma),
                           pixelScale: canvas.scale, nativePixels: canvas.metalNative)
                .displayTransform(MetalDisplayTransform(paneSize: geometry.pane, imageBox: geometry.box, zoom: geometry.zoom, offset: offset))
                .frame(width: geometry.pane.width, height: geometry.pane.height)
                .allowsHitTesting(false)
        }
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
            let length = hypot(end.x - start.x, end.y - start.y)
            ZStack {
                if length > 0 {
                    // Before the start, on the line's own course, where neither the line nor its handle lies.
                    Text(verbatim: "0")
                        .font(PictureLook.labelFont)
                        .foregroundStyle(.yellow)
                        .padding(.horizontal, PictureLook.labelPadding)
                        .background(.black.opacity(PictureLook.plateOpacity), in: .rect(cornerRadius: PictureLook.labelRadius))
                        .position(x: start.x - (end.x - start.x) / length * gap, y: start.y - (end.y - start.y) / length * gap)
                }
                if let at = page.profileReading {
                    Circle()
                        .fill(.blue)
                        .strokeBorder(.white, lineWidth: 3)
                        .frame(width: Self.dot, height: Self.dot)
                        .position(x: start.x + (end.x - start.x) * at, y: start.y + (end.y - start.y) * at)
                }
            }
            .frame(width: geometry.pane.width, height: geometry.pane.height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// A view of its own, so a pinch redraws the bar and not the picture's owner.
private struct PadImageScaleBar: View {
    let page: PadImagePage
    /// The whole picture's width on screen at 1x.
    let width: CGFloat

    var body: some View {
        if page.item.presentation.showsScaleBar, let image = page.image {
            let sampling = ImageScaleBar.sampling(image)
            ScaleBar(unitsPerPoint: ImageScaleBar.unitsPerPoint(perPixel: sampling.perPixel, imageWidth: image.width, boxWidth: width,
                                                                zoom: page.canvas.zoom.state.drawZoom),
                     unitLabel: sampling.label)
        }
    }
}

private struct PadMarkButtons: View {
    let page: PadImagePage
    let mark: CanvasMark

    var body: some View {
        HStack(spacing: 0) {
            Button("Copy", systemImage: "document.on.document") { UIPasteboard.general.string = page.value(of: mark) }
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
