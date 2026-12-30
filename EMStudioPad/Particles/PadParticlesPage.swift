//
//  PadParticlesPage.swift
//  Role: the Particles step of one open image on iPad: the shared `ParticleAnalysis` (the Mac's settings, run and report) with the canvas a
//        finger works on. The canvas holds the region's box only; a thousand outlines are drawn over the picture, and a touch finds its particle.
//

import CoreGraphics
import Foundation
import ImagoCore
import ShellCanvas
import ShellControls
import ShellUndo
import TEMCore
import TEMSession

@Observable
final class PadParticlesPage: PadRegionOwner {
    typealias Gesture = ParticleBoxGesture

    let item: OpenItem
    var tool = PadParticlesTool.select {
        didSet {
            guard tool != oldValue else { return }
            goOn()
            refresh()
        }
    }
    /// The table's order and which rows it has.
    var order = ParticleOrder.number
    var showsCountedOnly = false
    /// The particle under the finger, which lifting selects.
    private(set) var pointed: Int32?
    /// Why an undo changed nothing; nil once the person goes on.
    private(set) var notice: String?

    @ObservationIgnored private let window: () -> UndoManager?
    @ObservationIgnored private let box: PadRegionBox<PadParticlesPage>
    @ObservationIgnored private var held: (key: RowsKey, rows: [ParticleRow])?

    /// - Parameters:
    ///   - zoom: The one of the image in the Measure step: the place looked at stays when the step changes.
    ///   - window: The undo manager of the window the step stands in.
    ///   - comeBack: Brings the image and this step on screen: an undo from elsewhere would happen unseen.
    init(item: OpenItem, zoom: PaneZoomModel, window: @escaping () -> UndoManager?, comeBack: @escaping () -> Void) {
        self.item = item
        self.window = window
        box = PadRegionBox(zoom: zoom, isSquare: false)
        analysis.steps.onOutcome = { [weak self] _, outcome in
            comeBack()
            self?.notice = outcome.ran ? nil : outcome.sentence
            self?.refresh()
        }
    }

    var analysis: ParticleAnalysis { item.particles }
    var image: CalibratedImage? { item.session.image }
    var undoManager: UndoManager? { window() }
    /// The unit the lengths are said in; pixels for an image without a scale.
    var scale: ParticleScale? { image.map { ParticleCompute.scale(of: $0).forReading } }

    // MARK: The canvas

    var canvas: CanvasModel {
        box.canvas(size: CGSize(width: item.presentation.canvas?.width ?? 1, height: item.presentation.canvas?.height ?? 1), of: self)
    }

    func refresh() { box.show() }

    /// The Pencil's double tap or squeeze put the canvas's tool down or took another one up.
    func followCanvas() {
        guard let canvas = box.canvas, canvas.tool != box.tool else { return }
        tool = switch canvas.tool {
        case .spot: .select
        // The tool before the box was drawn is the Region tool itself: the other one is meant.
        case .rectangle: tool == .region ? .select : .region
        default: .pan
        }
        refresh()
    }

    func goOn() { notice = nil }

    /// The step left the screen: a drag it began has no end there.
    func leave() {
        box.letGo()
        pointed = nil
    }

    // MARK: The region

    /// One that covers the whole image is none.
    var region: PixelCrop? { image.flatMap { ParticleRegion.clamped(analysis.settings.region, width: $0.width, height: $0.height) } }
    var adjustsBox: Bool { tool == .region }
    /// Its corners would lie over the particles that are to be touched.
    var holdsBox: Bool { adjustsBox }
    var otherShape: CanvasShape? { tool == .select ? .spot : nil }

    func takesBox() { goOn() }

    /// What the finger does at each of its places: the box, or the particle under it.
    func follow(_ live: CanvasMark?) {
        box.follow(live)
        let under = live?.shape == .spot ? live?.points.first.flatMap(particle(at:)) : nil
        if pointed != under { pointed = under }
    }

    func drag(to region: PixelCrop) { analysis.dragBox(to: region, undoManager: undoManager) }

    func endDrag() { analysis.steps.endDrag() }

