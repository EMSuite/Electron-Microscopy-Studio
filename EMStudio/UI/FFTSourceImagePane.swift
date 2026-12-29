//
//  FFTSourceImagePane.swift
//  Role: the FFT room's left pane: the file as the Image room draws it with the region transformed
//        outlined on it, or the transformed pixels alone, or a product of them (the masked inverse, ABSF, Wiener) —
//        one picture at a time, chosen by the inspector's View row. The structure is `ImagePane`'s: the frame's
//        panel header (`CentrePanel`: "Image" or the product's name, the size shown, the filtering spinner; the file's name is the
//        tab's and the title's),
//        a `GeometryReader` letterboxing with `LayoutPolicy.fitted`, one zoom (`ZoomPan`) applied by the shader
//        (`MetalDisplayTransform`, a pane-sized untransformed drawable) and, to the overlays, through `MarkGeometry`, and
//        a `PaneFooter` OUTSIDE the zoomed container so the scale bar and the zoom badge keep their size and corner at any zoom.
//
//  WHICH PIXELS (`FFTSourceLayer`, pure, pinned by FFTRoomPaneTests): Original is the file's canvas with ITS colormap,
//  window and gamma. Every other view is its own pixels LINEAR over their own values (gamma 1) in the file's
//  colormap — the one mapping all four share, so flipping between the region and a product is a blink comparison of like
//  with like. The header names the product; what it was made from stands under the picture.
//
//  WHERE THE WORDS STAND (`FFTSourceGround`, pure): nothing lies on the picture but its scale bar. A product's words and a strain map's
//  colour bar stand on the ground under it, in what the fitted picture leaves free, so the picture never moves for them. Without room
//  there the bar goes on the picture's corner, and the header says of the words what it has room for beside the picture's name.
//
//  THE REGION'S GESTURES (Original only; `FFTRegionGeometry` is the pure part): with no region the overlay takes every
//  press and a drag draws a square from the press (a drag that has not yet left 2 pt of the press makes nothing; once it
//  has drawn, every sample draws); with one, the overlay's hit shape is
//  the square plus four corner discs, so a press inside moves it, a press on a corner resizes it about the opposite
//  corner, and every other press reaches `ZoomPan` (pan, pinch). The region is written to its owner on every sample
//  (`committed: false`: that is what drives the live transform) and committed once on release; a drag the system cancels
//  commits what it had drawn. The press's grab and the crop at the drag's start are this overlay's `@State`, set on the
//  first sample and cleared on the last; the `@GestureState` flag clears it when the system cancels the gesture instead
//  (skill, performance.md "@State for Animated and Gestured Values": nothing of a drag goes through `@Observable` but the
//  region itself). Arrows nudge the region one pixel (⇧ ten) and Delete clears it while this pane was pressed last — the
//  keys are the room's, one keyed container (App/PaneKeys.swift), not this overlay's.
//
//  SKILL NOTES (swiftui-macos): observation.md "Observation Scope Narrowing" — the filtering spinner reads its own slice
//  in `FFTFilteringIndicator`, and a product is read only while its view is shown, so the pane is not
//  re-evaluated by a spectrum landing while the file is shown; performance.md "@State for Animated and Gestured Values" —
//  the drag's grab and start crop are `@State`, written twice per drag, and the region itself (what drives the live
//  transform) is the only per-sample write to the owner; accessibility.md — the pane is one container with a label and a
//  value, the canvases are hidden, and every control the pointer reaches has a keyboard or inspector twin (Region
//  section: Left, Top, Size, Clear Region, Use Centred Square; the arrows and Delete here), with the context menu
//  repeating them (platform.md "Interaction Patterns": right-click menus, focus).
//

import ShellControls
import ShellLayout
import ShellMetal
import SwiftUI
import TEMCore
import TEMSession
import ImagoFFT
import ImagoCore

// MARK: - The region in pane points (pure)

