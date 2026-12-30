//
//  PadColumnsSettings.swift
//  Role: the Atom Columns step's settings on iPad, in inspector rows: what the view shown measures, the column selected, the search and the fit.
//        The numbers are ImagoKit's through `ColumnCompute`, held by `ColumnAnalysis`; the words are `ColumnFormat`'s.
//

import ShellControls
import ShellInspector
import SwiftUI
import TEMCore
import TEMSession

struct PadColumnsSettings: View {
    let page: PadColumns
    let scale: ParticleScale
    /// The image's own, which say when it is a render.
    let notes: [String]
    @State private var showsMore = false

    var body: some View {
        let analysis = page.analysis
        if analysis.report != nil, analysis.show == .distances { ColumnDistanceSection(analysis: analysis, scale: scale) }
        if analysis.report != nil, analysis.show == .strain { ColumnStrainSection(page: page, scale: scale) }
        if let column = page.selected { ColumnSelectedSection(page: page, column: column, scale: scale) }
        ColumnFindSection(analysis: analysis, scale: scale, notes: notes)
        if showsMore { ColumnDetailSection(analysis: analysis) }
        InspectorActionRow {
            Button(showsMore ? "Fewer Settings" : "More Settings") { showsMore.toggle() }
                .accessibilityIdentifier("pad.columns.more")
            ColumnStartOverButton(page: page)
        }
    }
}

/// Clears the step. The columns come back with the image, and so do the changes made by hand: without this they could not be let go.
private struct ColumnStartOverButton: View {
    let page: PadColumns
    @State private var isAsking = false

    var body: some View {
        Button("Start Over…") { isAsking = true }
            .disabled(page.analysis.work == nil && !page.analysis.isComputing)
            .accessibilityIdentifier("pad.columns.startOver")
            .confirmationDialog("Start over with the atom columns?", isPresented: $isAsking, titleVisibility: .visible) {
                Button("Start Over", role: .destructive) {
                    page.analysis.startOver()
                    page.putDown()
                }
            } message: {
                Text("The columns, the changes made by hand and the settings of this step are cleared. This cannot be undone.")
            }
    }
}

/// What is measured to what, and along which direction.
private struct ColumnDistanceSection: View {
    let analysis: ColumnAnalysis
    let scale: ParticleScale

    var body: some View {
        InspectorSection("Distance") {
            SegmentedPicker(label: "Distance", items: ColumnDistances.Kind.allCases.map { ($0, .title($0.title)) },
                            selection: Binding(get: { analysis.distanceKind }, set: { analysis.setDistances(kind: $0) }))
                .accessibilityIdentifier("pad.columns.distance")
            ColumnDirectionRow(analysis: analysis, scale: scale)
        }
    }
}

/// The repeat directions of the lattice, each by its step and its angle.
private struct ColumnDirectionRow: View {
    let analysis: ColumnAnalysis
    let scale: ParticleScale

