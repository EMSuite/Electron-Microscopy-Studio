//
//  PadSimulationSteps.swift
//  Role: the tools of the Simulation room's steps on iPad, and the step that shows what an undo changed.
//

import ShellControls
import ShellUndo
import SwiftUI
import TEMSession

enum PadSimulationTool: Hashable {
    case tilt, focus, thickness, pan

    /// The first one is in hand when the step opens.
    static func of(_ step: SimulationStep) -> [PadSimulationTool] {
        switch step {
        case .crystal, .stem: []
        case .diffraction: [.tilt, .pan]
        case .hrtem: [.focus, .pan]
        case .cbed: [.thickness, .tilt, .pan]
        }
    }

    func pictureTool(at place: Int) -> PictureTool<PadSimulationTool> {
        let (title, image, instruction) = switch self {
        case .tilt: ("Tilt", "rotate.3d", "Drag on the pattern to tilt the crystal a little. Two fingers move and zoom the picture.")
        case .focus: ("Focus", "camera.metering.center.weighted", "Drag up or down to change the defocus. Two fingers move and zoom the picture.")
        case .thickness: ("Thickness", "square.stack.3d.up", "Drag up or down to go through the thicknesses. Two fingers move and zoom the picture.")
        case .pan: ("Pan", "hand.draw", "Drag to move the picture.")
        }
        return PictureTool(id: self, title: title, systemImage: image, instruction: instruction,
                           shortcut: KeyboardShortcut(KeyEquivalent(Character("\(place + 1)")), modifiers: [.command, .control]),
                           accessibilityIdentifier: "pad.simulation.tool.\(title.lowercased())")
    }
}

enum PadSimulationSteps {
    /// The step that shows what `name` changed; `step`, when that one shows it already.
    static func showing(_ name: UndoName, of model: OpenItem.StepModel, from step: SimulationStep, isDynamical: Bool) -> SimulationStep? {
        func stays(_ steps: SimulationStep...) -> Bool { steps.contains(step) }
        switch model {
        case .diffraction:
            if name == .changeDoubleDiffraction || name == .changeExcitationError { return .diffraction }
            // The crystal's name and its axis stand on every step; a turn by hand only where the crystal is drawn.
            if name == .showPhase || name == .changeBeamDirection || stays(.crystal, .diffraction, .cbed) { return nil }
            return .crystal
        case .specimen:
            if name == .useDynamicalIntensities || name == .useKinematicIntensities { return .diffraction }
            return stays(.crystal, .hrtem, .stem) || step == .diffraction && isDynamical ? nil : .crystal
        case .lens:
            if name == .changeVoltage { return step == .crystal ? .diffraction : nil }
            let isShared = name == .changeSphericalAberration || name == .turnOnFrozenPhonons || name == .turnOffFrozenPhonons || name == .changeConfigurations
            // The dynamical spots say by themselves whether the atoms vibrate.
            return isShared && (step == .stem || step == .diffraction && isDynamical) ? nil : .hrtem
        case .cbed: return .cbed
        case .stem: return .stem
        case .particles, .columns, .fft, .holder, .precipitate, .powder: return nil
        }
    }
}

/// A drag of one finger that is the tool's. Two fingers stay the picture's: when they move it, the drag is taken back.
struct PadToolDrag: ViewModifier {
    let isInHand: Bool
    let zoom: PaneZoomModel
    let began: () -> Void
    let moved: (CGSize) -> Void
    let ended: (_ isTakenBack: Bool) -> Void
    @GestureState private var isDragging = false
    @State private var phase = Phase.none
    private enum Phase { case none, dragging, takenBack }

    func body(content: Content) -> some View {
        content
            .highPriorityGesture(drag, isEnabled: isInHand)
            .onChange(of: zoom.state) {
                guard phase == .dragging else { return }
                phase = .takenBack
                ended(true)
            }
            // A cancelled drag has no `onEnded`.
            .onChange(of: isDragging) {
                guard !isDragging else { return }
                if phase == .dragging { ended(false) }
                phase = .none
            }
            .onDisappear {
                if phase == .dragging { ended(false) }
                phase = .none
            }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 6)
            .updating($isDragging) { _, isDragging, _ in isDragging = true }
            .onChanged { value in
                if phase == .none {
                    phase = .dragging
                    began()
                }
                if phase == .dragging { moved(value.translation) }
            }
    }
}
