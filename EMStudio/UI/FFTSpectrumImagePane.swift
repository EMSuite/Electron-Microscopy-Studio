//
//  FFTSpectrumImagePane.swift
//  Role: the FFT room's right pane: the centred power spectrum of the region (or the whole image) drawn
//        at its PHYSICAL aspect, the measured spots numbered on it and, while the masked inverse is shown, the mask's
//        circles. Built as `ImagePane` is (the frame's `CentrePanel` header, `GeometryReader` + `LayoutPolicy.fitted`, the shader's
//        `MetalDisplayTransform` with a pane-sized drawable, a `Canvas` over it mapped through `MarkGeometry`, `ZoomPan`,
//        a `PaneFooter` outside the zoomed container). The spectrum, its bins and its values are TEMCore's and the
//        owner's (`FFTAnalysis`); this file maps, draws and takes the click.
//
//  R7, THE SPECTRUM DRAWN: the box's aspect is (w·Δq_x) : (h·Δq_y) (`SpectrumShape.aspect`, with the axes' units: square
//  when they cannot be compared), so a ring is a circle and a
//  frequency is the same number of points along either axis; the scale bar's units per point are Δq_x·w / boxWidth /
//  zoom (`ImageScaleBar.unitsPerPoint`, with the spectrum's own unit converted by `FFTUnits.spectrumUnit`). Grey only: no
//  colormap or gamma for the spectrum (a second curve invites doubt); the window is the owner's, else the product's
//  default (`FFTSpectrumLayout.window`).
//
//  R3, A CLICK: the pane's point goes through `MarkGeometry` with the spectrum's width and height to the bin
//  (`SpectrumBin.at`), and `FFTAnalysis.measureSpot` does the rest. A `SpatialTapGesture` is attached SIMULTANEOUSLY to the
//  `ZoomPan` container: ZoomPan's drag still pans (it starts at 10 pt; a click never pans, a pan never measures). A click
//  within 6 pt of a marker selects that spot instead. ZoomPan's own double-click reset is verbatim and reaches this pane
//  too (design note; "Gestures"): its first click selects or measures, its second selects the spot
//  just made — the marker is under the pointer, or the click names the same bin, which `FFTAnalysis.measureSpot` selects
//  instead of measuring again — so a double-click never makes two spots (FFTRoomPaneTests pins it).
//
//  WHAT IT SAYS (`FFTPaneFormat`, pure, here because the source pane shares it): the header names the crop of the
//  spectrum SHOWN (never the one asked for) and "Updating…" with a spinner while another is asked for; the picture dims
//  after 0.2 s of that, so a result that lands at once never flickers (Reduce Motion: no fade). Nothing stale is drawn as
//  current: a spot whose spectrum is not the one shown is not marked.
//
//  SKILL NOTES (swiftui-macos): views.md ".task(id:) for Reactive Async Work" — the dim timer restarts on each change of
//  the flag and cancels with the view (concurrency.md "Task Cancellation": a cancelled sleep ends the task before it
//  dims); observation.md "Observation Scope Narrowing" — the markers and the refusal note read the spots in their own
//  views, so a spot landing does not re-evaluate the pane over the Metal view; performance.md "Canvas" — the markers
//  are one Canvas, not a view per ring; accessibility.md — the pane is a container with a label and a value (Reduce
//  Motion respected: no fade), the canvases are hidden, Delete and ⌘C act on the selected spot, and the click's twin is
//  the inspector's "Measure at…".
//

import ShellControls
import ShellLayout
import ShellMetal
import SwiftUI
import TEMCore
import TEMSession
import ImagoCore
import ImagoFFT

// MARK: - What the panes say (pure)

