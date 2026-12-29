//
//  ImageExport+Overlays.swift
//  Role: what `ImageExport.render` draws over the pixels: the scale bar and the marks, through CoreGraphics
//        and CoreText, in export pixels. The numbers of the bar (its length, its label) are `ImageExport.scaleBarPlan`'s;
//        this file owns the GEOMETRY (the plate, where the label and the bar sit, whether it fits) and the drawing, so the
//        plan, the picture and the metadata all read one layout.
//
//  THE LOOK is the screen's, re-stated in export pixels ("What the PNG draws"):
//  EMSuiteUI's `ScaleBar` on its `picturePlate` (`PictureLook`) — a semibold label over a 3-pt bar, white on a black 70 % plate with
//  8-pt side and 5-pt vertical padding and 3 pt between, 6-pt corners, an 8-pt margin bottom-left — and `ImageMarksOverlay.draw`
//  (EMStudio/UI/ImageRoomMarks.swift) in the UNSELECTED style: black 60 % under-stroke 2 pt wider than the yellow line,
//  a 10-pt tick across both ends of a distance and a profile, a translucent band for a profile's width, a value label in a black
//  70 % box beside the line, kept inside the image (`MarkDrawing`: the yellow, the ticks and the label's place, one for both).
//  One screen point is `u` export pixels (`ScaleBarMath.overlayScale`). The marks are drawn first and the bar after, as on
//  the screen, where the footer sits above the marks' overlay.
//
//  EXACTNESS: the bar's fill has antialiasing OFF and an integer rectangle, so its white run is exactly `drawnPixels`
//  long; everything else is antialiased. Text is drawn without font smoothing and with unquantized
//  subpixel positions, so the same string at the same offset gives the same pixels whatever the user's "font smoothing"
//  preference is (`scaleBarLabelBitmap` is the unit test's handle on that).
//
//  FONTS: the system font with monospaced digits (kNumberSpacingType / kMonospacedNumbersSelector), emphasised for the bar's label, as
//  the screen's `PictureLook.scaleFont` and `labelFont` are; 10 pt, a step smaller than on screen, so the plate fits a small image.
//

import ImagoCore
import CoreGraphics
import CoreText
import Foundation

extension ImageExport {

    // MARK: - Drawing context

    /// An sRGB, 8-bit, no-alpha bitmap (noneSkipLast, 4 bytes a pixel, `width * 4` bytes a row) with a top-left origin:
    /// drawing at (x, y) lands in row y, so memory row j IS image row j, and the PNG's row 0 is the image's row 0.
    /// The settings are the ones the drawing is deterministic under (see the file header).
    static func makeContext(width: Int, height: Int) -> CGContext? {
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.setAllowsFontSmoothing(false)
        context.setShouldSmoothFonts(false)
        context.setAllowsFontSubpixelPositioning(true)
        context.setShouldSubpixelPositionFonts(true)
        context.setAllowsFontSubpixelQuantization(false)
        context.setShouldSubpixelQuantizeFonts(false)
        return context
    }

    // MARK: - Text

    /// One line of text laid out by CoreText: what a plate or a box is sized from, and what is drawn.
    struct TextLine {
        let line: CTLine
        /// The typographic width and the font's ascent and descent for this line, in export pixels.
        let width: Double
        let ascent: Double
        let descent: Double
        /// The line's box rounded UP to whole pixels (the plate is sized from these).
        var boxWidth: Int { Int(width.rounded(.up)) }
        var boxHeight: Int { Int((ascent + descent).rounded(.up)) }
    }

