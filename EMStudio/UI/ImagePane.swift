//
//  ImagePane.swift
//  Role: the Image room's canvas — one calibrated image, letterboxed at its pixel aspect, zoomable, with the
//        scale bar. The structure is mac4DSTEM's `DiffractionPane` (UI/ImagePanes.swift): a single-line header,
//        a `GeometryReader` letterboxing with `LayoutPolicy.fitted(in:aspect:)`, one zoom (`ZoomPan`) applied
//        twice by the same numbers — SwiftUI's `scaleEffect`/`offset` for what overlays the image, the vertex
//        shader (`MetalDisplayTransform`) for the image itself, so the Metal drawable stays pane-sized — and a
//        `PaneFooter` OUTSIDE that container so the bar keeps its size and corner at any zoom.
//
//  THE SCALE BAR (scientific): it measures along the SCREEN HORIZONTAL, so it takes the x axis's sampling —
//  correct for horizontal distances whatever y says — through `ImageScaleBar`, the pure function a test pins.
//  `ScaleBarMath.sampling` falls back to "px" when x is not calibrated (`AxisCalibration.isCalibrated`). A metre axis is
//  first brought to nm, µm or mm (`DisplaySampling`); the bar itself then reads in the unit its length suits
//  (`ScaleBarMath.ladder`: "20 nm" where "0.02 µm" would be printed) — each step converts once, and
//  `ScaleBarReadingTests` pins that the label names the length the bar draws. The image is drawn at its pixel
//  aspect; when the axes differ the Info tab says the pixels are not square.
//

import ShellControls
import ShellLayout
import ShellMetal
import ImagoCore
import SwiftUI
import TEMCore
import TEMSession

struct ImagePane: View {
    /// The item this pane shows: its committed zoom and pan are where `zp` starts and where a finished gesture writes
    /// back, so switching items and back restores them exactly. The pane is keyed by the item's id.
    let item: OpenItem
    @State private var zoomModel: PaneZoomModel
    private var zp: ZoomPan { zoomModel.state }
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// An angle whose first arm is drawn: the marks overlay's gesture state, held here so Escape (the room's key) can drop it.
    /// The angle's arm (the marks overlay's gesture state, held here so Escape, the room's key, can drop it) and the keyboard and
    /// VoiceOver twin of the marks' gestures (UI/MarkCursor.swift): the cursor and the point Set point holds, drawn once a key or an
    /// action has moved it (`MarkCursorMarker`). One object, so the keys' closures read them now (`MarkCursorModel`).
    @State private var cursor = MarkCursorModel()
    private var angleArm: AngleArm? {
        get { cursor.arm }
        nonmutating set { cursor.arm = newValue }
    }
    private var markCursor: MarkCursorState {
        get { cursor.state }
        nonmutating set { cursor.state = newValue }
    }
    /// Where the pointer was last reported over the pane: a hover report at the same place (SwiftUI re-reports a resting pointer when
    /// the pane redraws, as the cursor's square appears) is no move, so it leaves the cursor shown and the status line on its pixel.
    @State private var lastHover: CGPoint?

    init(item: OpenItem) {
        self.item = item
        var start = ZoomPan()
        start.zoom = item.viewport.zoom
        start.offset = item.viewport.offset
        let model = PaneZoomModel()
        model.state = start
        _zoomModel = State(initialValue: model)
    }

    /// The image and its canvas, read from the item, never stored on the pane: SwiftUI keeps a pane's hover and gesture closures (and so a
    /// copy of the pane) for a while after the pane is gone, and a stored image kept its 1.5 GB of pixels alive after the tab closed
    /// (12 Nov, the 375 MB SEM TIFF: the memgraph traced the array to a HoverResponder's closure). A pane whose item has let go of its
    /// pixels (closed, gone cold) reads one blank pixel until SwiftUI drops it.
    /// Settings > Images: the databar hidden (the default) or shown as a strip under the picture.
    @AppStorage(SEMImageSettings.cropDatabarKey) private var cropsDatabar = SEMImageSettings.cropDatabarDefault
    private var image: CalibratedImage { item.session.image ?? Self.blankImage }

