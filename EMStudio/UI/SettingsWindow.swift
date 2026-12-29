//
//  SettingsWindow.swift
//  Role: the Settings scene (⌘,), built as mac4DSTEM's `SettingsWindow` is (control-placement §10): a `NavigationSplitView` with a
//        sidebar of sections and a grouped `Form` beside it. A choice lives here, not in a room, when it changes no number in an open
//        document and outlives the document: the scroll wheel and the SEM databar (Images, #626), the agent door (Agents), the
//        Materials Project key (#778, EMSuiteUI's pane, kept in the login keychain) and, in the website download, Software Update. Every value is a UserDefaults key read through `@AppStorage`, so each open window follows a change at once;
//        this scene has no window's `AppState`.
//
//  `NavigationSplitView`, never `HSplitView`/`NSSplitView`, as the workspace split.
//

import ShellControls
import ShellLayout
import ShellPhaseLibrary
import ShellPhaseViews
import SwiftUI

nonisolated enum SettingsSection: String, CaseIterable, Identifiable {
    case images
    #if os(macOS)
    case agents   // the door listens on the Mac alone
    #endif
    case materialsProject
    #if SPARKLE
    case softwareUpdate
    #endif

    var id: String { rawValue }

    var title: String {
        switch self {
        case .images: "Images"
        #if os(macOS)
        case .agents: "Agents"
        #endif
        case .materialsProject: "Materials Project"
        #if SPARKLE
        case .softwareUpdate: "Software Update"
        #endif
        }
    }

    var systemImage: String {
        switch self {
        case .images: "photo"
        #if os(macOS)
        case .agents: "door.left.hand.open"
        #endif
        case .materialsProject: "atom"
        #if SPARKLE
        case .softwareUpdate: "arrow.down.circle"
        #endif
        }
    }
}

struct SettingsWindow: View {
    @State private var selection: SettingsSection? = .images
    @State private var materialsProject = MaterialsProjectSettingsModel(keyStore: PhaseServices.keyStore,
                                                                         client: PhaseServices.client)

    var body: some View {
        NavigationSplitView {
            List(SettingsSection.allCases, selection: $selection) { section in
                Label(section.title, systemImage: section.systemImage)
                    .tag(section)
                    .accessibilityIdentifier("settings.sidebar.\(section.rawValue)")
            }
            .navigationSplitViewColumnWidth(min: LayoutPolicy.sidebarWidth.min, ideal: LayoutPolicy.sidebarWidth.ideal,
                                            max: LayoutPolicy.sidebarWidth.max)
            // The category list stands; there is nothing to toggle in a settings window (System Settings' own shape). On the sidebar
            // column itself: on the split view it left the Hide Sidebar button under the traffic lights (#1062, the pass of 25 Nov).
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Form {
                switch selection ?? .images {
                case .images: ImageSettingsSection()
                #if os(macOS)
                case .agents: AgentSettingsView()
                #endif
                case .materialsProject: MaterialsProjectSettingsSections(model: materialsProject)
                #if SPARKLE
                case .softwareUpdate: SoftwareUpdateSettingsSection()   // the website download only (#583)
                #endif
                }
            }
            .formStyle(.grouped)
            .navigationTitle((selection ?? .images).title)
        }
        .frame(minWidth: LayoutPolicy.settingsWindow.min.width, idealWidth: LayoutPolicy.settingsWindow.ideal.width,
               minHeight: LayoutPolicy.settingsWindow.min.height, idealHeight: LayoutPolicy.settingsWindow.ideal.height)
    }
}

/// Settings > Images: the wheel, the circles of a simulated pattern's outer Laue zones (`LaueZoneSettings`), and whether the databar a Thermo or Tescan SEM TIFF's vendor drew under the scan is hidden (the default) or shown as a
/// strip under the picture. The picture, every length and every export are of the scan either way (`SEMImageSettings`).
struct ImageSettingsSection: View {
    @AppStorage(SEMImageSettings.cropDatabarKey) private var cropsDatabar = SEMImageSettings.cropDatabarDefault
    @AppStorage(LaueZoneSettings.circlesKey) private var showsLaueZoneCircles = LaueZoneSettings.circlesDefault

    var body: some View {
        // Control-placement §6: what the wheel does on every zoomable picture, the shared row both apps' Settings show (MacEMUI).
        Section {
            ScrollWheelSettingRow()
        } footer: {
            Text("Zoom about the pointer, as Velox, GMS and ImageJ do, or pan, the Mac's way. Hold ⌥ for the other.")
        }
        Section {
            Toggle("Hide the SEM databar", isOn: $cropsDatabar)
                .accessibilityLabel("Hide the SEM databar")   // a grouped Form's switch was announced bare (#1023)
                .accessibilityIdentifier("settings.images.cropDatabar")
        } footer: {
            Text("The bar a Thermo or Tescan microscope draws under the scan. Shown, it is a strip under the picture; lengths and exports "
                 + "are of the scan either way.")
        }
        Section {
            Toggle("Laue zone circles", isOn: $showsLaueZoneCircles)
                .accessibilityLabel("Laue zone circles")
                .accessibilityIdentifier("settings.images.laueZoneCircles")
        } footer: {
            Text("Draws the ring of each outer Laue zone as a dashed circle on a simulated diffraction pattern. Exported figures are without it.")
        }
    }
}
