//
//  LaueZoneCircles.swift
//  Role: the circles of the outer Laue zones over a simulated diffraction pattern: thin, dashed and faint (the guides' ink), each named
//        on its right side, clear of the other names. The radii and the names are the model's (`LaueZoneRing`); drawn while Settings >
//        Images asks for them (`LaueZoneSettings`). Hidden from VoiceOver: the inspector's Simulation section has the same radii in words.
//

import ShellControls
import SwiftUI
import TEMCore

struct LaueZoneCircles: View {
    let rings: [LaueZoneRing]
    /// The pattern's centre in the view, points.
    let centre: CGPoint
    /// Points per pixel of the pattern as it is zoomed now.
    let scale: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast

    private static let labelInset: CGFloat = 4

    var body: some View {
        let ink = contrast == .increased ? Color.white : MarkInk.guide.color
        let shown = rings.filter(\.isOnPattern)
        Canvas { ctx, size in
            // Zoomed in, a ring can lie wholly outside the view: its thousands of dashes are not worth laying out.
            let farthest = hypot(max(centre.x, size.width - centre.x), max(centre.y, size.height - centre.y))
            for ring in shown {
                let r = CGFloat(ring.radiusPixels) * scale
                guard r <= farthest else { continue }
                ctx.stroke(Path(ellipseIn: CGRect(x: centre.x - r, y: centre.y - r, width: 2 * r, height: 2 * r)), with: .color(ink),
                           style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
            let names = shown.map { ctx.resolve(Text($0.label(locale: .autoupdatingCurrent)).font(PictureLook.labelFont).foregroundStyle(.white)) }
            let circles = zip(shown, names).map { ring, name in
                let words = name.measure(in: size)
                return (radius: ring.radiusPixels * Double(scale), label: SIMD2<Double>(Double(words.width + 2 * Self.labelInset), Double(words.height)))
            }
            let points = LaueZoneRing.labelPoints(centre: SIMD2<Double>(Double(centre.x), Double(centre.y)), circles: circles,
                                                  size: SIMD2<Double>(Double(size.width), Double(size.height)))
            ctx.labelsOnPicture { layer in
                for (name, point) in zip(names, points) {
                    guard let point else { continue }
                    layer.draw(name, at: CGPoint(x: point.x - Self.labelInset, y: point.y), anchor: .trailing)
                }
            }
        }
        .accessibilityHidden(true)
    }
}
