//
//  ImageRoomColumns.swift
//  Role: the Atom Columns step's settings, the sections of the Image room's inspector: how the columns are searched and fitted, which of the
//        three views is on the picture (the columns, the distances between them, the strain), and what that view measures. The marks are
//        `ColumnOverlay` (UI/ColumnOverlay.swift), the chart and the table `ColumnTablePane` (UI/ColumnTablePane.swift). Presentation only:
//        the numbers are ImagoKit's through `ColumnCompute`, held per file by `ColumnAnalysis`, and the words are `ColumnFormat`'s.
//

import ShellControls
import ShellInspector
import SwiftUI
import TEMCore
import TEMSession

/// The image as the step's views need it: its size and scale, never its pixels (PixelOwnershipTests).
nonisolated struct ColumnImage: Equatable {
    let width: Int
    let height: Int
    let scale: ParticleScale
    /// Counts up for another frame or a recomputed image.
    let generation: Int
}

/// Which view is on the picture and what it measures, then the search.
struct ImageRoomColumnsSection: View {
    let analysis: ColumnAnalysis
    let image: ColumnImage

    /// Another image has other points under the same settings.
    private struct PreviewKey: Equatable { var settings: ColumnSettings; var generation: Int }

    var body: some View {
        Group {
            if analysis.report != nil { ColumnShowSection(analysis: analysis) }
            if analysis.report != nil, analysis.show == .distances { ColumnDistanceSection(analysis: analysis, scale: image.scale) }
            if analysis.report != nil, analysis.show == .strain { ColumnStrainSection(analysis: analysis, image: image) }
            ColumnFindSection(analysis: analysis, scale: image.scale)
                .task(id: PreviewKey(settings: analysis.settings, generation: image.generation)) {
                    // On the one section that is always there: a task on the group would run once for each. A moving slider asks once it rests; the first look
                    // needs no wait.
                    if analysis.preview != nil { try? await Task.sleep(for: .milliseconds(120)) }
                    if !Task.isCancelled { analysis.updatePreview() }
                }
            if let id = analysis.selected, let column = analysis.report?.column(id), analysis.show == .columns, !analysis.showsPreview {
                ColumnSelectedSection(analysis: analysis, column: column, scale: image.scale)
            }
        }
    }
}

// MARK: - What is shown

private struct ColumnShowSection: View {
    let analysis: ColumnAnalysis

    var body: some View {
        InspectorSection("Show") {
            SegmentedPicker(label: "Show", items: ColumnAnalysis.Show.allCases.map { ($0, .title($0.title)) },
                            selection: Binding(get: { analysis.show }, set: { analysis.setShow($0) }))
                .accessibilityIdentifier("columns.show")
            if let failure = analysis.viewFailure { InspectorWarning(failure, systemImage: "xmark.octagon.fill") }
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
                .accessibilityIdentifier("columns.distance")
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
                .accessibilityIdentifier("columns.direction")
            }
        }
    }
}

private struct ColumnStrainSection: View {
    let analysis: ColumnAnalysis
    let image: ColumnImage

    var body: some View {
        let reference = ParticleRegion.clamped(analysis.reference, width: image.width, height: image.height)
        let drawing = analysis.tool == .reference
        InspectorSection("Strain") {
            SegmentedPicker(label: "Strain", items: ColumnStrainMap.Component.allCases.map { ($0, .title($0.title)) },
                            selection: Binding(get: { analysis.component }, set: { analysis.setStrain($0) }))
                .accessibilityIdentifier("columns.strain")
            InspectorNote("x runs to the right and y down. A rotation is positive clockwise.")
            ColumnDirectionRow(analysis: analysis, scale: image.scale)
            InspectorRow("Reference", help: "The mean lattice there counts as unstrained") {
                Text(ParticleRegion.text(reference)).monospacedDigit()
                    .accessibilityIdentifier("columns.reference")
            }
            InspectorActionRow {
                Button(drawing ? "Cancel Drawing" : "Draw Reference") { analysis.setTool(drawing ? .select : .reference) }
                    .help("Drag a rectangle over a part of the image that is not strained")
                    .accessibilityIdentifier("columns.drawReference")
                Button("Whole Image") { analysis.setReference(nil); analysis.setTool(.select) }
                    .disabled(reference == nil)
                    .help(reference == nil ? "The whole image is the reference" : "Take the mean lattice of the whole image")
                    .accessibilityIdentifier("columns.wholeImage")
            }
            if drawing { InspectorNote("Drag a rectangle on the image.") }
        }
    }
}