nonisolated enum FFTPaneFormat {
    static let updating = "Updating…"
    /// How long a spectrum is asked for before the picture shown dims.
    static let dimDelay = Duration.milliseconds(200)

    /// "Updating…" belongs to a spectrum on screen while another is asked for; with none on screen the pane is computing.
    static func isUpdating(hasSpectrum: Bool, isCurrent: Bool) -> Bool { hasSpectrum && !isCurrent }

    // MARK: What a transform is of

    /// "region 256 × 256 px at (812, 404)" — size as width × height, the corner as (column, row) — or "whole image
    /// 2048 × 1024 px".
    static func subject(crop: PixelCrop?, width: Int, height: Int) -> String {
        guard let crop else { return "whole image \(width) × \(height) px" }
        return "region \(crop.width) × \(crop.height) px at (\(crop.col), \(crop.row))"
    }

    /// The same for VoiceOver: "Region 256 by 256 pixels at column 812, row 404".
    static func spokenSubject(crop: PixelCrop?, width: Int, height: Int) -> String {
        guard let crop else { return "Whole image \(width) by \(height) pixels" }
        return "Region \(crop.width) by \(crop.height) pixels at column \(crop.col), row \(crop.row)"
    }

    // MARK: The source pane's views

    static func title(of view: FFTAnalysis.SourceView) -> String {
        switch view {
        case .original: "Original"
        case .region: "Region"
        case .maskedInverse: "Masked Inverse"
        case .absf: "ABSF"
        case .wiener: "Wiener"
        case .strainXX: "Strain εxx"
        case .strainYY: "Strain εyy"
        case .strainXY: "Strain εxy"
        case .rotation: "Rotation"
        }
    }

    /// The left pane's name in its header and for VoiceOver: what it shows. The file itself is "Image" there; "Original" is the View
    /// menu's word for it, beside the products made from it.
    static func paneName(of view: FFTAnalysis.SourceView) -> String { view == .original ? "Image" : title(of: view) }

    /// Why `view` cannot be chosen yet, by cause; nil when it can. The Masked Inverse says which of its two causes holds:
    /// no spot measured at all, or measured spots but none In Mask.
    static func unavailableReason(_ view: FFTAnalysis.SourceView, hasSpectrum: Bool, hasMeasuredSpot: Bool,
                                  hasMaskSpot: Bool, hasFilterResult: Bool, hasStrainResult: Bool = false) -> String? {
        switch view {
        case .original: nil
        case .region: hasSpectrum ? nil : "no transform yet"
        case .maskedInverse: hasMaskSpot ? nil : (hasMeasuredSpot ? "none in mask" : "no spot")
        case .absf, .wiener: hasFilterResult ? nil : "filter first"
        case .strainXX, .strainYY, .strainXY, .rotation: hasStrainResult ? nil : "map strain first"
        }
    }

    /// The menu entry: the name, and (when it cannot be chosen) why — "ABSF (filter first)". The view the pane shows is the
    /// control's face and keeps to its plain name whatever its state: the face must fit the narrowest header
    /// (`maximumFaceWidth`), and the longest reason, "Masked Inverse (none in mask)", is 187 pt of text; the pane says why
    /// in words under it (`missing`).
    static func menuTitle(_ view: FFTAnalysis.SourceView, reason: String?, isSelected: Bool) -> String {
        guard let reason, !isSelected else { return title(of: view) }
        return "\(title(of: view)) (\(reason))"
    }

    /// One item of the View menu: the view, its words (`menuTitle`) and whether it can be chosen (it has no reason not to be).
    nonisolated struct MenuEntry: Equatable, Sendable {
        let view: FFTAnalysis.SourceView
        let title: String
        let isEnabled: Bool
    }

    /// The View menu, every view in order, for the view the pane shows and what exists: the control draws exactly these.
    static func menuEntries(selected: FFTAnalysis.SourceView, hasSpectrum: Bool, hasMeasuredSpot: Bool, hasMaskSpot: Bool,
                            hasFilterResult: Bool, hasStrainResult: Bool = false) -> [MenuEntry] {
        FFTAnalysis.SourceView.allCases.map { view in
            let reason = unavailableReason(view, hasSpectrum: hasSpectrum, hasMeasuredSpot: hasMeasuredSpot, hasMaskSpot: hasMaskSpot,
                                           hasFilterResult: hasFilterResult, hasStrainResult: hasStrainResult)
            return MenuEntry(view: view, title: menuTitle(view, reason: reason, isSelected: view == selected), isEnabled: reason == nil)
        }
    }

    /// The most the View menu's face may be across in the narrowest header, in points: `LayoutPolicy.imagePaneMinimum` (180)
    /// less the pane's padding on both sides (8 pt each) and the gap and the spacer the header keeps beside the file name
    /// (8 pt each) — the file name, which truncates, has what is left. (A literal: `LayoutPolicy` is main-actor isolated and
    /// this type is not; FFTRoomPaneTests holds the two together.)
    static let maximumFaceWidth: Double = 148

    // MARK: What a product was made from (the header names it and its size)

    static func regionWords(crop: PixelCrop?) -> String {
        crop.map { "The transformed pixels, from column \($0.col), row \($0.row)" } ?? "The transformed pixels of the whole image"
    }

    static func maskedInverseWords(spots: Int, radius: Double, edge: Double, locale: Locale = UnitDisplay.reader) -> String {
        let who = spots == 1 ? "1 spot and its Friedel partner" : "\(spots) spots and their Friedel partners"
        let r = UnitDisplay.number(radius, digits: 4, locale: locale)
        let e = UnitDisplay.number(edge, digits: 4, locale: locale)
        return "\(who) · radius \(r), edge \(e) bins"
    }

    static let filterWords = "HRTEM filter"

    /// A strain map's lines: how much lies beyond the bar's ends (said only when something does), the spots taken as g₁ and g₂ with the
    /// reference window, and for the rotation its sign.
    static func strainWords(_ component: FFTStrainProduct.Component, key: FFTStrainKey, range: FFTStrainRange?,
                            locale: Locale = UnitDisplay.reader) -> [String] {
        let beyond = shareBeyond(range, locale: locale).map { "\($0) of the points lie beyond the bar" }
        let sign = component == .rotation ? " · \(rotationSign)" : ""
        return [beyond, "GPA: g₁ spot \(key.g1.spot), g₂ spot \(key.g2.spot) · reference \(key.reference.title.lowercased())\(sign)"].compactMap(\.self)
    }

    /// What the header says of them where they have no room under the picture, first what no reader can do without: the rotation's sign. The
    /// spots and the reference stand in the inspector's Strain section, and the bar's help says all of them.
    static func strainHeaderWords(_ component: FFTStrainProduct.Component, range: FFTStrainRange?, locale: Locale = UnitDisplay.reader) -> [String] {
        [component == .rotation ? rotationSign : nil, shareBeyond(range, locale: locale).map { "\($0) beyond the bar" }].compactMap(\.self)
    }

    private static let rotationSign = "clockwise is positive"

    /// How much of a strain map lies beyond the bar's ends, "29 %"; nil when nothing does.
    private static func shareBeyond(_ range: FFTStrainRange?, locale: Locale) -> String? {
        guard let range, range.beyond > 0 else { return nil }
        return range.beyond < 0.001 ? "Less than \(UnitDisplay.number(0.1, digits: 1, locale: locale)) %"
            : "\(UnitDisplay.number(range.beyond * 100, digits: 2, locale: locale)) %"
    }

    static let strainRangeHelp = "The colours reach the 1st to 99th percentile of the points where both lattices are seen: a fringe amplitude of at "
        + "least half its 99th percentile. With the image's Contrast on Full Range the map shows every value."

    /// The ends of a strain map's colour bar for the range it is drawn over: strain is unitless and shown in %, the rotation in degrees.
    /// nil where every value is zero.
    static func strainScale(_ component: FFTStrainProduct.Component, range: FFTStrainRange) -> FFTSourceLayer.ColourScale? {
        guard range.extent > 0 else { return nil }
        let isRotation = component == .rotation
        let end = Double(range.extent) * (isRotation ? 180 / Double.pi : 100)
        return FFTSourceLayer.ColourScale(low: -end, high: end, unit: isRotation ? "°" : "%")
    }

    // MARK: What is not there

    /// A product that does not exist: what it waits for, or why it failed in the core's words. The Masked Inverse waits by
    /// the menu's two causes: no spot measured, or measured spots none of which is In Mask.
    static func missing(_ view: FFTAnalysis.SourceView, isWorking: Bool, failure: String?, hasMeasuredSpot: Bool,
                        hasMaskSpot: Bool, hasTwoMeasuredSpots: Bool = false) -> (title: String, detail: String) {
        switch view {
        case .original:
            return ("No image", "")
        case .region:
            return failure.map { ("No transform", $0) } ?? ("Transforming…", "")
        case .maskedInverse:
            if let failure { return ("No masked inverse", failure) }
            if hasMaskSpot { return ("Computing the masked inverse…", "") }
            return ("No masked inverse yet", hasMeasuredSpot ? "Tick a spot's checkbox in the Spots section to put it in the mask."
                        : "Click a spot in the transform, then keep it in the mask.")
        case .absf, .wiener:
            if isWorking { return ("Filtering…", "") }
            if let failure { return ("No filtered image", failure) }
            return ("No filtered image yet", "Press Filter in the HRTEM Filters section.")
        case .strainXX, .strainYY, .strainXY, .rotation:
            if isWorking { return ("Mapping strain…", "") }
            if let failure { return ("No strain map", failure) }
            return ("No strain map yet", hasTwoMeasuredSpots ? "Press Map Strain in the Strain section."
                        : "Measure two reflections at an angle to each other, then press Map Strain.")
        }
    }

    static func missingSpectrum(failure: String?) -> (title: String, detail: String) {
        failure.map { ("No spectrum", $0) } ?? ("Computing the spectrum…", "")
    }

    // MARK: Spots

    /// Why a spot was not measured: the inspector's own sentence (`FFTRoomFormat.refusal`, the design note's words), so the
    /// footer and the Spots section can never disagree.
    static func refusal(_ failure: SpotMeasurementError) -> String { FFTRoomFormat.refusal(failure) }

    /// What ⌘C copies for a spot: its number, the inspector row's own text (`FFTRoomFormat.spotValue`: d and |q| in the unit
    /// the room shows them in, nm and nm⁻¹ for a length unit, or the refusal) and, for a measured one, what was transformed.
    static func copyLine(_ spot: FFTSpot, subject: String, locale: Locale = UnitDisplay.reader) -> String {
        let line = "Spot \(spot.number) · \(FFTRoomFormat.spotValue(spot, locale: locale))"
        return spot.measured == nil ? line : "\(line) · \(subject)"
    }
}

