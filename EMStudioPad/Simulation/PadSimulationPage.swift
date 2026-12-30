//
//  PadSimulationPage.swift
//  Role: one open simulation on iPad: the shared Simulation document (its crystal, specimen, optics and STEM run, as on the Mac), the item its
//        STEM image is kept in, and each setting as a step of the window's undo, on the document's own recorders (the Mac's). Every number is the document's.
//

import CoreGraphics
import FormatoCore
import Foundation
import ImagoCore
import Observation
import ShellControls
import ShellUndo
import TEMBase
import TEMCore
import TEMSession

@Observable
final class PadSimulationPage: Identifiable {
    let item: OpenItem
    /// The STEM image, an item of its own as on the Mac: the picture's display settings and its export are those of any image.
    let picture: OpenItem
    let name: String
    let pictureZoom = PaneZoomModel()
    /// The detector's picture does not zoom.
    let dialZoom = PaneZoomModel()
    /// The atom columns drawn over the image too, not only before there is one.
    var showsColumns = false
    /// Stop was pressed and the round under way is still going.
    private(set) var isStopping = false
    /// Why the last setting was not taken; nil once the person goes on.
    private(set) var refusal: Refusal?
    struct Refusal: Equatable { let title, reason: String }

    @ObservationIgnored private weak var room: PadSimulations?
    /// What the run going is of.
    @ObservationIgnored private var runKey: STEMModel.RunKey?
    @ObservationIgnored private var runNumber = 0
    @ObservationIgnored private var kept: (inputs: FieldInputs, field: STEMField?)?

    init(item: OpenItem, picture: OpenItem, name: String, room: PadSimulations) {
        self.item = item
        self.picture = picture
        self.name = name
        self.room = room
    }

    nonisolated var id: UUID { item.id }

    var document: STEMDocument { item.stemDocument }
    var stem: STEMModel { item.stem }
    private var undoManager: UndoManager? { room?.undoManager }

    /// A new simulation of `crystal`, its atoms vibrating by `sigmas` (Å along each axis, by atomic number). A corrected probe: at 20 mrad the
    /// lens errors of an uncorrected one would blur the atoms.
    func start(with crystal: PhaseCrystal, sigmas: [Int: Double]) {
        item.diffraction.setCrystal(.phase(crystal))
        item.lens.setVoltage(kV: 200)
        item.multislice.changeOptics { $0.csMM = 0 }
        item.multislice.setThermal(HRTEMThermal(sigmas: sigmas))
        stem.changeSettings { $0.semiangleMrad = 20 }
    }

    // MARK: The run

    var hasImage: Bool { stem.scan.map { !$0.isEmpty } ?? false }

    func press(_ verb: STEMReport.Verb) {
        guard verb != .stop else { return stop() }
        // A button does not end the typing in a field, so its number is taken here. One that is refused starts nothing, and one that makes
        // the stopped run another run doesn't throw that away under the word Continue: the line then offers Compute Image.
        goOn()
        PendingEdits.commitAll()
        guard refusal == nil, verb != .resume || document.report().verb == .resume else { return }
        compute()
    }

    private func compute() {
        guard !stem.isRunning, case .success(let run) = document.run() else { return }
        runNumber += 1
        let number = runNumber
        runKey = run.key
        isStopping = false
        let document = document
        Task { [weak self] in
            await document.simulate {
                self?.refresh()
                self?.room?.keepAwake()
            }
            // Not in the guard below: the page may be closed.
            defer { self?.room?.keepAwake() }
            // The next run may have begun meanwhile.
            guard let self, self.runNumber == number else { return }
            self.isStopping = false
            self.runKey = nil
        }
    }

    /// The run ends after the round under way, and Continue goes on from there.
    func stop() {
        guard stem.isRunning, !isStopping else { return }
        isStopping = true
        stem.stop()
    }

    /// Puts the image of the run and the ring now into the picture's item.
    func refresh() {
        guard let image = document.picture(name: name + " STEM") else { return }
        let canvas = ImageFileReading.canvas(for: image)
        room?.items.showComputed(picture, OpenedImage(image: image, canvas: canvas, metadata: AcquisitionMetadata(), url: picture.url,
                                                        thumbnail: canvas.thumbnail(maxSide: Thumbnail.defaultMaxSide), bookmark: nil))
    }

    // MARK: Steps

