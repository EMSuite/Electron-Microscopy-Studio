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
nonisolated enum PadPatternStep: String, CaseIterable { case calibrate = "Calibrate", index = "Index", tiltPlan = "Tilt Plan", powder = "Powder", thickness = "Thickness" }

@Observable
final class PadPatternPage: Identifiable {
    let item: OpenItem
    let canvas: CanvasModel
    /// The picture's size as this page draws it, in pixels.
    @ObservationIgnored let size: CGSize
    @ObservationIgnored private weak var room: PadImages?

    private(set) var ring: RingInHand
    /// Each pattern keeps its step while it is open.
    var step = PadPatternStep.calibrate {
        didSet {
            guard step != oldValue else { return }
            tool = .adjust
            cancelCalibrating()
            goOn()
            if step == .powder { openPowder() }
            refresh()
        }
    }
    /// The other pattern the tilt axis is calibrated from.
    var tiltPartnerID: OpenItem.ID?
    /// The calculated peak picked in Powder.
    var powderPeakID: PowderRow.ID? {
        guard let pickedPeak, pickedPeak.setup == item.diffractionPowder.setup, pickedPeak.crystal == analysis.crystal else { return nil }
        return pickedPeak.id
    }
    /// A peak is numbered within its pattern: with another setup or crystal the number is another peak's.
    private var pickedPeak: (id: PowderRow.ID, setup: DiffractionPowder.Setup, crystal: DiffractionCrystal)?
    @ObservationIgnored private var hasOpenedPowder = false
    /// The Materials Project's candidates for Find Phases.
    @ObservationIgnored let phaseSearch = MaterialsProjectPhaseSearch()
    /// The standard's ring is being picked: the bottom line's button calibrates.
    var isCalibrating: Bool { standardBefore != nil }
    /// The standard and its ring as they were when Calibrate opened.
    private var standardBefore: (standard: StandardCrystal, familyIndex: Int)?

    func beginCalibrating() {
        tool = .adjust
        view.selection = nil
        goOn()
        standardBefore = (analysis.standard, analysis.familyIndex)
        refresh()
    }

    /// Leaves Calibrate as it was entered: no fit lands later, and the rows are compared with the standard they were.
    func cancelCalibrating() {
        guard let before = standardBefore else { return }
        standardBefore = nil
        analysis.stop()
        goOn()
        guard analysis.standard.name != before.standard.name || analysis.familyIndex != before.familyIndex else { return }
        set(.changeStandard) {
            $0.setStandard(before.standard)
            $0.familyIndex = before.familyIndex
        }
    }

    /// Why the last step was not taken; nil once the person goes on.
    private(set) var refusal: Refusal?
    struct Refusal: Equatable { let title, reason: String }
    var tool = PadPatternTool.adjust {
        didSet {
            guard tool != oldValue else { return }
            canvas.tool = tool == .spot ? .spot : nil
            // Calibrate works on the ring, which rests while spots are placed.
            if tool == .adjust { select(nil) } else { cancelCalibrating() }
            goOn()
            refresh()
        }
    }

    /// The frame of a stack each ring and spot was measured on.
    private var frames: [UUID: Int] = [:]
    @ObservationIgnored private let ringID = UUID()
    @ObservationIgnored private lazy var rings = UndoRecorder<PadPatternPage, ValueChange<RingInHand>>(
        self, read: { $0.ring }, write: { page, ring, _ in page.ring = ring })

    init(item: OpenItem, image: CalibratedImage, room: PadImages) {
        self.item = item
        self.room = room
        size = CGSize(width: image.width, height: image.height)
        canvas = CanvasModel(image: size)
        ring = RingInHand(in: size)
        canvas.onChange = { [weak self] in self?.take($0) }
        rings.onOutcome = { page, outcome in
            page.room?.show(page.item.id, asPattern: true)
            page.room?.comeForward()
            page.stepped(outcome)
        }
        analysis.bind(image)
        refresh()
    }

    nonisolated var id: UUID { item.id }

    var analysis: DiffractionAnalysis { item.diffraction }
    var view: DiffractionViewState { item.diffractionView }
    var image: CalibratedImage? { item.session.image }
    private var undoManager: UndoManager? { room?.undoManager }
    var stepsUndoManager: UndoManager? { undoManager }

