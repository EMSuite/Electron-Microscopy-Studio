//
//  PadMapPictures.swift
//  Role: the EBSD room's pictures: the map in the Mac's colours with its boundaries, the picked point and its key; beside it the crystal at that
//        point or the boundary angles; in Texture the pole figure.
//

import DiffractoOrientation
import ShellCanvas
import ShellControls
import ShellMetal
import ShellOrientation
import ShellPad
import SwiftUI
import TEMCore
import TEMSession

struct PadMapPicture: View {
    let room: PadMaps
    let context: PadPictureContext
    /// Whether the colour key stands on the map.
    let hasKey: Bool

    var body: some View {
        let canvas = room.canvas, session = room.session
        PictureCanvas(canvas, fit: context.fit, clear: context.clear, covered: context.covered, color: MarkInk.measure.color, label: { _ in "Point" }, value: { _ in nil }) { geometry in
            ZStack(alignment: .topLeading) {
                PadMapPixels(session: session, geometry: geometry)
                if let document = session.document {
                    MapsAnalysisOverlay(session: session, geometry: MarkGeometry(transform: geometry.displayTransform, imageWidth: document.columns, imageHeight: document.rows))
                        .frame(width: geometry.pane.width, height: geometry.pane.height)
                        .allowsHitTesting(false)
                }
                if room.hasPoint { PadMapPoint(at: geometry.point(ofPixel: CGPoint(x: Double(session.pinned.column) + 0.5, y: Double(session.pinned.row) + 0.5))) }
            }
        }
        .padPictureCorner(context) {
            if let document = session.document, document.dx > 0 {
                PadPictureScaleBar(perPixel: document.dx, unit: PadMapFormat.unit(document.map.scanUnit), pixels: document.columns, width: context.fit.width, zoom: canvas.zoom)
            }
        }
        .padPictureCorner(context, .topTrailing) {
            if hasKey { PadMapKey(session: session).padding(8).background(.regularMaterial, in: .rect(cornerRadius: 10)) }
        }
        .onChange(of: canvas.touch.live) { room.follow($1) }
        .onChange(of: canvas.tool) { room.followCanvas() }
        .accessibilityIdentifier("pad.maps.map")
    }
}

/// The picked point, seen on every colour of a map.
private struct PadMapPoint: View {
    let at: CGPoint