// MARK: - The spectrum's box, bar and window

enum FFTSpectrumLayout {
    /// The spectrum's box in a pane of `size` — the largest with its physical aspect, (w·Δq_x) : (h·Δq_y), so a ring is a
    /// circle (R7) — and the map from its bins to that box's points at `zoom` and `offset`, through the spectrum's own
    /// width and height.
    static func place(_ spectrum: FFTSpectrumProduct, in size: CGSize, zoom: CGFloat,
                      offset: CGSize) -> (box: CGSize, geometry: MarkGeometry) {
        let box = LayoutPolicy.fitted(in: size, aspect: CGFloat(SpectrumShape.aspect(
            width: spectrum.width, height: spectrum.height, spacingX: spectrum.spacingX, unitsX: spectrum.unitsX,
            spacingY: spectrum.spacingY, unitsY: spectrum.unitsY)))
        return (box, FFTPaneGeometry.make(box: box, width: spectrum.width, height: spectrum.height, zoom: zoom, offset: offset))
    }

    /// The reciprocal scale bar: units per point Δq_x·w / boxWidth / zoom, in the unit `FFTUnits.spectrumUnit` converts the
    /// spectrum's own to, and that unit's label.
    static func bar(for spectrum: FFTSpectrumProduct, box: CGSize, zoom: CGFloat) -> (unitsPerPoint: Double, label: String) {
        let unit = FFTUnits.spectrumUnit(spectrum.unitsX)
        return (ImageScaleBar.unitsPerPoint(perPixel: spectrum.spacingX * unit.factor, imageWidth: spectrum.width,
                                            boxWidth: box.width, zoom: zoom), unit.label)
    }

