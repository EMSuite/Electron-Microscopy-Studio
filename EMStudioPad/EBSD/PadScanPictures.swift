//
//  PadScanPictures.swift
//  Role: the pictures of the steps Patterns and Index on iPad: the pattern at the picked point with a switch over it and the bands on it, and the
//        scan's map, which a run fills with its colours.
//

import ShellCanvas
import ShellControls
import ShellMetal
import ShellPad
import SwiftUI
import TEMCore
import TEMSession

struct PadScanPatternPicture: View {
    let room: PadMaps
    let context: PadPictureContext
    @Environment(\.dynamicTypeSize) private var textSize
    /// The switch over the picture, with the gap under it.
    static let switchHeight = 56.0

    private var isIndex: Bool { room.step == .index }

    var body: some View {
        let canvas = room.patternCanvas, shown = isIndex ? room.indexing.patternPresentation : room.patterns.patternPresentation
        var fit = context.fit
        fit.origin.y += Self.switchHeight
        fit.size.height = max(fit.height - Self.switchHeight, 1)
        return PictureCanvas(canvas, fit: fit, clear: context.clear, covered: context.covered, label: { _ in "" }) { geometry in
            ZStack(alignment: .topLeading) {
                if let pixels = shown.canvas {
                    PadCanvasPixels(pixels: pixels, colormap: shown.colormap, window: shown.displayFractions, gamma: Float(shown.gamma), geometry: geometry)
                }
                let marks = MarkGeometry(transform: geometry.displayTransform, imageWidth: Int(canvas.image.width), imageHeight: Int(canvas.image.height))
                overlays(marks, size: geometry.pane)
                    .frame(width: geometry.pane.width, height: geometry.pane.height)
                    // A simulated band goes on past the detector.
                    .mask { Path(Self.picture(marks)).fill() }
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .topLeading) {
            chooser.frame(width: fit.width).position(x: fit.midX, y: context.fit.minY + 22)
        }
        .padPictureCorner(context, .bottomLeading) {
            // The point of the pattern on screen: another one's may still be read, or refused.
            if let point = isIndex ? room.indexing.patternPosition : room.patterns.patternPosition { Text("Row \(point.row), column \(point.column)").pictureLabelPlate().accessibilityIdentifier("pad.patterns.point") }
        }
        .accessibilityIdentifier("pad.patterns.pattern")
    }

    private static func picture(_ geometry: MarkGeometry) -> CGRect {
        let start = geometry.panePoint(of: ImagePoint(x: -0.5, y: -0.5))
        let end = geometry.panePoint(of: ImagePoint(x: Double(geometry.imageWidth) - 0.5, y: Double(geometry.imageHeight) - 0.5))
        return CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y)
    }

    @ViewBuilder private func overlays(_ geometry: MarkGeometry, size: CGSize) -> some View {
        if isIndex {
            if case .success(let pattern)? = room.indexing.simulationOverlay {
                KikuchiOverlayLayer(pattern: pattern, settings: room.patterns.overlaySettings, geometry: geometry, size: size, ids: .indexing, isDotted: true)
            }
            if room.indexing.showsDetectedBands, !room.indexing.detectedBands.isEmpty {
                DetectedBandsOverlay(bands: room.indexing.detectedBands, geometry: geometry)
            }
        } else if case .success(let pattern)? = room.patterns.overlay {
            KikuchiOverlayLayer(pattern: pattern, settings: room.patterns.overlaySettings, geometry: geometry, size: size)
        }
    }

