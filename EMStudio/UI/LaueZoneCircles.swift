//
//  LaueZoneCircles.swift
//  Role: the circles of the outer Laue zones over a simulated diffraction pattern: thin, dashed and faint, each named where it crosses
//        the picture's right side. The radii and the names are the model's (`LaueZoneRing`); drawn while Settings > Images asks for them
//        (`LaueZoneSettings`).
//

import SwiftUI
import TEMCore

struct LaueZoneCircles: View {
    let rings: [LaueZoneRing]
    /// The pattern's centre in the view, points.
    let centre: CGPoint
    /// Points per pixel of the pattern as it is zoomed now.
    let scale: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast

    private static let opacity = 0.3
    /// With Increase Contrast.
    private static let strongOpacity = 0.8
    private static let labelInset: CGFloat = 4

    var body: some View {
        let colour = Color.white.opacity(contrast == .increased ? Self.strongOpacity : Self.opacity)
        Canvas { ctx, size in
            for ring in rings where ring.isOnPattern {
                let r = CGFloat(ring.radiusPixels) * scale
                ctx.stroke(Path(ellipseIn: CGRect(x: centre.x - r, y: centre.y - r, width: 2 * r, height: 2 * r)), with: .color(colour),
                           style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                guard let at = LaueZoneRing.labelPoint(centre: SIMD2(centre.x, centre.y), radius: r, size: SIMD2(size.width, size.height)) else { continue }
                DiffractionHalo.draw(Text(ring.label).font(.caption).foregroundStyle(.white),
                                     at: CGPoint(x: at.x - Self.labelInset, y: at.y), anchor: .trailing, in: ctx)
            }
        }
        .accessibilityHidden(true)
    }
}