    var body: some View {
        let directions = analysis.report?.directions ?? []
        if !directions.isEmpty {
            InspectorRow("Rows along", help: "The directions the columns repeat in, shortest step first. The angle counts counter-clockwise from the right.") {
                Picker("Rows along", selection: Binding(get: { analysis.direction }, set: { analysis.setDistances(direction: $0) })) {
                    ForEach(directions.indices, id: \.self) { index in
                        Text(ColumnFormat.direction(directions[index], scale: scale)).tag(index)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .accessibilityIdentifier("pad.columns.direction")
            }
        }
    }
}

private struct ColumnStrainSection: View {
    let page: PadColumns
    let scale: ParticleScale

    var body: some View {
        let analysis = page.analysis
        let drawing = page.tool == .reference
        InspectorSection("Strain") {
            SegmentedPicker(label: "Strain", items: ColumnStrainMap.Component.allCases.map { ($0, .title($0.title)) },
                            selection: Binding(get: { analysis.component }, set: { analysis.setStrain($0) }))
                .accessibilityIdentifier("pad.columns.strain")
            InspectorNote("x runs to the right and y down. A rotation is positive clockwise.")
            ColumnDirectionRow(analysis: analysis, scale: scale)
            InspectorRow("Reference", help: "The mean lattice there counts as unstrained") {
                Text(ParticleRegion.text(analysis.reference)).monospacedDigit()
                    .accessibilityIdentifier("pad.columns.reference")
            }
            InspectorActionRow {
                Button(drawing ? "Cancel Drawing" : "Draw Reference") { page.tool = drawing ? .pan : .reference }
                    .accessibilityIdentifier("pad.columns.drawReference")
                Button("Whole Image") { analysis.setReference(nil); page.tool = .pan }
                    .disabled(analysis.reference == nil)
                    .accessibilityIdentifier("pad.columns.wholeImage")
            }
            if drawing { InspectorNote("Drag a box on the image, over a part that is not strained.") }
        }
    }
}

private struct ColumnFindSection: View {
    let analysis: ColumnAnalysis
    let scale: ParticleScale
    let notes: [String]

    /// Dark columns on an image with pixels near or below zero are not searched as 1 / intensity.
    private var isReversed: Bool { (analysis.currentPreview?.contrast ?? analysis.report?.contrast) == .reversed }

    var body: some View {
        let settings = analysis.settings
        InspectorSection("Find") {
            SegmentedPicker(label: "Columns", items: ColumnSettings.Polarity.allCases.map { ($0, .title($0.title)) },
                            selection: Binding(get: { settings.polarity }, set: { new in analysis.setSettings { $0.polarity = new } }))
                .accessibilityIdentifier("pad.columns.polarity")
            if settings.polarity == .dark {
                InspectorNote(isReversed ? "The image is searched and fitted reversed, because it has pixels near or below zero."
                    : "The image is searched and fitted as 1 / intensity, which suits a bright-field one.")
            }
            ColumnSeparationRows(analysis: analysis, scale: scale)
            if let failure = analysis.failure { InspectorWarning(failure, systemImage: "xmark.octagon.fill") }
            if let failure = analysis.changeFailure { InspectorWarning(failure, systemImage: "xmark.octagon.fill") }
            if let report = analysis.report {
                if analysis.isCurrent {
                    ForEach(ColumnFormat.warnings(report, notes: notes), id: \.self) { InspectorWarning($0) }
                } else if !analysis.isComputing {
                    InspectorWarning("The settings changed since these columns were found: Find Columns again.", systemImage: "arrow.triangle.2.circlepath")
                }
            } else if !analysis.isComputing, analysis.preview?.search != nil {
                InspectorNote("Each dot is a place the search starts from. Find Columns fits them.")
            }
        }
    }
}

/// The smallest distance: the image's own reading until a person moves it.
private struct ColumnSeparationRows: View {
    let analysis: ColumnAnalysis
    let scale: ParticleScale

    var body: some View {
        let settings = analysis.settings
        let shown = analysis.separation
        if let shown {
            // A step is one pixel, whatever unit it is shown in.
            AdjustmentSlider("Smallest distance",
                             help: "Two columns closer than this count as one. Choose it where the curve under the image is flat.",
                             value: Binding(get: { Double(shown) * scale.perPixel },
                                            set: { new in
                                                let pixels = Int((new / scale.perPixel).rounded())
                                                // The slider writes its value back when it only appears: that is no choice of a person.
                                                if pixels != shown { analysis.setSettings { $0.separation = pixels } }
                                            }),
                             in: scale.perPixel...Double(analysis.largestSeparation) * scale.perPixel, step: scale.perPixel,
                             format: .number.precision(.significantDigits(1...3)), unit: scale.unit)
                .accessibilityIdentifier("pad.columns.separation")
        }
        if settings.separation == nil {
            if shown != nil { InspectorNote("Read from the image, where the number of columns stays the same.") }
            if let preview = analysis.preview, preview.search == nil {
                InspectorWarning("No smallest distance gives a steady number of columns in this image.")
                InspectorActionRow {
                    Button("Set by Hand") { analysis.setSettings { $0.separation = 10 } }
                        .accessibilityIdentifier("pad.columns.setSeparation")
                }
            }
        } else {
            InspectorActionRow {
                Button("Read from Image") { analysis.setSettings { $0.separation = nil } }
                    .accessibilityIdentifier("pad.columns.readSeparation")
            }
        }
    }
}

/// What a search seldom needs: the weakest column, an uneven background, the circle of the fit.
private struct ColumnDetailSection: View {
    let analysis: ColumnAnalysis

    var body: some View {
        let settings = analysis.settings
        let weakest = analysis.weakest
        InspectorSection("Search and Fit") {
            AdjustmentSlider("Weakest column", help: "A peak below this part of the brightest pixel is no column",
                             value: Binding(get: { weakest * 100 },
                                            set: { new in if abs(new / 100 - weakest) > 1e-6 { analysis.setSettings { $0.weakest = new / 100 } } }),
                             in: 0...100, format: .number.precision(.fractionLength(1)), unit: "%")
                .accessibilityIdentifier("pad.columns.weakest")
            if settings.weakest != nil {
                InspectorActionRow {
                    Button("Read from Image") { analysis.setSettings { $0.weakest = nil } }
                        .accessibilityIdentifier("pad.columns.readWeakest")
                }
            }
            InspectorSwitchRow("Level the background", help: "Subtracts the image's own blur before the search, for a wedge. The fit is of the image itself.",
                               isOn: Binding(get: { settings.levelsBackground }, set: { new in analysis.setSettings { $0.levelsBackground = new } }))
                .accessibilityIdentifier("pad.columns.levelsBackground")
            AdjustmentSlider("Fitted circle", help: "The radius of the pixels a column is fitted in, as a part of the distance to its nearest neighbour",
                             value: Binding(get: { settings.fitRadius }, set: { new in if abs(new - settings.fitRadius) > 1e-6 { analysis.setSettings { $0.fitRadius = new } } }),
                             in: ColumnSettings.fitRadii, step: 0.01, unit: "of the nearest", defaultValue: ColumnSettings().fitRadius)
                .accessibilityIdentifier("pad.columns.fitRadius")
        }
    }
}

private struct ColumnSelectedSection: View {
    let page: PadColumns
    let column: FoundColumn
    let scale: ParticleScale

    var body: some View {
        let row = ColumnRow(column, scale: scale)
        InspectorSection("Column \(column.id)") {
            InspectorValueRow("x", length(row.x), help: "From the middle of the image's first pixel to the right")
            InspectorValueRow("y", length(row.y), help: "From the middle of the image's first pixel down")
            if column.isFitted {
                InspectorValueRow("Widths", "\(ColumnTableFormat.length(row.major, scale)) × \(length(row.minor))", help: "The two standard deviations of the fitted Gaussian. They include the probe.")
            } else {
                InspectorWarning("The fit failed: the position is the centre of mass.")
            }
            if let nearest = row.nearest { InspectorValueRow("Nearest column", length(nearest)) }
            InspectorActionRow {
                Button("Delete Column", role: .destructive) { page.analysis.delete(column.id, undoIn: page.undoManager()) }
                    .accessibilityIdentifier("pad.columns.delete")
            }
        }
    }

    private func length(_ value: Double?) -> String { "\(ColumnTableFormat.length(value, scale)) \(scale.unit)" }
}