    @ViewBuilder private var chooser: some View {
        let picker = Group {
            if isIndex {
                Picker("On the pattern", selection: Bindable(room).marks) {
                    ForEach(PadPatternMarks.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }
                .disabled(room.indexing.result == nil)
                .accessibilityIdentifier("pad.index.marks")
            } else {
                Picker("Pattern", selection: Binding(get: { room.patterns.patternDisplay }, set: { room.patterns.setPatternDisplay($0) })) {
                    ForEach(EBSDSession.PatternDisplay.allCases) { Text($0.title).tag($0) }
                }
                .accessibilityIdentifier("pad.patterns.display")
            }
        }
        if textSize.isAccessibilitySize { picker.pickerStyle(.menu) } else { picker.pickerStyle(.segmented).fixedSize() }
    }
}

struct PadScanMapPicture: View {
    let room: PadMaps
    let context: PadPictureContext
    let hasKey: Bool

    var body: some View {
        let canvas = room.scanCanvas, point = room.patterns.pinned
        PictureCanvas(canvas, fit: context.fit, clear: context.clear, covered: context.covered, color: MarkInk.measure.color, label: { _ in "Point" }) { geometry in
            ZStack(alignment: .topLeading) {
                pixels(geometry)
                PadMapPoint(at: geometry.point(ofPixel: CGPoint(x: Double(point.column) + 0.5, y: Double(point.row) + 0.5)))
            }
        }
        .padPictureCorner(context) {
            if let dataset = room.patterns.dataset, dataset.stepX > 0 {
                PadPictureScaleBar(perPixel: dataset.stepX, unit: PadMapFormat.unit(dataset.scanUnit), pixels: dataset.scanColumns, width: context.fit.width, zoom: canvas.zoom)
            }
        }
        .padPictureCorner(context, .topLeading) { if let name { Text(verbatim: name).pictureLabelPlate() } }
        .padPictureCorner(context, .topTrailing) {
            if hasKey, room.step == .index, room.indexing.result != nil {
                key.padding(8).background(.regularMaterial, in: .rect(cornerRadius: 10))
            }
        }
        .onChange(of: canvas.touch.live) { room.followScan($1) }
        .onChange(of: canvas.tool) { room.followScanCanvas() }
        .accessibilityIdentifier("pad.patterns.map")
    }

    /// The colour key alone where the map has one: the points not indexed are counted in the bottom line.
    @ViewBuilder private var key: some View {
        let session = room.indexing
        if session.layer.direction != nil {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(session.keyImages.keys.sorted(), id: \.self) { group in
                    if let image = session.keyImages[group] { IPFKeyCell(image: image, labels: session.keyLabels[group] ?? [], pointGroup: group, width: 72) }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Colour key, \(session.layer.title)")
        } else {
            IndexingLegend(session: session).fixedSize()
        }
    }

    private var name: String? {
        if room.step == .index, room.indexing.result != nil { return room.indexing.layer.title }
        // Until a quality map is made, the one before it stands there.
        if room.patterns.mapChoice == .imageQuality || room.patterns.mapChoice == .dotProduct, room.patterns.chosenImage == nil { return nil }
        return PatternsRoomState.mapMenu(room.patterns.virtualGrid, hasMix: false).lazy.compactMap { entry -> String? in
            if case .map(room.patterns.mapChoice, let title) = entry { title } else { nil }
        }.first
    }

    @ViewBuilder private func pixels(_ geometry: CanvasGeometry) -> some View {
        let session = room.indexing
        if room.step == .index, session.result != nil, !session.showsScalarMap, let dataset = room.patterns.dataset, let rgba = session.mapRGBA, rgba.count == dataset.patternCount * 4 {
            MetalImageView(pixels: [], width: dataset.scanColumns, height: dataset.scanRows, contentVersion: session.mapVersion, rgba: rgba)
                .displayTransform(geometry.displayTransform)
                .frame(width: geometry.pane.width, height: geometry.pane.height)
                .allowsHitTesting(false)
        } else {
            let shown = room.step == .index && session.showsScalarMap ? session.mapPresentation : room.patterns.mapPresentation
            if let pixels = shown.canvas {
                PadCanvasPixels(pixels: pixels, colormap: shown.colormap, window: shown.displayFractions, gamma: Float(shown.gamma), geometry: geometry)
            }
        }
    }
}
