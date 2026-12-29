//
//  PadPatternPage.swift
//  Role: one open diffraction pattern on iPad: the shared `OpenItem` with its `DiffractionAnalysis` (centre, scale, rings, spots, as on the
//        Mac), the canvas a finger works on, and the ring it drags. Every number is the analysis's.
//
//  The canvas has no ring of its own yet: the ring is a line on it from the pattern's centre to a point of the ring, so both can be taken
//  hold of at once, and the picture draws the circle through that point.
//

import CoreGraphics
import Foundation
import ImagoCore
import ShellCanvas
import ShellControls
import ShellUndo
import TEMBase
import TEMCore
import TEMSession

nonisolated enum PadPatternTool: String, CaseIterable { case adjust, spot }

@Observable
final class PadPatternPage: Identifiable {
    let item: OpenItem
    let canvas: CanvasModel
    /// The picture's size as this page draws it, in pixels.
    @ObservationIgnored let size: CGSize
    @ObservationIgnored private weak var room: PadImages?

    /// The ring about the centre, as the person set it: its radius in pixels, and where on it its handle stands.
    nonisolated struct Ring: Equatable {
        var radius: Double
        /// From the picture's horizontal towards its lower edge, radians.
        var angle: Double
        /// How far to each side of the ring a fit looks, in pixels; nil: a twelfth of the radius.
        var reach: Double?
    }
    private(set) var ring: Ring
    /// The standard's ring is being picked: the bottom line's button calibrates.
    var isCalibrating = false

    func beginCalibrating() {
        tool = .adjust
        view.selection = nil
        goOn()
        isCalibrating = true
        refresh()
    }

    /// Why the last fit gave no ring or no scale; nil once the person goes on.
    private(set) var refusal: String?
    var tool = PadPatternTool.adjust {
        didSet {
            guard tool != oldValue else { return }
            canvas.tool = tool == .spot ? .spot : nil
            if tool == .adjust { select(nil) }
            goOn()
        }
    }

    @ObservationIgnored private var isLit = false
    @ObservationIgnored private let ringID = UUID()
    @ObservationIgnored private lazy var rings = UndoRecorder<PadPatternPage, ValueChange<Ring>>(
        self, read: { $0.ring }, write: { page, ring, _ in page.ring = ring })

    init(item: OpenItem, image: CalibratedImage, room: PadImages) {
        self.item = item
        self.room = room
        size = CGSize(width: image.width, height: image.height)
        canvas = CanvasModel(image: size)
        ring = Ring(radius: (Double(min(image.width, image.height)) / 5).rounded(), angle: .pi / 4)
        canvas.onChange = { [weak self] in self?.take($0) }
        rings.onOutcome = { page, _ in page.room?.show(page.item.id); page.refresh() }
        analysis.bind(image)
        refresh()
    }

    nonisolated var id: UUID { item.id }

    var analysis: DiffractionAnalysis { item.diffraction }
    var view: DiffractionViewState { item.diffractionView }
    var image: CalibratedImage? { item.session.image }
    private var undoManager: UndoManager? { room?.undoManager }

    /// Draws the pattern and looks for the beam, once each.
    func show() async {
        guard let image else { return }
        analysis.bind(image)
        analysis.findCentreOnOpen(image)
        await view.show(image: image, generation: item.session.generation, analysis: analysis)
        guard !Task.isCancelled, !isLit else { return }
        // Over the full range the beam takes the colours and the rings stay dark: a pattern opens lit, and the person goes on from there.
        isLit = true
        view.presentation.showMostValues()
        view.presentation.gamma = 2
    }

    // MARK: The canvas

    /// The canvas shows the ring and the spots again, and what is selected.
    func refresh() {
        var marks: [CanvasMark] = []
        if let centre { marks.append(CanvasMark(id: ringID, shape: .line, points: [centre, Self.edge(of: ring, about: centre)])) }
        for spot in analysis.spots {
            let row = spot.row ?? spot.clickRow, column = spot.column ?? spot.clickColumn
            marks.append(CanvasMark(id: spot.id, shape: .spot, points: [CGPoint(x: column + 0.5, y: row + 0.5)]))
        }
        if canvas.marks != marks { canvas.marks = marks }
        let isSpot = analysis.spots.contains { $0.id == view.selection }
        let selection = isSpot ? view.selection : tool == .adjust ? ringID : nil
        if canvas.selection != selection { canvas.selection = selection }
    }

    /// The canvas counts from the picture's corner, the analysis from the middle of the first pixel.
    private var centre: CGPoint? { analysis.centre.map { CGPoint(x: $0.column + 0.5, y: $0.row + 0.5) } }

