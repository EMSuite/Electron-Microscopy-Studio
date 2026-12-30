//
//  PadParticlesPicture.swift
//  Role: the Particles step's picture: the image with the region's box, the tinted mask and an outline around every particle found, drawn at
//        one width on screen at any zoom. Counted ones are solid, those the edge cuts dashed, the selected one in the ink of what is measured.
//

import ImagoCore
import ShellCanvas
import ShellControls
import ShellPad
import SwiftUI
import TEMCore
import TEMSession

struct PadParticlesPicture: View {
    let page: PadParticlesPage
    let context: PadPictureContext

    /// The image's generation too: the mask is made again for another frame or a recomputed image.
    private nonisolated struct MaskKey: Equatable { var settings: ParticleSettings; var isOn: Bool; var generation: Int }

    var body: some View {
        let canvas = page.canvas, presentation = page.item.presentation, analysis = page.analysis
        PictureCanvas(canvas, fit: context.fit, clear: context.clear, covered: context.covered, color: MarkInk.region.color, label: { _ in regionLabel }, value: { _ in nil }) { geometry in
            if let pixels = presentation.canvas {
                ZStack(alignment: .topLeading) {
                    PadCanvasPixels(pixels: pixels, colormap: presentation.colormap, window: presentation.displayFractions, gamma: Float(presentation.gamma), geometry: geometry)
                    PadParticleMask(analysis: analysis, geometry: geometry)
                    PadParticleOutlines(page: page, geometry: geometry)
                }
            }
        }
        .padPictureCorner(context) {
            if presentation.showsScaleBar, let image = page.image {
                let sampling = ImageScaleBar.sampling(image)
                PadPictureScaleBar(perPixel: sampling.perPixel, unit: sampling.label, pixels: image.width, width: context.fit.width, zoom: canvas.zoom)
                    .padding(.bottom, page.item.databarHeight(in: context.fit))
            }
        }
        .modifier(PadCanvasHandles(canvas: canvas, context: context))
        .onChange(of: canvas.touch.live) { page.follow($1) }
        .onChange(of: canvas.selection) { page.refresh() }
        .onChange(of: canvas.tool) { page.followCanvas() }
        // Also the databar's switch, which moves the region.
        .onChange(of: page.region, initial: true) { page.refresh() }
        .onDisappear { page.leave() }
        .task(id: MaskKey(settings: analysis.settings, isOn: analysis.previewsMask, generation: page.item.session.generation)) {
            guard analysis.previewsMask else { return }
            // A slider asks for a mask at each of its values.
            try? await Task.sleep(for: .milliseconds(150))
            if !Task.isCancelled, let image = page.image { analysis.updatePreview(image: image) }
        }
        .accessibilityIdentifier("pad.particles.image")
    }

    private var regionLabel: String {
        guard let region = page.region else { return "Region" }
        return "Region, \(region.width) by \(region.height) pixels"
    }
}

/// The object side of the threshold, tinted while the settings are changed.
private struct PadParticleMask: View {
    let analysis: ParticleAnalysis
    let geometry: CanvasGeometry
    @State private var tint: CGImage?

    var body: some View {
        let mask = analysis.previewsMask ? analysis.maskPreview : nil
        Canvas { context, _ in
            guard let tint, mask != nil else { return }
            let from = geometry.point(ofPixel: .zero), to = geometry.point(ofPixel: CGPoint(x: geometry.image.width, y: geometry.image.height))
            context.draw(Image(decorative: tint, scale: 1).interpolation(.none), in: CGRect(x: from.x, y: from.y, width: to.x - from.x, height: to.y - from.y))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: mask?.version) {
            guard let mask else { tint = nil; return }
            let made = await offMainActor { mask.tint }
            // A newer mask cancelled this one while it was drawn.
            if !Task.isCancelled { tint = made }
        }
    }
}

/// The tray's list says all of them.
private struct PadParticleOutlines: View {
    let page: PadParticlesPage
    let geometry: CanvasGeometry
    @State private var memo = PadParticlePaths()

    var body: some View {
        let isCurrent = page.analysis.isCurrent
        let paths = page.outlined.map { memo.paths($0.objects, selected: page.pointed ?? page.analysis.selectedLabel) }
        // Outlines count from a pixel's middle, the canvas from its corner.
        let origin = geometry.point(ofPixel: CGPoint(x: 0.5, y: 0.5)), scale = geometry.pointsPerPixel
        let place = CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: origin.x, ty: origin.y)
        Canvas { context, _ in
            guard let paths else { return }
            // Outlines of other settings stay in sight, and look it.
            context.opacity = isCurrent ? 1 : 0.4
            context.strokeOnPicture(paths.cut.applying(place), with: MarkInk.spot.color, dash: SpotMark.unexplained.dash)
            context.strokeOnPicture(paths.counted.applying(place), with: MarkInk.spot.color)
            context.strokeOnPicture(paths.selected.applying(place), with: MarkInk.measure.color, width: PictureLook.selectedMarkWidth)
        }
        .pictureMarks()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The outlines in image coordinates, made again only for other particles or another selection, not at every step of a zoom.
private final class PadParticlePaths {
    struct Paths { var counted = Path(), cut = Path(), selected = Path() }
    private var key: (objects: [ParticleObject], selected: Int32?)?
    private var made = Paths()

    func paths(_ objects: [ParticleObject], selected: Int32?) -> Paths {
        if let key, key.selected == selected, key.objects == objects { return made }
        var paths = Paths()
        for object in objects {
            let part: WritableKeyPath<Paths, Path> = object.id == selected ? \.selected : object.isCounted ? \.counted : \.cut
            paths[keyPath: part].addLines(object.outline)
            paths[keyPath: part].closeSubpath()
        }
        key = (objects, selected)
        made = paths
        return paths
    }
}
