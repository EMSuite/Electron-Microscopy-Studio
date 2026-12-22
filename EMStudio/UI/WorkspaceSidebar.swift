//  Navigation and nothing else: the workspaces, then the parts of the one in front. The workspaces list is ShellLayout's
//  `WorkspaceSidebarFrame` and `WorkspaceRoomsSection` (suite task 8, MacEMUI), in mac4DSTEM's shape: the workspaces, then a section
//  titled by the workspace in front with its parts (mac4DSTEM: Crystal Maps over Strain, Orientation, Phase mapping). The open files
//  are the window's tabs (one file per window, 2026-11-10), not a list here.
import ShellLayout
import SwiftUI

/// Navigation and nothing else: the four workspaces and the parts of the one in front, filling the column. A workspace or a part
/// the window's file has nothing for is listed, dimmed, and cannot be selected; a part's reason stands under its name.
struct WorkspaceSidebar: View {
    @Environment(AppState.self) private var appState
    /// The system's sidebar size (System Settings > Appearance), which sets the rows' pitch.
    @Environment(\.sidebarRowSize) private var sidebarRowSize

    var body: some View {
        roomsList
            .environment(\.defaultMinListRowHeight, LayoutPolicy.sidebarRoomRowHeight(sidebarRowSize))
            .frame(maxHeight: .infinity)
    }

    private var roomsList: some View {
        let group = appState.navigation.workspaceArea.group
        return WorkspaceSidebarFrame(selection: appState.sidebarRoute) {
            WorkspaceRoomsSection(
                rooms: WorkspaceGroup.allCases, tag: { SidebarRoute.workspace($0) },
                isAvailable: { appState.workspaceUnavailableReason($0) == nil },
                unavailableHelp: { appState.workspaceUnavailableReason($0) ?? "" },
                // Each available row is a button to accessibility and its press chooses the room (EMSuiteUI#131).
                selection: appState.sidebarRoute)
            if appState.simulationFamily != nil && (group == .diffraction || group == .imaging) {
                // The simulation's steps (#1311), in every window that shows a part of it.
                Section(SimulationStep.sectionTitle) {
                    ForEach(SimulationStep.allCases) { step in
                        let reason = appState.simulationStepUnavailableReason(step)
                        let standing = appState.simulationStanding(step)
                        SidebarStepRow(title: step.title, subtitle: step.subtitle, systemImage: step.systemImage, line: standing?.line,
                                       isDone: standing?.isDone == true, unavailableReason: reason)
                            .accessibilityIdentifier("simulation.step.\(step.rawValue)")
                            .tag(SidebarRoute.simulationStep(step))
                            .disabled(reason != nil)
                            .selectionDisabled(reason != nil)
                    }
                }
            }
            if group == .diffraction {
                // The document's steps (#1345): one that cannot be entered dimmed, its reason under its name.
                Section(group.title) {
                    ForEach(appState.listedDiffractionSteps) { step in
                        let part = step.part
                        let reason = appState.diffractionPartUnavailableReason(part)
                        let standing = appState.diffractionStanding(step)
                        SidebarStepRow(title: part.title, subtitle: part.subtitle, systemImage: part.systemImage, line: standing?.line,
                                       isDone: standing?.isDone == true, unavailableReason: reason)
                            .accessibilityIdentifier("diffraction.part.\(part.rawValue)")
                            .tag(SidebarRoute.diffractionPart(part))
                            .disabled(reason != nil)
                            .selectionDisabled(reason != nil)
                    }
                }
            } else if group == .imaging {
                Section(group.title) {
                    ForEach(appState.listedImagingSteps) { step in
                        let reason = appState.imagingStepUnavailableReason(step)
                        let standing = appState.imagingStanding(step)
                        SidebarStepRow(title: step.title, subtitle: step.subtitle, systemImage: step.systemImage, line: standing?.line,
                                       isDone: standing?.isDone == true, unavailableReason: reason)
                            .accessibilityIdentifier("imaging.step.\(step.rawValue)")
                            .tag(SidebarRoute.imagingStep(step))
                            .disabled(reason != nil)
                            .selectionDisabled(reason != nil)
                    }
                }
            } else if group.hasParts {
                Section(group.title) {
                    ForEach(group.parts) { room in
                        // The reason stands under the name of a room the file has nothing for (#1347). The identifier stays the
                        // room's, `workspace.<room>`, so the UI journeys find a room as before.
                        let reason = appState.roomUnavailableReason(room)
                        SidebarStepRow(title: room.title, subtitle: room.subtitle, systemImage: room.symbolName, line: reason,
                                       isDone: false, unavailableReason: reason)
                            .accessibilityIdentifier("workspace.\(room.id)")
                            .tag(SidebarRoute.room(room))
                            .disabled(reason != nil)
                            .selectionDisabled(reason != nil)
                    }
                }
            }
        }
        // Rebuilt when a room becomes available or unavailable, or the parts section changes (another workspace in front): a row whose
        // selection is disabled kept its highlight when the selection moved off it (the Image row stayed lit beside EDS after a lone .msa
        // opened), and mac4DSTEM's list kept the old section's row lit when its task section changed (its R5). A fresh list takes its
        // selection from the binding alone. Interim: delete at the MacEMUI release that deselects such a row itself.
        .id(appState.sidebarListIdentity)
    }
}

