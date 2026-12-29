import ShellInspector
import ShellLayout
import SwiftUI
import TEMCore
import TEMSession
import ShellEDXModel
import SpectroCore
import ShellSpectroscopy

/// The inspector: the window's right column, in two tabs. **Settings** is the room's readiness first, then
/// every control the selected room owns. **Info** is what the open image actually *is*. The frame (the tab
/// capsule in Liquid Glass, the top-pinned column, the one toggle in the inspector's own toolbar, ⌥⌘I, always
/// enabled) is ShellLayout's `WorkspaceInspectorFrame` (suite task 8, MacEMUI); the two tabs' content is the app's.
struct WorkspaceInspector: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        WorkspaceInspectorFrame(
            navigation: appState.navigation.panels,
            infoHelp: "Info — what the image is",
            settings: { InspectorSettingsTab() },
            info: { InspectorInfoTab() })
            .environment(\.inspectorDensity, RoomDensity.of(appState.navigation.workspaceArea))
    }
}

/// Which rooms draw their inspector with roomy rows (EMSuiteUI's `InspectorDensity`: rows and section titles at least 44 pt, large
/// controls, each section on a grouped ground). The Image room was the first taken to the UI rethink's bar (#1318), then Diffraction and
/// FFT (#1345), then the EBSD rooms, whose rows were the shared ones already; the spectroscopy rooms follow when they are laid out for it.
nonisolated enum RoomDensity {
    static func of(_ area: WorkspaceArea) -> InspectorDensity {
        switch area {
        case .image, .fft, .diffraction, .patterns, .indexing, .maps: .roomy
        case .edx, .eels: .regular
        }
    }
}

// MARK: - Settings tab

/// Readiness first, then the selected room's own controls.
private struct InspectorSettingsTab: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if appState.navigation.workspaceArea == .edx {
            InspectorScrollColumn {
                EDXRoomSettings(session: appState.edx, state: appState.edxRoom, actions: appState.edxActions)
                    .environment(\.inspectorScope, "settings.edx")
            }
            .environment(\.inspectorScope, "settings")
        } else if appState.navigation.workspaceArea == .eels {
            InspectorScrollColumn {
                RoomRequirementsSection()
                EELSRoomSettings()
                    .environment(\.inspectorScope, "settings.eels")
            }
            .environment(\.inspectorScope, "settings")
        } else if appState.navigation.workspaceArea == .patterns {
            InspectorScrollColumn {
                RoomRequirementsSection()
                PatternsRoomSettings()
                    .environment(\.inspectorScope, "settings.patterns")
            }
            .environment(\.inspectorScope, "settings")
        } else if appState.navigation.workspaceArea == .indexing {
            InspectorScrollColumn {
                RoomRequirementsSection()
                IndexingRoomSettings()
                    .environment(\.inspectorScope, "settings.indexing")
            }
            .environment(\.inspectorScope, "settings")
        } else if appState.navigation.workspaceArea == .maps {
            InspectorScrollColumn {
                RoomRequirementsSection()
                MapsRoomSettings()
                    .environment(\.inspectorScope, "settings.maps")
            }
            .environment(\.inspectorScope, "settings")
        } else if appState.imageSession.image != nil {
            InspectorScrollColumn {
                    switch appState.navigation.workspaceArea {
                    case .image:
                        ImageRoomSettings(session: appState.imageSession)
                            .environment(\.inspectorScope, "settings.image")
                    case .fft:
                        if let item = appState.openItems.selected {
                            FFTRoomSettings(item: item)
                                .environment(\.inspectorScope, "settings.fft")
                        }
                    case .diffraction:
                        if let item = appState.openItems.selected, DiffractionSections.notAPattern(item.url) == nil {
                            DiffractionRoomSettings(item: item)
                                .environment(\.inspectorScope, "settings.diffraction")
                        }
                    case .edx, .eels, .patterns, .indexing, .maps:
                        // The document rooms are answered above.
                        EmptyView()
                    }
            }
            .environment(\.inspectorScope, "settings")
        } else {
            ContentUnavailableView(
                "No image open",
                systemImage: "photo",
                description: Text(verbatim: OpenItemRowFormat.welcomeInspectorPrompt)
            )
        }
    }
}

// MARK: - Info tab

/// The result selected in the Results tray (#1313), then what the open document is.
private struct InspectorInfoTab: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if appState.navigation.workspaceArea == .edx {
            InspectorScrollColumn {
                ResultsTrayInfo()
                EDXRoomInfo(session: appState.edx)
                SEMEDSInfo(state: appState.semEDS)
            }
            .environment(\.inspectorScope, "info")
        } else if appState.navigation.workspaceArea == .eels {
            InspectorScrollColumn {
                ResultsTrayInfo()
                EELSRoomInfo()
            }
            .environment(\.inspectorScope, "info")
        } else if appState.navigation.workspaceArea == .patterns {
            InspectorScrollColumn {
                ResultsTrayInfo()
                PatternsRoomInfo()
            }
            .environment(\.inspectorScope, "info")
        } else if appState.navigation.workspaceArea == .indexing {
            InspectorScrollColumn {
                ResultsTrayInfo()
                IndexingRoomInfo()
            }
            .environment(\.inspectorScope, "info")
        } else if appState.navigation.workspaceArea == .maps {
            InspectorScrollColumn {
                ResultsTrayInfo()
                MapsRoomInfo()
            }
            .environment(\.inspectorScope, "info")
        } else if appState.imageSession.image != nil {
            InspectorScrollColumn {
                    ResultsTrayInfo()
                    // The room switch: the FFT room says first what it transforms.
                    if appState.navigation.workspaceArea == .fft, let item = appState.openItems.selected {
                        FFTRoomInfoSection(item: item)
                    }
                    ImageInfoSection(session: appState.imageSession, presentation: appState.presentation)
            }
            .environment(\.inspectorScope, "info")
        } else {
            ContentUnavailableView(
                "No image open",
                systemImage: "photo",
                description: Text("The file, its size and its calibration appear here.")
            )
        }
    }
}
