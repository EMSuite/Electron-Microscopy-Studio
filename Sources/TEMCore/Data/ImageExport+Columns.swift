//
//  ImageExport+Columns.swift
//  Role: the atom columns in an export (#1443), as the screen draws them: the image darkened under coloured marks, every mark with its dark
//        edge, the diverging colours, and the colour key at the bottom right with its title and three numbers. In a PNG one screen point is
//        `u` image pixels, as for every other mark; in a vector figure it is one point of the page.
//

import CoreGraphics
import CoreText
import Foundation
import ImagoCore
import ShellExport

// MARK: - In the PNG

extension ImageExport {
    /// The colour key's parts in export pixels, y down.
    struct ColumnKeyLayout {
        let plate: CGRect
        let title: TextLine
        let strip: CGRect
        let numbers: [TextLine]
        let numbersTop: Double
    }

    /// The key at the bottom right, above the scale bar where both do not fit side by side; nil where the marks have one colour or the
    /// image is too small for it.
    static func columnKeyLayout(_ figure: ColumnFigure, width: Int, height: Int, overlayScale u: Int, bar: CGRect?) -> ColumnKeyLayout? {
        let font = markFont(overlayScale: u), numbers = figure.numbers.compactMap { textLine($0, font: font) }
        guard figure.shades.count == ColumnPicture.shades, numbers.count == 3, let title = textLine(figure.title, font: font) else { return nil }
        let gap = 8 * u, words = numbers.reduce(0) { max($0, $1.boxWidth) }
        let inner = max(title.boxWidth, 3 * words + 2 * gap, 110 * u), line = title.boxHeight
        let plateWidth = inner + 2 * gap, plateHeight = 2 * line + 8 * u + 6 * u + 10 * u
        guard plateWidth <= width - 2 * gap else { return nil }
        let x = width - gap - plateWidth
        var bottom = height - gap
        if let bar, Double(x) < Double(bar.maxX) + Double(gap) { bottom = Int(bar.minY) - gap }
        guard bottom - plateHeight >= gap, plateHeight <= height / 2 else { return nil }
        let top = bottom - plateHeight, stripTop = top + 5 * u + line + 3 * u
        return ColumnKeyLayout(plate: CGRect(x: x, y: top, width: plateWidth, height: plateHeight), title: title,
                               strip: CGRect(x: x + gap, y: stripTop, width: inner, height: 8 * u), numbers: numbers,
                               numbersTop: Double(stripTop + 8 * u + 3 * u))
    }