    /// The corner the scale bar stands in: the first without a marked spot under it, the bottom one where every corner has some. Judged on
    /// the whole transform, so the bar keeps its corner while the picture is zoomed and moved.
    static func barCorner(spots: [FFTSpot], spectrum: FFTSpectrumProduct, in size: CGSize) -> PicturePlates.Corner {
        let (box, geometry) = place(spectrum, in: size, zoom: 1, offset: .zero), bar = bar(for: spectrum, box: box, zoom: 1)
        let points = FFTSpotMarkers.markers(spots, spectrum: spectrum.key, selection: nil, in: geometry).map(\.point)
        // The widest ring with its line.
        let reach = CGFloat(SpotNumberPlacement.largestRadius) + PictureLook.selectedMarkWidth
        return PicturePlates.Corner.allCases.first { corner in
            let plate = PicturePlates.scaleBar(unitsPerPoint: bar.unitsPerPoint, unit: bar.label, in: box, at: corner).insetBy(dx: -reach, dy: -reach)
            return !points.contains { plate.contains($0) }
        } ?? .bottomLeading
    }

    /// The length `ScaleBar` aims its bar at, in points (`ScaleBar.targetPoints`; the bar's number is the 1-2-5 value
    /// nearest `unitsPerPoint` × this). FFTRoomPaneTests reads PaneOverlays.swift to hold the two together.
    static let barTargetPoints = 70.0

    /// What VoiceOver says for the bar: the number the bar prints and its unit in words — "per nanometre", "per pixel" —
    /// where the shared `ScaleBar` would say "px⁻¹" raw; any other unit as the bar says it. nil when no bar is drawn.
    static func spokenBar(unitsPerPoint: Double, label: String, locale: Locale = UnitDisplay.reader) -> String? {
        guard unitsPerPoint > 0, unitsPerPoint.isFinite else { return nil }
        let shown = ScaleBarMath.ladder(ScaleBarMath.nice125(unitsPerPoint * barTargetPoints), unit: label)
        let words: String
        switch shown.unit {
        case FFTUnits.reciprocalNanometreLabel: words = "per nanometre"
        case FFTUnits.reciprocalPixelLabel: words = "per pixel"
        default: return ScaleBar.spokenLabel(value: shown.value, unit: shown.unit, locale: locale)
        }
        return "Scale bar, \(ScaleBar.format(shown.value, locale: locale)) \(words)"
    }

    /// The display window as the shader takes it: the owner's edges, else the product's default, as fractions of the
    /// canvas's range; with neither, the full range.
    static func window(low: Float?, high: Float?, spectrum: FFTSpectrumProduct) -> (low: Float, high: Float) {
        DisplayWindow.fractions(low: low ?? spectrum.defaultWindow?.low, high: high ?? spectrum.defaultWindow?.high,
                                rawRange: spectrum.canvas.rawRange)
    }
}

// MARK: - Spots and the mask on the transform (pure)

