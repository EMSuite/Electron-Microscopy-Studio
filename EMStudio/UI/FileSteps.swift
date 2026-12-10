//
//  FileSteps.swift
//  Role: the steps of the window's file, a switch in the toolbar (#1329, Paul's pick of 10 Dec 2026). The sidebar's list of five
//        workspaces is gone on the Mac: the toolbar's steps slot (EMSuiteUI#298, `ToolbarSteps`) shows the steps of the technique in
//        front (an image: Image · FFT; a pattern: Calibrate · Index · …; an EBSD scan: Patterns · Indexing · Maps), only the ones
//        the file fills, nothing dimmed. A technique of one step shows no switch. A file that fills more than one technique (an image
//        that may be a diffraction pattern, a spectrum image with its survey image) gets one pop-up before the switch to choose the
//        technique. ⌘1…⌘6 and the Workspace menu go to the same steps (`EMStudioApp`). The open files stay the window's tabs.
//        What is a step and which are listed is pure (`FileSteps`), so a test reads it as data.
//

import ShellLayout
import SwiftUI

/// What the steps switch selects: a room, or a part of the Diffraction workspace (#1044). A workspace of one room is selected in
/// its own right. Derived from the navigation seam, never stored beside it. (The name is from the sidebar that listed them.)
nonisolated enum SidebarRoute: Hashable, Sendable {
    case workspace(WorkspaceGroup)
    case room(WorkspaceArea)
    /// A part of the Diffraction workspace (#1044).
    case diffractionPart(DiffractionPart)

    /// The step that reads as selected while `area` is in front, the Diffraction workspace showing `diffractionPart`.
    static func current(_ area: WorkspaceArea, diffractionPart: DiffractionPart = .calibrate) -> SidebarRoute {
        if area == .diffraction { return .diffractionPart(diffractionPart) }
        return area.group.hasParts ? .room(area) : .workspace(area.group)
    }
}

nonisolated enum FileSteps {
    /// The most steps that get a key (⌘1…⌘6: the Diffraction workspace has six parts).
    static let keyed = 6

    /// The steps of the technique `area` belongs to, in the order the work goes: only the ones that can be entered. Fewer than two
    /// is no switch (a spectrum is its one room), so the list is empty then.
    static func steps(area: WorkspaceArea, canEnterRoom: (WorkspaceArea) -> Bool,
                      canEnterPart: (DiffractionPart) -> Bool) -> [ToolbarStep<SidebarRoute>] {
        let steps: [ToolbarStep<SidebarRoute>]
        if area == .diffraction {
            steps = DiffractionPart.allCases.filter(canEnterPart).map { ToolbarStep(.diffractionPart($0), $0.title) }
        } else {
            steps = area.group.parts.filter(canEnterRoom).map { ToolbarStep(.room($0), $0.title) }
        }
        return steps.count > 1 ? steps : []
    }

    /// The techniques the file fills, in list order. One is no choice, so the list is empty then.
    static func techniques(canEnter: (WorkspaceGroup) -> Bool) -> [WorkspaceGroup] {
        let filled = WorkspaceGroup.allCases.filter(canEnter)
        return filled.count > 1 ? filled : []
    }

    /// The key of the step at `index` (⌘1 for the first), nil past `keyed`.
    static func shortcutDigit(at index: Int) -> Character? {
        (0..<keyed).contains(index) ? Character(String(index + 1)) : nil
    }
}

/// The toolbar's steps: the technique pop-up where the file fills more than one, then the switch.
struct FileStepsSwitch: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        let steps = appState.fileSteps
        let techniques = appState.fileTechniques
        HStack(spacing: 8) {
            if !techniques.isEmpty {
                Picker("Technique", selection: appState.techniqueSelection) {
                    ForEach(techniques) { group in
                        Text(group.title).tag(group)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
                .accessibilityLabel("Technique")
                .accessibilityIdentifier("toolbar.technique")
            }
            if !steps.isEmpty {
                ToolbarSteps(steps: steps, selection: appState.stepRoute)
            }
        }
    }
}

extension AppState {
    /// The steps the toolbar's switch lists now (`FileSteps.steps`); empty with nothing open, where every room can be entered and
    /// the welcome door is the way in.
    var fileSteps: [ToolbarStep<SidebarRoute>] {
        guard roomHoldings.hasDocument else { return [] }
        return FileSteps.steps(area: navigation.workspaceArea, canEnterRoom: { self.roomUnavailableReason($0) == nil },
                               canEnterPart: { self.diffractionPartUnavailableReason($0) == nil })
    }

    /// The techniques the pop-up lists now (`FileSteps.techniques`); empty with nothing open.
    var fileTechniques: [WorkspaceGroup] {
        guard roomHoldings.hasDocument else { return [] }
        return FileSteps.techniques { self.workspaceUnavailableReason($0) == nil }
    }

    /// The selection as a binding onto the navigation seam: derived, never stored beside it. It lives in UI/ because `Binding` is
    /// SwiftUI's.
    var sidebarRoute: Binding<SidebarRoute?> {
        Binding(
            get: { SidebarRoute.current(self.navigation.workspaceArea, diffractionPart: self.diffractionPart) },
            set: { route in
                self.movingRoom {
                    switch route {
                    case .workspace(let group): self.selectWorkspaceGroup(group)
                    case .room(let room): self.selectWorkspace(room)
                    case .diffractionPart(let part): self.selectDiffractionPart(part)
                    case nil: break
                    }
                }
            }
        )
    }

    /// The switch's selection: `sidebarRoute`, never nil.
    var stepRoute: Binding<SidebarRoute> {
        Binding(get: { SidebarRoute.current(self.navigation.workspaceArea, diffractionPart: self.diffractionPart) },
                set: { self.sidebarRoute.wrappedValue = $0 })
    }

    /// The pop-up's selection: the technique in front; choosing one goes to the room it was last in (`selectWorkspaceGroup`).
    var techniqueSelection: Binding<WorkspaceGroup> {
        Binding(get: { self.navigation.workspaceArea.group },
                set: { group in self.movingRoom { self.selectWorkspaceGroup(group) } })
    }
}
