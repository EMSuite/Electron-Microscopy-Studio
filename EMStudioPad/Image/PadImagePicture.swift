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
        } actions: { mark in
            PadMarkButtons(page: page, mark: mark)
        }
        .padPictureCorner(context) { PadImageScaleBar(page: page, width: context.fit.width) }
        .onChange(of: canvas.selection) { page.select($1) }
        .onChange(of: page.measurements.marks, initial: true) { page.refresh() }
        #if DEBUG
        .playsCanvasSeries(on: canvas)
        #endif
    }
}

/// The Atom Columns step's picture: the same pixels and scale bar, under the step's own marks and touches.
struct PadImageColumnsPicture: View {
    let page: PadImagePage
    let context: PadPictureContext

    var body: some View {
        let presentation = page.item.presentation
        PadColumnsPicture(page: page.columns, context: context, generation: presentation.canvas?.contentVersion ?? 0) { geometry in
            PadImagePixels(presentation: presentation, geometry: geometry)
        }
        .padPictureCorner(context) { PadImageScaleBar(page: page, width: context.fit.width) }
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
