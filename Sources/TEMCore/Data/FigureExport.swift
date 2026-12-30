//
//  FigureExport.swift
//  Role: File > Export Figure… as a vector figure (#822, plan row X6): the Image room's image as EMSuiteUI's `FigureScene`, drawn
//        as a PDF with live text or an SVG by ShellExport's `FigureRenderer`. The picture is the display's own mapping (window,
//        gamma, colormap: `DisplayMapping`, the PNG's pixels) at its own pixels; the scale bar, the marks and their labels are
//        vectors over it at the style's type size (Helvetica 7 pt, nothing smaller), so a journal can scale the figure
//        without blurring a line or a letter. The figure is 90, 140 or 190 mm wide (one column, one and a half, two) and as tall
//        as the image's aspect makes it.
//
//        PNG stays `ImageExport`'s own drawing: the format picker chooses the writer, never a second PNG renderer.
//
//        THE LOOK is the screen's (EMSuiteUI's `PictureLook`) at half its size, for a figure is about half as wide as a pane: white words on
//        a black 70 % plate, a dark edge under every mark, so both read over a white picture as over a black one. The scale bar is
//        ImagoKit's plan (`ScaleBarMath`, the PNG's length and label) at the bottom left; the marks are the Image room's yellow lines with a
//        tick across each end, a profile's band, a spot's ring, each with its value beside it (`MarkDrawing`: the screen's place).
//

import CoreGraphics
import Foundation
import ImagoCore
import ShellExport
import TEMSEM