    /// The atom columns marked on a Simulation document's HRTEM image (#897): nil unless the image is one, its document is open with
    /// Atom columns on, its specimen builds, the image is of that specimen and Place Beside is off (`columnsBlocker`).
    private var simulationColumns: [SlabDrawing.Column]? {
        guard DemoDocuments.isHRTEM(item.url), let document = appState.simulationDocument(ofHRTEM: item),
              document.multislice.marksColumns else { return nil }
        let analysis = document.diffraction
        return document.multislice.drawnColumns(crystal: analysis.simulatedPhase, zoneAxis: analysis.simulation.zoneAxis, on: image)
    }
    private var canvas: CanvasPixels { item.presentation.canvas ?? Self.blankCanvas }
    static let blankImage = CalibratedImage(width: 1, height: 1, pixels: [0], x: nil, y: nil, fileName: "", source: "", voltage: nil)
    static let blankCanvas = CanvasPixels(width: 1, height: 1, normalized: [0], contentVersion: 0, rawRange: nil)

    var body: some View {
        VStack(spacing: 6) {
            header
            GeometryReader { geometry in
                if let strip = cropsDatabar ? nil : item.databar {
                    // The databar shown (design §3): a strip under the picture, outside the zoom container, as wide as the
                    // picture; the picture keeps the scan's rows, so every measurement and export stays on the scan.
                    let split = DatabarLayout.split(geometry.size, width: canvas.width, height: canvas.height,
                                                    stripWidth: strip.width, stripRows: strip.height)
                    VStack(spacing: 0) {
                        content(in: split.picture)
                            .pictureZoomControl(zoomModel)
                            .frame(width: split.picture.width, height: split.picture.height)
                        DatabarStrip(strip: strip)
                            .frame(width: split.strip.width, height: split.strip.height)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    content(in: geometry.size)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .pictureZoomControl(zoomModel)
                }
            }
            // The tools stand beside the picture, never on it (#1346). Their keys are the Image menu's, so the strip answers none.
            .pictureTools(ImageRoomTools.Tool.allCases.map { $0.pictureTool }, selection: toolInHand, answersShortcuts: false)
            // A Simulation document's HRTEM image: its transfer function in a strip under the picture (#921); nothing for another image.
            HRTEMTransferStrip(item: item)
        }
        .padding(8)
        .clipped()
        // The one keyed container of the room: Delete, ⌘C, Escape, Edit > Copy / Delete, a stack's frame keys and the mark cursor's
        // ⌥-arrows and Return (`PaneKeys.swift`). Escape drops an unfinished angle and a point the cursor holds.
        .modifier(ImageKeyedRoom(item: item, items: appState.openItems, cursor: cursor, basis: markCursorBasis))
        // A lone point the cursor holds belongs to the picture and the tool it was set with: another frame, a read of other pixels or
        // another tool drops it (`MarkCursorState.adopt`), so it never lands on another picture. An angle's arm keeps its rules.
        .onChange(of: markCursorScope, initial: true) { adoptMarkCursorScope() }
        // An arm drawn or gone ends what a lone held point began (in practice the pointer drags an arm while the cursor holds an A),
        // so the point goes (`MarkCursorState.armChanged`).
        .onChange(of: angleArm) { if markCursor.first != nil { markCursor.armChanged() } }
        // A key or an action moved the cursor: the status line reads its pixel, as it reads the pointer's (this pane is its one writer).
        .onChange(of: markCursor) { old, new in
            guard new.shown, new.position != old.position || !old.shown else { return }
            appState.imageRoomTools.readout = markCursorReadout
        }
        // The COMMITTED values only (`zoom`, `offset`); the live gesture fields change on every sample and stay here.
        .onChange(of: zp.zoom) { item.viewport = ImageViewport(zoom: zp.zoom, offset: zp.offset) }
        .onChange(of: zp.offset) { item.viewport = ImageViewport(zoom: zp.zoom, offset: zp.offset) }
        // The readout names a pixel of the picture shown: another frame under a resting pointer, or the pane going (another file, another
        // room), leaves it naming one that is not there, so it goes until the pointer moves (the status line and VoiceOver read it).
        .onChange(of: item.frame) { appState.imageRoomTools.readout = nil }
        .onDisappear { appState.imageRoomTools.readout = nil }
    }

    /// The status line's cursor readout (control placement §7): the pixel under the pointer and its raw value. No crosshair over the
    /// picture (the owner, 2026-10-23: the system pointer is enough, as in Velox, GMS and Preview).
    private func hovered(_ phase: HoverPhase, box: CGSize) {
        switch phase {
        case .active(let p):
            guard p != lastHover else { return }
            lastHover = p
            // The pointer is back over the picture: the cursor's square goes and the readout is the pointer's again.
            if markCursor.shown { markCursor.shown = false }
            let geometry = MarkGeometry(transform: MetalDisplayTransform(paneSize: box, imageBox: box, zoom: zp.drawZoom, offset: zp.effectiveOffset),
                                        imageWidth: canvas.width, imageHeight: canvas.height)
            // While the Particles view shows its objects, the object under the pointer is named after the pixel.
            appState.imageRoomTools.readout = ImageReadout.text(image, at: geometry.imagePoint(atPanePoint: p),
                                                                particles: item.particles.showsObjects ? item.particles.report : nil,
                                                                scale: ParticleCompute.scale(of: image))
        case .ended:
            lastHover = nil
            appState.imageRoomTools.readout = nil
        }
    }

    /// The zoom, once it is not 1× (control placement §6, mac4DSTEM's `zoomBadge`).
    @ViewBuilder
    private var zoomBadge: some View {
        if let text = ZoomPan.badgeText(zoom: zp.drawZoom), let spoken = ZoomPan.badgeSpoken(zoom: zp.drawZoom) {
            Text(text)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(Color.accentColor)
                .fixedSize()
                .help("\(spoken). Double-click, or View \u{203A} Zoom to Fit, to see the whole image.")
                .accessibilityLabel(spoken)
                .accessibilityIdentifier("image.zoomBadge")
        }
    }

    /// The picture the cursor's points are set on: its size and its pixels' version.
    private var markCursorBasis: MarkCursorBasis {
        MarkCursorBasis(width: image.width, height: image.height, version: canvas.contentVersion)
    }

    /// The picture and the tool's kind of mark the cursor's points belong to.
    private var markCursorScope: MarkCursorScope {
        MarkCursorScope(basis: markCursorBasis, kind: appState.imageRoomTools.tool.markKind)
    }

    /// The cursor's pixel in the status line's words, as the pointer's readout names a pixel (`ImageReadout`).
    private var markCursorReadout: String? {
        let p = MarkCursor.resolved(markCursor.position, width: image.width, height: image.height)
        return ImageReadout.text(image, at: MarkCursor.imagePoint(p), particles: item.particles.showsObjects ? item.particles.report : nil,
                                 scale: ParticleCompute.scale(of: image))
    }

    /// The picture or the tool changed (or the pane appeared): a point held for another is dropped, written only when it was.
    private func adoptMarkCursorScope() {
        var now = markCursor
        now.adopt(markCursorScope)
        if now != markCursor { markCursor = now }
    }

    /// ZoomPan's own reset (its double-click), animated unless Reduce Motion is on.
    private func resetZoom() {
        if reduceMotion { zoomModel.fit() } else { withAnimation(.snappy) { zoomModel.fit() } }
    }

    /// The window's tool, as the strip beside the picture sets it.
    private var toolInHand: Binding<ImageRoomTools.Tool> {
        let tools = appState.imageRoomTools
        return Binding(get: { tools.tool }, set: { tools.tool = $0 })
    }

    /// The file's name, the tool in hand with its instruction, and the picture's size.
    /// Single-line on purpose: a wrapping title changes the header's height, which moves the image below it.
    /// The first layout that fits wins (mac4DSTEM's pane headers): with the reader's notes, without them, then the same
    /// with the name and the instruction shortened, and last without the size, so the size, which differs per image, never
    /// announces a minimum width upward (the constraint-loop rule: nothing inside a split may change its own minimum).
    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                title
                toolLine
                Spacer(minLength: 8)
                notes
                size
            }
            HStack(spacing: 8) {
                title
                toolLine
                Spacer(minLength: 8)
                size
            }
            HStack(spacing: 8) {
                title
                toolLine
                Spacer(minLength: 8)
                size
            }
            .frame(minWidth: 0, idealWidth: Self.shortenedHeaderWidth, maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                title
                toolLine
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: LayoutPolicy.paneHeaderHeight)
    }

    /// The least pane width at which the shortened name and instruction still leave room for the size.
    private static let shortenedHeaderWidth: CGFloat = 360

    private var toolLine: some View {
        PictureToolLine(appState.imageRoomTools.tool.pictureTool)
    }

    private var size: some View {
        Text(verbatim: "\(image.width) × \(image.height)")
            .help("Columns × rows, in pixels")
            .font(.caption.monospaced())
            .foregroundStyle(.secondary)
            .fixedSize()
    }

    /// What the reader says beyond the numbers ("frame 1 of 212", "8-bit render, not counts"), first to go when the
    /// header is narrow (the Info tab lists them too).
    @ViewBuilder
    private var notes: some View {
        if !image.notes.isEmpty {
            Text(image.notes.joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
        }
    }

    private var title: some View {
        Text(image.fileName)
            .font(.headline)
            .lineLimit(1)
            .truncationMode(.middle)
            .layoutPriority(-1)
    }

    /// How the picture is drawn: a simulated STEM scan smooth, everything else one block per pixel. The scan's default step is the
    /// probe's Nyquist step (abTEM's), about nine points across a unit cell, which reads as a checkerboard when drawn as blocks;
    /// abTEM's own examples show such scans interpolated. While positions are still to come it is drawn as blocks too: they are the nearest
    /// values, and nobody takes them for the finished image. A recorded image keeps its pixels. Export Figure draws blocks either way.
    static func drawSampling(of url: URL, isUnfinished: Bool) -> MetalImageView.Sampling {
        DemoDocuments.isSTEM(url) && !isUnfinished ? .linear : .nearest
    }

    private func content(in size: CGSize) -> some View {
        let box = LayoutPolicy.fitted(in: size, aspect: CGFloat(canvas.width) / CGFloat(canvas.height))
        let sampling = ImageScaleBar.sampling(image)
        let drawSampling: MetalImageView.Sampling = ImagePane.drawSampling(of: item.url, isUnfinished: STEMImage.isUnfinished(image))
        return ZStack {
            ZStack {
                // The image itself is drawn BEHIND this layer, by the shader (the `.background` below); the marks
                // are drawn OVER it, untransformed (the `.overlay` below), so nothing here scales.
                Color.clear.frame(width: box.width, height: box.height)
            }
            .frame(width: box.width, height: box.height)
            .scaleEffect(zp.drawZoom)
            .offset(zp.effectiveOffset)
            .frame(width: box.width, height: box.height)
            .background {
                // Pane-sized and untransformed: the vertex shader applies the zoom and offset
                // (`MetalDisplayTransform`, the same map the layer above applies), so the drawable stays
                // pane-sized at any zoom — a scaled MTKView grows its drawable with the zoom (mac4DSTEM
                // `46e1237e` measured 14656² px, ~1.3 GB at 16×). Inside the clip, behind the layer.
                MetalImageView(
                    pixels: canvas.values,
                    width: canvas.width, height: canvas.height,
                    contentVersion: canvas.contentVersion,
                    colormap: item.presentation.colormap,
                    displayLo: item.presentation.displayFractions.low,
                    displayHi: item.presentation.displayFractions.high,
                    gamma: Float(item.presentation.gamma), pixelScale: canvas.scale,
                    nativePixels: canvas.metalNative,
                    sampling: drawSampling
                )
                .displayTransform(MetalDisplayTransform(
                    paneSize: box, imageBox: box,
                    zoom: zp.drawZoom, offset: zp.effectiveOffset))
                .frame(width: box.width, height: box.height)
                .allowsHitTesting(false)
            }
            .overlay {
                // The Particles view's objects and mask tint, under the marks (same transform, no hit testing).
                ParticleOverlay(analysis: item.particles,
                                geometry: MarkGeometry(transform: MetalDisplayTransform(paneSize: box, imageBox: box,
                                                                                        zoom: zp.drawZoom, offset: zp.effectiveOffset),
                                                       imageWidth: canvas.width, imageHeight: canvas.height))
            }
            .overlay {
                // A Simulation document's atom columns on its HRTEM image (#897), under the marks.
                if let columns = simulationColumns {
                    SimulationColumnsOverlay(columns: columns,
                                             geometry: MarkGeometry(transform: MetalDisplayTransform(paneSize: box, imageBox: box,
                                                                                                     zoom: zp.drawZoom, offset: zp.effectiveOffset),
                                                                    imageWidth: canvas.width, imageHeight: canvas.height))
                }
            }
            .overlay {
                // Pane-sized and untransformed, like the Metal view: the marks are mapped through the shader's own
                // transform (`MarkGeometry`), so they keep their stroke at any zoom and cannot slip from the image.
                ImageMarksOverlay(
                    item: item,
                    geometry: MarkGeometry(transform: MetalDisplayTransform(paneSize: box, imageBox: box,
                                                                            zoom: zp.drawZoom, offset: zp.effectiveOffset),
                                           imageWidth: canvas.width, imageHeight: canvas.height),
                    measurements: item.measurements,
                    angleArm: cursor.armBinding,
                    tool: appState.imageRoomTools.tool,
                    label: { [x = image.x, y = image.y] in MarkFormat.value($0, x: x, y: y) })
                // With a measuring tool the overlay takes every press, so the pane's double-click reset (ZoomPan, a
                // verbatim copy) never sees one: the same reset here (the 2026-10-13 drive).
                .simultaneousGesture(TapGesture(count: 2).onEnded { resetZoom() },
                                     isEnabled: appState.imageRoomTools.tool != .pan)
            }
            .overlay {
                // The Particles region to analyse (#110): its outline, and above the marks the drag that draws it while Draw Region is on.
                ParticleRegionOverlay(analysis: item.particles, takesDrag: appState.imageRoomStep == .particles,
                                      geometry: MarkGeometry(transform: MetalDisplayTransform(paneSize: box, imageBox: box,
                                                                                              zoom: zp.drawZoom, offset: zp.effectiveOffset),
                                                             imageWidth: canvas.width, imageHeight: canvas.height))
            }
            .overlay {
                // The Edit section's Crop: the drag that draws the rectangle and its outline, above the marks (#1382).
                if appState.imageRoomStep == .measure, appState.imageRoomTools.crop.isOn(item) {
                    CropOverlay(crop: appState.imageRoomTools.crop,
                                geometry: MarkGeometry(transform: MetalDisplayTransform(paneSize: box, imageBox: box,
                                                                                        zoom: zp.drawZoom, offset: zp.effectiveOffset),
                                                       imageWidth: canvas.width, imageHeight: canvas.height))
                }
            }
            .overlay {
                // The cursor, for the eyes, once a key or an action has moved it (and a point it holds), while a tool is chosen.
                if appState.imageRoomTools.tool.markKind != nil, markCursor.shown || markCursor.first != nil {
                    let geometry = MarkGeometry(transform: MetalDisplayTransform(paneSize: box, imageBox: box,
                                                                                 zoom: zp.drawZoom, offset: zp.effectiveOffset),
                                                imageWidth: canvas.width, imageHeight: canvas.height)
                    MarkCursorMarker(
                        cursor: markCursor.shown
                            ? geometry.panePoint(of: MarkCursor.imagePoint(MarkCursor.resolved(markCursor.position, width: image.width,
                                                                                                height: image.height)))
                            : nil,
                        held: markCursor.first.map { geometry.panePoint(of: $0) })
                }
            }
            // The gestures' VoiceOver twin while a measuring tool is chosen: named actions on an element of their own at the cursor,
            // which takes no hits and draws nothing.
            .modifier(MarkCursorAccessibility(
                session: item.session, measurements: item.measurements, kind: appState.imageRoomTools.tool.markKind, basis: markCursorBasis,
                geometry: MarkGeometry(transform: MetalDisplayTransform(paneSize: box, imageBox: box,
                                                                        zoom: zp.drawZoom, offset: zp.effectiveOffset),
                                       imageWidth: canvas.width, imageHeight: canvas.height),
                cursor: cursor))
            .clipped()
            .contentShape(Rectangle())
            .border(.separator)
            .zoomPan(zoomModel, box: box, onHover: { phase in hovered(phase, box: box) })
            .zoomPanWheel(zoomModel, box: box)
            .zoomCommandTarget(zoomModel, isTarget: true)

            PaneFooter {
                // Hidden, never re-measured: the toggle removes the bar only (the calibration stays in the
                // inspector). Opacity, not `if`, so the footer keeps its identity and its place.
                ScaleBar(unitsPerPoint: ImageScaleBar.unitsPerPoint(perPixel: sampling.perPixel,
                                                                    imageWidth: canvas.width,
                                                                    boxWidth: box.width, zoom: zp.drawZoom),
                         unitLabel: sampling.label)
                    .opacity(item.presentation.showsScaleBar ? 1 : 0)
                    .accessibilityHidden(!item.presentation.showsScaleBar)
            } trailing: {
                zoomBadge
            }
        }
        .frame(width: box.width, height: box.height)
        // Centred, as Preview centres a photo (mac4DSTEM measured top-pinning to leave dead space below).
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("image.view")
        .accessibilityLabel("Image")
        // The pixel and its value under the pointer, as the status line reads them; else the picture's size. This pane is the readout's one writer.
        .modifier(ReadoutAccessibilityValue(readout: { appState.imageRoomTools.readout }, fallback: "\(image.width) by \(image.height) pixels"))
        // While a tool is chosen the hint also names the element whose actions set the points (the twin).
        .accessibilityHint(MarkCursor.paneHint(ZoomPan.accessibilityHint, kind: appState.imageRoomTools.tool.markKind))
        .zoomPanAccessibilityActions(zoomModel, box: box)
    }
}

