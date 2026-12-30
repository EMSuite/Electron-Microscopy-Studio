//
//  PadRegionBox.swift
//  Role: a region of an image as the one box on its canvas: a finger, the Pencil, a key or VoiceOver draws, moves and resizes it, and the page
//        that owns the region takes each place as a drag that its undo counts as one step. The FFT step's square and the region the particles
//        are looked for in use it; what a box may be is their gesture's (`RegionBoxGesture`).
//

import CoreGraphics
import Foundation
import ImagoCore
import ShellCanvas
import ShellControls
import TEMCore
import TEMSession

/// What a page does with its region.
protocol PadRegionOwner: AnyObject {
    associatedtype Gesture: RegionBoxGesture

    var region: PixelCrop? { get }
    var image: CalibratedImage? { get }
    /// The box itself is worked on: a drag inside it moves it, and without a box a drag draws one.
    var adjustsBox: Bool { get }
    /// The box shows its corners, to be taken hold of. Without them a touch near the box is one beside it.
    var holdsBox: Bool { get }
    /// What a finger draws while the box is not worked on; nil: it moves the picture.
    var otherShape: CanvasShape? { get }
    /// The box is taken hold of: what was said about the last step is answered.
    func takesBox()
    /// A mark of `otherShape`, once the finger has lifted. The canvas does not keep it.
    func took(_ mark: CanvasMark)
    /// One place of a drag, which `endDrag` or `cancelDrag` ends.
    func drag(to region: PixelCrop)
    func endDrag()
    func cancelDrag()
    /// A change without a drag; nil clears the region.
    func commit(_ region: PixelCrop?, _ change: PadRegionChange)
    /// The step's canvases show its state again.
    func refresh()
}

extension PadRegionOwner {
    var otherShape: CanvasShape? { nil }
    func took(_ mark: CanvasMark) {}
}

nonisolated enum PadRegionChange { case draw, resize, clear, nudge }

final class PadRegionBox<Owner: PadRegionOwner> {
    private weak var owner: Owner?
    private(set) var canvas: CanvasModel?
    private let zoom: PaneZoomModel
    private let isSquare: Bool
    /// The box keeps its identity while it changes its place, so the canvas keeps it in hand.
    private var id = UUID()
    /// What the finger does to the box, from its first change to the lift, and which finger or Pencil it is.
    private var gesture: Owner.Gesture?
    private var hand: Int?

    init(zoom: PaneZoomModel, isSquare: Bool) {
        self.zoom = zoom
        self.isSquare = isSquare
    }

    /// The canvas over an image of this size, with the region as its one box.
    func canvas(size: CGSize, of owner: Owner) -> CanvasModel {
        self.owner = owner
        if let canvas, canvas.image == size { return canvas }
        let canvas = CanvasModel(image: size, zoom: zoom)
        canvas.boxesAreSquare = isSquare
        canvas.onChange = { [weak self] in self?.take($0) }
        self.canvas = canvas
        gesture = nil
        show()
        return canvas
    }

    /// With a region there, a drag beside it moves the picture as on the Mac; without one it draws it.
    var tool: CanvasShape? {
        guard let owner else { return nil }
        return owner.adjustsBox ? (owner.region == nil ? .rectangle : nil) : owner.otherShape
    }

    /// The canvas shows the region again. Not while a finger has the box: the canvas is ahead then.
    func show() {
        guard gesture == nil, let canvas, let owner else { return }
        let marks = owner.region.map { [CanvasMark(id: id, shape: .rectangle, points: $0.canvasBox)] } ?? []
        if canvas.marks != marks { canvas.marks = marks }
        let selection = owner.holdsBox ? marks.first?.id : nil
        if canvas.selection != selection { canvas.selection = selection }
        if canvas.boxesMoveByInside != owner.adjustsBox { canvas.boxesMoveByInside = owner.adjustsBox }
        if canvas.tool != tool { canvas.tool = tool }
    }

    /// The box under the finger, at each of its places; nil once there is none.
    func follow(_ live: CanvasMark?) {
        guard let live, live.shape == .rectangle else {
            // Lifted, and `take` has it already; or the system or a second finger took the touch away, and nothing of it stays.
            if gesture != nil { letGo() }
            return
        }
        guard let canvas, let owner else { return }
        // The Pencil took the box out of a palm's hold: what the palm did is no step, and the Pencil begins anew.
        if canvas.touch.contact?.id != hand { letGo() }
        hand = canvas.touch.contact?.id
        if gesture == nil {
            let before = canvas.marks.first { $0.id == live.id }
            // A touch that rests has drawn no box yet, and has moved none.
            guard before.map({ $0.bounds != live.bounds }) ?? (max(live.bounds.width, live.bounds.height) * canvas.geometry.pointsPerPixel >= Self.leastBox) else { return }
            owner.takesBox()
            gesture = Owner.Gesture(start: before == nil ? nil : owner.region, box: live.points)
        }
        propose(live)
    }

    /// In points on screen, as the canvas tells a drag from a tap.
    private static var leastBox: CGFloat { 4 }

    private func propose(_ box: CanvasMark) {
        guard let gesture, let owner, let image = owner.image, let region = gesture.region(of: box.points, width: image.width, height: image.height),
              region != owner.region else { return }
        owner.drag(to: region)
    }

    /// Gives up a gesture that was not finished; what it did is taken back.
    func letGo() {
        guard gesture != nil else { return }
        gesture = nil
        owner?.cancelDrag()
        // The rest of a cancelled drag is ignored until its end, and there is no rest.
        owner?.endDrag()
        owner?.refresh()
    }

    /// The canvas has changed the box: a finger lifted, or a key or VoiceOver moved it.
    private func take(_ change: CanvasChange) {
        guard let owner else { return }
        if case .added(let mark) = change, mark.shape != .rectangle {
            owner.refresh()
            return owner.took(mark)
        }
        owner.takesBox()
        switch change {
        case .added(let box):
            finish(box) { owner.commit($0, .draw) }
            id = box.id
        case .changed(let old, let box):
            // A held key is one step.
            finish(box) { owner.commit($0, old.bounds.size == box.bounds.size ? .nudge : .resize) }
        case .removed:
            gesture = nil
            owner.commit(nil, .clear)
        }
        owner.refresh()
    }

    /// Ends the drag with the box as it was left, or makes the change at once where no drag was seen.
    private func finish(_ box: CanvasMark, commit: (PixelCrop) -> Void) {
        if gesture != nil {
            propose(box)
            gesture = nil
            owner?.endDrag()
        } else if let owner, let image = owner.image,
                  let region = Owner.Gesture(start: owner.region, box: box.points).region(of: box.points, width: image.width, height: image.height),
                  region != owner.region {
            commit(region)
        }
    }
}