package nonisolated enum FigureExport {
    /// What Export Figure… writes: a vector PDF or SVG, or the PNG Export Image… always wrote.
    package enum Format: String, Sendable, Equatable, CaseIterable {
        case pdf, svg, png

        /// "PDF", "SVG", "PNG": the panel's picker.
        package var title: String { rawValue.uppercased() }
        /// Whether the figure is drawn from a scene (PDF, SVG) rather than as the image's own pixels (PNG).
        package var isVector: Bool { self != .png }
    }

    /// The marks' yellow, as the Image room and the PNG draw them (`MarkDrawing.yellow`).
    package static let markColor = FigureColor(red: MarkDrawing.yellow.red, green: MarkDrawing.yellow.green, blue: MarkDrawing.yellow.blue)
    /// The plate under the scale bar and under a word, as the screen's and the PNG's: white on it keeps 8.5 to 1 over a white picture.
    package static let plateColor = FigureColor(gray: 0, alpha: 0.7)
    /// The bar's thickness, the plate's padding and its distance from the picture's edges, in points.
    static let barThickness = 1.5, platePadding = 3.0, plateMargin = 4.0
    /// The marks' line width, a spot's ring and the tick across a line's end, in points.
    static let markLineWidth = 0.75, spotRing = 6.0, endTick = 4.0, centreCross = 8.0
    /// The dark edge under a mark, and how far it shows on each side of it, in points.
    package static let edgeColor = FigureColor(gray: 0, alpha: 0.6)
    static let markEdge = 0.5
    /// How far a value stands off its line, in points: the screen's gap at the figure's tick.
    static let labelGap = Double(MarkDrawing.labelGap) * endTick / Double(MarkDrawing.tick)

    /// The display's picture, each value through the display's mapping as the PNG maps it: RGB at the image's own pixels.
    package static func raster(_ display: ImageExport.Display) -> FigureRaster? {
        guard display.width >= 1, display.height >= 1, display.normalized.count == display.width * display.height,
              let mapping = DisplayMapping(low: display.low, high: display.high, gamma: display.gamma, lut: display.lut) else { return nil }
        var pixels = [UInt8]()
        pixels.reserveCapacity(display.normalized.count * 3)
        for value in display.normalized {
            let (r, g, b) = mapping.rgb(value)
            pixels.append(r); pixels.append(g); pixels.append(b)
        }
        return FigureRaster(width: display.width, height: display.height, format: .rgb8, pixels: pixels)
    }

    /// The figure of the image: its picture across the style's width, then the marks (when `options.marks`) and the scale bar
    /// (when `options.scaleBar`) as vectors. `barLeftOut` is true when the bar was asked for and the picture is too small for it
    /// (`barPlan`). Throws `ExportFile.Failure.tooLarge` above `ImageExport.maximumSide`, as the PNG does.
    package static func scene(source: ExportSource, display: ImageExport.Display, marks: [ImageExport.Mark], columns: ColumnFigure? = nil,
                              options: ImageExport.Options, width: FigureStyle.Width) throws -> (scene: FigureScene, barLeftOut: Bool) {
        guard display.width <= ImageExport.maximumSide, display.height <= ImageExport.maximumSide else {
            throw ExportFile.Failure.tooLarge(width: display.width, height: display.height)
        }
        guard let raster = raster(display) else { throw ExportFile.Failure.encodeFailed }
        let style = FigureStyle(width: width)
        // Points per image pixel: the picture fills the width.
        let k = style.widthPoints / Double(display.width)
        let height = Double(display.height) * k
        var layers: [FigureLayer] = [.raster(raster, frame: FigureRect(x: 0, y: 0, width: style.widthPoints, height: height))]
        if options.marks, let columns { layers += columnLayers(columns, pointsPerPixel: k, width: style.widthPoints, height: height) }
        let plan = options.scaleBar ? barPlan(source: source, display: display, pointsPerPixel: k, height: height, typeSize: style.typeSize) : nil
        if options.marks {
            layers += markLayers(marks, pointsPerPixel: k, picture: CGSize(width: style.widthPoints, height: height), typeSize: style.typeSize,
                                 bar: plan.map { barPlate($0, pointsPerPixel: k, height: height, typeSize: style.typeSize) })
        }
        if let plan { layers += barLayers(plan, pointsPerPixel: k, height: height, typeSize: style.typeSize) }
        if options.marks, let columns {
            layers += columnKeyLayers(columns, width: style.widthPoints, height: height, typeSize: style.typeSize)
        }
        return (FigureScene(style: style, heightMM: height / FigureScene.pointsPerMillimetre, layers: layers), options.scaleBar && plan == nil)
    }

    // MARK: - Marks and words

    /// Lines with their dark edge under them. All the edges come first, so no edge lies on a neighbour's ink.
    private static func edged(_ paths: [FigurePath]) -> [FigureLayer] {
        let edges = paths.map { FigurePath(points: $0.points, closed: $0.closed, stroke: edgeColor, lineWidth: $0.lineWidth + 2 * markEdge) }
        return (edges + paths).map { .path($0) }
    }

    /// Markers with their dark edge under them: a filled one on a wider dot, a stroked one on a wider line.
    private static func edged(_ markers: [FigureMarkers]) -> [FigureLayer] {
        let edges = markers.map { m in
            m.fill == nil
                ? FigureMarkers(shape: m.shape, centers: m.centers, size: m.size, stroke: edgeColor, lineWidth: m.lineWidth + 2 * markEdge)
                : FigureMarkers(shape: m.shape, centers: m.centers, size: m.size + 2 * markEdge, stroke: nil, fill: edgeColor)
        }
        return (edges + markers).map { .markers($0) }
    }

    /// How wide Helvetica sets each character of a figure's words, in thousandths of the type size (its font metrics); the superscripts it
    /// lacks a little wider than those it has.
    private static let advances: [Unicode.Scalar: Double] = {
        var table: [Unicode.Scalar: Double] = [:]
        for (width, characters) in [(222.0, "ijl"), (278, " .,:;·/[]Ift"), (333, "-()r¹²³"), (334, "{}"), (400, "°"), (430, "⁰⁴⁵⁶⁷⁸⁹₀₁₂₃₄₅₆₇₈₉"), (500, "Jcksvxyz⁻"),
                                    (556, "0123456789Labdeghnopquµμ"), (584, "+±−×"), (611, "FTZ"), (667, "ABEKPSVXYÅ"), (722, "CDHNRUw"),
                                    (778, "GOQ"), (833, "Mm"), (889, "%"), (944, "W")] {
            for scalar in characters.unicodeScalars { table[scalar] = width }
        }
        return table
    }()

    /// How wide a word stands. An index's bar rides on its digit and takes no room; the renderer sets the word live, bold a little wider.
    package static func wordWidth(_ word: String, typeSize: Double, bold: Bool = false) -> Double {
        let thousandths = word.precomposedStringWithCanonicalMapping.reduce(0) { sum, character in
            sum + (character.unicodeScalars.first.flatMap { advances[$0] } ?? 600)
        }
        return thousandths / 1000 * typeSize * (bold ? 1.06 : 1)
    }

    private static func box(_ rect: FigureRect) -> HKLLabelPlacement.Box { (SIMD2(rect.x, rect.y), SIMD2(rect.x + rect.width, rect.y + rect.height)) }

    /// The plate of a word: the word with a point at each side, and one em high; higher under an "Å", whose ring rides above the capitals and
    /// was cut by the plate of the word over it.
    package static func plateSize(_ word: String, typeSize: Double) -> CGSize {
        let hasRing = word.precomposedStringWithCanonicalMapping.contains("\u{C5}")
        return CGSize(width: wordWidth(word, typeSize: typeSize) + 2, height: typeSize * (hasRing ? 1.2 : 1))
    }

    /// `word` centred on its plate.
    package static func wordLayers(_ word: String, on plate: CGRect, typeSize: Double, color: FigureColor) -> [FigureLayer] {
        [.path(.rectangle(FigureRect(x: plate.minX, y: plate.minY, width: plate.width, height: plate.height), fill: plateColor)),
         // Helvetica stands 0.72 em tall on its baseline, 0.93 with the ring of an "Å", and hangs 0.21 below it.
         .text(FigureText(word, at: FigurePoint(x: plate.midX - wordWidth(word, typeSize: typeSize) / 2, y: plate.maxY - 0.24 * typeSize), color: color))]
    }

    /// Where the value of a mark at `points` stands: beside a line or outside an angle as on the screen (`MarkDrawing`), above and to the
    /// right of a spot's ring or of a ring's first point; always inside `picture`.
    static func valuePlate(_ mark: ImageExport.Mark, at points: [FigurePoint], picture: CGSize, typeSize: Double) -> CGRect {
        let size = plateSize(mark.label, typeSize: typeSize), margin = 2.0
        let ends = points.map { CGPoint(x: $0.x, y: $0.y) }
        if [.distance, .profile, .angle].contains(mark.kind), let anchor = MarkDrawing.labelAnchor(ends) {
            return MarkDrawing.labelBox(of: size, at: anchor.at, away: anchor.away, gap: labelGap, margin: margin, in: picture)
        }
        let reach = (mark.kind.isSpot ? spotRing / 2 : 0) + 2
        return CGRect(x: min(max(ends[0].x + reach, margin), max(picture.width - size.width - margin, margin)),
                      y: min(max(ends[0].y - reach - size.height, margin), max(picture.height - size.height - margin, margin)),
                      width: size.width, height: size.height)
    }

    /// The marks in figure points: an image point (x, y) at ((x + 0.5)·k, (y + 0.5)·k), the centre of its pixel. The values come last, over
    /// every line. `bar` is the plate of the scale bar that is drawn after them: no spot's number stands under it.
    static func markLayers(_ marks: [ImageExport.Mark], pointsPerPixel k: Double, picture: CGSize, typeSize: Double, bar: FigureRect?) -> [FigureLayer] {
        func point(_ p: ImagePoint) -> FigurePoint { FigurePoint(x: (p.x + 0.5) * k, y: (p.y + 0.5) * k) }
        var layers: [FigureLayer] = [], words: [FigureLayer] = []
        // An FFT's rings and numbers as its room places them (`SpotNumberPlacement`), at the figure's ring size.
        let spots = marks.filter { $0.kind == .spot && ImageExport.isDrawn($0) }.map { mark -> (at: SIMD2<Double>, size: SIMD2<Double>) in
            let at = point(mark.points[0]), size = plateSize(mark.label, typeSize: typeSize)
            return (SIMD2(at.x, at.y), SIMD2(size.width, size.height))
        }
        let zoom = SpotNumberPlacement.largestRadius / (spotRing / 2), bounds = SIMD2(Double(picture.width), Double(picture.height))
        let radii = SpotNumberPlacement.radii(spots.map { $0.at * zoom }).map { $0 / zoom }
        let numbers = SpotNumberPlacement.place(spots.map(\.at), radii: radii, sizes: spots.map(\.size), centre: bounds / 2, in: bounds,
                                                taken: bar.map { [box($0)] } ?? [])
        var next = 0
        for mark in marks where ImageExport.isDrawn(mark) {
            let points = mark.points.map(point)
            var plate: CGRect?
            switch mark.kind {
            case .spot:
                let radius = radii[next], number = numbers[next]
                next += 1
                layers += edged([FigureMarkers(shape: .circle, centers: points, size: 2 * radius, stroke: markColor, lineWidth: markLineWidth)])
                if let line = number?.line {
                    layers += edged([FigurePath(points: [FigurePoint(x: line.from.x, y: line.from.y), FigurePoint(x: line.to.x, y: line.to.y)],
                                                stroke: markColor, lineWidth: 0.5)])
                }
                plate = number.map { CGRect(x: $0.low.x, y: $0.low.y, width: $0.high.x - $0.low.x, height: $0.high.y - $0.low.y) }
            case .foundSpot, .unexplainedSpot:
                layers += edged([FigureMarkers(shape: .circle, centers: points, size: spotRing,
                                               stroke: mark.kind == .foundSpot ? spotColor : unexplainedColor, lineWidth: markLineWidth)])
            case .simulatedSpot:
                // A dot, as the room and the PNG draw a predicted spot.
                layers += edged([FigureMarkers(shape: .circle, centers: points, size: dotSize(relative: 1), stroke: nil, fill: simulatedColor)])
            case .profile where mark.width > 1:
                let dx = points[1].x - points[0].x, dy = points[1].y - points[0].y, length = (dx * dx + dy * dy).squareRoot()
                if length > 0 {
                    let half = Double(mark.width) * k / 2, nx = -dy / length * half, ny = dx / length * half
                    let band = [FigurePoint(x: points[0].x + nx, y: points[0].y + ny), FigurePoint(x: points[1].x + nx, y: points[1].y + ny),
                                FigurePoint(x: points[1].x - nx, y: points[1].y - ny), FigurePoint(x: points[0].x - nx, y: points[0].y - ny)]
                    layers.append(.path(FigurePath(points: band, closed: true, stroke: nil,
                                                   fill: FigureColor(red: MarkDrawing.yellow.red, green: MarkDrawing.yellow.green,
                                                                     blue: MarkDrawing.yellow.blue, alpha: 0.18))))
                }
                layers += lineLayers(points)
            case .distance, .profile:
                layers += lineLayers(points)
            case .angle:
                layers += edged([FigurePath(points: points, stroke: markColor, lineWidth: markLineWidth)])
            case .ring:
                layers += edged([FigurePath(points: points, closed: true, stroke: markColor, lineWidth: markLineWidth)])
            case .annulus:
                layers += edged([FigurePath(points: points, closed: true, stroke: FigureColor(red: 1, green: 1, blue: 1, alpha: 0.8), lineWidth: markLineWidth)])
            }
            guard !mark.label.isEmpty else { continue }
            words += wordLayers(mark.label, on: plate ?? valuePlate(mark, at: points, picture: picture, typeSize: typeSize), typeSize: typeSize,
                                color: markColor)
        }
        return layers + words
    }

    /// A distance's or a profile's line, then the tick across each of its ends.
    private static func lineLayers(_ points: [FigurePoint]) -> [FigureLayer] {
        let ends = points.map { CGPoint(x: $0.x, y: $0.y) }
        let ticks = ends.count == 2 ? MarkDrawing.ticks(from: ends[0], to: ends[1], length: endTick) : []
        let lines = [points] + ticks.map { [FigurePoint(x: $0.0.x, y: $0.0.y), FigurePoint(x: $0.1.x, y: $0.1.y)] }
        return edged(lines.map { FigurePath(points: $0, stroke: markColor, lineWidth: markLineWidth) })
    }

    /// The bar's length and label (ImagoKit's `ScaleBarMath`, as the PNG's), or nil when its plate is wider than half the picture or higher than
    /// all of it. Measured in the figure's points: a 64-pixel image has no room for a bar in the PNG's pixels, and plenty across 90 mm (#1217).
    static func barPlan(source: ExportSource, display: ImageExport.Display, pointsPerPixel k: Double, height: Double, typeSize: Double) -> ScaleBarPlan? {
        guard let plan = ScaleBarMath.plan(x: source.x, y: source.y, width: display.width, height: display.height, unitLabel: UnitDisplay.label)
        else { return nil }
        let plate = barPlate(plan, pointsPerPixel: k, height: height, typeSize: typeSize)
        return plate.width <= Double(display.width) * k / 2 && plate.y >= 0 ? plan : nil
    }

    /// The scale bar's plate at the bottom left of a picture `height` points high.
    static func barPlate(_ plan: ScaleBarPlan, pointsPerPixel k: Double, height: Double, typeSize: Double) -> FigureRect {
        // The label's width is an estimate; the label itself is live text.
        let plateWidth = max(plan.lengthPixels * k, wordWidth(plan.label, typeSize: typeSize, bold: true)) + 2 * platePadding
        let plateHeight = typeSize + 2 + barThickness + 2 * platePadding
        return FigureRect(x: plateMargin, y: height - plateMargin - plateHeight, width: plateWidth, height: plateHeight)
    }

    /// The bar `plan.lengthPixels` long at the bottom left, its label above it, bold as on the screen, on the plate.
    static func barLayers(_ plan: ScaleBarPlan, pointsPerPixel k: Double, height: Double, typeSize: Double) -> [FigureLayer] {
        let length = plan.lengthPixels * k
        let plate = barPlate(plan, pointsPerPixel: k, height: height, typeSize: typeSize)
        let barTop = plate.y + plate.height - platePadding - barThickness
        return [
            .path(.rectangle(plate, fill: plateColor)),
            .path(.rectangle(FigureRect(x: plate.x + platePadding, y: barTop, width: length, height: barThickness), fill: .white)),
            .text(FigureText(plan.label, at: FigurePoint(x: plate.x + platePadding, y: barTop - 2), bold: true, color: .white)),
        ]
    }

    // MARK: - A diffraction pattern

    /// What the Diffraction room draws over its pattern, in image pixels (x the column, y the row, a pixel's centre at integers).
    package struct PatternOverlay: Sendable, Equatable {
        /// One measured ring (its fitted ellipse as a closed polyline) or spot, with the d and the family the room's readout gives.
        package struct Measured: Sendable, Equatable {
            package var points: [ImagePoint]
            package var label: String
            /// The readout's family or hkl, written after the d.
            package var family: String?
            /// A found spot that Index did not explain.
            package var isUnexplained: Bool

            package init(points: [ImagePoint], label: String, family: String? = nil, isUnexplained: Bool = false) {
                self.points = points
                self.label = label
                self.family = family
                self.isUnexplained = isUnexplained
            }

            /// Its d and its family.
            var words: String {
                guard let family, !label.isEmpty else { return label }
                return "\(label) · \(family)"
            }
        }

        package var centre: ImagePoint?
        package var rings: [Measured]
        package var spots: [Measured]
        /// The simulated spots of the typed zone axis or the orientation Index found.
        package var simulated: [ZoneAxisOverlay.Spot]
        /// Which of them carry their hkl: the room's `hkl labels` mode, placed in the figure's points so none overprints (#1053).
        package var labelMode: HKLLabelMode

        package init(centre: ImagePoint?, rings: [Measured], spots: [Measured], simulated: [ZoneAxisOverlay.Spot],
                     labelMode: HKLLabelMode) {
            self.centre = centre
            self.rings = rings
            self.spots = spots
            self.simulated = simulated
            self.labelMode = labelMode
        }
    }

    /// The room's colours: measured rings yellow, found spots and the predicted ones cyan (a ring and a dot), a found spot that Index did
    /// not explain orange, the centre and every word white.
    package static let ringColor = markColor
    package static let spotColor = FigureColor(red: ImageExport.spotInk.red, green: ImageExport.spotInk.green, blue: ImageExport.spotInk.blue)
    package static let unexplainedColor = FigureColor(red: ImageExport.unexplainedInk.red, green: ImageExport.unexplainedInk.green,
                                                      blue: ImageExport.unexplainedInk.blue)
    package static let simulatedColor = spotColor

    /// A predicted spot's dot, points across: the room's radius (1.2 to 3.4 points by the square root of the intensity), for a figure is
    /// about half as wide as the room's pattern.
    package static func dotSize(relative: Double) -> Double { 1.2 + 2.2 * min(max(relative, 0), 1).squareRoot() }
    /// The hollow dot of a spot that double diffraction adds, points across.
    static let hollowDotSize = 2.6
    /// How near a found spot's ring, in points, a prediction is not drawn: the ring says both there, as in the room.
    static let hiddenDotReach = 1.25

    /// What a pattern's figure carries below its picture (#823, plan row X7): the legend of what is drawn (one row per kind of
    /// mark in the figure) and the readout as a table, one row per measured ring or spot.
    package struct PatternExtras: Sendable, Equatable {
        package var legend: Bool
        /// The table's rows, `tableHeader`'s columns each; empty leaves the table out.
        package var table: [[String]]

        package init(legend: Bool = false, table: [[String]] = []) {
            self.legend = legend
            self.table = table
        }
    }

    /// The spot table's columns: the readout's number, the family or hkl, d measured, d of the crystal's list, the misfit.
    package static let tableHeader = ["#", "hkl", "d (Å)", "d listed (Å)", "Δd/d (%)"]
    package static let tableAnchors: [FigureTextAnchor] = [.start, .start, .end, .end, .end]
    /// Column widths in points at 7 pt: wide enough for "99", "{113}" and "2.3550" at Helvetica's widest digits; they scale with the type.
    /// The number starts its column, so it never runs into the hkl that starts the next ("1{111}", #1148).
    package static func tableColumnWidths(typeSize: Double) -> [Double] { [16.0, 60, 40, 52, 44].map { $0 * typeSize / 7 } }

    /// One table row per readout row: its number, family, d, listed d and misfit, three decimals for d and two for the misfit
    /// (the readout's own), in the POSIX locale; a value the row lacks is left empty.
    package static func tableRows(_ rows: [DiffractionReadoutRow]) -> [[String]] {
        let posix = Locale(identifier: "en_US_POSIX")
        func number(_ value: Double?, _ digits: Int) -> String {
            value.map { String(format: "%.\(digits)f", locale: posix, $0) } ?? ""
        }
        return rows.map { row in
            ["\(row.number)", row.family ?? "", number(row.d, 3), number(row.dListed, 3), number(row.deltaPercent, 2)]
        }
    }

    /// The predictions a figure draws as dots at `k` points per pixel: not one within `hiddenDotReach` of an explained spot's ring, which
    /// says both. One list for the picture and its legend.
    static func drawnPredictions(_ overlay: PatternOverlay, pointsPerPixel k: Double) -> [ZoneAxisOverlay.Spot] {
        let explained = overlay.spots.filter { $0.points.count == 1 && !$0.isUnexplained }.map { $0.points[0] }
        return overlay.simulated.filter { spot in
            !explained.contains { hypot($0.x - spot.column, $0.y - spot.row) * k < hiddenDotReach }
        }
    }

    /// Whether the figure of `overlay` has anything to key. A prediction without a dot has a found spot's ring, so the width does not matter.
    package static func hasLegend(_ overlay: PatternOverlay) -> Bool { !legendEntries(overlay, pointsPerPixel: 1).isEmpty }

    /// The legend's rows for what the figure draws at `k` points per pixel, in the room's words: the fitted rings, then found, unexplained
    /// and predicted spots. The room dashes the ring of an unexplained spot; a figure's marker has no dash, so here it is a cross, and the
    /// two differ without colour.
    package static func legendEntries(_ overlay: PatternOverlay, pointsPerPixel k: Double) -> [FigureLegend.Entry] {
        var entries: [FigureLegend.Entry] = []
        if overlay.rings.contains(where: { $0.points.count >= 3 }) { entries.append(.init("Measured ring", swatch: .line(ringColor))) }
        let spots = overlay.spots.filter { $0.points.count == 1 }
        if spots.contains(where: { !$0.isUnexplained }) {
            entries.append(.init("Found spot", swatch: .marker(.circle, stroke: spotColor, fill: nil)))
        }
        if spots.contains(where: \.isUnexplained) {
            entries.append(.init("Unexplained spot", swatch: .marker(.cross, stroke: unexplainedColor, fill: nil)))
        }
        if !drawnPredictions(overlay, pointsPerPixel: k).isEmpty {
            entries.append(.init("Predicted spot", swatch: .marker(.circle, stroke: nil, fill: simulatedColor)))
        }
        return entries
    }

    /// The legend and the table under the picture, each a type size apart; the scene grows to hold them.
    static func addExtras(_ extras: PatternExtras, overlay: PatternOverlay, pointsPerPixel k: Double, to scene: inout FigureScene) {
        let typeSize = scene.style.typeSize, rowHeight = FigureTable.rowHeightFactor * typeSize
        var bottom = scene.heightPoints
        let entries = extras.legend ? legendEntries(overlay, pointsPerPixel: k) : []
        if !entries.isEmpty {
            bottom += typeSize
            scene.layers.append(.legend(FigureLegend(origin: FigurePoint(x: 0, y: bottom), entries: entries)))
            bottom += Double(entries.count) * rowHeight
        }
        if !extras.table.isEmpty {
            bottom += typeSize
            // A column no row has a value in is left out: a pattern without a phase has no hkl and nothing listed.
            let columns = tableHeader.indices.filter { column in extras.table.contains { !$0[column].isEmpty } }
            let widths = tableColumnWidths(typeSize: typeSize)
            scene.layers.append(.table(FigureTable(origin: FigurePoint(x: 0, y: bottom), columnWidths: columns.map { widths[$0] },
                                                   anchors: columns.map { tableAnchors[$0] }, header: columns.map { tableHeader[$0] },
                                                   rows: extras.table.map { row in columns.map { row[$0] } })))
            bottom += Double(extras.table.count + 1) * rowHeight
        }
        scene.heightMM = bottom / FigureScene.pointsPerMillimetre
    }

    /// The figure of a pattern: the picture across the style's width, then the measured rings and spots (rings for what was found, crosses for
    /// what Index did not explain), the simulated spots as dots, with `labels` their d and hkl where there is room, the centre, and the scale
    /// bar in the room's reciprocal units (`source`'s axes). `barLeftOut` as for an image. `extras` adds the legend and the spot table under
    /// the picture.
    package static func patternScene(source: ExportSource, display: ImageExport.Display, overlay: PatternOverlay, scaleBar: Bool, labels: Bool,
                                     width: FigureStyle.Width, extras: PatternExtras = PatternExtras()) throws -> (scene: FigureScene, barLeftOut: Bool) {
        var made = try scene(source: source, display: display, marks: [], options: ImageExport.Options(scaleBar: false, marks: false),
                             width: width)
        let k = made.scene.widthPoints / Double(display.width)
        func point(_ p: ImagePoint) -> FigurePoint { FigurePoint(x: (p.x + 0.5) * k, y: (p.y + 0.5) * k) }
        let spots = overlay.spots.filter { $0.points.count == 1 }
        let explained = spots.filter { !$0.isUnexplained }.map { point($0.points[0]) }
        let unexplained = spots.filter(\.isUnexplained).map { point($0.points[0]) }
        var layers = edged(overlay.rings.filter { $0.points.count >= 3 }.map {
            FigurePath(points: $0.points.map(point), closed: true, stroke: ringColor, lineWidth: markLineWidth)
        })
        // The predicted spots under the found ones, as in the room: dots by the square root of the intensity, hollow for double diffraction.
        layers += edged(drawnPredictions(overlay, pointsPerPixel: k).map { spot in
            let hollow = spot.isDoubleDiffraction
            return FigureMarkers(shape: .circle, centers: [point(ImagePoint(x: spot.column, y: spot.row))],
                                 size: hollow ? hollowDotSize : dotSize(relative: spot.relative), stroke: hollow ? simulatedColor : nil,
                                 fill: hollow ? nil : simulatedColor, lineWidth: markLineWidth)
        })
        if !explained.isEmpty {
            layers += edged([FigureMarkers(shape: .circle, centers: explained, size: spotRing, stroke: spotColor, lineWidth: markLineWidth)])
        }
        if !unexplained.isEmpty {
            layers += edged([FigureMarkers(shape: .cross, centers: unexplained, size: spotRing, stroke: unexplainedColor, lineWidth: markLineWidth)])
        }
        let typeSize = made.scene.style.typeSize, height = made.scene.heightPoints
        let plan = scaleBar ? barPlan(source: source, display: display, pointsPerPixel: k, height: height, typeSize: typeSize) : nil
        if labels {
            layers += patternWords(overlay, spots: spots, hasTable: !extras.table.isEmpty,
                                   bar: plan.map { barPlate($0, pointsPerPixel: k, height: height, typeSize: typeSize) },
                                   picture: SIMD2(made.scene.widthPoints, height), pointsPerPixel: k, typeSize: typeSize, point: point)
        }
        if let centre = overlay.centre {
            layers += edged([FigureMarkers(shape: .plus, centers: [point(centre)], size: centreCross, stroke: .white, lineWidth: markLineWidth)])
        }
        if scaleBar {
            if let plan {
                layers += barLayers(plan, pointsPerPixel: k, height: height, typeSize: typeSize)
            } else {
                made.barLeftOut = true
            }
        }
        made.scene.layers += layers
        addExtras(extras, overlay: overlay, pointsPerPixel: k, to: &made.scene)
        return made
    }

    /// The words on a pattern, white on their plates, each whole inside the picture and none over another, over a spot's mark or over the
    /// scale bar's plate `bar`: each ring's d; the hkl of the predictions where the room's placement (#1053) puts them in the figure's points
    /// and type size, the mode's spots, strongest first; then the hkl of each other found spot (none with the mode None) and the d of the
    /// spots, where there is room. With the spot table under the picture (`hasTable`) a spot whose hkl finds its row has no d.
    private static func patternWords(_ overlay: PatternOverlay, spots: [PatternOverlay.Measured], hasTable: Bool, bar: FigureRect?,
                                     picture: SIMD2<Double>, pointsPerPixel k: Double, typeSize: Double,
                                     point: (ImagePoint) -> FigurePoint) -> [FigureLayer] {
        func vector(_ p: ImagePoint) -> SIMD2<Double> { let q = point(p); return SIMD2(q.x, q.y) }
        var layers: [FigureLayer] = []
        // The bar and the centre's cross are drawn over the words.
        var taken: [HKLLabelPlacement.Box] = bar.map { [box($0)] } ?? []
        if let centre = overlay.centre.map(vector) {
            let half = SIMD2<Double>(repeating: centreCross / 2 + markEdge)
            taken.append((low: centre - half, high: centre + half))
        }
        func write(_ word: String, in box: HKLLabelPlacement.Box) {
            let size = box.high - box.low
            layers += wordLayers(word, on: CGRect(x: box.low.x, y: box.low.y, width: size.x, height: size.y), typeSize: typeSize, color: .white)
            taken.append(box)
        }
        func size(_ word: String) -> SIMD2<Double> {
            let plate = plateSize(word, typeSize: typeSize)
            return SIMD2(plate.width, plate.height)
        }
        // Past the ink and its dark edge, as on the screen.
        let reach = (spotRing + markLineWidth) / 2 + markEdge
        func dotReach(_ spot: ZoneAxisOverlay.Spot) -> Double {
            (spot.isDoubleDiffraction ? hollowDotSize + markLineWidth : dotSize(relative: spot.relative)) / 2 + markEdge
        }
        func place(of spot: ZoneAxisOverlay.Spot) -> SIMD2<Double> { vector(ImagePoint(x: spot.column, y: spot.row)) }
        let rings = spots.map { HKLLabelPlacement.FoundRing(centre: vector($0.points[0]), radius: reach, isExplained: !$0.isUnexplained) }
        let marks = rings.map { (centre: $0.centre, radius: $0.radius) } + overlay.simulated.map { (centre: place(of: $0), radius: dotReach($0)) }
        func isFree(_ box: HKLLabelPlacement.Box) -> Bool {
            HKLLabelPlacement.isInside(box, picture) && !taken.contains { HKLLabelPlacement.meet(box, $0) }
        }
        func isClear(_ box: HKLLabelPlacement.Box) -> Bool {
            isFree(box) && marks.allSatisfy { HKLLabelPlacement.clears(box, $0.centre, $0.radius) }
        }
        for ring in overlay.rings where ring.points.count >= 3 && !ring.label.isEmpty {
            // On a mark only where the whole way round has no other place.
            let boxes = HKLLabelPlacement.places(aroundRing: ring.points.map(vector), size: size(ring.words))
            if let box = boxes.first(where: isClear) ?? boxes.first(where: isFree) { write(ring.words, in: box) }
        }
        let fontScale = typeSize / HKLLabelPlacement.captionSize
        let placed = HKLLabelPlacement.place(
            overlay.simulated, mode: overlay.labelMode, point: place(of:), radius: dotReach, beam: overlay.centre.map(vector), found: rings,
            taken: taken, picture: picture, labelSize: { HKLLabelPlacement.estimatedLabelSize($0) * fontScale })
        for label in placed { write(label.spot.label, in: (label.low, label.high)) }
        let dots = drawnPredictions(overlay, pointsPerPixel: k).map { place(of: $0) }
        /// Writes `words` next to found spot `i`, above it or below it before its sides (`beside`: first at its upper right, as the room shows
        /// a d), nearer to its own mark than to another ring or dot: a word between two is read as the wrong one's. False where there is no room.
        func write(_ words: String, at i: Int, beside: Bool) -> Bool {
            let at = rings[i].centre, word = size(words), low = at + SIMD2(reach + 1, -word.y)
            // A prediction in this very ring is no neighbour: beside a dot off the ring's middle every place seemed the dot's, and the spot had no word.
            let others: [SIMD2<Double>] = dots.filter { HKLLabelPlacement.clears(($0, $0), at, reach) }
                + rings.indices.filter { $0 != i }.map { rings[$0].centre }
            let places = (beside ? [(low: low, high: low + word)] : []) + HKLLabelPlacement.places(nextTo: at, reach: reach, size: word, in: picture)
            let box = places.first { (box: HKLLabelPlacement.Box) -> Bool in
                guard isClear(box) else { return false }
                let own: Double = HKLLabelPlacement.distance(box, at) + 1
                return others.allSatisfy { HKLLabelPlacement.distance(box, $0) >= own }
            }
            if let box { write(words, in: box) }
            return box != nil
        }
        // Every hkl before the first d. The spot table lists every d, and an hkl that is written and stands in one row of it finds that row. A
        // family can stand at several spots and at a ring, and a prediction turned since Index writes another name than the spot's row has.
        let rows = Dictionary((spots + overlay.rings).compactMap(\.family).map { ($0, 1) }, uniquingKeysWith: +)
        var findsItsRow = [Bool](repeating: false, count: spots.count)
        for (i, spot) in spots.enumerated() where overlay.labelMode != .off {
            guard let hkl = spot.family else { continue }
            let names = placed.filter { !HKLLabelPlacement.clears((place(of: $0.spot), place(of: $0.spot)), rings[i].centre, reach) }
            let isWritten = names.isEmpty ? write(hkl, at: i, beside: false) : names.contains { $0.spot.label == hkl }
            findsItsRow[i] = isWritten && hasTable && rows[hkl] == 1
        }
        for (i, spot) in spots.enumerated() where !spot.label.isEmpty && !findsItsRow[i] { _ = write(spot.label, at: i, beside: true) }
        return layers
    }

    /// The scene as the file `format` names (PDF or SVG), with its title, software line and methods record.
    package static func data(_ scene: FigureScene, format: Format, metadata: FigureMetadata) throws -> Data {
        switch format {
        case .pdf: return try FigureRenderer.pdf(scene, metadata: metadata)
        case .svg: return Data(FigureRenderer.svg(scene, metadata: metadata).utf8)
        case .png: return try FigureRenderer.png(scene, scale: 300 / 72, metadata: metadata)
        }
    }

    /// A pattern's scene, file and write, off the main actor; PNG is the figure at 300 dpi.
    @concurrent package static func exportPattern(source: ExportSource, display: ImageExport.Display, overlay: PatternOverlay, scaleBar: Bool,
                                                  labels: Bool, width: FigureStyle.Width, extras: PatternExtras = PatternExtras(),
                                                  format: Format, methods: MethodsRecord?,
                                                  to url: URL) async throws -> (scene: FigureScene, barLeftOut: Bool) {
        let made = try patternScene(source: source, display: display, overlay: overlay, scaleBar: scaleBar, labels: labels, width: width,
                                    extras: extras)
        let metadata = FigureMetadata(title: source.fileName, creator: source.software, methodsRecord: try methods?.json())
        try ExportFile.write(try data(made.scene, format: format, metadata: metadata), to: url)
        return made
    }

    /// The pattern's figure as PDF and PNG, for the clipboard (Copy Figure) and a drag: the same scene Export Figure… writes, PDF
    /// first so a vector-aware app takes it, PNG at 300 dpi for the rest. Off the main actor.
    @concurrent package static func patternClipboard(source: ExportSource, display: ImageExport.Display, overlay: PatternOverlay,
                                                     scaleBar: Bool, labels: Bool, width: FigureStyle.Width, extras: PatternExtras,
                                                     methods: MethodsRecord?) async throws -> (pdf: Data, png: Data) {
        let made = try patternScene(source: source, display: display, overlay: overlay, scaleBar: scaleBar, labels: labels, width: width,
                                    extras: extras)
        let metadata = FigureMetadata(title: source.fileName, creator: source.software, methodsRecord: try methods?.json())
        return (try data(made.scene, format: .pdf, metadata: metadata), try data(made.scene, format: .png, metadata: metadata))
    }

    /// Scene, file and write, off the main actor (a 4096² picture is 48 MB of RGB).
    @concurrent package static func export(source: ExportSource, display: ImageExport.Display, marks: [ImageExport.Mark],
                                           columns: ColumnFigure? = nil, options: ImageExport.Options, width: FigureStyle.Width, format: Format,
                                           methods: MethodsRecord?, to url: URL) async throws -> (scene: FigureScene, barLeftOut: Bool) {
        let made = try scene(source: source, display: display, marks: marks, columns: columns, options: options, width: width)
        let metadata = FigureMetadata(title: source.fileName, creator: source.software, methodsRecord: try methods?.json())
        try ExportFile.write(try data(made.scene, format: format, metadata: metadata), to: url)
        return made
    }
}