/// The status line's readout over a picture: the pixel under the pointer and its raw value (the file's numbers, not the display
/// range), in the EDS maps' words ("x 96, y 412 · 9744"). nil off the pixels.
nonisolated enum ImageReadout {
    static func text(_ image: CalibratedImage, at q: ImagePoint) -> String? {
        let c = Int(q.x.rounded()), r = Int(q.y.rounded())
        guard c >= 0, c < image.width, r >= 0, r < image.height else { return nil }
        return "x \(c), y \(r) · \(Num.sig(Double(image.value(at: r * image.width + c)), 5))"
    }

    /// The pixel readout, then the found object under the pointer when there is one: "x 30, y 30 · 100 · object 2: 15.9 × 6.1 nm", its
    /// length and width (ImagoKit's moments) in the scale's unit, "(edge)" when it is cut by the image edge. `particles` nil: the pixel alone.
    static func text(_ image: CalibratedImage, at q: ImagePoint, particles: ParticleReport?, scale: ParticleScale) -> String? {
        guard let pixel = text(image, at: q) else { return nil }
        guard let report = particles, report.width == image.width, report.height == image.height else { return pixel }
        let c = Int(q.x.rounded()), r = Int(q.y.rounded())
        let label = report.labels.labels[r * report.width + c]
        guard label > 0, let object = report.objects.first(where: { $0.id == label }) else { return pixel }
        let m = object.moments
        let size = "\(ParticleFormat.number(m.lengthPx * scale.perPixel)) × \(ParticleFormat.number(m.widthPx * scale.perPixel)) \(scale.unit)"
        return pixel + " · object \(label): " + size + (object.touchesEdge ? " (edge)" : "")
    }
}

