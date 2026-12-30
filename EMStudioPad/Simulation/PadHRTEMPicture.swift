//
//  PadHRTEMPicture.swift
//  Role: the HRTEM image as it fills, with the crystal's atom columns on it when they are asked for. A drag up or down focuses: the image and
//        the transfer function follow the finger.
//

import ImagoCore
import ShellControls
import ShellMetal
import ShellPad
import SwiftUI
import TEMCore
import TEMSession

struct PadHRTEMPicture: View {
    let page: PadSimulationPage
    let context: PadPictureContext
    @State private var start: Double?

    var body: some View {
        let model = page.item.multislice, image = page.hrtemPicture.session.image
        PadPictureView(context) { zoom in
            let transform = MetalDisplayTransform(paneSize: context.pane.size, imageBox: context.fit.size, zoom: zoom.drawZoom, offset: zoom.effectiveOffset)
            ZStack {
                if page.hasHRTEM, let image {
                    PadSimulatedPixels(item: page.hrtemPicture, transform: transform)
                    if let columns = model.drawnColumns(crystal: page.crystal, zoneAxis: page.item.diffraction.simulation.zoneAxis, on: image) {
                        PadAtomColumns(columns: columns, width: image.width, height: image.height, hasGround: false, transform: transform)
                    }
                } else {
                    Path(PadPixelMap(transform: transform, width: 1, height: 1).frame).fill(.black)
                }
            }
            .frame(width: context.pane.width, height: context.pane.height)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Simulated HRTEM image")
            .accessibilityValue(page.item.hrtemDocument.plate)
        }
        .modifier(PadToolDrag(isInHand: page.tool == .focus, zoom: context.zoom) {
            start = model.effectiveDefocusNM
        } moved: { way in
            if let start { page.focus(from: start, by: way) }
        } ended: { isTakenBack in
            page.endFocus(isTakenBack: isTakenBack)
            start = nil
        })
        .padPictureCorner(context, .topLeading) { Text(page.item.hrtemDocument.plate).picturePlate() }
        .padPictureCorner(context) {
            if page.hasHRTEM, let image {
                PadSimulationScaleBar(scale: image.x?.scale, unit: "nm", pixels: Double(image.width), width: context.fit.width, zoom: context.zoom)
            }
        }
        .accessibilityIdentifier("pad.simulation.hrtem")
    }
}