// MARK: - The search

private struct ColumnFindSection: View {
    let analysis: ColumnAnalysis
    let scale: ParticleScale

    var body: some View {
        let settings = analysis.settings
        InspectorSection("Find") {
            SegmentedPicker(label: "Columns", items: ColumnSettings.Polarity.allCases.map { ($0, .title($0.title)) },
                            selection: Binding(get: { settings.polarity }, set: { new in analysis.setSettings { $0.polarity = new } }))
                .help("Bright for a dark-field image. Dark for a bright-field one, which is searched and fitted as 1 / intensity.")
                .accessibilityIdentifier("columns.polarity")
            ColumnSeparationRows(analysis: analysis, scale: scale)
            if let failure = analysis.failure { InspectorWarning(failure, systemImage: "xmark.octagon.fill") }
            if let failure = analysis.changeFailure { InspectorWarning(failure, systemImage: "xmark.octagon.fill") }
            if analysis.report != nil {
                if !analysis.isCurrent, !analysis.isComputing {
                    InspectorWarning("The settings changed since these columns were found: Find Columns again.", systemImage: "arrow.triangle.2.circlepath")
                }
            } else if !analysis.isComputing, analysis.preview?.search != nil {
                InspectorNote("Each dot is a place the search starts from. Find Columns in the toolbar fits them.")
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
                .accessibilityIdentifier("columns.separation")
        }
        if settings.separation == nil {
            if shown != nil { InspectorNote("Read from the image, where the number of columns stays the same.") }
            if let preview = analysis.preview, preview.search == nil {
                InspectorWarning("No smallest distance gives a steady number of columns in this image.")
                InspectorActionRow {
                    Button("Set by Hand") { analysis.setSettings { $0.separation = 10 } }
                        .accessibilityIdentifier("columns.setSeparation")
                }
            }
        } else {
            InspectorActionRow {
                Button("Read from Image") { analysis.setSettings { $0.separation = nil } }
                    .help("Take the distance where the number of columns stays the same")
                    .accessibilityIdentifier("columns.readSeparation")
            }
        }
    }
}

/// What a search seldom needs, behind the step's More Settings: the weakest column, an uneven background, the circle of the fit.
struct ImageRoomColumnDetailsSection: View {
    let analysis: ColumnAnalysis

    var body: some View {
        let settings = analysis.settings
        let weakest = analysis.weakest
        InspectorSection("Search and Fit") {
            AdjustmentSlider("Weakest column", help: "A peak below this part of the brightest pixel is no column",
                             value: Binding(get: { weakest * 100 },
                                            set: { new in if abs(new / 100 - weakest) > 1e-6 { analysis.setSettings { $0.weakest = new / 100 } } }),
                             in: 0...100, format: .number.precision(.fractionLength(1)), unit: "%")
                .accessibilityIdentifier("columns.weakest")
            if settings.weakest != nil {
                InspectorActionRow {
                    Button("Read from Image") { analysis.setSettings { $0.weakest = nil } }
                        .help("Take the level the reading of the image gives, 2 % mostly")
                        .accessibilityIdentifier("columns.readWeakest")
                }
            }
            InspectorSwitchRow("Level the background", help: "Subtracts the image's own blur before the search, for a wedge. The fit is of the image itself.",
                               isOn: Binding(get: { settings.levelsBackground }, set: { new in analysis.setSettings { $0.levelsBackground = new } }))
                .accessibilityIdentifier("columns.levelsBackground")
            AdjustmentSlider("Fitted circle", help: "The radius of the pixels a column is fitted in, as a part of the distance to its nearest neighbour",
                             value: Binding(get: { settings.fitRadius }, set: { new in if abs(new - settings.fitRadius) > 1e-6 { analysis.setSettings { $0.fitRadius = new } } }),
                             in: ColumnSettings.fitRadii, step: 0.05, unit: "of the nearest", defaultValue: ColumnSettings().fitRadius)
                .accessibilityIdentifier("columns.fitRadius")
        }
    }
}

// MARK: - The column selected

private struct ColumnSelectedSection: View {
    let analysis: ColumnAnalysis
    let column: FoundColumn
    let scale: ParticleScale
    @Environment(\.undoManager) private var undoManager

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
                Button("Delete Column", role: .destructive) { analysis.delete(column.id, undoIn: undoManager) }
                    .accessibilityIdentifier("columns.delete")
            }
        }
    }

    private func length(_ value: Double?) -> String { "\(ColumnTableFormat.length(value, scale)) \(scale.unit)" }
}