nonisolated enum FFTRegionGeometry {
    /// A drag shorter than this, in points, draws no region and moves or resizes nothing (a click is not a gesture).
    static let minimumDrag: CGFloat = 2
    /// The corner discs take a press this close to a corner (and are drawn 6 pt across, `drawnHandleRadius`).
    static let maximumHandleRadius: CGFloat = 8
    static let drawnHandleRadius: CGFloat = 3

    /// What a press took.
    enum Grab: Equatable {
        case draw
        case move
        case resize(FFTRegion.Corner)
    }

    /// Where `corner` of `crop` is drawn: the pixel EDGE (`FFTRegion.point(of:in:)`), so the outline is exactly the
    /// pixels transformed.
    static func corner(_ corner: FFTRegion.Corner, of crop: PixelCrop, in geometry: MarkGeometry) -> CGPoint {
        geometry.panePoint(of: ImagePoint(FFTRegion.point(of: corner, in: crop)))
    }

    /// The outline, top-left to bottom-right.
    static func rect(of crop: PixelCrop, in geometry: MarkGeometry) -> CGRect {
        let a = corner(.topLeft, of: crop, in: geometry), b = corner(.bottomRight, of: crop, in: geometry)
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    /// The discs' radius for a region `side` points across: 8, but never more than a third of the side, so the middle of
    /// a small region (32 px on a 3000-px image is 6 pt) still moves it.
    static func handleRadius(forSide side: CGFloat) -> CGFloat {
        max(0, min(maximumHandleRadius, side / 3))
    }

    /// What a press at `press` takes: with no region, a draw; with one, the nearest corner within the discs' radius (even
    /// outside the square), else a move inside the square, else nothing — the press is the pane's (nil).
    static func grab(at press: CGPoint, region: PixelCrop?, in geometry: MarkGeometry) -> Grab? {
        guard let region else { return .draw }
        let square = rect(of: region, in: geometry)
        let radius = handleRadius(forSide: min(square.width, square.height))
        var best: (corner: FFTRegion.Corner, distance: CGFloat)?
        for c in FFTRegion.Corner.allCases {
            let p = corner(c, of: region, in: geometry)
            let d = hypot(p.x - press.x, p.y - press.y)
            if d <= radius, d < (best?.distance ?? .infinity) { best = (c, d) }
        }
        if let best { return .resize(best.corner) }
        return square.contains(press) ? .move : nil
    }

    /// The overlay's hit area: the whole pane with no region, else the square and its four discs — exactly where `grab`
    /// acts, so no part of the pane is a dead zone.
    static func hitShape(region: PixelCrop?, in geometry: MarkGeometry) -> FFTRegionHitShape {
        guard let region else { return FFTRegionHitShape(rect: nil, corners: [], radius: 0) }
        let square = rect(of: region, in: geometry)
        return FFTRegionHitShape(rect: square, corners: FFTRegion.Corner.allCases.map { corner($0, of: region, in: geometry) },
                                 radius: handleRadius(forSide: min(square.width, square.height)))
    }

    /// A pane translation in image pixels: each axis by its own points per pixel at the current zoom.
    static func pixels(ofPaneTranslation t: CGSize, in geometry: MarkGeometry) -> (dx: Double, dy: Double) {
        (Double(t.width / geometry.pointsPerPixel), Double(t.height / geometry.pointsPerPixelY))
    }

    /// The region a drag proposes. `start` is the crop at the PRESS (never the live one: a move is the drag from where it
    /// was, not a sum of samples). A draw is nil until the pointer is 2 pt from the press — a click is not a gesture — and
    /// only until the drag has proposed once (`hasProposed`): after that every sample proposes, a pointer back near the press
    /// giving R1's 32-px square; a move or resize under the threshold proposes `start` itself. R1 takes the press and the
    /// pointer in image coordinates as they are, off the image too (`FFTRegion.drawn` holds the corner to the image and
    /// shifts the square in), so a drag that leaves the image, or a press in the zoomed-out letterbox, is not held to its
    /// edge first. A resize moves the corner by the DRAG (the Image room's rule for a grabbed end), not to the pointer — the
    /// grab is up to a disc's radius off the corner — about the opposite corner.
    static func proposed(_ grab: Grab, from start: PixelCrop?, press: CGPoint, location: CGPoint, hasProposed: Bool = false,
                         in geometry: MarkGeometry) -> PixelCrop? {
        let width = geometry.imageWidth, height = geometry.imageHeight
        let travelled = hypot(location.x - press.x, location.y - press.y)
        let drag = CGSize(width: location.x - press.x, height: location.y - press.y)
        switch grab {
        case .draw:
            guard hasProposed || travelled >= minimumDrag else { return nil }
            return FFTRegion.drawn(from: geometry.imagePoint(atPanePoint: press).pixelPoint, to: geometry.imagePoint(atPanePoint: location).pixelPoint,
                                   width: width, height: height)
        case .move:
            guard let start else { return nil }
            guard travelled >= minimumDrag else { return start }
            let d = pixels(ofPaneTranslation: drag, in: geometry)
            return FFTRegion.moved(start, dx: d.dx, dy: d.dy, width: width, height: height)
        case .resize(let corner):
            guard let start else { return nil }
            guard travelled >= minimumDrag else { return start }
            let d = pixels(ofPaneTranslation: drag, in: geometry)
            let at = FFTRegion.point(of: corner, in: start)
            return FFTRegion.resized(start, corner: corner, to: PixelPoint(x: at.x + d.dx, y: at.y + d.dy),
                                     width: width, height: height)
        }
    }

    /// An arrow key: the crop moved `step` pixels toward the arrow, held inside the image.
    static func nudged(_ crop: PixelCrop, _ direction: MoveCommandDirection, step: Int, width: Int, height: Int) -> PixelCrop {
        let s = Double(step)
        switch direction {
        case .left: return FFTRegion.moved(crop, dx: -s, dy: 0, width: width, height: height)
        case .right: return FFTRegion.moved(crop, dx: s, dy: 0, width: width, height: height)
        case .up: return FFTRegion.moved(crop, dx: 0, dy: -s, width: width, height: height)
        case .down: return FFTRegion.moved(crop, dx: 0, dy: s, width: width, height: height)
        @unknown default: return crop
        }
    }
}

/// A region drag in progress: what its press grabbed, the crop at that press and whether it has changed the region yet. Pure
/// (the overlay holds one in `@State`), so a test drives a whole drag sample by sample.
nonisolated struct FFTRegionDrag {
    let grab: FFTRegionGeometry.Grab
    let start: PixelCrop?
    /// True once a sample has proposed a crop other than `start`: from then on the drag is a region change to commit, and a
    /// draw proposes on every sample (`FFTRegionGeometry.proposed`'s `hasProposed`).
    private(set) var wrote = false

    init(grab: FFTRegionGeometry.Grab, start: PixelCrop?) {
        self.grab = grab
        self.start = start
    }

    /// The crop this sample proposes, or nil for none (a draw not yet past the threshold, or a move or resize with no crop).
    mutating func propose(press: CGPoint, location: CGPoint, in geometry: MarkGeometry) -> PixelCrop? {
        guard let crop = FFTRegionGeometry.proposed(grab, from: start, press: press, location: location, hasProposed: wrote,
                                                    in: geometry) else { return nil }
        // Only a drag that changed the crop is committed: a click on the region proposes the crop it already is.
        if !wrote, crop != start { wrote = true }
        return crop
    }
}

/// Where the region overlay takes a press: the whole pane, or (with a region) only the square and its corner discs.
nonisolated struct FFTRegionHitShape: Shape {
    /// nil: the whole rectangle.
    let rect: CGRect?
    let corners: [CGPoint]
    let radius: CGFloat

    func path(in bounds: CGRect) -> Path {
        guard let rect else { return Path(bounds) }
        var path = Path(rect)
        for c in corners { path.addEllipse(in: CGRect(x: c.x - radius, y: c.y - radius, width: 2 * radius, height: 2 * radius)) }
        return path
    }
}

// MARK: - Which pixels, and how (pure)

/// What the source pane draws for one View: the pixels, the colormap, window and gamma the shader takes, a product's words and colour bar,
/// and whether the region's outline is drawn on it.
nonisolated struct FFTSourceLayer {
    /// The ends of the colour bar of a map of a quantity, in `unit`. A picture has none: its pixels are no quantity a reader looks up.
    struct ColourScale: Equatable {
        let low: Double
        let high: Double
        let unit: String
    }

    let canvas: CanvasPixels
    let colormap: ColormapKind
    let window: (low: Float, high: Float)
    let gamma: Float
    /// What the product was made from, a line each; nil for the file itself.
    let words: [String]?
    /// What the header says where the words have no room under the picture, the first the one that matters most.
    let headerWords: [String]
    let drawsRegion: Bool
    let scale: ColourScale?

    /// The window in the canvas's own values; nil without a finite one.
    var rawWindow: (low: Float, high: Float)? {
        canvas.rawRange.map { raw in
            let span = raw.upperBound - raw.lowerBound
            return (raw.lowerBound + window.low * span, raw.lowerBound + window.high * span)
        }
    }

    /// The layer for `view`; nil when its product does not exist yet. `original`, `colormap`, `window` and `gamma` are the
    /// file's own presentation, used by Original alone; the products are drawn linear at gamma 1, a picture (the region, the masked
    /// inverse, a filtered image) over the `quantiles` of its own values, as the file opens (`ImagePresentation.derivedQuantiles`): one hot
    /// pixel is in all of them, and it drew them dark beside an Original that leaves it out. nil is their whole range. A strain map opens
    /// on its own range, and shows every value with `everyValue` (`ImagePresentation.drawsEveryValue`).
    @MainActor
    static func make(_ view: FFTAnalysis.SourceView, original: CanvasPixels, colormap: ColormapKind,
                     window: (low: Float, high: Float), gamma: Float, quantiles: ClosedRange<Double>? = nil, everyValue: Bool = false,
                     spectrum: FFTSpectrumProduct?, inverse: FFTMaskedInverseProduct?, filtered: FFTFilterProduct?,
                     strain: FFTStrainProduct? = nil) -> FFTSourceLayer? {
        func product(_ canvas: CanvasPixels, _ words: String) -> FFTSourceLayer {
            let window = quantiles.flatMap { DisplayWindow.quantileWindow(of: canvas, $0) }
            return FFTSourceLayer(canvas: canvas, colormap: colormap,
                                  window: DisplayWindow.fractions(low: window?.lowerBound, high: window?.upperBound, rawRange: canvas.rawRange),
                                  gamma: 1, words: [words], headerWords: [words], drawsRegion: false, scale: nil)
        }
        switch view {
        case .original:
            return FFTSourceLayer(canvas: original, colormap: colormap, window: window, gamma: gamma, words: nil, headerWords: [], drawsRegion: true,
                                  scale: nil)
        case .region:
            // The whole image unprocessed is the file's own pixels: its canvas, drawn linear as a product is.
            return spectrum.map { product($0.region ?? original, FFTPaneFormat.regionWords(crop: $0.key.crop)) }
        case .maskedInverse:
            guard let inverse else { return nil }
            let first = inverse.key.spots.first
            return product(inverse.canvas, FFTPaneFormat.maskedInverseWords(spots: inverse.key.spots.count, radius: first?.radius ?? 0,
                                                                            edge: first?.edge ?? 0))
        case .absf:
            return filtered.map { product($0.absf, FFTPaneFormat.filterWords) }
        case .wiener:
            return filtered.map { product($0.wiener, FFTPaneFormat.filterWords) }
        case .strainXX, .strainYY, .strainXY, .rotation:
            // A signed map, symmetric about zero: always the diverging map, so white is no strain whatever the file's colormap.
            guard let strain, let component = view.strainComponent else { return nil }
            let canvas = strain.canvas(component), range = strain.range(component, whole: everyValue)
            return FFTSourceLayer(canvas: canvas, colormap: .rdbu,
                                  window: DisplayWindow.fractions(low: range.map { -$0.extent }, high: range?.extent, rawRange: canvas.rawRange),
                                  gamma: 1, words: FFTPaneFormat.strainWords(component, key: strain.key, range: range),
                                  headerWords: FFTPaneFormat.strainHeaderWords(component, range: range), drawsRegion: false,
                                  scale: range.flatMap { FFTPaneFormat.strainScale(component, range: $0) })
        }
    }

    /// Whether `view` is drawn with a scale bar when Show Scale Bar is at `isShown`. The bar starts hidden on a render because the render's
    /// own bar is in its pixels; a strain map and the masked inverse hold no such bar and are never without one there.
    static func showsScaleBar(on view: FFTAnalysis.SourceView, isShown: Bool, isRender: Bool) -> Bool {
        isShown || (isRender && (view.strainComponent != nil || view == .maskedInverse))
    }
}

// MARK: - The ground under the picture (pure)

/// Where a product's words and a strain map's colour bar stand: on the ground the fitted picture leaves free under it.
nonisolated enum FFTSourceGround {
    /// Where the words stand: beside the bar (or alone), under it in a narrow pane, or in the header where only the bar has room.
    enum Words { case beside, under, inHeader }

    struct Place: Equatable {
        let frame: CGRect
        let words: Words
    }

    static let gap: CGFloat = 8
    /// The colour bar with its unit on a line of its own (`Colorbar`), and its space to the words beside it.
    static let bar = CGSize(width: 160, height: 52), barGap: CGFloat = 12
    /// The least width of the words beside the bar, and of words alone or under it.
    static let wordsBeside: CGFloat = 140, wordsAlone: CGFloat = 200
    /// A line of the caption and what a character takes in it, 4.8 pt on average on screen; what a character takes in the title.
    static let line: CGFloat = 13, character: CGFloat = 5, titleCharacter: CGFloat = 7.5
    /// What the zoom buttons take of the pane's lower right corner, with the space around them (`pictureZoomControl`).
    static let zoomButtons = CGSize(width: 152, height: 64)

    /// How high `words` stand in `width` points, each from a line of its own; a line that breaks loses up to a short word.
    static func height(of words: [String], in width: CGFloat) -> CGFloat {
        words.reduce(0) { sum, text in
            let length = CGFloat(text.count) * character
            return sum + line * (length <= width ? 1 : (length / max(width - 4 * character, character)).rounded(.up))
        }
    }

    /// The place for `words`, and with `hasBar` the colour bar, under a picture of `picture` points that hangs from the top of a pane of `pane`
    /// points in the middle of its width, clear of the zoom buttons; nil when there is none, and then nothing is drawn on the ground.
    static func place(picture: CGSize, in pane: CGSize, hasBar: Bool, words: [String]) -> Place? {
        let left = max((pane.width - picture.width) / 2, 0), top = picture.height + gap
        /// The frame of something `height` high in the width it gets: the pane's above the zoom buttons, else what they leave beside them.
        func frame(atLeast least: CGFloat, height: (CGFloat) -> CGFloat) -> CGRect? {
            let grounds = [(right: pane.width, bottom: pane.height - zoomButtons.height), (right: pane.width - zoomButtons.width, bottom: pane.height)]
            for ground in grounds where ground.right - left >= least {
                let size = CGSize(width: ground.right - left, height: height(ground.right - left))
                if top + size.height <= ground.bottom { return CGRect(origin: CGPoint(x: left, y: top), size: size) }
            }
            return nil
        }
        guard hasBar else {
            return frame(atLeast: wordsAlone) { Self.height(of: words, in: $0) }.map { Place(frame: $0, words: .beside) }
        }
        let start = bar.width + barGap
        if let both = frame(atLeast: start + wordsBeside, height: { max(bar.height, Self.height(of: words, in: $0 - start)) }) {
            return Place(frame: both, words: .beside)
        }
        if let both = frame(atLeast: wordsAlone, height: { bar.height + gap + Self.height(of: words, in: $0) }) { return Place(frame: both, words: .under) }
        return frame(atLeast: bar.width) { _ in bar.height }.map { Place(frame: $0, words: .inHeader) }
    }

    /// As many of `words`, in their order, as a header `width` points wide holds beside `title` and the picture's `size`, so that they never
    /// squeeze its title.
    static func headerWords(_ words: [String], beside title: String, _ size: String, in width: CGFloat) -> [String] {
        var room = width - CGFloat(title.count) * titleCharacter - CGFloat(size.count) * character - 5 * gap, held: [String] = []
        for text in words {
            room -= CGFloat(text.count + 3) * character
            guard room >= 0 else { break }
            held.append(text)
        }
        return held
    }
}

// MARK: - The View picker and the filtering indicator

/// The inspector's View row (Display section): which product the source pane shows. Reads its own slice of the owner
/// (the views' availability), so the inspector around it is not re-evaluated by them. It moved out of the pane's header
/// (control-placement §1: a header above a pane holds words only, #629).
struct FFTSourceViewControl: View {
    let analysis: FFTAnalysis

    /// The menu's items for the owner as it stands, its state read once for all of them.
    static func entries(for analysis: FFTAnalysis) -> [FFTPaneFormat.MenuEntry] {
        FFTPaneFormat.menuEntries(selected: analysis.sourceView, hasSpectrum: analysis.spectrum != nil,
                                  hasMeasuredSpot: analysis.hasMeasuredSpot, hasMaskSpot: analysis.hasMaskSpot,
                                  hasFilterResult: analysis.filtered != nil, hasStrainResult: analysis.strain != nil)
    }

    var body: some View {
        // The pop-up is as wide as its longest item ("Masked Inverse (none in mask)"); in the narrowest inspector it gives way and
        // truncates rather than push the row past the edge (InspectorRow: "the control adapts instead").
        ViewThatFits(in: .horizontal) {
            picker.fixedSize()
            picker
        }
    }

    private var picker: some View {
        Picker("View", selection: Binding(get: { analysis.sourceView }, set: { analysis.setSourceView($0) })) {
            ForEach(Self.entries(for: analysis), id: \.view) { entry in
                Text(entry.title).tag(entry.view).disabled(!entry.isEnabled)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .help("What the left pane shows: the file, or a product made from it")
        .accessibilityLabel("View")
        .accessibilityIdentifier("fft.view")
    }
}

/// The source pane header's status: a small spinner while a filter runs (words and status only in a header, §1).
struct FFTFilteringIndicator: View {
    let analysis: FFTAnalysis

    var body: some View {
        if analysis.isFiltering {
            ProgressView().controlSize(.small).help("Filtering…").accessibilityLabel("Filtering")
        }
    }
}

// MARK: - The region's outline and gestures

/// Draws the region transformed (the pixel edges, four corner discs) over the file and takes the gestures that make, move
/// and resize it. The region is the owner's; this view maps and writes.
struct FFTRegionOverlay: View {
    let analysis: FFTAnalysis
    let geometry: MarkGeometry
    @Environment(\.undoManager) private var undoManager

    /// True while the gesture lives and false the moment it ends or is cancelled: the cancel hook for `drag`.
    @GestureState private var isDragging = false
    @State private var drag: FFTRegionDrag?

    var body: some View {
        // Read here, not only inside the Canvas closure, so the overlay is told when the region changes.
        let region = analysis.region
        ZStack {
            Canvas { context, _ in draw(region, in: &context) }
                .allowsHitTesting(false)
            Color.clear
                .contentShape(FFTRegionGeometry.hitShape(region: region, in: geometry))
                .gesture(regionDrag)
                .pointerStyle(region == nil ? .rectSelection : .grabIdle)
        }
        .onChange(of: isDragging) { _, now in if !now { finishDrag() } }
        .accessibilityHidden(true)   // the Region section lists Left, Top and Size, and clears and centres the region
    }

    // MARK: Gestures

    private var regionDrag: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($isDragging) { _, flag, _ in flag = true }
            .onChanged { value in
                if drag == nil {
                    guard let grab = FFTRegionGeometry.grab(at: value.startLocation, region: analysis.region, in: geometry) else { return }
                    drag = FFTRegionDrag(grab: grab, start: analysis.region)
                }
                propose(value)
            }
            .onEnded { value in
                propose(value)
                finishDrag()
            }
    }

    /// The sample's region, written to the owner uncommitted; nothing when the drag has not left its threshold.
    private func propose(_ value: DragGesture.Value) {
        guard var current = drag else { return }
        let wrote = current.wrote
        guard let crop = current.propose(press: value.startLocation, location: value.location, in: geometry) else { return }
        if crop != analysis.region { analysis.setRegion(crop, committed: false) }
        if current.wrote != wrote { drag = current }       // written once per drag, not per sample
    }

    /// The drag ended (or was cancelled): what it proposed is committed once.
    private func finishDrag() {
        guard let finished = drag else { return }
        drag = nil
        if finished.wrote {
            FFTRegionUndo.commit(analysis.region, in: analysis, undoManager: undoManager, actionName: "Change Region")
        }
    }

    // MARK: Drawing

    private func draw(_ region: PixelCrop?, in context: inout GraphicsContext) {
        guard let region else { return }
        context.strokeOnPicture(Path(FFTRegionGeometry.rect(of: region, in: geometry)), with: MarkInk.region.color, width: 2)
        for corner in FFTRegion.Corner.allCases {
            context.knobOnPicture(at: FFTRegionGeometry.corner(corner, of: region, in: geometry), radius: FFTRegionGeometry.drawnHandleRadius,
                                  ink: .white)
        }
    }
}

// MARK: - The pane

struct FFTSourceImagePane: View {
    let item: OpenItem
    /// Read from the item, never stored: SwiftUI keeps a view's closures (hover, gestures, commands) after the view is gone, and a stored
    /// image kept its pixels alive after its tab closed (macTEM#574, `ImagePane.image`).
    private var image: CalibratedImage { item.session.image ?? ImagePane.blankImage }
    private var canvas: CanvasPixels { item.presentation.canvas ?? ImagePane.blankCanvas }
    /// The room's keys and View > Zoom are for the pane pressed last; any press in this pane says it is this one (`FFTPanePress`).
    @Binding var keyPane: FFTKeyPane?
    @State private var zoomModel = PaneZoomModel()
    private var zp: ZoomPan { zoomModel.state }
    /// The space under the header, for the header to know whether the words stand under the picture.
    @State private var paneSize = CGSize.zero
    @Environment(\.undoManager) private var undoManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var analysis: FFTAnalysis { item.fft }

    var body: some View {
        let view = analysis.sourceView
        // A product is read only while its view is shown: a spectrum landing does not re-evaluate this pane over the file.
        let layer = FFTSourceLayer.make(view, original: canvas, colormap: item.presentation.colormap,
                                        window: item.presentation.displayFractions, gamma: Float(item.presentation.gamma),
                                        quantiles: item.presentation.derivedQuantiles, everyValue: item.presentation.drawsEveryValue,
                                        spectrum: view == .region ? analysis.spectrum : nil,
                                        inverse: view == .maskedInverse ? analysis.maskedInverse : nil,
                                        filtered: view == .absf || view == .wiener ? analysis.filtered : nil,
                                        strain: view.strainComponent != nil ? analysis.strain : nil)
        // The frame's panel (`CentrePanel`): its header names the picture, the size of what is shown in the readout slot and
        // the filtering spinner at the right; words and status only, the View picker is the inspector's Display row (#629).
        CentrePanel(title: FFTPaneFormat.paneName(of: view)) {
            GeometryReader { geometry in
                Group {
                    if let layer {
                        content(layer, view: view, in: geometry.size)
                    } else {
                        missing(view)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { paneSize = $0 }
        } controls: {
            FFTFilteringIndicator(analysis: analysis)
        } readout: {
            size(layer)
        }
        .modifier(FFTPanePress(pane: .source, keyPane: $keyPane))
        // View > Zoom acts on the pane pressed last (the transform until a pane is pressed), and only on a picture that is drawn.
        .zoomCommandTarget(zoomModel, isTarget: FFTZoomTarget.isTarget(pane: .source, lastClicked: keyPane, hasPicture: layer != nil))
        // Region, masked inverse, ABSF and Wiener are one size: their zoom survives the flip (the blink comparison); to or
        // from the file it is a different picture, and starts at fit.
        .onChange(of: view) { old, new in
            if (old == .original) != (new == .original) { zoomModel.fit() }
        }
    }

    private func resetZoom() {
        if reduceMotion { zoomModel.fit() } else { withAnimation(.snappy) { zoomModel.fit() } }
    }

    // MARK: Header

    /// The header's readout: the columns × rows of what is shown, and in short a product's words when they have no room under the picture
    /// (VoiceOver says them whole). `CentrePanel` sets it in the caption, secondary, on one line, and the title gives way to it.
    private func size(_ layer: FFTSourceLayer?) -> some View {
        let shown = layer?.canvas
        let width = shown?.width ?? image.width, height = shown?.height ?? image.height, size = "\(width) × \(height)"
        let unplaced = layer.flatMap(withoutGround)
        let words = FFTSourceGround.headerWords(unplaced?.headerWords ?? [], beside: FFTPaneFormat.paneName(of: analysis.sourceView), size,
                                                in: paneSize.width)
        return Text(verbatim: ([size] + words).joined(separator: " · "))
            .accessibilityLabel((["\(width) columns × \(height) rows, in pixels"] + (unplaced?.words ?? [])).joined(separator: ", "))
    }

    /// `layer` when its words have no room under the picture; nil before the pane has a size.
    private func withoutGround(_ layer: FFTSourceLayer) -> FFTSourceLayer? {
        guard layer.words != nil, paneSize != .zero else { return nil }
        return (ground(under: layer, in: paneSize)?.words ?? .inHeader) == .inHeader ? layer : nil
    }

    /// The picture's box in a pane of `size` points.
    private func box(of layer: FFTSourceLayer, in size: CGSize) -> CGSize {
        LayoutPolicy.fitted(in: size, aspect: CGFloat(layer.canvas.width) / CGFloat(layer.canvas.height))
    }

    /// Where `layer`'s words and bar stand under its picture; nil without words or without room.
    private func ground(under layer: FFTSourceLayer, in size: CGSize) -> FFTSourceGround.Place? {
        layer.words.flatMap { FFTSourceGround.place(picture: box(of: layer, in: size), in: size, hasBar: layer.scale != nil, words: $0) }
    }

    // MARK: Body

    /// What the view's product is failing with, in the core's words (nil while it is merely not there yet).
    static func missingFailure(for analysis: FFTAnalysis, view: FFTAnalysis.SourceView) -> String? {
        if view.strainComponent != nil { return analysis.strainFailure }
        return view == .maskedInverse ? analysis.maskFailure : view == .absf || view == .wiener ? analysis.filterFailure : nil
    }

    /// The words under a view whose product is not there yet — what it waits for, or why it failed — read from the owner
    /// once, so the pane and its tests share one call (the Masked Inverse waits by the menu's two causes).
    static func missingWords(for analysis: FFTAnalysis, view: FFTAnalysis.SourceView) -> (title: String, detail: String) {
        let working = view == .maskedInverse ? analysis.hasMaskSpot
            : view == .absf || view == .wiener ? analysis.isFiltering
            : view.strainComponent != nil ? analysis.isComputingStrain : analysis.spectrum == nil
        return FFTPaneFormat.missing(view, isWorking: working, failure: missingFailure(for: analysis, view: view),
                                     hasMeasuredSpot: analysis.hasMeasuredSpot, hasMaskSpot: analysis.hasMaskSpot,
                                     hasTwoMeasuredSpots: analysis.strainReflections != nil)
    }

    /// The view's product is not there yet: what it waits for, or why it failed, in the core's words.
    private func missing(_ view: FFTAnalysis.SourceView) -> some View {
        let failure = Self.missingFailure(for: analysis, view: view)
        let words = Self.missingWords(for: analysis, view: view)
        return ContentUnavailableView {
            Label(words.title, systemImage: failure == nil ? "photo" : "exclamationmark.triangle")
        } description: {
            Text(words.detail)
        }
        .fftPaneAccessibility(label: FFTPaneFormat.title(of: view),
                              value: FFTPaneFormat.spokenSubject(crop: analysis.region, width: image.width, height: image.height),
                              identifier: "fft.sourcePane")
    }

    private func content(_ layer: FFTSourceLayer, view: FFTAnalysis.SourceView, in size: CGSize) -> some View {
        let shown = layer.canvas
        let box = box(of: layer, in: size), ground = ground(under: layer, in: size)
        let sampling = ImageScaleBar.sampling(image)
        let showsBar = FFTSourceLayer.showsScaleBar(on: view, isShown: item.presentation.showsScaleBar,
                                                    isRender: !ImagePresentation.startsWithScaleBar(notes: image.notes))
        let geometry = FFTPaneGeometry.make(box: box, width: shown.width, height: shown.height, zoom: zp.drawZoom,
                                            offset: zp.effectiveOffset)
        return ZStack {
            // The picture is drawn BEHIND this layer by the shader (the `.background`: pane-sized and untransformed, the
            // vertex shader applies the zoom and offset, so the drawable stays pane-sized at any zoom — `ImagePane`'s
            // measured reason); everything over it is mapped through `MarkGeometry`.
            Color.clear
                .frame(width: box.width, height: box.height)
                .background {
                    MetalImageView(
                        pixels: shown.values, width: shown.width, height: shown.height,
                        contentVersion: shown.contentVersion, colormap: layer.colormap,
                        displayLo: layer.window.low, displayHi: layer.window.high, gamma: layer.gamma, pixelScale: shown.scale,
                        nativePixels: shown.metalNative
                    )
                    .displayTransform(geometry.transform)
                    .frame(width: box.width, height: box.height)
                    .allowsHitTesting(false)
                }
                .overlay {
                    if layer.drawsRegion {
                        // The overlay takes the presses of the region, so ZoomPan's double-click never sees them: the
                        // same reset here (`ImagePane`, the Image room's drive).
                        FFTRegionOverlay(analysis: analysis, geometry: geometry)
                            .simultaneousGesture(TapGesture(count: 2).onEnded { resetZoom() })
                    }
                }
                .clipped()
                .contentShape(Rectangle())
                .border(.separator)
                .zoomPan(zoomModel, box: box)
                .zoomPanWheel(zoomModel, box: box)
                .zoomKeepsScale(zoomModel, box: box)
                .contextMenu { contextMenu }

            PaneFooter {
                // Hidden, never re-measured, as `ImagePane`: opacity keeps the footer's identity and place.
                ScaleBar(unitsPerPoint: ImageScaleBar.unitsPerPoint(perPixel: sampling.perPixel, imageWidth: shown.width,
                                                                    boxWidth: box.width, zoom: zp.drawZoom),
                         unitLabel: sampling.label)
                    .opacity(showsBar ? 1 : 0)
                    .accessibilityHidden(!showsBar)
            } trailing: {
                HStack(alignment: .bottom, spacing: 8) {
                    PictureZoomBadge(zoom: zp.drawZoom,
                                     hint: "Double-click, or View \u{203A} Zoom to Fit, to see the whole picture.", identifier: "fft.source.zoomBadge")
                    if ground == nil { colourBar(layer) }
                }
            }
        }
        .frame(width: box.width, height: box.height)
        .fftPaneAccessibility(label: FFTPaneFormat.paneName(of: view),
                              value: FFTPaneFormat.spokenSubject(crop: analysis.region, width: image.width, height: image.height),
                              identifier: "fft.sourcePane")
        .accessibilityHint(ZoomPan.accessibilityHint)
        .zoomPanAccessibilityActions(zoomModel, box: box)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: LayoutPolicy.pictureAlignment)
        .overlay(alignment: .topLeading) {
            if let ground { groundWords(layer, in: ground) }
        }
        .pictureZoomControl(zoomModel)
    }

    /// A strain map's colour bar; nothing for a picture.
    @ViewBuilder
    private func colourBar(_ layer: FFTSourceLayer) -> some View {
        if let scale = layer.scale {
            Colorbar(colormap: layer.colormap, low: scale.low, high: scale.high, unitLabel: scale.unit, marksZero: true)
                .allowsHitTesting(false)
        }
    }

    /// The bar and the words on the ground under the picture.
    private func groundWords(_ layer: FFTSourceLayer, in ground: FFTSourceGround.Place) -> some View {
        let words = Text(verbatim: (layer.words ?? []).joined(separator: "\n"))
            .font(.caption)
            .foregroundStyle(.secondary)
        return Group {
            switch ground.words {
            case .under:
                VStack(alignment: .leading, spacing: FFTSourceGround.gap) {
                    colourBar(layer)
                    words
                }
            case .beside:
                HStack(alignment: .top, spacing: FFTSourceGround.barGap) {
                    colourBar(layer)
                    words
                }
            case .inHeader:
                colourBar(layer)
            }
        }
        .frame(width: ground.frame.width, height: ground.frame.height, alignment: .topLeading)
        .help(layer.scale == nil ? "" : ((layer.words ?? []) + [FFTPaneFormat.strainRangeHelp]).joined(separator: "\n"))
        .offset(x: ground.frame.minX, y: ground.frame.minY)
    }

    @ViewBuilder
    private var contextMenu: some View {
        let centred = FFTRegion.centredSquare(width: image.width, height: image.height)
        Button("Clear Region") { FFTRegionUndo.commit(nil, in: analysis, undoManager: undoManager, actionName: "Clear Region") }
            .disabled(analysis.region == nil)
        Button("Use Centred Square") {
            if let centred { FFTRegionUndo.commit(centred, in: analysis, undoManager: undoManager, actionName: "Use Centred Square") }
        }
        .disabled(centred == nil)
        Divider()
        Button("Reset Zoom") { resetZoom() }
    }
}