    /// Draws the pattern and looks for the beam, once each.
    func show() async {
        guard let image else { return }
        analysis.bind(image)
        analysis.findCentreOnOpen(image)
        openLit()
        await view.show(image: image, generation: item.session.generation, analysis: analysis)
    }

    /// On the Mac's automatic window a strong beam leaves faint rings black, and here the ring is dragged by eye onto them: a measured pattern
    /// opens on its 1st to 99th percentile. Once: the person goes on from there. Display only.
    private func openLit() {
        guard view.presentation.defaultQuantiles == DiffractionViewState.automaticWindow else { return }
        view.presentation.defaultQuantiles = 0.01 ... 0.99
    }

    // MARK: The canvas

    /// The canvas shows the ring and the spots again, and what is selected.
    func refresh() {
        // Index shows its spots itself: on the canvas a finger could drag one off its place, and it would lose its intensity.
        guard step == .calibrate else {
            if !canvas.marks.isEmpty { canvas.marks = [] }
            return
        }
        var marks: [CanvasMark] = []
        // With Spot in hand the ring rests: its line would be one more mark among the spots.
        if tool == .adjust, let centre { marks.append(CanvasMark(id: ringID, shape: .line, points: [centre, ring.point(about: centre)])) }
        for spot in analysis.spots {
            let row = spot.row ?? spot.clickRow, column = spot.column ?? spot.clickColumn
            marks.append(CanvasMark(id: spot.id, shape: .spot, points: [PictureCorner.canvasPoint(ImagePoint(x: column, y: row))]))
        }
        if canvas.marks != marks { canvas.marks = marks }
        let isSpot = analysis.spots.contains { $0.id == view.selection }
        let selection = isSpot ? view.selection : tool == .adjust ? ringID : nil
        if canvas.selection != selection { canvas.selection = selection }
    }

    private var centre: CGPoint? { analysis.centre.map { PictureCorner.canvasPoint(ImagePoint(x: $0.column, y: $0.row)) } }

    /// The ring as it is drawn now, under the finger too: its centre as the canvas counts it, and its radius.
    var shownRing: (centre: CGPoint, ring: RingInHand)? {
        guard let centre else { return nil }
        guard let live = canvas.touch.live, live.id == ringID else { return (centre, ring) }
        let moved = ring.following(live.points, from: [centre, ring.point(about: centre)])
        return (moved.centre, moved.ring)
    }

    func isRing(_ mark: CanvasMark) -> Bool { mark.id == ringID }

    /// A touch on the canvas selected a spot, the ring or nothing.
    func touched(_ id: CanvasMark.ID?) {
        guard step == .calibrate else { return }
        let spot = analysis.spots.contains { $0.id == id } ? id : nil
        // The ring has no row: it stays in hand while a fitted ring's row is selected.
        if spot != nil || analysis.spots.contains(where: { $0.id == view.selection }) { select(spot) } else { refresh() }
    }

    /// Selects a ring's or a spot's row; nil selects none.
    func select(_ id: UUID?) {
        if view.selection != id { view.selection = id; goOn() }
        refresh()
    }

    func selectZoneAxis(_ uvw: SIMD3<Int>?) {
        goOn()
        item.diffractionHolder.selected = uvw
    }

    func selectPowderPeak(_ id: PowderRow.ID?) {
        goOn()
        pickedPeak = id.map { ($0, item.diffractionPowder.setup, analysis.crystal) }
    }

    /// The Mac's section starts on X-rays. Here the step begins with the pattern's own rings, unless its powder pattern was set up before.
    private func openPowder() {
        // Not before the kept setup is back: one made here would stand in its way.
        guard !hasOpenedPowder, room?.work.restoring.contains(.image(item.id)) != true else { return }
        hasOpenedPowder = true
        if item.diffractionPowder.work == nil { item.diffractionPowder.setKind(.rings) }
    }

    func refuse(_ title: String, _ reason: String) { refusal = Refusal(title: title, reason: reason) }

    /// The person goes on: what was refused is answered.
    func goOn() { refusal = nil }