    func cancelDrag() { analysis.steps.cancelDrag() }

    func commit(_ region: PixelCrop?, _ change: PadRegionChange) {
        switch change {
        case .draw: analysis.change(.drawRegion, undoManager: undoManager) { $0.region = region }
        case .resize: analysis.change(.resizeRegion, undoManager: undoManager) { $0.region = region }
        case .clear: useWholeImage()
        case .nudge: analysis.adjust(.moveRegion, undoManager: undoManager) { $0.region = region }
        }
    }

    func useWholeImage() {
        goOn()
        analysis.useWholeImage(undoManager: undoManager)
        refresh()
    }

    // MARK: Particles

    /// Why the particles cannot be looked for now; nil when they can.
    var blocker: String? {
        if analysis.isComputing { return "The particles are being looked for." }
        if image == nil { return "The image is being read." }
        if item.isChangingDatabar { return "The picture is being made with its databar switched." }
        return levels == nil ? "The image has one value everywhere, or none." : nil
    }

    /// The values the threshold's level lies between; nil where there is nothing to tell apart.
    var levels: ClosedRange<Double>? {
        item.presentation.canvas?.rawRange.flatMap { $0.upperBound > $0.lowerBound ? Double($0.lowerBound)...Double($0.upperBound) : nil }
    }

    func find() {
        // A number half typed is one to look with.
        PendingEdits.commitAll()
        goOn()
        guard blocker == nil, let image else { return }
        analysis.analyse(image: image, databarRows: item.databarRowsLeftOut)
    }

    func change(_ name: UndoName, _ edit: (inout ParticleSettings) -> Void) {
        goOn()
        analysis.change(name, undoManager: undoManager, edit)
    }

    /// The values a slider runs through are one step.
    func adjust(_ name: UndoName, _ edit: (inout ParticleSettings) -> Void) {
        goOn()
        analysis.adjust(name, undoManager: undoManager, edit)
    }

    /// The report whose outlines are on the picture.
    var outlined: ParticleReport? { analysis.showsObjects ? analysis.report : nil }

    /// How near a touch selects a particle instead of none, in points.
    private static let reach: CGFloat = 14

    private func particle(at point: CGPoint) -> Int32? {
        outlined?.object(at: point, reach: Self.reach / max(canvas.geometry.pointsPerPixel, .leastNonzeroMagnitude))?.id
    }

    func took(_ mark: CanvasMark) {
        guard outlined != nil, let point = mark.points.first else { return }
        goOn()
        let id = particle(at: point)
        // A second touch on the same one lets it go.
        analysis.selectedLabel = id == analysis.selectedLabel ? nil : id
    }

    func select(_ row: ParticleRow) {
        goOn()
        analysis.selectedLabel = analysis.selectedLabel == row.id ? nil : row.id
    }

    /// What the person did last: the bottom line's word on an export is over then.
    struct Occasion: Equatable {
        let settings: ParticleSettings
        let selected: Int32?
        let isComputing: Bool
        let tool: PadParticlesTool
    }

    var occasion: Occasion { Occasion(settings: analysis.settings, selected: analysis.selectedLabel, isComputing: analysis.isComputing, tool: tool) }

    // MARK: The table

    private nonisolated struct RowsKey: Equatable {
        let objects: [ParticleObject]
        let scale: ParticleScale
        let order: ParticleOrder
        let countedOnly: Bool
    }

    /// Made once for its objects and its order, not again at every selection.
    var rows: [ParticleRow] {
        guard let report = analysis.report, let scale else { return [] }
        let key = RowsKey(objects: report.objects, scale: scale, order: order, countedOnly: showsCountedOnly)
        if let held, held.key == key { return held.rows }
        let rows = order.rows(report, scale: scale, countedOnly: showsCountedOnly)
        held = (key, rows)
        return rows
    }
}

/// The step's tools: a finger touches a particle, works on the region's box, or moves the picture.
nonisolated enum PadParticlesTool: String, CaseIterable, Identifiable {
    case select, region, pan

    var id: String { rawValue }
}
