//
//  PadSimulationPage+Patterns.swift
//  Role: a simulation's crystal, spot pattern and CBED pattern on iPad: turning by touch, the fine tilt, and the CBED run. The orientation, the
//        spots and the patterns are the shared document's.
//

import DiffractoCore
import DiffractoGeometry
import Foundation
import ImagoCore
import ShellUndo
import simd
import TEMBase
import TEMCore
import TEMSession

extension PadSimulationPage {
    // MARK: The crystal

    /// A crystal was chosen in any of the ways there are.
    func crystalChanged() {
        isChoosing = false
        goOn()
        settle()
    }

    /// The crystal turned by touch. A drag comes to rest on a zone axis when it ends near one; a step of one degree does not.
    func turn(to view: simd_double3x3, isFinal: Bool, afterDrag: Bool) {
        guard let orientation = CrystalPaneModel.orientation(view: view) else { return }
        let analysis = item.diffraction, cell = analysis.crystal.structure.cell
        if afterDrag || !isFinal {
            let place = isFinal ? ZoneAxisSettling.settled(orientation, cell: cell) : orientation
            analysis.steps.drag(.turnCrystal, in: undoManager) { $0.turnByHand(to: place) }
            if isFinal { analysis.steps.endDrag() }
        } else {
            analysis.steps.nudge(.turnCrystal, in: undoManager) { $0.turnByHand(to: orientation) }
        }
        if isFinal { settle() }
    }

    /// One position of a finger on a pattern: `base` tilted as far as it has moved, down the rows and along the columns.
    func tilt(_ base: CrystalOrientation, by way: CGSize) {
        item.diffraction.steps.drag(.tiltSpots, in: undoManager) {
            $0.turnByHand(to: ZoneAxisOverlay.tilted(base, drag: SIMD2(way.height, way.width)))
        }
    }

    func endTilt(isTakenBack: Bool) {
        if isTakenBack { item.diffraction.steps.cancelDrag() }
        // One taken back takes no other until it has ended.
        item.diffraction.steps.endDrag()
        settle()
    }

    // MARK: The spot pattern

    /// What the spots of the settings now are called.
    var spotPlate: String {
        let kV = item.diffraction.typedBeamKV.map { "\(UnitDisplay.number($0, digits: 4)) kV" }
        guard item.dynamicalBeams != nil, let waves = item.multislice.exitWaves, let index = item.multislice.shownThicknessIndex else {
            return ["Kinematic", kV].compactMap(\.self).joined(separator: ", ")
        }
        return ["Dynamical", kV, "\(UnitDisplay.number(waves.thicknessNM(at: index), digits: 3)) nm"].compactMap(\.self).joined(separator: ", ")
    }

    func setPattern(_ name: UndoName, _ body: (DiffractionAnalysis) -> Void) {
        goOn()
        item.diffraction.steps.perform(name, in: undoManager, body)
    }

    /// The pattern as the display and the figure draw it.
    func showCanvas(of pattern: OpenItem) {
        guard let image = pattern.session.image else { return }
        pattern.diffractionView.showNow(image: image, generation: pattern.session.generation, analysis: pattern.diffraction)
    }

    // MARK: CBED

    var hasCBED: Bool { item.cbed.pattern != nil }

    func setCBED(_ name: UndoName, _ edit: (inout CBEDSettings) -> Void) {
        goOn()
        item.cbed.steps.perform(name, in: undoManager) { $0.changeSettings(edit) }
        settle()
    }

    func fitDiscs() {
        goOn()
        item.cbed.steps.perform(.fitDiscs, in: undoManager) { $0.fitDiscs() }
        settle()
    }

    func computeCBED() {
        let document = item.cbedDocument
        guard document.blocker == nil, case .success(let run) = document.run() else { return }
        cbedKey = run.key
        Task { [weak self] in
            await document.compute()
            self?.refreshCBED()
        }
    }

    /// Goes through the patterns the run stored.
    func showCBED(at index: Int) {
        guard let count = item.cbed.pattern?.patterns.count, index != item.cbed.shownIndex else { return }
        item.cbed.setThicknessIndex(min(max(index, 0), count - 1))
        refreshCBED(thicknessOnly: true)
    }

    /// Puts the stored pattern into its item, with the crystal, the axis and the tilt of its own run for the names.
    func refreshCBED(thicknessOnly: Bool = false) {
        guard let image = item.cbed.image(name: (item.cbed.origin?.crystal?.name ?? name) + " CBED") else { return }
        if !thicknessOnly, let origin = item.cbed.origin { CBEDDocument.draw(origin, on: cbedPicture.diffraction) }
        drawNames()
        show(image, in: cbedPicture)
        showCanvas(of: cbedPicture)
    }

    func drawNames() { cbedPicture.diffraction.simulation.isShown = namesDisks }

    func show(_ image: CalibratedImage, in picture: OpenItem) {
        room?.items.showComputed(picture, OpenedImage(computed: image, url: picture.url))
    }
}