    /// A step was undone or redone, or no longer fitted. What it ended is said.
    /// - Parameter shown: The step it was made in; unseen, an undo looks like none.
    func stepped(_ outcome: UndoOutcome, in shown: PadPatternStep? = nil) {
        // Not out of a calibration: leaving that is a step itself.
        if let shown, !isCalibrating { step = shown }
        goOn()
        if !outcome.ran {
            refusal = Refusal(title: outcome.direction == .undo ? "Not undone" : "Not redone", reason: "\(outcome.name.text) no longer fits what is there now.")
        } else if analysis.stoppedByUndo.contains(.ringFitStopped) {
            refusal = Refusal(title: "The ring fit stopped", reason: "An undo or redo changed what it works from.")
        } else if analysis.stoppedByUndo.contains(.indexStopped) {
            refusal = Refusal(title: "Index stopped", reason: "An undo or redo changed what it works from.")
        }
        refresh()
    }

    /// The frames other than the one shown that rings or spots were measured on, counted from 1.
    var otherFrames: [Int] { Set(rows.compactMap { frames[$0.id] }).subtracting([item.frame]).map { $0 + 1 }.sorted() }

    /// The work kept with the file is back: its rings and spots were fitted again on the frame shown.
    func cameBack() {
        noteFrames()
        if step == .powder { openPowder() }
    }

    func noteFrames() { noteFrames(on: item.frame) }