/// What the image pane's scale bar measures, pure so a test pins the pane's own numbers.
enum ImageScaleBar {
    /// The sampling along the screen horizontal: x's, or pixels when x is not calibrated. A metre axis is measured in
    /// the unit the image's width reads in (`DisplaySampling`), so the bar says "10 nm", not "1e-08 m"; `ScaleBar`
    /// then re-reads its length in the unit that suits it (nm, µm or mm), so this unit is where the bar STARTS.
    static func sampling(_ image: CalibratedImage) -> (perPixel: Double, label: String) {
        let s = ScaleBarMath.sampling(x: image.x, y: image.y, width: image.width, height: image.height, unitLabel: UnitDisplay.label)
        return (s.perPixel, s.unit)
    }

    /// Physical units per screen point: at zoom 1 the box's width spans the image's `imageWidth` pixels.
    static func unitsPerPoint(perPixel: Double, imageWidth: Int, boxWidth: CGFloat, zoom: CGFloat) -> Double {
        perPixel * Double(imageWidth) / Double(boxWidth) / Double(zoom)
    }
}

/// Where the picture and the databar strip under it sit in the pane: fitted together at their pixel aspect (the strip has the
/// picture's width in pixels), the picture above, the strip below at the same on-screen width. Pure, so a test pins it.
nonisolated enum DatabarLayout {
    static func split(_ size: CGSize, width: Int, height: Int, stripWidth: Int, stripRows: Int) -> (picture: CGSize, strip: CGSize) {
        guard width > 0, height > 0, stripWidth > 0, stripRows > 0 else {
            return (LayoutPolicy.fitted(in: size, aspect: CGFloat(max(width, 1)) / CGFloat(max(height, 1))), .zero)
        }
        // The strip's rows in the picture's pixel units (equal widths, so equal per-pixel scale on screen).
        let rows = CGFloat(stripRows) * CGFloat(width) / CGFloat(stripWidth)
        let whole = LayoutPolicy.fitted(in: size, aspect: CGFloat(width) / (CGFloat(height) + rows))
        let stripHeight = whole.height * rows / (CGFloat(height) + rows)
        return (CGSize(width: whole.width, height: whole.height - stripHeight), CGSize(width: whole.width, height: stripHeight))
    }
}

