//
//  PadFFTPictures.swift
//  Role: the FFT step's two pictures: the image with the box that is transformed, and the transform with a ring around every spot. Both are
//        drawn by the Mac app's Metal view through the shared canvas, so they zoom and take touches as the Image room's picture does.
//

import ImagoCore
import ImagoFFT
import ShellCanvas
import ShellControls
import ShellMetal
import ShellPad
import ShellUndo
import SwiftUI
import TEMCore
import TEMSession

/// The image, and on it the box. The step begins and ends with this view.
struct PadFFTImagePicture: View {
    let page: PadFFTPage
    let context: PadPictureContext

    var body: some View {
        let canvas = page.imageCanvas, presentation = page.item.presentation
        PictureCanvas(canvas, fit: context.fit, clear: context.clear, covered: context.covered, color: MarkInk.region.color, label: { _ in label }, value: { _ in nil }) { geometry in
            if let pixels = presentation.canvas {
                PadCanvasPixels(pixels: pixels, colormap: presentation.colormap, window: presentation.displayFractions, gamma: Float(presentation.gamma), geometry: geometry)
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
        .onChange(of: page.shown, initial: true) { page.show() }
        // The box kept with the image comes back once the record is read, after the image is on screen.
        .onChange(of: page.analysis.region) { page.refresh() }
        .onChange(of: page.analysis.isSpectrumCurrent) { if $1 { page.transformed() } }
        .onDisappear { page.leave() }
        .accessibilityIdentifier("pad.fft.image")
    }

    private var label: String {
        guard let image = page.image else { return "Region" }
        return FFTRoomFormat.spoken("Region, \(FFTRoomFormat.transformed(page.analysis.region, imageWidth: image.width, imageHeight: image.height))")
    }
}

/// The transform, grey as on the Mac, and on it the spots.
struct PadFFTTransformPicture: View {
    let page: PadFFTPage
    let context: PadPictureContext
    /// The transform shown is an older one, and has been for a moment.
    @State private var isStale = false
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        let canvas = page.transformCanvas, analysis = page.analysis
        let waits = analysis.spectrum != nil && !analysis.isSpectrumCurrent
        PictureCanvas(canvas, fit: context.fit, clear: context.clear, covered: context.covered, color: MarkInk.measure.color, label: { _ in "Spot" }, value: { _ in nil }) { geometry in
            if let spectrum = analysis.spectrum {
                ZStack(alignment: .topLeading) {
                    PadCanvasPixels(pixels: spectrum.canvas, colormap: .gray,
                                    window: spectrum.displayWindow(low: analysis.spectrumWindowLow, high: analysis.spectrumWindowHigh), gamma: 1, geometry: geometry)
                        .opacity(isStale ? 0.5 : 1)
                    PadFFTSpotMarks(page: page, geometry: geometry)
                }
            }
        }
        .overlay { if analysis.spectrum == nil, analysis.spectrumFailure == nil { ProgressView().controlSize(.large).position(x: context.fit.midX, y: context.fit.midY) } }
        .padPictureCorner(context) {
            if let spectrum = analysis.spectrum {
                let unit = FFTUnits.spectrumUnit(spectrum.unitsX)
                PadPictureScaleBar(perPixel: spectrum.spacingX * unit.factor, unit: unit.label, pixels: spectrum.width, width: context.fit.width, zoom: canvas.zoom)
            }
        }
        .onChange(of: canvas.tool) { page.followCanvas() }
        .onKeyPress(keys: [.delete, .deleteForward]) { _ in
            guard let spot = page.selected else { return .ignored }
            page.remove([spot.id])
            return .handled
        }
        // While a box is dragged one transform follows the other: only one that takes long is said to be old.
        .task(id: waits) {
            if waits { try? await Task.sleep(for: .milliseconds(200)) }
            guard !Task.isCancelled else { return }
            withAnimation(reducesMotion ? nil : .smooth(duration: 0.2)) { isStale = waits }
        }
        .accessibilityIdentifier("pad.fft.transform")
    }
}

/// The rings, the selected spot's in the ink of what is measured, its partner across the middle too; beside each ring its spacing where there
/// is room. The tray's list says all of them.
private struct PadFFTSpotMarks: View {
    let page: PadFFTPage
    let geometry: CanvasGeometry

    private nonisolated struct Ring {
        let at: CGPoint
        let isSelected: Bool
        let isMeasured: Bool
        var text: String?
    }

