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
                if page.hasImage { PadSimulatedPixels(item: page.picture, transform: transform) }
                if !page.hasImage || (page.showsColumns && page.fieldFitsImage), let field = page.field {
                    PadAtomColumns(columns: field.columns, width: field.width, height: field.height, hasGround: !page.hasImage, transform: transform)
                }
            }
            .frame(width: context.pane.width, height: context.pane.height)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(page.hasImage ? "Simulated STEM image" : "Atom columns of \(page.name)")
            .accessibilityValue(page.document.plate)
        }
        .padPictureCorner(context, .topLeading) { Text(page.hasImage ? page.document.plate : "Atom columns, no image yet").picturePlate() }
        .padPictureCorner(context) { PadSimulationScaleBar(scale: page.scale, unit: "nm", pixels: page.size.width, width: context.fit.width, zoom: page.pictureZoom) }
        .onAppear { page.refresh() }
    }
}

/// The pixels of an image the app computed, in the display chosen for it.
struct PadSimulatedPixels: View {
    let item: OpenItem
    let transform: MetalDisplayTransform

    var body: some View {
        // Positions still to come show as the blocks they are; a finished image is smooth between its positions.
        let isUnfinished = item.session.image.map(STEMImage.isUnfinished) ?? false
        PadPresentedPixels(presentation: item.presentation, sampling: isUnfinished ? .nearest : .linear, transform: transform)
    }
}

struct PadPresentedPixels: View {
    let presentation: ImagePresentation
    let sampling: MetalImageView.Sampling
    let transform: MetalDisplayTransform

    var body: some View {
        if let canvas = presentation.canvas {
            let window = presentation.displayFractions
            MetalImageView(pixels: canvas.values, width: canvas.width, height: canvas.height, contentVersion: canvas.contentVersion,
                           colormap: presentation.colormap, displayLo: window.low, displayHi: window.high, gamma: Float(presentation.gamma),
                           pixelScale: canvas.scale, nativePixels: canvas.metalNative, sampling: sampling)
                .displayTransform(transform)
                .allowsHitTesting(false)
        }
    }
}

/// One dot for each column of atoms the beam looks down on.
struct PadAtomColumns: View {
    /// Whole numbers are the middles of the pixels.
    let columns: [SlabDrawing.Column]
    /// The picture's size in pixels.
    let width: Int
    let height: Int
    /// Black where the picture will be.
    let hasGround: Bool
    let transform: MetalDisplayTransform
    private static let radius = 2.5

    var body: some View {
        Canvas { context, size in
            let map = PadPixelMap(transform: transform, width: width, height: height)
            if hasGround { context.fill(Path(map.frame), with: .color(.black)) }
            let bounds = CGRect(origin: .zero, size: size).insetBy(dx: -Self.radius, dy: -Self.radius)
            var dots = Path()
            for column in columns {
                let at = map.point(column: column.column, row: column.row)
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

/// Where a picture's pixels stand in its pane as it is zoomed now.
nonisolated struct PadPixelMap {
    let transform: MetalDisplayTransform
    let width: Int
    let height: Int

    var pointsPerPixel: CGFloat { transform.imageBox.width / CGFloat(max(width, 1)) * transform.zoom }

    var frame: CGRect {
        let size = CGSize(width: transform.imageBox.width * transform.zoom, height: transform.imageBox.height * transform.zoom)
        return CGRect(x: (transform.paneSize.width - size.width) / 2 + transform.offset.width,
                      y: (transform.paneSize.height - size.height) / 2 + transform.offset.height, width: size.width, height: size.height)
    }

    /// Whole numbers are the middles of the pixels.
    func point(column: Double, row: Double) -> CGPoint {
        let frame = frame, points = pointsPerPixel
        return CGPoint(x: frame.minX + (column + 0.5) * points, y: frame.minY + (row + 0.5) * points)
    }
}

/// A view of its own, so a pinch draws the bar again and not the picture.
struct PadSimulationScaleBar: View {
    /// Units for one pixel; nil without a picture.
    let scale: Double?
    let unit: String
    /// The picture's width in pixels, and on screen at 1x.
    let pixels: Double
    let width: CGFloat
    let zoom: PaneZoomModel

    var body: some View {
        if let scale, width > 0 { ScaleBar(unitsPerPoint: scale * pixels / width / zoom.state.drawZoom, unitLabel: unit) }
    }
}