/// The vendor's databar rows as they are stored, in grey over their own range (the vendor draws them in black and white; the
/// image's colormap and display range are for the scan). Drawn by SwiftUI from a small grey `CGImage`, not through Metal: it
/// never zooms, and it is never measured on.
struct DatabarStrip: View, Equatable {
    let strip: CanvasPixels

    var body: some View {
        Group {
            if let picture = Self.picture(strip) {
                Image(decorative: picture, scale: 1).resizable().interpolation(.medium)
            } else {
                Color.black
            }
        }
        .accessibilityElement()
        .accessibilityIdentifier("image.sem.databarStrip")
        .accessibilityLabel("Databar")
        .accessibilityValue(Text(verbatim: "\(strip.height) rows under the scan"))
    }

    /// 8-bit grey of `normalized` (0...1; a non-finite pixel is black).
    nonisolated static func picture(_ strip: CanvasPixels) -> CGImage? {
        let normalized = strip.normalized
        guard strip.width > 0, strip.height > 0, normalized.count == strip.width * strip.height else { return nil }
        let bytes = normalized.map { v -> UInt8 in v.isFinite ? UInt8((min(max(v, 0), 1) * 255).rounded()) : 0 }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: strip.width, height: strip.height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: strip.width,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

extension ImageSession {
    /// The image a view reads through its owner, or one blank pixel once the owner has let go of it (#577): a view holds the
    /// session, never the pixels, so a closure SwiftUI keeps after the view is gone keeps no image alive.
    var imageOrBlank: CalibratedImage { image ?? ImagePane.blankImage }
}