    var body: some View {
        let rings = rings
        Canvas { context, _ in
            var taken = rings.map { Self.frame(of: $0) }
            for ring in rings {
                let color = ring.isSelected ? MarkInk.measure.color : MarkInk.spot.color
                context.strokeOnPicture(Path(ellipseIn: Self.frame(of: ring)), with: color,
                                        width: ring.isSelected ? PictureLook.selectedMarkWidth : PictureLook.markWidth, dash: ring.isMeasured ? [] : SpotMark.unexplained.dash)
                guard let text = ring.text else { continue }
                let word = context.resolve(Text(verbatim: text).font(PictureLook.labelFont).foregroundStyle(color))
                let size = word.measure(in: geometry.pane)
                guard let plate = Self.plate(size, beside: ring.at, in: geometry.clear, off: taken) else { continue }
                taken.append(plate)
                context.fillLabelPlate(plate)
                context.draw(word, at: CGPoint(x: plate.midX, y: plate.midY))
            }
        }
        .pictureMarks()
        .allowsHitTesting(false)
    }

    /// The selected one first, so its number is the last to go without room.
    private var rings: [Ring] {
        guard let transform = page.transform else { return [] }
        let selection = page.analysis.selection, spots = page.spots
        return (spots.filter { $0.id == selection } + spots.filter { $0.id != selection }).flatMap { spot -> [Ring] in
            let isSelected = spot.id == selection
            let ring = Ring(at: geometry.point(ofPixel: transform.point(of: spot)), isSelected: isSelected, isMeasured: spot.measured != nil,
                            text: spot.measured.map { FFTRoomFormat.length($0.d, unit: $0.units) })
            guard isSelected, let partner = transform.partner(of: spot) else { return [ring] }
            return [ring, Ring(at: geometry.point(ofPixel: partner), isSelected: true, isMeasured: true)]
        }
    }

    private nonisolated static func frame(of ring: Ring) -> CGRect {
        CGRect(x: ring.at.x - SpotMark.ringRadius, y: ring.at.y - SpotMark.ringRadius, width: 2 * SpotMark.ringRadius, height: 2 * SpotMark.ringRadius)
    }

    /// Right of the ring, else left, above or below it; nil where every place is taken or not clear.
    private nonisolated static func plate(_ text: CGSize, beside ring: CGPoint, in clear: CGRect, off taken: [CGRect]) -> CGRect? {
        let size = CGSize(width: text.width + 2 * PictureLook.labelPadding, height: text.height + 2), gap = SpotMark.ringRadius + 4
        let places = [CGPoint(x: ring.x + gap, y: ring.y - size.height / 2), CGPoint(x: ring.x - gap - size.width, y: ring.y - size.height / 2),
                      CGPoint(x: ring.x - size.width / 2, y: ring.y - gap - size.height), CGPoint(x: ring.x - size.width / 2, y: ring.y + gap)]
        return places.lazy.map { CGRect(origin: $0, size: size) }.first { plate in clear.contains(plate) && !taken.contains { $0.intersects(plate) } }
    }
}

/// Pixels where a canvas's geometry puts them.
struct PadCanvasPixels: View {
    let pixels: CanvasPixels
    let colormap: ColormapKind
    let window: (low: Float, high: Float)
    let gamma: Float
    let geometry: CanvasGeometry

    var body: some View {
        // The Metal view counts from the pane's middle; the picture may stand beside it, clear of the tray and the settings.
        let offset = CGSize(width: geometry.offset.width + geometry.center.x - geometry.pane.width / 2,
                            height: geometry.offset.height + geometry.center.y - geometry.pane.height / 2)
        MetalImageView(pixels: pixels.values, width: pixels.width, height: pixels.height, contentVersion: pixels.contentVersion,
                       colormap: colormap, displayLo: window.low, displayHi: window.high, gamma: gamma,
                       pixelScale: pixels.scale, nativePixels: pixels.metalNative, transfer: pixels.transfer)
            .displayTransform(MetalDisplayTransform(paneSize: geometry.pane, imageBox: geometry.box, zoom: geometry.zoom, offset: offset))
            .frame(width: geometry.pane.width, height: geometry.pane.height)
            .allowsHitTesting(false)
    }
}

/// A view of its own, so a pinch redraws the bar and not the picture's owner.
struct PadPictureScaleBar: View {
    let perPixel: Double
    let unit: String
    /// The whole picture across, in pixels and on screen at 1x.
    let pixels: Int
    let width: CGFloat
    let zoom: PaneZoomModel

    var body: some View {
        ScaleBar(unitsPerPoint: ImageScaleBar.unitsPerPoint(perPixel: perPixel, imageWidth: pixels, boxWidth: width, zoom: zoom.state.drawZoom), unitLabel: unit)
    }
}