    /// `string` set in `font`, white. `nil` only if CoreFoundation cannot make the attributed string.
    static func textLine(_ string: String, font: CTFont) -> TextLine? {
        let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        let attributes: [CFString: Any] = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: white]
        guard let attributed = CFAttributedStringCreate(kCFAllocatorDefault, string as CFString,
                                                        attributes as CFDictionary) else { return nil }
        let line = CTLineCreateWithAttributedString(attributed)
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
        return TextLine(line: line, width: Double(width), ascent: Double(ascent), descent: Double(descent))
    }

    /// The scale bar's font at `u` export pixels per point: the emphasised system font at 10·u with monospaced digits.
    static func scaleBarFont(overlayScale u: Int) -> CTFont { systemFont(.emphasizedSystem, fallback: "Helvetica-Bold", overlayScale: u) }

    /// The marks' labels' font: the system font at 10·u with monospaced digits, so a value changing its digits does not
    /// change the box.
    static func markFont(overlayScale u: Int) -> CTFont { systemFont(.system, fallback: "Helvetica", overlayScale: u) }

    private static func systemFont(_ kind: CTFontUIFontType, fallback: String, overlayScale u: Int) -> CTFont {
        let size = CGFloat(10 * u)
        let base = CTFontCreateUIFontForLanguage(kind, size, nil) ?? CTFontCreateWithName(fallback as CFString, size, nil)
        let features: [[CFString: Int]] = [[kCTFontFeatureTypeIdentifierKey: Int(kNumberSpacingType),
                                            kCTFontFeatureSelectorIdentifierKey: Int(kMonospacedNumbersSelector)]]
        let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontFeatureSettingsAttribute: features] as CFDictionary)
        return CTFontCreateCopyWithAttributes(base, size, nil, descriptor)
    }

    /// Draws `text` with its baseline at `baseline` and its left edge at `x`. The context is flipped (top-left origin), so
    /// the text matrix flips the glyphs back upright.
    static func draw(_ text: TextLine, in context: CGContext, x: Double, baseline: Double) {
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = CGPoint(x: x, y: baseline)
        CTLineDraw(text.line, context)
        context.textMatrix = .identity
    }

    // MARK: - The scale bar

    /// The plate's black under the bar and under a value (`PictureLook.plateOpacity`): white on it keeps 8.5 to 1 over a white image.
    package static let plateOpacity = 0.7
    /// The bar's thickness in points (`ScaleBar.thickness`).
    package static let barThickness = 3

    /// Where every part of the bar sits, in export pixels (y down). `nil` from `barLayout` means the plate does not fit.
    struct BarLayout {
        /// The black plate, origin (m, H − m − plateH).
        let plate: CGRect
        let cornerRadius: Double
        let text: TextLine
        /// The label box's left edge (= the bar's `x0`) and top.
        let labelX: Double
        let labelTop: Double
        /// The bar: integer edges, `drawnPixels` wide, `barThickness`·u tall.
        let barX: Int
        let barTop: Int
        let barWidth: Int
        let barHeight: Int
    }

    /// The layout of `plan`'s bar on a `width` × `height` image, or nil when its plate is wider than W/2 or taller than H/3
    /// (then neither plate nor bar is drawn, and the caller says so).
    ///
    /// m = 8u from the left and bottom edges; plate (max(labelW, drawn) + 16u) × (labelH + 3u + 3u + 10u); the bar at
    /// x0 = m + 8u with its top at H − m − 5u − 3u; the label's box sits 3u above the bar, left-aligned at x0.
    static func barLayout(for plan: ScaleBarPlan, width: Int, height: Int) -> BarLayout? {
        let u = plan.overlayScale
        guard u >= 1, plan.drawnPixels >= 1,
              let text = textLine(plan.label, font: scaleBarFont(overlayScale: u)) else { return nil }
        let plateWidth = max(text.boxWidth, plan.drawnPixels) + 16 * u
        let barHeight = barThickness * u
        let plateHeight = text.boxHeight + 3 * u + barHeight + 10 * u
        guard Double(plateWidth) <= Double(width) / 2, Double(plateHeight) <= Double(height) / 3 else { return nil }
        let margin = 8 * u
        let barTop = height - margin - 5 * u - barHeight
        return BarLayout(plate: CGRect(x: margin, y: height - margin - plateHeight, width: plateWidth, height: plateHeight),
                         cornerRadius: Double(6 * u), text: text,
                         labelX: Double(margin + 8 * u), labelTop: Double(barTop - 3 * u - text.boxHeight),
                         barX: margin + 8 * u, barTop: barTop, barWidth: plan.drawnPixels, barHeight: barHeight)
    }

    /// Draws the plate, the label and the bar. The bar's fill is opaque white, antialiasing OFF, an integer rectangle: its
    /// run of exact white is `barWidth` pixels, which is what the PNG's metadata states and P3 reads back.
    static func drawScaleBar(_ layout: BarLayout, in context: CGContext) {
        context.saveGState()
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: plateOpacity))
        context.addPath(CGPath(roundedRect: layout.plate, cornerWidth: layout.cornerRadius,
                               cornerHeight: layout.cornerRadius, transform: nil))
        context.fillPath()
        draw(layout.text, in: context, x: layout.labelX, baseline: layout.labelTop + layout.text.ascent)
        context.setShouldAntialias(false)
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: layout.barX, y: layout.barTop, width: layout.barWidth, height: layout.barHeight))
        context.restoreGState()
    }

    /// The scale bar's label alone, white on black, through the SAME text routine and context settings as the render, laid
    /// out as in the plate (its box at an integer origin): `width` × `height` pixels of RGB, row-major. For a unit test to
    /// compare against the crop of a real export (a black image under the plate stays black), pixel for pixel.
    package static func scaleBarLabelBitmap(_ label: String, overlayScale u: Int) -> (width: Int, height: Int, rgb: [UInt8])? {
        guard u >= 1, let text = textLine(label, font: scaleBarFont(overlayScale: u)),
              text.boxWidth >= 1, text.boxHeight >= 1,
              let context = makeContext(width: text.boxWidth, height: text.boxHeight),
              let data = context.data else { return nil }
        let width = text.boxWidth, height = text.boxHeight
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        for pixel in 0..<(width * height) {
            bytes[4 * pixel] = 0; bytes[4 * pixel + 1] = 0; bytes[4 * pixel + 2] = 0; bytes[4 * pixel + 3] = 255
        }
        draw(text, in: context, x: 0, baseline: text.ascent)
        var rgb = [UInt8](repeating: 0, count: width * height * 3)
        let rowBytes = context.bytesPerRow
        for row in 0..<height {
            for column in 0..<width {
                let source = row * rowBytes + 4 * column, target = 3 * (row * width + column)
                rgb[target] = bytes[source]; rgb[target + 1] = bytes[source + 1]; rgb[target + 2] = bytes[source + 2]
            }
        }
        return (width, height, rgb)
    }

    // MARK: - The marks

    /// Whether `drawMarks` draws a mark: at least two points, every coordinate finite. The metadata lists exactly the marks
    /// this lets through (a mark it refuses is counted in `marks_skipped`), so the Description says what the PNG shows.
    static func isDrawn(_ mark: Mark) -> Bool {
        (mark.kind.isSpot ? mark.points.count == 1 : mark.points.count >= 2)
            && mark.points.allSatisfy { $0.x.isFinite && $0.y.isFinite }
    }

    /// The radius of a spot's ring, and of a predicted spot's dot, in points.
    private static func spotRadius(_ kind: MarkKind) -> Double { kind == .simulatedSpot ? 2.5 : 7 }

    /// The rings and the numbers of an FFT's spots (`.spot`) in the picture, by their index in `marks`: a radius in points, and the number's
    /// plate with its line in image pixels, placed as the FFT room places them (`SpotNumberPlacement`); none for a spot without a word. The zero
    /// frequency is the middle. `bar` is the scale bar's plate in image pixels, which no number stands under.
    private static func fftSpots(_ marks: [Mark], font: CTFont, width: Int, height: Int, overlayScale u: Int, bar: CGRect?)
        -> [Int: (radius: Double, number: SpotNumberPlacement.Placed?)] {
        let scale = Double(u), spots = marks.indices.filter { marks[$0].kind == .spot && isDrawn(marks[$0]) }
        let points = spots.map { i -> SIMD2<Double> in
            let at = bitmapPoints(marks[i])[0]
            return SIMD2(Double(at.x), Double(at.y)) / scale
        }
        let sizes = spots.map { i -> SIMD2<Double> in
            textLine(marks[i].label, font: font).map { SIMD2(Double($0.boxWidth) + 4 * scale, Double($0.boxHeight)) / scale } ?? .zero
        }
        let radii = SpotNumberPlacement.radii(points), bounds = SIMD2(Double(width), Double(height)) / scale
        let taken = bar.map { [(low: SIMD2(Double($0.minX), Double($0.minY)) / scale, high: SIMD2(Double($0.maxX), Double($0.maxY)) / scale)] } ?? []
        let placed = SpotNumberPlacement.place(points, radii: radii, sizes: sizes, centre: bounds / 2, in: bounds, taken: taken)
        return Dictionary(uniqueKeysWithValues: spots.indices.map { k in
            let number = marks[spots[k]].label.isEmpty ? nil : placed[k].map { at in
                SpotNumberPlacement.Placed(low: at.low * scale, high: at.high * scale,
                                           line: at.line.map { SpotNumberPlacement.Line(from: $0.from * scale, to: $0.to * scale) })
            }
            return (spots[k], (radius: radii[k], number: number))
        })
    }

    /// How far a spot's mark reaches from its middle, in points: its radius and what its dark edge adds. A label placed among the marks
    /// (`Mark.labelCentre`) keeps clear of it.
    package static func spotReach(_ kind: MarkKind) -> Double { spotRadius(kind) + (kind == .simulatedSpot ? 1 : 1.5) }

    /// A mark's points in the bitmap: an image point (x, y) is drawn at the centre of pixel (row y, column x). The one place that says so:
    /// the parity harnesses' mutants aim at it (`tools/parity/export-parity`, `tools/parity/fft-export-parity`).
    private static func bitmapPoints(_ mark: Mark) -> [CGPoint] { mark.points.map { CGPoint(x: $0.x + 0.5, y: $0.y + 0.5) } }

    /// Every mark in the unselected style, in order: the profile's band, the black under-stroke and the yellow line with the ticks at
    /// its ends (a spot is a ring), then the value label. A mark that `isDrawn` refuses (a non-finite coordinate, fewer than two points)
    /// is skipped: nothing meaningful to draw.
    /// An image point (x, y) is drawn at (x + 0.5, y + 0.5): the centre of pixel (row y, column x) is at integers.
    /// `bar`: the plate of the scale bar that is drawn after them, nil without one.
    static func drawMarks(_ marks: [Mark], in context: CGContext, width: Int, height: Int, overlayScale u: Int, bar: CGRect? = nil) {
        let scale = Double(u)
        let ink = MarkDrawing.yellow
        let yellow = CGColor(srgbRed: ink.red, green: ink.green, blue: ink.blue, alpha: 1)
        let spotInk = CGColor(srgbRed: Self.spotInk.red, green: Self.spotInk.green, blue: Self.spotInk.blue, alpha: 1)
        let unexplainedInk = CGColor(srgbRed: Self.unexplainedInk.red, green: Self.unexplainedInk.green, blue: Self.unexplainedInk.blue, alpha: 1)
        let underStroke = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.6)
        let font = markFont(overlayScale: u)
        context.saveGState()
        defer { context.restoreGState() }
        let spots = fftSpots(marks, font: font, width: width, height: height, overlayScale: u, bar: bar)
        for (index, mark) in marks.enumerated() {
            guard isDrawn(mark) else { continue }
            let points = bitmapPoints(mark)

            if mark.kind == .profile, mark.width > 1, points.count == 2 {
                let dx = points[1].x - points[0].x, dy = points[1].y - points[0].y
                let length = hypot(dx, dy)
                if length > 0 {
                    let half = Double(mark.width) / 2
                    let nx = -dy / length * half, ny = dx / length * half
                    context.setFillColor(CGColor(srgbRed: ink.red, green: ink.green, blue: ink.blue, alpha: 0.18))
                    context.beginPath()
                    context.addLines(between: [CGPoint(x: points[0].x + nx, y: points[0].y + ny),
                                               CGPoint(x: points[1].x + nx, y: points[1].y + ny),
                                               CGPoint(x: points[1].x - nx, y: points[1].y - ny),
                                               CGPoint(x: points[0].x - nx, y: points[0].y - ny)])
                    context.closePath()
                    context.fillPath()
                }
            }

            context.setLineCap(.round)
            context.setLineJoin(.round)
            // A fitted ring (yellow) or an annulus edge (dashed white) is a closed outline with no ring at its points, as the
            // Diffraction room draws them.
            if mark.kind == .ring || mark.kind == .annulus {
                let outline = mark.kind == .annulus ? CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.8) : yellow
                for (colour, lineWidth) in [(underStroke, 3 * scale), (outline, 1.5 * scale)] {
                    context.setStrokeColor(colour)
                    context.setLineWidth(lineWidth)
                    context.setLineDash(phase: 0, lengths: mark.kind == .annulus ? [4 * scale, 3 * scale] : [])
                    context.beginPath()
                    context.addLines(between: points)
                    context.closePath()
                    context.strokePath()
                }
                context.setLineDash(phase: 0, lengths: [])
            } else if mark.kind.isSpot {
                // An FFT's spot is a ring as in its room, smaller where another stands close; a pattern's spots are drawn as the
                // Diffraction room draws them: a found one a ring, dashed where Index did not explain it, a predicted one a dot.
                let isPredicted = mark.kind == .simulatedSpot
                let radius = (spots[index]?.radius ?? spotRadius(mark.kind)) * scale
                let colour = mark.kind == .unexplainedSpot ? unexplainedInk : mark.kind == .foundSpot || isPredicted ? spotInk : yellow
                let circle = CGRect(x: points[0].x - radius, y: points[0].y - radius, width: 2 * radius, height: 2 * radius)
                context.setStrokeColor(underStroke)
                context.setLineWidth((isPredicted ? 2 : 3) * scale)
                context.strokeEllipse(in: circle)
                if isPredicted {
                    context.setFillColor(colour)
                    context.fillEllipse(in: circle)
                } else {
                    context.setStrokeColor(colour)
                    context.setLineWidth(1.5 * scale)
                    context.setLineCap(.butt)
                    context.setLineDash(phase: 0, lengths: mark.kind == .unexplainedSpot ? [4.2 * scale, 2.5 * scale] : [])
                    context.strokeEllipse(in: circle)
                    context.setLineDash(phase: 0, lengths: [])
                }
                if let line = spots[index]?.number?.line {
                    for (colour, lineWidth) in [(underStroke, 2.5 * scale), (yellow, scale)] {
                        context.setStrokeColor(colour)
                        context.setLineWidth(lineWidth)
                        context.strokeLineSegments(between: [CGPoint(x: line.from.x, y: line.from.y), CGPoint(x: line.to.x, y: line.to.y)])
                    }
                }
            } else {
                // The line and the ticks across its ends as one path, so the edge under them is one edge.
                let ticks = mark.kind != .angle && points.count == 2
                    ? MarkDrawing.ticks(from: points[0], to: points[1], length: MarkDrawing.tick * scale) : []
                context.setLineCap(.butt)
                for (colour, lineWidth) in [(underStroke, 3.5 * scale), (yellow, 1.5 * scale)] {
                    context.setStrokeColor(colour)
                    context.setLineWidth(lineWidth)
                    context.beginPath()
                    context.addLines(between: points)
                    for (from, to) in ticks {
                        context.move(to: from)
                        context.addLine(to: to)
                    }
                    context.strokePath()
                }
            }
        }
        // The words come last, over every line.
        for (index, mark) in marks.enumerated() {
            guard !mark.label.isEmpty, let text = textLine(mark.label, font: font) else { continue }
            let plate = spots[index]?.number.map { CGRect(x: $0.low.x, y: $0.low.y, width: $0.high.x - $0.low.x, height: $0.high.y - $0.low.y) }
            guard let box = plate ?? labelBox(mark, text: text, width: width, height: height, overlayScale: u) else { continue }
            let radius = min(4 * scale, box.width / 2, box.height / 2)
            context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: plateOpacity))
            context.addPath(CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.fillPath()
            draw(text, in: context, x: box.minX + (box.width - Double(text.boxWidth)) / 2,
                 baseline: box.minY + (box.height - Double(text.boxHeight)) / 2 + text.ascent)
        }
    }

    /// The plate of a mark's label in the picture, image pixels, as `drawMarks` draws it; nil for a mark without a word. For a caller that
    /// places other words around it.
    package static func labelPlate(_ mark: Mark, width: Int, height: Int) -> CGRect? {
        let u = ScaleBarMath.overlayScale(width: width, height: height)
        return textLine(mark.label, font: markFont(overlayScale: u)).flatMap { labelBox(mark, text: $0, width: width, height: height, overlayScale: u) }
    }

    /// The label stands beside its mark: a line's middle, an angle's vertex (`MarkDrawing.labelBox`, the screen's place), above and to the
    /// right of a spot's ring and of a fitted ring's first point. A label its caller has placed stands there, on a plate close to the word.
    /// Kept inside the image in each case, so a mark near an edge still shows its value.
    private static func labelBox(_ mark: Mark, text: TextLine, width: Int, height: Int, overlayScale u: Int) -> CGRect? {
        guard isDrawn(mark), mark.kind != .annulus, !mark.label.isEmpty else { return nil }
        let scale = Double(u), points = bitmapPoints(mark)
        let isPlaced = mark.labelCentre != nil
        let size = CGSize(width: Double(text.boxWidth) + (isPlaced ? 2 : 8) * scale, height: Double(text.boxHeight) + (isPlaced ? 0 : 2 * scale))
        if !isPlaced, mark.kind == .distance || mark.kind == .profile || mark.kind == .angle {
            guard points.count == (mark.kind == .angle ? 3 : 2), let anchor = MarkDrawing.labelAnchor(points) else { return nil }
            return MarkDrawing.labelBox(of: size, at: anchor.at, away: anchor.away, gap: MarkDrawing.labelGap * scale, margin: 2 * scale,
                                        in: CGSize(width: width, height: height))
        }
        let reach = (mark.kind == .ring ? 6 : 10) * scale, margin = isPlaced ? 0 : 2 * scale
        let corner = mark.labelCentre.map { CGPoint(x: $0.x + 0.5 - size.width / 2, y: $0.y + 0.5 - size.height / 2) }
            ?? CGPoint(x: points[0].x + reach, y: points[0].y - size.height - reach)
        return CGRect(x: min(max(corner.x, margin), max(Double(width) - size.width - margin, margin)),
                      y: min(max(corner.y, margin), max(Double(height) - size.height - margin, margin)), width: size.width, height: size.height)
    }
}
