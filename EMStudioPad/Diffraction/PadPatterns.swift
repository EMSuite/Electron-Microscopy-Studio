//
//  PadPatterns.swift
//  Role: the diffraction patterns among the open images: which file is one, its page, and its rings, spots, centre and scale kept with the file as
//        the Mac keeps them. A pattern is an image to the readers and to the library, so both rooms share `PadImages`.
//

import CoreGraphics
import Foundation
import ShellInspector
import SwiftUI
import TEMCore
import TEMSession

extension PadImages {
    /// Whether the file is a diffraction pattern: as the person or the work kept with it said, else as the file says.
    func isPattern(_ item: OpenItem) -> Bool {
        if let said = saidPattern[item.id] { return said }
        guard let image = item.session.image else { return false }
        return DiffractionPatternFile.isPattern(image, metadata: item.session.metadata)
    }

    func setPattern(_ isPattern: Bool, _ item: OpenItem) {
        failure = nil
        scaleEntry = nil
        saidPattern[item.id] = isPattern
    }

    /// The pattern on screen; nil while an image is, or nothing.
    var pattern: PadPatternPage? {
        guard let item = items.selected, isPattern(item), let image = item.session.image else { return nil }
        if let page = patterns[item.id], page.size == CGSize(width: image.width, height: image.height) { return page }
        // The databar's switch has changed the picture's size: the ring in hand starts again on it. The centre stays the one the rings and
        // spots were measured about: at another size the analysis takes the picture's middle.
        let centre = patterns[item.id] == nil ? nil : item.diffraction.centre
        patterns[item.id]?.forgetSteps()
        let page = PadPatternPage(item: item, image: image, room: self)
        if let centre, !item.diffraction.rings.isEmpty || !item.diffraction.spots.isEmpty { item.diffraction.setCentre(row: centre.row, column: centre.column) }
        patterns[item.id] = page
        return page
    }

    /// Brings an open file on screen as what a step was undone in: unseen, an undo looks like none.
    func show(_ id: OpenItem.ID, asPattern: Bool) {
        show(id)
        if let item = items.item(id), isPattern(item) != asPattern { setPattern(asPattern, item) }
    }

    /// For a file that closes.
    func forgetPattern(_ item: OpenItem) {
        // A standard only looked at in Calibrate is not kept with the file.
        patterns[item.id]?.cancelCalibrating()
        patterns.removeValue(forKey: item.id)?.forgetSteps()
        item.diffraction.steps.forget()
        saidPattern[item.id] = nil
    }

    /// What closing the file loses of a pattern, in words: it could not be written. Nil where all is kept. Asks the disk.
    func lostPattern(of item: OpenItem) -> String? {
        guard item.diffraction.work != nil else { return nil }
        work.flush(.image(item.id))
        return work.isKeeping(.image(item.id)) && work.isOnDisk(.image(item.id)) ? nil
            : "Its rings, spots, centre and scale could not be kept and are lost."
    }
}

/// The room of the open images: a pattern has its own screen.
struct PadImagesScreen: View {
    let room: PadImages
    let window: PadWindowParts

    var body: some View {
        if let page = room.pattern {
            PadPatternRoom(room: room, page: page, frame: window.frame, export: window.export)
        } else {
            PadImageRoom(room: room, frame: window.frame, export: window.export)
        }
    }
}

/// Says what a file is, where it does not say it itself.
struct PadKindRow: View {
    let room: PadImages
    let item: OpenItem

    var body: some View {
        InspectorSwitchRow("Diffraction pattern", isOn: Binding(get: { room.isPattern(item) }, set: { room.setPattern($0, item) }))
            .accessibilityIdentifier("pad.file.isPattern")
    }
}