    static func drawColumnKey(_ layout: ColumnKeyLayout, shades: [FigureColor], in context: CGContext, overlayScale u: Int) {
        context.saveGState()
        defer { context.restoreGState() }
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: ColumnFigure.plateOpacity))
        context.addPath(CGPath(roundedRect: layout.plate, cornerWidth: CGFloat(6 * u), cornerHeight: CGFloat(6 * u), transform: nil))
        context.fillPath()
        draw(layout.title, in: context, x: Double(layout.strip.minX), baseline: Double(layout.plate.minY) + Double(5 * u) + layout.title.ascent)
        for (place, number) in zip([0.0, 0.5, 1.0], layout.numbers) {
            let x = Double(layout.strip.minX) + place * (Double(layout.strip.width) - number.width)
            draw(number, in: context, x: x, baseline: layout.numbersTop + number.ascent)
        }
        context.setShouldAntialias(false)
        let columns = Int(layout.strip.width)
        for column in 0..<columns {
            context.setFillColor(shades[column * shades.count / columns].cgColor)
            context.fill(CGRect(x: layout.strip.minX + CGFloat(column), y: layout.strip.minY, width: 1, height: layout.strip.height))
        }
    }

    /// The marks, no key. An image point (x, y) is drawn at (x + 0.5, y + 0.5), as `drawMarks` draws it.
    static func drawColumns(_ figure: ColumnFigure, in context: CGContext, width: Int, height: Int, overlayScale u: Int) {
        let picture = figure.picture, scale = Double(u)
        context.saveGState()
        defer { context.restoreGState() }
        if figure.dimming > 0 {
            context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: figure.dimming))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        context.setLineCap(.round)
        context.setLineJoin(.round)
        func stroke(_ path: CGPath, _ colour: CGColor, _ lineWidth: Double) {
            context.setStrokeColor(colour)
            context.setLineWidth(lineWidth)
            context.addPath(path)
            context.strokePath()
        }
        let edge = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: ColumnFigure.edgeOpacity)
        let under = 2 * ColumnFigure.edge * scale

        if figure.shades.count == ColumnPicture.shades, !picture.groups.isEmpty {
            let mark = picture.width(pointsPerPixel: 1 / scale) * scale
            let groups = picture.groups.map { (colour: figure.shades[$0.shade].cgColor, path: path($0.lines)) }
            // All edges first, so that no mark's edge lies on its neighbour.
            for group in groups { stroke(group.path, edge, mark + under) }
            for group in groups { stroke(group.path, group.colour, mark) }
        }
        if picture.showsEllipses(pointsPerPixel: 1 / scale) {
            let outlines = CGMutablePath()
            for ellipse in picture.ellipses {
                // The angle counts counter-clockwise as the image is seen, and y runs down.
                let turn = CGAffineTransform(translationX: ellipse.centre.x + 0.5, y: ellipse.centre.y + 0.5).rotated(by: -ellipse.angle)
                outlines.addEllipse(in: CGRect(x: -ellipse.major, y: -ellipse.minor, width: 2 * ellipse.major, height: 2 * ellipse.minor), transform: turn)
            }
            stroke(outlines, edge, 1.5 * scale + under)
            stroke(outlines, ColumnFigure.dotColor.cgColor, 1.5 * scale)
        }
        let dots = path(picture.dots.map { ColumnPicture.Line(from: $0, to: $0) }), dot = ColumnFigure.dotDiameter * scale
        stroke(dots, edge, dot + under)
        stroke(dots, ColumnFigure.dotColor.cgColor, dot)
        let crosses = CGMutablePath(), arm = 4 * scale
        for place in picture.failed {
            let x = place.x + 0.5, y = place.y + 0.5
            crosses.addLines(between: [CGPoint(x: x - arm, y: y - arm), CGPoint(x: x + arm, y: y + arm)])
            crosses.addLines(between: [CGPoint(x: x - arm, y: y + arm), CGPoint(x: x + arm, y: y - arm)])
        }
        stroke(crosses, edge, 1.5 * scale + under)
        stroke(crosses, ColumnFigure.failedColor.cgColor, 1.5 * scale)
    }

    /// The lines as one path; one whose ends are one place gets a length no eye sees, because a path of no length may not be drawn.
    private static func path(_ lines: [ColumnPicture.Line]) -> CGPath {
        let path = CGMutablePath()
        for line in lines {
            path.move(to: CGPoint(x: line.from.x + 0.5, y: line.from.y + 0.5))
            path.addLine(to: CGPoint(x: line.to.x + (line.from == line.to ? 0.52 : 0.5), y: line.to.y + 0.5))
        }
        return path
    }
}

private extension FigureColor {
    var cgColor: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
}

// MARK: - In the vector figure

extension FigureExport {
    /// The marks as vectors, `k` points per image pixel: everything under the measuring marks and the scale bar.
    static func columnLayers(_ figure: ColumnFigure, pointsPerPixel k: Double, width: Double, height: Double) -> [FigureLayer] {
        func point(_ p: ImagePoint) -> FigurePoint { FigurePoint(x: (p.x + 0.5) * k, y: (p.y + 0.5) * k) }
        let picture = figure.picture, black = FigureColor(gray: 0, alpha: ColumnFigure.edgeOpacity), edge = ColumnFigure.edge / 2
        var layers: [FigureLayer] = []
        if figure.dimming > 0 {
            layers.append(.path(.rectangle(FigureRect(x: 0, y: 0, width: width, height: height), fill: FigureColor(gray: 0, alpha: figure.dimming))))
        }
        if figure.shades.count == ColumnPicture.shades {
            let mark = picture.width(pointsPerPixel: k)
            // All edges first, so that no mark's edge lies on its neighbour.
            for isEdge in [true, false] {
                for group in picture.groups {
                    let colour = isEdge ? black : figure.shades[group.shade], wider = isEdge ? edge : 0
                    let discs = group.lines.filter { $0.from == $0.to }
                    if !discs.isEmpty {
                        layers.append(.markers(FigureMarkers(shape: .circle, centers: discs.map { point($0.from) }, size: mark + 2 * wider, stroke: nil, fill: colour)))
                    }
                    for line in group.lines where line.from != line.to {
                        let a = point(line.from), b = point(line.to), length = hypot(b.x - a.x, b.y - a.y)
                        guard length > 0 else { continue }
                        // A line of a figure ends square: its edge goes round the ends too.
                        let dx = (b.x - a.x) / length * wider, dy = (b.y - a.y) / length * wider
                        layers.append(.path(FigurePath(points: [FigurePoint(x: a.x - dx, y: a.y - dy), FigurePoint(x: b.x + dx, y: b.y + dy)],
                                                       stroke: colour, lineWidth: mark + 2 * wider)))
                    }
                }
            }
        }
        if picture.showsEllipses(pointsPerPixel: k) {
            for (colour, wider) in [(black, 2 * edge), (ColumnFigure.dotColor, 0)] {
                for ellipse in picture.ellipses {
                    layers.append(.path(FigurePath(points: outline(ellipse).map(point), closed: true, stroke: colour, lineWidth: markLineWidth + wider)))
                }
            }
        }
        if !picture.dots.isEmpty {
            let size = ColumnFigure.dotDiameter / 2
            layers.append(.markers(FigureMarkers(shape: .circle, centers: picture.dots.map(point), size: size + 2 * edge, stroke: nil, fill: black)))
            layers.append(.markers(FigureMarkers(shape: .circle, centers: picture.dots.map(point), size: size, stroke: nil, fill: ColumnFigure.dotColor)))
        }
        if !picture.failed.isEmpty {
            for (colour, wider) in [(black, 2 * edge), (ColumnFigure.failedColor, 0)] {
                layers.append(.markers(FigureMarkers(shape: .cross, centers: picture.failed.map(point), size: spotRing + wider, stroke: colour,
                                                     lineWidth: 2 * markLineWidth + wider)))
            }
        }
        return layers
    }