    var body: some View {
        Circle()
            .strokeBorder(.white, lineWidth: 2)
            .padding(-1.5)
            .overlay { Circle().strokeBorder(.black, lineWidth: 1.5) }
            .frame(width: 14, height: 14)
            .position(at)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A map in colours, or a quantity through the colour map.
private struct PadMapPixels: View {
    let session: OrientationMapSession
    let geometry: CanvasGeometry

    var body: some View {
        if let raster = session.raster, let rgba = session.rasterRGBA {
            MetalImageView(pixels: [], width: raster.columns, height: raster.rows, contentVersion: session.rasterVersion, rgba: rgba)
                .displayTransform(geometry.displayTransform)
                .frame(width: geometry.pane.width, height: geometry.pane.height)
                .allowsHitTesting(false)
        } else if session.raster != nil, let pixels = session.propertyPresentation.canvas {
            let shown = session.propertyPresentation
            PadCanvasPixels(pixels: pixels, colormap: shown.colormap, window: shown.displayFractions, gamma: Float(shown.gamma), geometry: geometry)
        }
    }
}

extension CanvasGeometry {
    /// Where the Metal view draws: it counts from the pane's middle, and the picture may stand beside it.
    var displayTransform: MetalDisplayTransform {
        MetalDisplayTransform(paneSize: pane, imageBox: box, zoom: zoom,
                              offset: CGSize(width: offset.width + center.x - pane.width / 2, height: offset.height + center.y - pane.height / 2))
    }
}

/// What the map's colours mean, small enough for the map's corner. The key in the settings is the large one.
private struct PadMapKey: View {
    let session: OrientationMapSession

    var body: some View {
        switch MapsKeyKind.of(session.layer) {
        case .ipf(let direction):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(session.distinctKeys) { key in
                    IPFKeyCell(image: key.image, labels: key.labels, pointGroup: key.pointGroup, width: 72)
                }
                Text(verbatim: "IPF-\(direction.rawValue.uppercased())").font(.caption)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Colour key, IPF-\(direction.rawValue.uppercased())")
        case .phases: PadPhaseLegend(session: session, isShort: true)
        case .grains: Text("Each grain its own colour").font(.caption)
        case .colourBar: MapQuantityBar(presentation: session.propertyPresentation, unitLabel: MapsRoomFormat.keyUnit(session.layer))
        }
    }
}

extension OrientationMapSession {
    /// One key for each symmetry: phases that share it share their colours.
    var distinctKeys: [PhaseKey] {
        func symmetry(_ key: PhaseKey) -> String { PointGroup.named(key.pointGroup)?.laue.name ?? key.pointGroup }
        return keys.reduce(into: []) { kept, key in if !kept.contains(where: { symmetry($0) == symmetry(key) }) { kept.append(key) } }
    }
}

struct PadPhaseLegend: View {
    let session: OrientationMapSession
    var isShort = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(session.document?.phasesInData ?? [], id: \.id) { entry in
                HStack(spacing: 8) {
                    MapKeySwatch(colour: entry.phase.drawnRGB)
                    Text(verbatim: isShort ? MapsRoomFormat.phaseName(entry.phase, id: entry.id)
                        : MapsRoomFormat.legendLine(entry.phase, id: entry.id, count: session.phasePointCounts[entry.id] ?? 0, of: session.document?.size ?? 0))
                        .font(isShort ? .caption : .subheadline)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

// MARK: - Beside the map

struct PadMapSecondPicture: View {
    let room: PadMaps
    let context: PadPictureContext

    var body: some View {
        PadFieldPane(context: context) {
            Picker("Beside the map", selection: Bindable(room).second) {
                ForEach(PadMapSecond.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .accessibilityIdentifier("pad.maps.second")
        } content: {
            switch room.second {
            case .point: PadMapCrystal(room: room)
            case .boundaries:
                if let histogram = room.facts?.histogram, histogram.total > 0 {
                    ScrollView { MisorientationChart(histogram) }.scrollBounceBehavior(.basedOnSize)
                } else {
                    PadFieldWords(room.isAnalysing ? "Finding the grains\u{2026}" : "No boundary between grains of one phase")
                }
            }
        }
    }
}

/// A switch over a figure, both clear of the glass.
private struct PadFieldPane<Switch: View, Content: View>: View {
    let context: PadPictureContext
    @ViewBuilder let chooser: Switch
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        // The frame clips an image to its fitted place, so the switch above the figure has to stand in it too.
        let place = context.fit.intersection(CGRect(origin: .zero, size: context.size))
        VStack(spacing: 12) {
            // Segments do not grow with the text.
            if textSize.isAccessibilitySize { chooser.pickerStyle(.menu) } else { chooser.pickerStyle(.segmented).fixedSize() }
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(12)
        .frame(width: place.isNull ? 0 : place.width, height: place.isNull ? 0 : place.height)
        .position(x: place.isNull ? 0 : place.midX, y: place.isNull ? 0 : place.midY)
    }
}

private struct PadFieldWords: View {
    let words: String
    init(_ words: String) { self.words = words }
    var body: some View { Text(words).foregroundStyle(.padSecondary).multilineTextAlignment(.center) }
}

/// The unit cell at the picked point as it lies in the map, seen from above, with the point's phase and angles.
private struct PadMapCrystal: View {
    let room: PadMaps

    var body: some View {
        let session = room.session
        if room.hasPoint, let found = session.orientation(at: session.pinned) {
            VStack(spacing: 8) {
                cell(found.phase, rotation: found.rotation)
                VStack(spacing: 2) {
                    HStack(spacing: 6) {
                        if let swatch = MapsRoomFormat.pointSwatch(session.layer, orientation: found.rgb, phase: found.phase) { MapKeySwatch(colour: swatch.colour) }
                        Text(verbatim: found.phase.name).fontWeight(.semibold)
                    }
                    Text(verbatim: MapsRoomFormat.eulerLine(MapsRoomFormat.eulerValues(found.euler)))
                        .accessibilityLabel(SEMColumnSpeech.spokenEuler(MapsRoomFormat.eulerValues(found.euler)))
                        .accessibilityIdentifier("pad.maps.point.euler")
                    Text("Crystal, seen from above").foregroundStyle(.padSecondary)
                }
                .font(.subheadline.monospacedDigit())
            }
        } else {
            PadFieldWords(room.hasPoint ? "No indexed point here" : "Touch the map to see the crystal there")
        }
    }

    private func cell(_ phase: CrystalPhase, rotation: SIMD4<Double>) -> some View {
        let edges = MapsRoomFormat.unitCellOnMap(phase: phase, rotation: rotation, sampleX: room.session.document?.sampleX ?? .up)
        return Canvas { context, size in
            let scale = min(size.width, size.height) * 0.42, middle = CGPoint(x: size.width / 2, y: size.height / 2)
            // The far edges first and fainter.
            for (a, b) in edges.sorted(by: { $0.0.z + $0.1.z < $1.0.z + $1.1.z }) {
                var path = Path()
                path.move(to: CGPoint(x: middle.x + a.x * scale, y: middle.y + a.y * scale))
                path.addLine(to: CGPoint(x: middle.x + b.x * scale, y: middle.y + b.y * scale))
                let isFar = a.z + b.z < 0
                context.stroke(path, with: .color(.primary.opacity(isFar ? 0.35 : 0.9)), style: StrokeStyle(lineWidth: isFar ? 1.5 : 3, lineCap: .round))
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: 320, maxHeight: 320)
        .accessibilityElement()
        .accessibilityLabel("Unit cell of \(phase.name) at the picked point, seen from above")
    }
}

// MARK: - Texture

struct PadTexturePicture: View {
    @Bindable var texture: PadTexture
    let context: PadPictureContext
    /// The heading, the reading, the scale and the caption, in points.
    @ScaledMetric private var words = 190.0

    var body: some View {
        PadFieldPane(context: context) {
            Picker("Pole figure", selection: $texture.index) {
                ForEach(texture.figures.indices, id: \.self) { n in
                    Text(verbatim: texture.figures[n].kind == .pole ? texture.figures[n].title : "IPF \(texture.figures[n].title)").tag(n)
                }
            }
            .accessibilityIdentifier("pad.maps.figure")
        } content: {
            if let figure = texture.figure {
                GeometryReader { room in
                    // As large as the words above and below it leave, and never so wide that the shared view sets two columns.
                    let side = min(max(min(room.size.width, room.size.height - words), 220), 460)
                    ScrollView {
                        OrientationFigures([figure]).id(figure.id).frame(width: side).frame(maxWidth: .infinity)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            } else if texture.isWorking {
                ProgressView().controlSize(.large)
            } else {
                PadFieldWords(texture.failure ?? "No pole figure")
            }
        }
    }
}
