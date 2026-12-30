//
//  PadSTEMPicture.swift
//  Role: the STEM image as it fills, drawn as the Mac draws it, with its name and a scale bar; before a run the crystal's atom columns stand
//        in its place.
//

import ShellControls
import ShellMetal
import ShellPad
import SwiftUI
import TEMCore
import TEMSession

struct PadSTEMPicture: View {
    let page: PadSimulationPage
    let context: PadPictureContext

    var body: some View {
        PadPictureView(context) { zoom in
            let transform = MetalDisplayTransform(paneSize: context.pane.size, imageBox: context.fit.size, zoom: zoom.drawZoom, offset: zoom.effectiveOffset)
            ZStack {
                if page.hasImage { PadSTEMPixels(item: page.picture, transform: transform) }
                if !page.hasImage || (page.showsColumns && page.fieldFitsImage), let field = page.field {
                    PadAtomColumns(field: field, hasGround: !page.hasImage, transform: transform)
                }
            }
            .frame(width: context.pane.width, height: context.pane.height)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(page.hasImage ? "Simulated STEM image" : "Atom columns of \(page.name)")
            .accessibilityValue(page.document.plate)
        }
        .padPictureCorner(context, .topLeading) { Text(page.hasImage ? page.document.plate : "Atom columns, no image yet").picturePlate() }
        .padPictureCorner(context) { PadSTEMScaleBar(page: page, width: context.fit.width) }
        .onAppear { page.refresh() }
    }
}

private struct PadSTEMPixels: View {
    let item: OpenItem
    let transform: MetalDisplayTransform

    var body: some View {
        let presentation = item.presentation
        if let canvas = presentation.canvas {
            let window = presentation.displayFractions
            // Positions still to come show as the blocks they are; a finished image is smooth between its positions.
            let isUnfinished = item.session.image.map(STEMImage.isUnfinished) ?? false
            MetalImageView(pixels: canvas.values, width: canvas.width, height: canvas.height, contentVersion: canvas.contentVersion,
                           colormap: presentation.colormap, displayLo: window.low, displayHi: window.high, gamma: Float(presentation.gamma),
                           pixelScale: canvas.scale, nativePixels: canvas.metalNative, sampling: isUnfinished ? .nearest : .linear)
                .displayTransform(transform)
                .allowsHitTesting(false)
        }
    }
}

/// One dot for each column of atoms the beam looks down on.
private struct PadAtomColumns: View {
    let field: STEMField
    /// Black where the picture will be.
    let hasGround: Bool
    let transform: MetalDisplayTransform
    private static let radius = 2.5

    var body: some View {
        Canvas { context, size in
            let box = transform.imageBox
            let points = box.width / Double(field.width) * transform.zoom
            let corner = CGPoint(x: size.width / 2 + transform.offset.width - box.width / 2 * transform.zoom,
                                 y: size.height / 2 + transform.offset.height - box.height / 2 * transform.zoom)
            if hasGround {
                context.fill(Path(CGRect(x: corner.x, y: corner.y, width: box.width * transform.zoom, height: box.height * transform.zoom)), with: .color(.black))
            }
            let bounds = CGRect(origin: .zero, size: size).insetBy(dx: -Self.radius, dy: -Self.radius)
            var dots = Path()
            for column in field.columns {
                // Whole numbers are the middles of the pixels.
                let at = CGPoint(x: corner.x + (column.column + 0.5) * points, y: corner.y + (column.row + 0.5) * points)
                guard bounds.contains(at) else { continue }
                dots.addEllipse(in: CGRect(x: at.x - Self.radius, y: at.y - Self.radius, width: 2 * Self.radius, height: 2 * Self.radius))
            }
            context.strokeOnPicture(dots, with: .cyan, width: 1)
            context.fill(dots, with: .color(.cyan))
        }
        .pictureMarks()
        .allowsHitTesting(false)
    }
}

/// A view of its own, so a pinch draws the bar again and not the picture.
private struct PadSTEMScaleBar: View {
    let page: PadSimulationPage
    /// The whole picture's width on screen at 1x.
    let width: CGFloat

    var body: some View {
        if let scale = page.scale, width > 0 {
            ScaleBar(unitsPerPoint: scale * page.size.width / width / page.pictureZoom.state.drawZoom, unitLabel: "nm")
        }
    }
}