    private static func edge(of ring: Ring, about centre: CGPoint) -> CGPoint {
        CGPoint(x: centre.x + ring.radius * cos(ring.angle), y: centre.y + ring.radius * sin(ring.angle))
    }

    /// The ring as it is drawn now, under the finger too: its centre as the canvas counts it, and its radius.
    var shownRing: (centre: CGPoint, ring: Ring)? {
        if let live = canvas.touch.live, live.id == ringID { return (live.points[0], ring(from: live)) }
        return centre.map { ($0, ring) }
    }

    private func ring(from mark: CanvasMark) -> Ring {
        let dx = mark.points[1].x - mark.points[0].x, dy = mark.points[1].y - mark.points[0].y
        // Under two pixels there is no ring, only the beam.
        return Ring(radius: max(hypot(dx, dy), 2), angle: atan2(dy, dx), reach: ring.reach)
    }

    /// The radii between which a fit looks for the ring, to a tenth of a pixel: what Settings says is what the fit reads.
    static func annulus(of ring: Ring) -> (inner: Double, outer: Double) {
        let reach = ring.reach ?? max(3, ring.radius / 12)
        return ((max(ring.radius - reach, 1) * 10).rounded() / 10, ((ring.radius + reach) * 10).rounded() / 10)
    }

    func isRing(_ mark: CanvasMark) -> Bool { mark.id == ringID }

    /// A touch on the canvas selected a spot, the ring or nothing.
    func touched(_ id: CanvasMark.ID?) {
        let spot = analysis.spots.contains { $0.id == id } ? id : nil
        // The ring has no row: it stays in hand while a fitted ring's row is selected.
        if spot != nil || analysis.spots.contains(where: { $0.id == view.selection }) { select(spot) } else { refresh() }
    }

    /// Selects a ring's or a spot's row; nil selects none.
    func select(_ id: UUID?) {
        if view.selection != id { view.selection = id; goOn() }
        refresh()
    }

    /// The person goes on: what was refused is answered.
    func goOn() { refusal = nil }

    // MARK: Steps

    private func take(_ change: CanvasChange) {
        goOn()
        switch change {
        case .added(let mark): addSpot(at: mark.points[0])
        case .changed(let from, let to) where to.id == ringID: moveRing(from: from, to: to)
        case .changed(_, let to): moveSpot(to.id, to: to.points[0])
        case .removed(let mark) where mark.id != ringID: remove(mark.id)
        case .removed: break
        }
        refresh()
    }

    private func moveRing(from: CanvasMark, to: CanvasMark) {
        let moved = ring(from: to), centre = to.points[0]
        view.selection = nil
        rings.perform(UndoName.move(.calibrationRing), in: undoManager) { $0.ring = moved }
        guard centre != from.points[0] else { return }
        analysis.steps.perform(.changeCentre, in: undoManager) { $0.setCentre(row: centre.y - 0.5, column: centre.x - 0.5) }
    }

    func setReach(_ reach: Double) {
        rings.nudge(UndoName.change(.calibrationRing), in: undoManager) { $0.ring.reach = reach }
    }

    /// The spot nearest to the touch, by the analysis's own fit of its centre.
    private func addSpot(at point: CGPoint) {
        guard let image else { return }
        analysis.steps.perform(.addSpot, in: undoManager) { $0.addSpot(image: image, row: point.y - 0.5, column: point.x - 0.5) }
        view.selection = analysis.lastAdded
    }

    private func moveSpot(_ id: UUID, to point: CGPoint) {
        guard let image else { return }
        analysis.steps.perform(UndoName.move(.spot), in: undoManager) {
            $0.remove(id)
            $0.addSpot(image: image, row: point.y - 0.5, column: point.x - 0.5)
        }
        view.selection = analysis.lastAdded
    }

    func remove(_ id: UUID) {
        analysis.remove(id, undoManager: undoManager)
        if view.selection == id { view.selection = nil }
        refresh()
    }

    func removeAll() {
        analysis.steps.perform(.removeAllMarks, in: undoManager) { $0.removeAll() }
        view.selection = nil
        refresh()
    }

    /// Any setting of the analysis, as one step.
    func set(_ name: UndoName, _ body: (DiffractionAnalysis) -> Void) {
        goOn()
        analysis.steps.perform(name, in: undoManager, body)
        refresh()
    }

