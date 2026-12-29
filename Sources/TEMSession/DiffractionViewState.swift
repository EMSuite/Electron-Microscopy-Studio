//
//  DiffractionViewState.swift
//  Role: what the Diffraction room's views hold and the results owner must not: the tool, the log toggle, the annulus being set, the
//        selected row, the zoom, and the pattern's display (colormap, window, gamma: the Display section, control placement §5). One per open file (`OpenItem.diffractionView`), beside `DiffractionAnalysis`; a change here never
//        invalidates a reader of the results (the readout, the Results tray, the exports), as the EDX room keeps `EDXRoomState`
//        apart from `EDXSession`. Display only: no number a scientist reads. Showing a pattern is asked of this owner (`show`: the
//        bind, the pattern's extent and its canvas), as the FFT room asks its own; the view's task makes the one call.
//

import Foundation
import Observation
import ShellMetal
import TEMCore
import ShellEDXModel

@Observable
package final class DiffractionViewState {
    /// Ring: drag an annulus; Spot: click a spot; Tilt (#787): drag the simulated spots to tilt them, ⌥ drag to turn them in the plane.
    package nonisolated enum Tool: String, CaseIterable, Sendable { case ring, spot, tilt }

    package var tool: Tool = .ring
    /// What the pane beside the pattern shows (#921), by the part in front (#1044): the crystal (#790) in Index and Simulate, the
    /// zone-axis map (#814) in Tilt Plan, the powder pattern (#810) in Powder. Results of the room, so a pane, never an inspector
    /// section (control placement §1).
    package nonisolated enum SidePane: String, CaseIterable, Sendable { case crystal, zoneAxisMap, powder }
    package var useLog = true
    /// The crystal pane beside the pattern (#789): View > Show Crystal shows and hides it.
    package var showsCrystal = true
    /// The crystal pane draws the unit cell's edges.
    package var showsUnitCell = true
    /// How the crystal pane draws the atoms: the raw value of EMSuiteUI's `CrystalStyle`, a name here because this layer draws nothing.
    /// Nil is its first style, ball and stick; the app reads and writes both choices as one `CrystalAppearance` (`crystalAppearance`).
    package var crystalStyle: String?
    /// The crystal pane draws nearer atoms larger; off, atom columns line up along the beam.
    package var showsCrystalInPerspective = false
    /// The Add Phase sheet is in front (#788): Add Phase… in the Phases section or on a Simulation document's empty pattern, and
    /// File > New Simulation, which opens the document with the sheet up. Cancel leaves it false.
    package var isAddingPhase = false
    /// Whether the Ring tool's annulus is drawn over the pattern of `url`: on a measured pattern; never on a simulated one, which has
    /// nothing to calibrate (#1149, #1043: a Simulation document shows no measured-pattern controls). The room's overlay and the
    /// door's picture both ask.
    package static func drawsAnnulus(url: URL) -> Bool { !DemoDocuments.isSimulated(url) }

    package private(set) var annulusInner = 28.0
    package private(set) var annulusOuter = 40.0
    /// The ring or spot the readout highlights (and the ⌫ key removes).
    package var selection: UUID?
    /// The view's half-side in pixels about the centre: the user's zoom, else the pattern's own extent (`DiffractionCompute.contentRadius`),
    /// else the whole image.
    package var zoomHalfSide: Double?
    package private(set) var autoHalfSide: Double?
    /// The pattern as drawn: its canvas (the file's pixels, drawn log or linear) and the Display section's colormap, window and gamma.
    /// Its own, not the Image room's: a window or a colormap chosen here changes nothing there. Gray, as every picture of intensity: the
    /// coloured marks read on it, and a colour stands for a quantity. It opens on the automatic window.
    package let presentation: ImagePresentation = {
        let p = ImagePresentation()
        p.colormap = .gray
        p.defaultQuantiles = DiffractionViewState.automaticWindow
        return p
    }()

    /// The window a measured pattern opens on, as shares of its pixels in the order of what is drawn (their logarithm while Log is on):
    /// the brightest 0.2 % are white, so the direct beam no longer sets the scale for the spots. Display only. Full Range in the Display
    /// section shows every value (`ImagePresentation.showFullRange`).
    package nonisolated static let automaticWindow = 0.0 ... 0.998

    package init() {}

    /// A computed pattern opens on its full range: nothing in it is overexposed, and its few small spots on an empty ground would all
    /// fall among the brightest pixels the automatic window cuts.
    package func opensOnFullRange() { presentation.defaultQuantiles = nil }

    /// The annulus, ordered and at least 1 px from the centre; a non-finite number is refused.
    package func setAnnulus(inner: Double, outer: Double) {
        guard inner.isFinite, outer.isFinite else { return }
        annulusInner = max(min(inner, outer), 1)
        annulusOuter = max(inner, outer)
    }

    package func setAutoExtent(_ radius: Double?) { if autoHalfSide != radius { autoHalfSide = radius } }

    /// The half-side the pane shows now, never more than the image's own half-side nor less than 8 px.
    package func viewHalfSide(for image: CalibratedImage) -> Double {
        let whole = Double(min(image.width, image.height)) / 2
        return min(max(zoomHalfSide ?? autoHalfSide ?? whole, 8), whole)
    }

    package func zoom(by factor: Double, image: CalibratedImage) {
        guard factor.isFinite, factor > 0 else { return }
        zoomHalfSide = viewHalfSide(for: image) / factor
    }

    /// The half-side a fit shows: the pattern's own extent, else the whole image (the zoom badge's 1×).
    package func fitHalfSide(for image: CalibratedImage) -> Double {
        let whole = Double(min(image.width, image.height)) / 2
        return min(max(autoHalfSide ?? whole, 8), whole)
    }

    package func fitView() { zoomHalfSide = nil }

    // MARK: Showing the pattern

    /// What the canvas was drawn from: the image session's generation (`ImageSession.generation`) and the Log switch.
    package struct CanvasSource: Equatable, Sendable {
        // periphery:ignore - read by the synthesized ==
        package let generation: Int
        // periphery:ignore - read by the synthesized ==
        package let log: Bool

        package init(generation: Int, log: Bool) {
            self.generation = generation
            self.log = log
        }
    }

    /// The source of the canvas shown; nil before the first.
    package private(set) var canvasSource: CanvasSource?

    /// Whether the canvas is the one the room draws for the image of `generation` with Log as it is now: false while a pass is still
    /// to land (a new pattern of the same size, a CBED pattern at another thickness, a frame, a Log switch) or after the canvas went.
    package func showsCanvas(generation: Int) -> Bool {
        presentation.canvas != nil && canvasSource == CanvasSource(generation: generation, log: useLog)
    }

    /// The room shows this pattern: it appeared, another file took the pane, new pixels replaced it (a frame, a CBED pattern at another
    /// thickness: `generation`), or Log was switched. Binds the results owner to the image, finds how far the pattern has signal (the
    /// view opens on that) and builds the canvas of the display values, both off the main actor. A pass cancelled while it computes
    /// (a quick Log toggle, another file) writes nothing more, so the newer pass's extent and canvas are the ones left on screen.
    package func show(image: CalibratedImage, generation: Int, analysis: DiffractionAnalysis) async {
        analysis.bind(image)
        let log = useLog
        let centre = analysis.centre ?? .imageCentre(width: image.width, height: image.height)
        let radius = await Self.extent(image, centre: centre)
        guard !Task.isCancelled else { return }
        setAutoExtent(radius)
        let canvas = await Self.canvas(image, log: log)
        guard !Task.isCancelled else { return }
        place(canvas, source: CanvasSource(generation: generation, log: log))
    }

    /// The same pass as `show`, at once on the caller's actor: the agent door's picture asks for it when the room has not drawn the
    /// pattern shown (the room is off screen, or its pass is still to land), so the door draws what the room will.
    package func showNow(image: CalibratedImage, generation: Int, analysis: DiffractionAnalysis) {
        analysis.bind(image)
        let centre = analysis.centre ?? .imageCentre(width: image.width, height: image.height)
        setAutoExtent(DiffractionCompute.contentRadius(pixels: image.pixels, width: image.width, height: image.height, centre: centre))
        place(CanvasPixels.pattern(image: image, log: useLog), source: CanvasSource(generation: generation, log: useLog))
    }

    private func place(_ canvas: CanvasPixels, source: CanvasSource) {
        // A window set by hand in log values means nothing in linear ones: it starts as the new canvas's own again. The full range a person
        // asked for holds for either.
        if presentation.contrast == .own, presentation.canvas.map({ $0.contentVersion != canvas.contentVersion }) ?? false { presentation.resetWindow() }
        presentation.show(canvas)
        canvasSource = source
    }

    @concurrent
    nonisolated private static func extent(_ image: CalibratedImage, centre: DiffractionCentre) async -> Double? {
        // Float32 for this computation only, off the main actor (#566).
        DiffractionCompute.contentRadius(pixels: image.pixels, width: image.width, height: image.height, centre: centre)
    }

    @concurrent
    nonisolated private static func canvas(_ image: CalibratedImage, log: Bool) async -> CanvasPixels {
        CanvasPixels.pattern(image: image, log: log)
    }
}