nonisolated enum FFTSpotMarkers {
    /// A click within this many points of a marker selects that spot instead of measuring.
    static let hitRadius: CGFloat = 6

    struct Marker: Equatable {
        let id: FFTSpot.ID
        let number: Int
        let point: CGPoint
        /// A measured spot is marked at its centroid; a refused, pending or peakless one at the bin that was clicked.
        let isMeasured: Bool
        let isSelected: Bool
    }

    /// One circle of the mask, an ellipse in points when the box is not square-binned.
    struct MaskCircle: Equatable {
        let centre: CGPoint
        let radii: CGSize
        let isPartner: Bool
    }

    enum Click: Equatable {
        case select(FFTSpot.ID)
        case measure(row: Int, col: Int)
    }

    /// The markers of the spots measured on `key`'s spectrum — a spot of another spectrum belongs to a transform no longer
    /// shown and is not marked.
    static func markers(_ spots: [FFTSpot], spectrum key: FFTSpectrumKey, selection: FFTSpot.ID?,
                        in geometry: MarkGeometry) -> [Marker] {
        spots.filter { $0.spectrumKey == key }.map { spot in
            let at: ImagePoint
            switch spot.outcome {
            case .measured(let m): at = ImagePoint(x: m.centroidCol, y: m.centroidRow)
            case .measuring, .refused: at = ImagePoint(x: Double(spot.col), y: Double(spot.row))
            }
            return Marker(id: spot.id, number: spot.number, point: geometry.panePoint(of: at),
                          isMeasured: spot.measured != nil, isSelected: spot.id == selection)
        }
    }

    /// The bin under a pane point, through the spectrum's own width and height.
    static func clickedBin(at point: CGPoint, width: Int, height: Int, in geometry: MarkGeometry) -> (row: Int, col: Int) {
        SpectrumBin.at(geometry.imagePoint(atPanePoint: point).pixelPoint, width: width, height: height)
    }

    /// The nearest marker within `hitRadius`.
    static func nearest(to point: CGPoint, in markers: [Marker]) -> FFTSpot.ID? {
        var best: (id: FFTSpot.ID, distance: CGFloat)?
        for m in markers {
            let d = hypot(m.point.x - point.x, m.point.y - point.y)
            if d <= hitRadius, d < (best?.distance ?? .infinity) { best = (m.id, d) }
        }
        return best?.id
    }

    /// What a click does: select the marker in reach, else measure the bin under the pointer (R3).
    static func click(at point: CGPoint, spots: [FFTSpot], selection: FFTSpot.ID?, spectrum: FFTSpectrumProduct,
                      in geometry: MarkGeometry) -> Click {
        let markers = markers(spots, spectrum: spectrum.key, selection: selection, in: geometry)
        if let id = nearest(to: point, in: markers) { return .select(id) }
        let bin = clickedBin(at: point, width: spectrum.width, height: spectrum.height, in: geometry)
        return .measure(row: bin.row, col: bin.col)
    }

    /// A marker's ring and number as drawn: the ring's radius, the number's plate, and the line from the ring to a plate that stands off.
    struct Drawn {
        let radius: CGFloat
        /// nil for a ring wholly off the pane.
        let plate: CGRect?
        let line: (from: CGPoint, to: CGPoint)?
    }

    /// How the markers' rings and numbers stand in a pane of `size` (`SpotNumberPlacement`): spots close together get smaller rings, and
    /// every number belongs to one ring. `textSizes` are the numbers' own sizes, in the markers' order; the plate adds 3 and 1 point. `taken`
    /// are the plates over this layer, which no number stands under: the scale bar's and the zoom buttons'.
    static func drawn(_ markers: [Marker], textSizes: [CGSize], centre: CGPoint, in size: CGSize, taken: [CGRect]) -> [Drawn] {
        let points = markers.map { SIMD2(Double($0.point.x), Double($0.point.y)) }
        let radii = SpotNumberPlacement.radii(points)
        let plates = SpotNumberPlacement.place(points, radii: radii, sizes: textSizes.map { SIMD2($0.width + 6, $0.height + 2) },
                                               centre: SIMD2(centre.x, centre.y), in: SIMD2(size.width, size.height),
                                               taken: taken.filter { !$0.isEmpty }.map { plate in
                                                   (low: SIMD2(plate.minX, plate.minY), high: SIMD2(plate.maxX, plate.maxY))
                                               })
        return zip(radii, plates).map { radius, placed in
            Drawn(radius: radius,
                  plate: placed.map { CGRect(x: $0.low.x, y: $0.low.y, width: $0.high.x - $0.low.x, height: $0.high.y - $0.low.y) },
                  line: placed?.line.map { (from: CGPoint(x: $0.from.x, y: $0.from.y), to: CGPoint(x: $0.to.x, y: $0.to.y)) })
        }
    }

    /// The mask drawn: for each measured spot IN the mask on this spectrum, a circle at its centroid and one at its
    /// Friedel partner, mirrored through the zero frequency (R4), the radius converted from bins to points on each axis.
    static func maskCircles(_ spots: [FFTSpot], spectrum: FFTSpectrumProduct, radius: Double, edge: Double,
                            in geometry: MarkGeometry) -> [MaskCircle] {
        let radii = CGSize(width: radius * Double(geometry.pointsPerPixel), height: radius * Double(geometry.pointsPerPixelY))
        let cx = Double(spectrum.width / 2), cy = Double(spectrum.height / 2)
        return spots.filter { $0.spectrumKey == spectrum.key && $0.inMask }.compactMap(\.measured).flatMap { m -> [MaskCircle] in
            let s = m.maskSpot(radius: radius, edge: edge)
            return [MaskCircle(centre: geometry.panePoint(of: ImagePoint(x: cx + s.kx, y: cy + s.ky)), radii: radii, isPartner: false),
                    MaskCircle(centre: geometry.panePoint(of: ImagePoint(x: cx - s.kx, y: cy - s.ky)), radii: radii, isPartner: true)]
        }
    }
}

// MARK: - Markers and the mask, drawn

/// One `Canvas` over the spectrum: the numbered rings of the spots and, while the masked inverse is shown, the mask's
/// circles. No hit testing — the pane's tap resolves the click through `FFTSpotMarkers`.
struct FFTSpectrumMarks: View {
    let analysis: FFTAnalysis
    let spectrum: FFTSpectrumProduct
    let geometry: MarkGeometry
    /// The plates drawn over this layer: the scale bar's and the zoom buttons'.
    let taken: [CGRect]