    /// Fits the ring where it stands; in Calibrate the standard's ring picked sets the scale.
    func fit() {
        guard let image, !analysis.isFitting else { return }
        goOn()
        let annulus = Self.annulus(of: ring), families = analysis.standardFamilies()
        view.setAnnulus(inner: annulus.inner, outer: annulus.outer)
        let family = isCalibrating && families.indices.contains(analysis.familyIndex) ? families[analysis.familyIndex].family : nil
        guard !isCalibrating || family != nil else { return }
        let running = analysis.fitRing(image: image, inner: annulus.inner, outer: annulus.outer, calibrateOn: family, undoManager: undoManager)
        Task {
            await running?.value
            refusal = analysis.failure
            if let landed = running == nil ? analysis.rings.last(where: \.isCalibrating)?.id : analysis.lastAdded,
               analysis.rings.contains(where: { $0.id == landed }) {
                view.selection = landed
            }
            if family != nil, refusal == nil { isCalibrating = false }
            refresh()
        }
    }

    /// Takes the pattern's steps off the window's list. For one that closes.
    func forgetSteps() {
        rings.forget()
        undoManager?.removeAllActions(withTarget: self)
    }

    // MARK: What is read

    var calibration: DiffractionCalibration? { image.flatMap { analysis.calibration(for: $0) } }
    var rows: [DiffractionReadoutRow] { image.map { analysis.readout(image: $0) } ?? [] }
    var selected: DiffractionReadoutRow? { rows.first { $0.id == view.selection } }

    /// Whether the rows are compared with a crystal the person chose: a standard is one once a ring was calibrated on it.
    var expects: Bool { analysis.isCrystalChosen || analysis.ringCalibrationExists }

    /// The rings and spots as the Mac's CSV, with the methods record inside when the file can be read.
    var exportText: String? {
        guard let image, !rows.isEmpty else { return nil }
        let text = analysis.exportText(image: image)
        guard let source = ExportSnapshot.imageSource(of: item, image: image, software: ExportSnapshot.softwareName()) else { return text }
        let record = ExportMethods.diffractionRecord(app: ExportSnapshot.methodsApp(), source: source, header: analysis.exportHeader(image: image), rows: rows)
        return (try? ExportMethods.embedding(record, inText: text)) ?? text
    }

    /// The spacing the ring stands at, Å; nil without a scale.
    func spacing(of radius: Double) -> Double? {
        guard let q = calibration?.q(radius: radius), q.isFinite, q > 0 else { return nil }
        return 1 / q
    }

    /// The word beside a mark on the picture.
    func value(of mark: CanvasMark) -> String? {
        if isRing(mark) {
            let radius = Double(hypot(mark.points[1].x - mark.points[0].x, mark.points[1].y - mark.points[0].y))
            return spacing(of: radius).map(PadPatternFormat.spacing) ?? PadPatternFormat.radius(radius)
        }
        // While it is dragged, a spot has no fitted centre and so no number.
        guard canvas.touch.live?.id != mark.id, let row = rows.first(where: { $0.id == mark.id }) else { return nil }
        return row.d.map(PadPatternFormat.spacing) ?? row.radiusPx.map(PadPatternFormat.radius)
    }

    func spoken(_ mark: CanvasMark) -> String {
        (isRing(mark) ? "Ring in hand" : rows.first { $0.id == mark.id }.map(PadPatternFormat.name) ?? "Spot") + (value(of: mark).map { ", \($0)" } ?? "")
    }
}

/// The room's numbers in words, with the digits of the Mac's readout.
nonisolated enum PadPatternFormat {
    static func spacing(_ d: Double) -> String { "\(UnitDisplay.fixed(d, places: 3)) Å" }
    static func radius(_ r: Double) -> String { "\(UnitDisplay.fixed(r, places: 1)) px" }
    static func q(_ q: Double) -> String { "\(UnitDisplay.fixed(q, places: 4)) Å⁻¹" }
    static func scale(_ deltaQ: Double) -> String { "\(UnitDisplay.fixed(deltaQ, places: 5)) Å⁻¹ per pixel" }
    static func listed(_ row: DiffractionReadoutRow) -> String? {
        guard let family = row.family, let d = row.dListed else { return nil }
        return "\(family) \(spacing(d))"
    }
    static func difference(_ row: DiffractionReadoutRow) -> String? {
        row.deltaPercent.map { ($0 > 0 ? "+" : "") + UnitDisplay.fixed($0, places: 2) + " %" }
    }
    static func name(_ row: DiffractionReadoutRow) -> String { "\(row.kind == .ring ? "Ring" : "Spot") \(row.number)" }
}