/// A step's or a room's row (#1345, #1347): its name, under it the line saying where it stands or why it cannot be
/// entered, and a tick at the trailing edge once it is done; at least 44 pt high, the touch size. The line is spoken as the row's value.
private struct SidebarStepRow: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let line: String?
    let isDone: Bool
    /// Why the step cannot be entered; nil when it can.
    let unavailableReason: String?

    var body: some View {
        HStack {
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    if let line {
                        Text(line).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
            } icon: {
                Image(systemName: systemImage)
            }
            .foregroundStyle(unavailableReason == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
            Spacer(minLength: 4)
            if isDone {
                Image(systemName: "checkmark.circle").foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }
        .frame(minHeight: LayoutPolicy.touchRowHeight)
        .help(unavailableReason ?? subtitle)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityValue(line.map { isDone ? "Done, \($0)" : $0 } ?? "")
        .accessibilityHint(unavailableReason == nil ? subtitle : "Not available")
    }
}

/// What the sidebar selects. A workspace with parts is represented by its selected part (selecting a file, not its folder, is what
/// highlights in Xcode's navigator, mac4DSTEM's `WorkspaceRoute`); a workspace of one room (Diffraction, Results) is selected in its
/// own right. Derived from the navigation seam, never stored beside it.
nonisolated enum SidebarRoute: Hashable, Sendable {
    case workspace(WorkspaceGroup)
    case room(WorkspaceArea)
    /// A step of the Diffraction workspace, by the part it opens on (#1044, #1345).
    case diffractionPart(DiffractionPart)
    /// A step of the Imaging workspace (#1345).
    case imagingStep(ImagingStep)
    /// A step of the simulation the shown file belongs to (#1311).
    case simulationStep(SimulationStep)

    /// The row that reads as selected while `area` is in front, the Diffraction workspace showing `diffractionPart` and the Image room
    /// `imageRoomStep`.
    static func current(_ area: WorkspaceArea, diffractionPart: DiffractionPart = .calibrate,
                        imageRoomStep: ImagingStep = .measure) -> SidebarRoute {
        if area == .diffraction { return .diffractionPart(diffractionPart) }
        if area.group == .imaging { return .imagingStep(area == .fft ? .fft : imageRoomStep) }
        return area.group.hasParts ? .room(area) : .workspace(area.group)
    }
}

extension AppState {
    /// The sidebar's selection, as a binding onto the navigation seam: derived, never stored beside it
    /// (mac4DSTEM UI/WorkspaceRoute.swift). It lives in UI/ because `Binding` is SwiftUI's.
    var sidebarRoute: Binding<SidebarRoute?> {
        Binding(
            get: {
                if let step = self.simulationStep { return .simulationStep(step) }
                return SidebarRoute.current(self.navigation.workspaceArea, diffractionPart: self.diffractionStep.part,
                                            imageRoomStep: self.imageRoomStep)
            },
            set: { route in
                self.movingRoom {
                    switch route {
                    case .workspace(let group): self.selectWorkspaceGroup(group)
                    case .room(let room): self.selectWorkspace(room)
                    case .diffractionPart(let part): self.selectDiffractionPart(part)
                    case .imagingStep(let step): self.selectImagingStep(step)
                    case .simulationStep(let step): self.selectSimulationStep(step)
                    case nil: break
                    }
                }
            }
        )
    }

    /// What the sidebar's list is rebuilt on: the workspace in front (its parts or steps) and which of them can be entered.
    var sidebarListIdentity: String {
        navigation.workspaceArea.group.rawValue + ":"
            + WorkspaceArea.allCases.map { roomUnavailableReason($0) == nil ? "1" : "0" }.joined()
            + (navigation.workspaceArea == .diffraction
                ? ":" + diffractionSteps.map { $0.rawValue + (diffractionPartUnavailableReason($0.part) == nil ? "1" : "0") }.joined() : "")
            + (navigation.workspaceArea.group == .imaging ? ":" + imagingSteps.map(\.rawValue).joined() : "")
            + (simulationFamily == nil ? "" : ":" + SimulationStep.allCases.map { simulationStepUnavailableReason($0) == nil ? "1" : "0" }.joined()
                + "\(navigation.simulationTabsShown)")
    }
}