    /// The person goes on: what was refused is answered.
    func goOn() { refusal = nil }

    /// A setting of the STEM image (the probe, the detector), as one step.
    func setScan(_ name: UndoName, _ body: (STEMModel) -> Void) {
        goOn()
        stem.steps.perform(name, in: undoManager, body)
        settle()
    }

    /// The specimen's thickness, as one step.
    func setSpecimen(_ name: UndoName, _ body: (SimulationModel) -> Void) {
        goOn()
        item.multislice.steps.perform(name, in: undoManager, body)
        settle()
    }

    /// The microscope (voltage, aberration, vibrations), as one step.
    func setLens(_ name: UndoName, _ body: (SimulationLens) -> Void) {
        goOn()
        item.lens.steps.perform(name, in: undoManager, body)
        settle()
    }

    /// The direction of view, as one step of the crystal's.
    func setDirection(_ axis: SIMD3<Int>) {
        goOn()
        item.diffraction.steps.perform(.changeBeamDirection, in: undoManager) { $0.setZoneAxis(axis) }
        settle()
    }

    /// Whether a typed number is in its range; if not, the line says the range.
    func takes(_ value: Double, in range: ClosedRange<Double>, _ unit: String) -> Bool {
        if value.isFinite, range.contains(value) { return true }
        func n(_ v: Double) -> String { UnitDisplay.number(v, digits: 4) }
        refusal = Refusal(title: "\(n(value)) \(unit) was not taken", reason: "It must be \(n(range.lowerBound)) to \(n(range.upperBound)) \(unit).")
        return false
    }

    func setBand(_ band: STEMBand) {
        setScan(.changeDetectorBand) { if !$0.setBand(band) { refuseBand() } }
    }

    private func refuseBand() {
        refusal = Refusal(title: "The ring was not taken",
                          reason: "Its outer angle must be larger than the inner one, up to \(UnitDisplay.number(stem.settings.collectMrad, digits: 3)) mrad.")
    }

    /// One position of a finger that moves the ring; `endDrag` makes the way one step.
    func dragBand(_ band: STEMBand) {
        guard band != stem.band else { return }
        goOn()
        stem.steps.drag(.changeDetectorBand, in: undoManager) { $0.setBand(band) }
        refresh()
    }

    func endDrag() { stem.steps.endDrag() }

    /// The image follows a setting. A run of other settings ends; its picture stays and is said to be of those. Settings that are those of
    /// the run before show it again.
    func settle() {
        if stem.isRunning, let runKey {
            if case .success(let now) = document.run(), now.key == runKey {} else { stop() }
        }
        document.takeKept()
        refresh()
    }

    // MARK: What is read

    /// What the atom columns depend on.
    private struct FieldInputs: Equatable {
        let zoneAxis: SIMD3<Int>
        let thicknessNM: Double
        let beamKV: Double?
        let optics: HRTEMOptics
        let thermal: HRTEMThermal?
        let settings: STEMSettings
    }

    /// The atom columns on the picture the settings now give. Kept, for a pinch draws them again and again.
    var field: STEMField? {
        let inputs = FieldInputs(zoneAxis: item.diffraction.simulation.zoneAxis, thicknessNM: item.multislice.thicknessNM,
                                 beamKV: item.diffraction.typedBeamKV, optics: item.multislice.optics, thermal: item.multislice.thermal,
                                 settings: stem.settings)
        if let kept, kept.inputs == inputs { return kept.field }
        let field = document.field()
        kept = (inputs, field)
        return field
    }

    /// Whether the columns of the settings now belong on the image shown: it is of the same run.
    var fieldFitsImage: Bool {
        guard case .success(let run) = document.run() else { return false }
        return stem.holds(run.key)
    }

    /// Width and height of the main picture in pixels: the image's, before one the coming one's.
    var size: CGSize {
        if hasImage, let image = picture.session.image { return CGSize(width: image.width, height: image.height) }
        return field.map { CGSize(width: $0.width, height: $0.height) } ?? CGSize(width: 1, height: 1)
    }

    /// nm for one pixel across.
    var scale: Double? { hasImage ? picture.session.image?.x?.scale : field?.scale.x }

    /// Where the ring stands is the edge of what the run collected, whichever is less.
    func dial(side: Double) -> STEMDial { STEMDial(collectedMrad: min(stem.collectedMrad, stem.settings.collectMrad), side: side) }
}