    var body: some View {
        // Read here, so the overlay is told when a spot, the selection, the view or the mask changes.
        let markers = FFTSpotMarkers.markers(analysis.spots, spectrum: spectrum.key, selection: analysis.selection, in: geometry)
        let circles = analysis.sourceView == .maskedInverse
            ? FFTSpotMarkers.maskCircles(analysis.spots, spectrum: spectrum, radius: analysis.maskRadius,
                                         edge: analysis.maskEdge, in: geometry)
            : []
        // The numbers go outward from the zero frequency, wherever it stands in a zoomed or panned pane.
        let centre = geometry.panePoint(of: ImagePoint(x: Double(spectrum.width / 2), y: Double(spectrum.height / 2)))
        Canvas { context, size in
            for circle in circles { draw(circle, in: &context) }
            let numbers = markers.map { context.resolve(Text(verbatim: "\($0.number)").font(PictureLook.labelFont).foregroundStyle(.white)) }
            let drawn = FFTSpotMarkers.drawn(markers, textSizes: numbers.map { $0.measure(in: CGSize(width: 60, height: 30)) }, centre: centre, in: size,
                                             taken: taken)
            for (marker, mark) in zip(markers, drawn) { draw(marker, mark, in: &context) }
            // The numbers over every ring and line.
            for (number, mark) in zip(numbers, drawn) {
                guard let plate = mark.plate else { continue }
                context.fillLabelPlate(plate)
                context.draw(number, at: CGPoint(x: plate.midX, y: plate.midY))
            }
        }
        .allowsHitTesting(false)
    }

    private func draw(_ circle: FFTSpotMarkers.MaskCircle, in context: inout GraphicsContext) {
        let path = Path(ellipseIn: CGRect(x: circle.centre.x - circle.radii.width, y: circle.centre.y - circle.radii.height,
                                          width: 2 * circle.radii.width, height: 2 * circle.radii.height))
        // The partner dashed, the spot itself solid: the dash carries the difference, the colour never alone.
        context.strokeOnPicture(path, with: MarkInk.region.color, dash: circle.isPartner ? [4, 3] : [])
    }

    private func draw(_ marker: FFTSpotMarkers.Marker, _ mark: FFTSpotMarkers.Drawn, in context: inout GraphicsContext) {
        // The Image room's inks and widths: a reading is yellow, the selected one light blue and heavier.
        let ink = marker.isSelected ? MarkInk.region : .measure
        let r = mark.radius
        let ring = Path(ellipseIn: CGRect(x: marker.point.x - r, y: marker.point.y - r, width: 2 * r, height: 2 * r))
        // A refused or pending spot is a dashed ring at the bin clicked; a measured one is solid at its centroid.
        context.strokeOnPicture(ring, with: ink.color, width: marker.isSelected ? PictureLook.selectedMarkWidth : PictureLook.markWidth,
                                dash: marker.isMeasured ? [] : [3, 2])
        if let line = mark.line {
            context.strokeOnPicture(Path { $0.move(to: line.from); $0.addLine(to: line.to) }, with: ink.color, width: 1)
        }
    }
}

/// The transform's scale bar. `ScaleBar` is a shared copy that speaks its own unit; the label is set from here so the
/// reciprocal units are said in words (`FFTSpectrumLayout.spokenBar`).
struct FFTSpectrumBar: View {
    let unitsPerPoint: Double
    let label: String

    var body: some View {
        if let spoken = FFTSpectrumLayout.spokenBar(unitsPerPoint: unitsPerPoint, label: label) {
            ScaleBar(unitsPerPoint: unitsPerPoint, unitLabel: label)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken)
        } else {
            ScaleBar(unitsPerPoint: unitsPerPoint, unitLabel: label)
        }
    }
}

/// The footer's trailing slot: why the last click was not measured (refused, or no peak), when it was.
private struct FFTRefusalNote: View {
    let analysis: FFTAnalysis

    var body: some View {
        if let outcome = analysis.spots.last?.outcome, let why = FFTRoomFormat.notMeasured(outcome) {
            Text(why)
                .lineLimit(2)
                .picturePlate()
                .allowsHitTesting(false)
        }
    }
}

/// The status line's readout over the spectrum (#862): the frequency under the pointer in a spot row's words, "d 0.4 nm · |q| 2.5 nm⁻¹",
/// and its azimuth, counter-clockwise from +x as the picture shows it (screen y points down, so qy is negated). The bin is the nearest one
/// to the pointer, (row − h/2, col − w/2) from the centre times each axis's spacing (`SpectrumBin`'s centre, the kit's `SpotMeasurement`
/// q without its centroid). Pure, so a test pins it. nil off the spectrum, and when the two axes are in different units (no |q|).
nonisolated enum FFTSpectrumReadout {
    static let dc = "|q| 0, the DC"

    static func text(row: Int, col: Int, width: Int, height: Int, spacingX: Double, spacingY: Double, unitsX: String, unitsY: String,
                     locale: Locale = UnitDisplay.reader) -> String? {
        guard row >= 0, row < height, col >= 0, col < width, unitsX == unitsY,
              spacingX.isFinite, spacingY.isFinite, spacingX > 0, spacingY > 0 else { return nil }
        let qx = Double(col - width / 2) * spacingX, qy = Double(row - height / 2) * spacingY
        let q = (qx * qx + qy * qy).squareRoot()
        guard q > 0 else { return dc }
        var azimuth = atan2(-qy, qx) * 180 / .pi
        if azimuth < 0 { azimuth += 360 }
        let unit = FFTRoomFormat.realUnit(ofSpectrumUnit: unitsX)
        return FFTRoomFormat.spotValue(d: 1 / q, q: q, unit: unit, locale: locale) + " · \(Num.fixed(azimuth, 1, locale: locale))°"
    }

    /// The readout at a pane point of the drawn spectrum.
    static func text(_ spectrum: FFTSpectrumProduct, at point: CGPoint, in geometry: MarkGeometry, locale: Locale = UnitDisplay.reader) -> String? {
        let p = geometry.imagePoint(atPanePoint: point)
        guard p.x.isFinite, p.y.isFinite, abs(p.x) < 1e9, abs(p.y) < 1e9 else { return nil }
        return text(row: Int(p.y.rounded()), col: Int(p.x.rounded()), width: spectrum.width, height: spectrum.height,
                    spacingX: spectrum.spacingX, spacingY: spectrum.spacingY, unitsX: spectrum.unitsX, unitsY: spectrum.unitsY, locale: locale)
    }
}

