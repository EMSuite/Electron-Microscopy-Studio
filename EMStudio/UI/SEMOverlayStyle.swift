//
//  SEMOverlayStyle.swift
//  Role: how the SEM rooms stroke a line they draw over a pattern so it reads on any intensity: a solid dark track, then the line in a
//        fixed hue, a dash kept on the line only, so the dashes sit on an unbroken track. The numbers are the suite's (`PictureLook`); this
//        type exists because `strokeOnPicture` lays one mark's track and line together, and where many bands cross every track has to lie
//        under every line. The overlays are drawn in the pane's unzoomed space through `MarkGeometry`, so these are on-screen widths at any
//        zoom. Pure values; the views read them.
//

import ShellControls
import SwiftUI

nonisolated enum SEMOverlayStyle {
    /// The dark track beneath every line: the line's width and the suite's edge on both sides.
    static let haloWidth = PictureLook.markWidth + 2 * PictureLook.edge
    static let haloOpacity = PictureLook.edgeOpacity
    static let lineWidth = PictureLook.markWidth
    /// The dash of a line drawn dashed; the track stays solid.
    static let dash: [CGFloat] = [4, 3]

    /// The track: solid, whatever the line's dash.
    static var halo: StrokeStyle { StrokeStyle(lineWidth: haloWidth, lineCap: .round) }
    /// The line: solid, or dashed with `dash`.
    static func line(dashed: Bool) -> StrokeStyle {
        StrokeStyle(lineWidth: lineWidth, lineCap: dashed ? .butt : .round, dash: dashed ? dash : [])
    }

    /// The room around a word on its label plate (`fillLabelPlate`).
    static let plateHorizontalPadding = PictureLook.labelPadding + 1
    static let plateVerticalPadding: CGFloat = 2
}
