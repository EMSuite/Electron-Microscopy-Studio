//
//  ImageRoomTables.swift
//  Role: the Image room's results under the image (#864). The selected line's profile chart, the found
//        objects (their counts and table) and the atom columns (ColumnTablePane.swift) are tabs of the shell's bottom area beside Output (`ImageTable`), as the Diffraction and
//        Maps rooms' tables are: results sit beside the data, never in an inspector section (control placement §1). What the room
//        exports is in the toolbar's Export (#1349). Presentation only: the chart is `MeasureProfileChart`, the table
//        `ParticleTableSheet`.
//

import ImagoCore
import ShellControls
import ShellInspector
import ShellLayout
import SwiftUI
import TEMCore
import TEMSession

// MARK: - The tabs under the image

/// One of the Image room's tabs in the bottom area, for the selected file.
struct ImageTablePane: View {
    let table: ImageTable
    @Environment(AppState.self) private var appState

    var body: some View {
        if let item = appState.openItems.selected {
            switch table {
            case .profile: ImageProfilePane(session: item.session, measurements: appState.measurements)
            case .objects: ImageObjectsPane(item: item)
            case .columns: ImageColumnsPane(item: item)
            case .drift: ImageDriftPane(item: item)
            }
        }
    }
}

/// The words of the tabs before they have something to show. Pure, so a test pins them.
nonisolated enum ImageTableWords {
    static let noProfile = "Draw a line with the Profile tool, or select a profile in Measure, to see the intensity along it."
    static let noDrift = "Choose Align and Sum in the toolbar to see how far each frame drifted."
    static let noObjects = "Choose the Particles step, then Show Objects in the toolbar, to count and list them here."
    static let noColumns = "Choose the Atom Columns step, then Find Columns in the toolbar, to list the columns and chart the distances between them here."
}

/// The selected profile's chart across the bottom area: the raw values along the line (never the display window).
private struct ImageProfilePane: View {
    let session: ImageSession
    let measurements: ImageMeasurements

    var body: some View {
        let image = session.imageOrBlank
        if let mark = measurements.mark(measurements.selection), mark.kind == .profile, let profile = measurements.profiles[mark.id] {
            MeasureProfileChart(profile: profile, mark: mark, x: image.x, y: image.y)
                .padding(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                .accessibilityIdentifier("image.profile.chart")
        } else {
            ImageTableEmpty(text: ImageTableWords.noProfile)
        }
    }
}

/// The found objects: the counts, sizes and density, then the table (a row outlines its object on the image, ⌘C copies it).
private struct ImageObjectsPane: View {
    let item: OpenItem

    var body: some View {
        if let image = item.session.image, let report = item.particles.report {
            ParticleTableSheet(analysis: item.particles, report: report, scale: ParticleCompute.scale(of: image))
                .padding(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
        } else {
            ImageTableEmpty(text: ImageTableWords.noObjects)
        }
    }
}

/// The atom columns: before a search the curve its smallest distance is read from, then the columns' table or the rows' chart.
private struct ImageColumnsPane: View {
    let item: OpenItem
    @Environment(AppState.self) private var appState

    var body: some View {
        // The places a search would start from are read while the step is shown, so outside it there is only what was found.
        if let shown = ColumnImage(item), item.columns.report != nil || item.columns.preview != nil {
            ColumnTablePane(analysis: item.columns, image: shown, notes: item.session.image?.notes ?? [], line: appState.columnsLine)
        } else {
            ImageTableEmpty(text: ImageTableWords.noColumns)
        }
    }
}

/// The counts and the density of the found objects above the table. Their sizes are in the line above the picture (#1348); while it says
/// something else, they are here with what to know about them.
struct ImageObjectsSummary: View {
    @Environment(AppState.self) private var appState
    let report: ParticleReport
    let scale: ParticleScale

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(ParticleFormat.counts(report.summary))
                .accessibilityIdentifier("particles.counts")
                .accessibilityValue(String(report.summary.counted))
            if !appState.lineSaysParticleSizes {
                Text(ParticleFormat.sizes(report.summary, scale: scale)).foregroundStyle(.secondary)
                if let note = ParticleFormat.uncalibratedNote(scale) { Text(note).foregroundStyle(.secondary) }
            }
            Text(ParticleFormat.density(report.summary, scale: scale)).foregroundStyle(.secondary)
                .accessibilityIdentifier("particles.density")
            if let databar = ParticleFormat.databar(report) {
                Text(databar).foregroundStyle(.secondary)
                    .accessibilityIdentifier("particles.databar")
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A tab with nothing to show yet: what to do, centred.
struct ImageTableEmpty: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("image.table.empty")
    }
}

/// Selects a tab under the image the first time it has something to show (`ImageRoomTools.offer`): Profile when a profile is selected,
/// Objects when objects are found, Atom Columns when the step is shown (its curve helps to choose the smallest distance), Drift when a series' drift
/// is measured. Hung on the Image room's pane, so it runs only in that room.
struct ImageTableOffers: ViewModifier {
    let item: OpenItem
    @Environment(AppState.self) private var appState

    private var profileSelected: Bool {
        let measurements = appState.measurements
        return measurements.mark(measurements.selection)?.kind == .profile
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: profileSelected, initial: true) { if profileSelected { offer(.profile) } }
            .onChange(of: item.series?.measurement != nil, initial: true) { if item.series?.measurement != nil { offer(.drift) } }
            .onChange(of: item.particles.report != nil, initial: true) { if item.particles.report != nil { offer(.objects) } }
            .onChange(of: appState.imageRoomStep, initial: true) { if appState.imageRoomStep == .columns { offer(.columns) } }
    }

    private func offer(_ table: ImageTable) {
        guard appState.navigation.workspaceArea == .image else { return }
        appState.imageRoomTools.offer(table, in: appState.navigation.panels)
    }
}