    func noteFrames(on frame: Int) {
        for row in rows where frames[row.id] == nil { frames[row.id] = frame }
    }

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
        let (moved, centre) = ring.following(to.points, from: from.points)
        view.selection = nil
        guard centre != from.points[0] else {
            return rings.perform(UndoName.move(.calibrationRing), in: undoManager) { $0.ring = moved }
        }
        // One drag is one undo, though it moves the centre and the ring.
        undoManager?.beginUndoGrouping()
        defer { undoManager?.endUndoGrouping() }
        rings.perform(UndoName.move(.calibrationRing), in: undoManager) { $0.ring = moved }
        let onImage = PictureCorner.imagePoint(centre)
        analysis.steps.perform(.changeCentre, in: undoManager) { $0.setCentre(row: onImage.y, column: onImage.x) }
    }

    func setReach(_ reach: Double) {
        // The button that fits comes back with the ring in hand, after a refusal too.
        view.selection = nil
        goOn()
        rings.nudge(UndoName.change(.calibrationRing), in: undoManager) { $0.ring.reach = reach }
        refresh()
    }

    func setRadius(_ radius: Double) {
        view.selection = nil
        goOn()
        rings.nudge(UndoName.change(.calibrationRing), in: undoManager) {
            $0.ring.radius = radius
            if let centre = $0.centre { $0.ring = $0.ring.reachable(about: centre, in: $0.size) }
        }
        refresh()
    }

    /// The spot nearest to the touch, by the analysis's own fit of its centre. One that is listed already is selected.
    private func addSpot(at point: CGPoint) {
        guard let image else { return }
        let onImage = PictureCorner.imagePoint(point)
        if let found = DiffractionCompute.refineSpot(in: image, row: onImage.y, column: onImage.x),
           let listed = analysis.spots.first(where: { hypot(($0.row ?? .infinity) - found.row, ($0.column ?? .infinity) - found.column) < 1 }) {
            view.selection = listed.id
            return
        }
        analysis.steps.perform(.addSpot, in: undoManager) { $0.addSpot(image: image, row: onImage.y, column: onImage.x) }
        view.selection = analysis.lastAdded
        noteFrames()
    }

    private func moveSpot(_ id: UUID, to point: CGPoint) {
        guard let image else { return }
        let onImage = PictureCorner.imagePoint(point)
        analysis.steps.perform(UndoName.move(.spot), in: undoManager) {
            $0.remove(id)
            $0.addSpot(image: image, row: onImage.y, column: onImage.x)
        }
        view.selection = analysis.lastAdded
        noteFrames()
    }

    func remove(_ id: UUID) {
        goOn()
        analysis.remove(id, undoManager: undoManager)
        if view.selection == id { view.selection = nil }
        refresh()
    }

    func removeAll() {
        goOn()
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
        let annulus = ring.annulus, families = analysis.standardFamilies()
        view.setAnnulus(inner: annulus.inner, outer: annulus.outer)
        let family = isCalibrating && families.indices.contains(analysis.familyIndex) ? families[analysis.familyIndex].family : nil
        guard !isCalibrating || family != nil else { return }
        let before = Set(analysis.rings.map(\.id)), frame = item.frame
        let running = analysis.fitRing(image: image, inner: annulus.inner, outer: annulus.outer, calibrateOn: family, undoManager: undoManager)
        Task {
            await running?.value
            // Nil where the fit was stopped: the centre moved, a step was undone or Cancel pressed meanwhile. Then nothing is said.
            let landed = running == nil ? analysis.rings.last(where: \.isCalibrating) : analysis.rings.last { !before.contains($0.id) }
            refusal = analysis.failure.map { Refusal(title: family == nil ? "No ring fitted" : "Not calibrated", reason: $0) }
            if let landed {
                view.selection = landed.id
                frames[landed.id] = frame
                if family != nil, refusal == nil { standardBefore = nil }
            }
            refresh()
        }
    }

    /// Types the size of a pixel, Å⁻¹.
    func setPixelSize(_ deltaQ: Double) {
        guard deltaQ > 0 else { return refusal = Refusal(title: "Pixel size not set", reason: "It must be more than zero.") }
        set(.changeDeltaQ) { $0.typedDeltaQ = deltaQ }
    }

    func setVoltage(_ kV: Double) {
        guard kV > 0 else { return refusal = Refusal(title: "Voltage not set", reason: "It must be more than zero.") }
        set(.changeVoltage) { $0.typedBeamKV = kV }
    }

    /// The crystal Index and the readout compare with.
    func use(_ crystal: DiffractionCrystal) {
        goOn()
        view.selection = nil
        analysis.show(crystal, undoManager: undoManager)
        refresh()
    }

    /// Steps made one right after the other are one undo.
    func selectSolution(_ index: Int) {
        guard analysis.solutions.indices.contains(index) else { return }
        goOn()
        analysis.steps.nudge(.changeSolution, in: undoManager) { $0.selectSolution(index) }
    }

    func stopFinding() {
        item.diffractionPhases.stop()
        phaseSearch.stop()
    }

    func setCentre(row: Double, column: Double) { set(.changeCentre) { $0.setCentre(row: row, column: column) } }

    /// Takes the pattern's steps off the window's list. For one that closes.
    func forgetSteps() {
        stopFinding()
        rings.forget()
        undoManager?.removeAllActions(withTarget: self)
    }

    // MARK: What is read

    var calibration: DiffractionCalibration? { image.flatMap { analysis.calibration(for: $0) } }
    var rows: [DiffractionReadoutRow] { image.map { analysis.readout(image: $0) } ?? [] }
    var selected: DiffractionReadoutRow? { rows.first { $0.id == view.selection } }

    /// Whether a ring that calibrated still gives the scale: it may have been removed since.
    func isScale(_ calibrated: Bool) -> Bool { calibrated && analysis.ringCalibrationExists }

    /// Whether the rows are compared with a crystal the person chose: a standard is one once a ring was calibrated on it.
    var expects: Bool { analysis.familiesNameThePattern }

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
        // Index finds dozens, and their words would cover the pattern: those have theirs while selected, as on the Mac.
        if mark.id != view.selection, analysis.spots.contains(where: { $0.id == mark.id && $0.intensity != nil }) { return nil }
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
    /// What stands in the place of a listed ring where there is none.
    static func unlisted(_ row: DiffractionReadoutRow) -> String {
        switch row.verdict {
        case "ambiguous": "Several fit"
        case "beyondKMax": "Past the list"
        case "noneWithinTolerance": "None fits"
        default: row.verdictWords.uppercasedFirst
        }
    }
    static func difference(_ row: DiffractionReadoutRow) -> String? {
        row.deltaPercent.map { ($0 > 0 ? "+" : "") + UnitDisplay.fixed($0, places: 2) + " %" }
    }
    static func name(_ row: DiffractionReadoutRow) -> String { "\(row.kind == .ring ? "Ring" : "Spot") \(row.number)" }
}