    /// The colour key at the bottom right of the picture, over everything else; empty where the marks have one colour and where the picture is
    /// too low for it.
    static func columnKeyLayers(_ figure: ColumnFigure, width: Double, height: Double, typeSize: Double) -> [FigureLayer] {
        let numbers = figure.numbers
        guard figure.shades.count == ColumnPicture.shades, numbers.count == 3 else { return [] }
        // The number in the middle stands at the strip's middle, so each half holds the wider outer one, half of it and a gap.
        let widths = numbers.map { wordWidth($0, typeSize: typeSize) }
        let words = max(wordWidth(figure.title, typeSize: typeSize), 2 * max(widths[0], widths[2]) + widths[1] + 2 * typeSize)
        let inner = max(words, 80), stripHeight = 5.0
        let plateHeight = 2 * typeSize + stripHeight + 4 + 2 * platePadding, plateWidth = inner + 2 * platePadding
        let plate = FigureRect(x: width - plateMargin - plateWidth, y: height - plateMargin - plateHeight, width: plateWidth, height: plateHeight)
        guard plate.x >= plateMargin, plate.y >= plateMargin else { return [] }
        let left = plate.x + platePadding, titleBase = plate.y + platePadding + typeSize - 1, stripTop = titleBase + 3
        let base = stripTop + stripHeight + typeSize
        var pixels: [UInt8] = []
        for shade in figure.shades { pixels += [shade.red, shade.green, shade.blue].map { UInt8(($0 * 255).rounded()) } }
        let strip = FigureRaster(width: figure.shades.count, height: 1, format: .rgb8, pixels: pixels)
        return [
            .path(.rectangle(plate, fill: FigureColor(gray: 0, alpha: ColumnFigure.plateOpacity))),
            .raster(strip, frame: FigureRect(x: left, y: stripTop, width: inner, height: stripHeight)),
            .text(FigureText(figure.title, at: FigurePoint(x: left, y: titleBase), color: .white)),
            .text(FigureText(numbers[0], at: FigurePoint(x: left, y: base), color: .white)),
            .text(FigureText(numbers[1], at: FigurePoint(x: left + inner / 2, y: base), anchor: .middle, color: .white)),
            .text(FigureText(numbers[2], at: FigurePoint(x: left + inner, y: base), anchor: .end, color: .white)),
        ]
    }

    private static func outline(_ ellipse: ColumnPicture.Ellipse) -> [ImagePoint] {
        (0..<48).map { step in
            let t = Double(step) / 48 * 2 * Double.pi, u = ellipse.major * cos(t), v = ellipse.minor * sin(t)
            let c = cos(-ellipse.angle), s = sin(-ellipse.angle)
            return ImagePoint(x: ellipse.centre.x + u * c - v * s, y: ellipse.centre.y + u * s + v * c)
        }
    }
}
