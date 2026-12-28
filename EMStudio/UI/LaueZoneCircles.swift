//
//  LaueZoneCircles.swift
//  Role: the circles of the outer Laue zones over a simulated diffraction pattern: thin, dashed and faint (the guides' ink), each named
//        where it crosses the picture's right side. The radii and the names are the model's (`LaueZoneRing`); drawn while Settings >
//        Images asks for them (`LaueZoneSettings`).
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
            for ring in shown {
                let r = CGFloat(ring.radiusPixels) * scale
                ctx.stroke(Path(ellipseIn: CGRect(x: centre.x - r, y: centre.y - r, width: 2 * r, height: 2 * r)), with: .color(ink),
                           style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
            ctx.labelsOnPicture { layer in
                for ring in shown {
                    guard let at = LaueZoneRing.labelPoint(centre: SIMD2(centre.x, centre.y), radius: ring.radiusPixels * scale,
                                                           size: SIMD2(size.width, size.height)) else { continue }
                    layer.draw(Text(ring.label).font(PictureLook.labelFont).foregroundStyle(.white),
                               at: CGPoint(x: at.x - Self.labelInset, y: at.y), anchor: .trailing)
                }
            }
        }
        .accessibilityHidden(true)
    }
}
