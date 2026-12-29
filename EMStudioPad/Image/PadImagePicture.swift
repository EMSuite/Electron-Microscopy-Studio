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
        PictureCanvas(canvas, fit: context.fit, clear: context.clear, label: page.spoken, value: page.value) { geometry in
            if let pixels = presentation.canvas {
                PadCanvasPixels(pixels: pixels, colormap: presentation.colormap, window: presentation.displayFractions, gamma: Float(presentation.gamma), geometry: geometry)
            }
        } actions: { mark in
            PadMarkButtons(page: page, mark: mark)
        }
        .padPictureCorner(context) {
            if presentation.showsScaleBar, let image = page.image {
                let sampling = ImageScaleBar.sampling(image)
                PadPictureScaleBar(perPixel: sampling.perPixel, unit: sampling.label, pixels: image.width, width: context.fit.width, zoom: canvas.zoom)
            }
        }
        .onChange(of: canvas.selection) { page.select($1) }
        .onChange(of: page.measurements.marks, initial: true) { page.refresh() }
        #if DEBUG
        .playsCanvasSeries(on: canvas)
        #endif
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