// MARK: - The pane

struct FFTSpectrumImagePane: View {
    let analysis: FFTAnalysis
    /// The room's keys and View > Zoom are for the pane pressed last; any press in this pane says it is this one (`FFTPanePress`).
    @Binding var keyPane: FFTKeyPane?
    @State private var zoomModel = PaneZoomModel()
    private var zp: ZoomPan { zoomModel.state }
    /// The picture shown dims once the spectrum asked for has taken longer than `FFTPaneFormat.dimDelay`.
    @State private var isDimmed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppState.self) private var appState
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        let spectrum = analysis.spectrum
        let failure = analysis.spectrumFailure
        let isUpdating = FFTPaneFormat.isUpdating(hasSpectrum: spectrum != nil, isCurrent: analysis.isSpectrumCurrent)
        // The frame's panel (`CentrePanel`): its header is "FFT" and, at the right, what it is of, with "Updating…" and its spinner before
        // the words. After them the place it keeps while nothing updates held the words off the edge.
        CentrePanel(title: "FFT") {
            GeometryReader { geometry in
                Group {
                    if let spectrum, failure == nil {
                        content(spectrum, isUpdating: isUpdating, in: geometry.size)
                    } else {
                        unavailable(failure)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } readout: {
            HStack(spacing: 8) {
                headerIndicator(isUpdating)
                subjectText(spectrum.map { FFTPaneFormat.subject(crop: $0.key.crop, width: $0.width, height: $0.height) })
                    .layoutPriority(1)
            }
        }
        .modifier(FFTPanePress(pane: .spectrum, keyPane: $keyPane))
        // View > Zoom acts on the pane pressed last, this one until a pane is pressed, and only on a spectrum that is drawn.
        .zoomCommandTarget(zoomModel, isTarget: FFTZoomTarget.isTarget(pane: .spectrum, lastClicked: keyPane,
                                                                       hasPicture: spectrum != nil && failure == nil))
        // Restarts on every change of the flag and cancels with the view; a result that lands within the delay never dims.
        .task(id: isUpdating) { await dim(isUpdating) }
        // The readout names a bin of the spectrum shown: a new spectrum under a resting pointer, or the pane going, clears it.
        .onChange(of: spectrum?.key) { appState.imageRoomTools.spectrumReadout = nil }
        .onDisappear { appState.imageRoomTools.spectrumReadout = nil }
    }

    private func dim(_ updating: Bool) async {
        if updating {
            try? await Task.sleep(for: FFTPaneFormat.dimDelay)
            guard !Task.isCancelled else { return }
        }
        if reduceMotion { isDimmed = updating } else { withAnimation(.easeInOut(duration: 0.15)) { isDimmed = updating } }
    }

    private func resetZoom() {
        if reduceMotion { zoomModel.fit() } else { withAnimation(.snappy) { zoomModel.fit() } }
    }

    // MARK: Header

    /// "Updating…" and its spinner, or the spinner alone where the header has no room for the word beside what the spectrum is of
    /// (`subjectText`). The indicator keeps its place when it is not shown (opacity, not `if`), so the header never reflows as a result lands.
    private func headerIndicator(_ isUpdating: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            indicator(isUpdating, withWords: true)
            indicator(isUpdating, withWords: false)
        }
    }

    /// What the spectrum is of ("whole image W × H px"); `CentrePanel` sets it in the caption, secondary, on one line.
    @ViewBuilder
    private func subjectText(_ subject: String?) -> some View {
        if let subject {
            Text(subject)
                .truncationMode(.tail)
        }
    }

    private func indicator(_ isUpdating: Bool, withWords: Bool) -> some View {
        HStack(spacing: 4) {
            if withWords {
                Text(FFTPaneFormat.updating).font(.caption).foregroundStyle(.secondary)
            }
            ProgressView().controlSize(.small).accessibilityLabel("Updating")
        }
        .fixedSize()
        .opacity(isUpdating ? 1 : 0)
        .accessibilityHidden(!isUpdating)
    }

    // MARK: Body

    private func unavailable(_ failure: String?) -> some View {
        let words = FFTPaneFormat.missingSpectrum(failure: failure)
        return ContentUnavailableView {
            Label(words.title, systemImage: failure == nil ? "waveform" : "exclamationmark.triangle")
        } description: {
            Text(words.detail)
        } actions: {
            if failure == nil { ProgressView().controlSize(.small).accessibilityLabel("Computing the spectrum") }
        }
        .fftPaneAccessibility(label: "Fourier transform", value: words.title, identifier: "fft.spectrumPane")
    }

    private func content(_ spectrum: FFTSpectrumProduct, isUpdating: Bool, in size: CGSize) -> some View {
        let (box, geometry) = FFTSpectrumLayout.place(spectrum, in: size, zoom: zp.drawZoom, offset: zp.effectiveOffset)
        let window = FFTSpectrumLayout.window(low: analysis.spectrumWindowLow, high: analysis.spectrumWindowHigh,
                                              spectrum: spectrum)
        let bar = FFTSpectrumLayout.bar(for: spectrum, box: box, zoom: zp.drawZoom)
        let barCorner = FFTSpectrumLayout.barCorner(spots: analysis.spots, spectrum: spectrum, in: size)
        let canvas = spectrum.canvas
        return ZStack {
            // The picture is drawn BEHIND this layer by the shader (pane-sized and untransformed, as `ImagePane`); the
            // markers are drawn over it through `MarkGeometry`.
            Color.clear
                .frame(width: box.width, height: box.height)
                .background {
                    MetalImageView(
                        pixels: canvas.values, width: canvas.width, height: canvas.height,
                        contentVersion: canvas.contentVersion, colormap: .gray,
                        displayLo: window.low, displayHi: window.high, gamma: 1, pixelScale: canvas.scale,
                        nativePixels: canvas.metalNative
                    )
                    .displayTransform(geometry.transform)
                    .frame(width: box.width, height: box.height)
                    .opacity(isDimmed ? 0.45 : 1)
                    .allowsHitTesting(false)
                }
                .overlay {
                    FFTSpectrumMarks(analysis: analysis, spectrum: spectrum, geometry: geometry,
                                     taken: [PicturePlates.scaleBar(unitsPerPoint: bar.unitsPerPoint, unit: bar.label, in: box, at: barCorner),
                                             PicturePlates.zoomButtons(over: box, in: size)])
                }
                .clipped()
                .contentShape(Rectangle())
                .pictureEdge()
                .zoomPan(zoomModel, box: box, onHover: { phase in hovered(phase, spectrum: spectrum, geometry: geometry) })
                .zoomPanWheel(zoomModel, box: box)
                .zoomKeepsScale(zoomModel, box: box)
                // Simultaneous, so ZoomPan's drag (its 10 pt threshold) still pans.
                .simultaneousGesture(SpatialTapGesture().onEnded { click(at: $0.location, spectrum: spectrum, geometry: geometry) })
                .contextMenu { Button("Reset Zoom") { resetZoom() } }

            PaneFooter {
                if barCorner == .bottomLeading { FFTSpectrumBar(unitsPerPoint: bar.unitsPerPoint, label: bar.label) }
            } trailing: {
                HStack(alignment: .bottom, spacing: 8) {
                    PictureZoomBadge(zoom: zp.drawZoom,
                                     hint: "Double-click, or View \u{203A} Zoom to Fit, to see the whole transform.", identifier: "fft.spectrum.zoomBadge")
                    FFTRefusalNote(analysis: analysis)
                }
            }
            if barCorner != .bottomLeading {
                FFTSpectrumBar(unitsPerPoint: bar.unitsPerPoint, label: bar.label)
                    .padding(PicturePlates.footerMargin)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: barCorner.alignment)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: box.width, height: box.height)
        .fftPaneAccessibility(
            label: "Fourier transform",
            value: FFTPaneFormat.spokenSubject(crop: spectrum.key.crop, width: spectrum.width, height: spectrum.height)
                + (isUpdating ? ", updating" : ""),
            identifier: "fft.spectrumPane")
        .accessibilityHint(ZoomPan.accessibilityHint)
        .zoomPanAccessibilityActions(zoomModel, box: box)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: LayoutPolicy.pictureAlignment)
        .pictureZoomControl(zoomModel)
    }

    // MARK: Hover, click and keys

    /// The status line's cursor readout (control placement §7): the frequency under the pointer (`FFTSpectrumReadout`), nil when it leaves.
    private func hovered(_ phase: HoverPhase, spectrum: FFTSpectrumProduct, geometry: MarkGeometry) {
        switch phase {
        case .active(let p): appState.imageRoomTools.spectrumReadout = FFTSpectrumReadout.text(spectrum, at: p, in: geometry)
        case .ended: appState.imageRoomTools.spectrumReadout = nil
        }
    }

    private func click(at point: CGPoint, spectrum: FFTSpectrumProduct, geometry: MarkGeometry) {
        switch FFTSpotMarkers.click(at: point, spots: analysis.spots, selection: analysis.selection, spectrum: spectrum,
                                    in: geometry) {
        case .select(let id): analysis.selection = id
        case .measure(let row, let col): analysis.measureSpot(row: row, col: col, undoManager: undoManager)
        }
    }
}
