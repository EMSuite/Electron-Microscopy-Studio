//
//  ImageRoomDisplay.swift
//  Role: the Image room's Display section (Settings tab, under Calibration): the colormap, the contrast (Auto or the full range) with the
//        histogram and its window, the gamma, Show Scale Bar — each the open file's own (`ImagePresentation`) — and, on a render, why the
//        bar starts hidden. Display only: nothing here reaches a number.
//

import ShellControls
import ShellInspector
import ShellLayout
import ShellMetal
import SwiftUI
import ImagoCore
import TEMCore
import TEMSession

/// Colormap, histogram and window, gamma, scale bar — for the selected file. The one Display section of the image rooms (control
/// placement §5): the Diffraction room draws it for its pattern with the log switch above the scale bar's.
struct ImageRoomDisplaySection: View {
    @Bindable var presentation: ImagePresentation
    /// The section's title: "Display" (a room with two pictures uses `PaneDisplaySection` instead).
    var title = "Display"
    /// The colormap pop-up's and the log switch's identifiers, the room's own (spelled whole: the inventory finds them by name).
    var colormapID = "image.colormap"
    var logID = "diffraction.log"
    /// The pattern's log display, a switch row above the scale bar's; nil in a room without a pattern.
    var log: Binding<Bool>?
    /// The rows of the databar left out of the image shown, and its edge: with any, the note that says whether the strip is drawn
    /// (`SEMDatabarNote`); 0 without one.
    var databarRows = 0
    var databarEdge = ImageDatabar.Edge.bottom
    /// Whether the file shown is a render (`ImagePresentation.startsWithScaleBar(notes:)` false): a note under Show Scale Bar says
    /// why its bar starts hidden.
    var isRender = false
    /// Whether the section opens before the person opens or closes it (a Diffraction part whose job is not the picture: #1044).
    var startsExpanded = true

    var body: some View {
        InspectorSection(title, startsExpanded: startsExpanded) {
            ImageRoomDisplayRows(presentation: presentation, colormapID: colormapID, logID: logID, log: log,
                                 databarRows: databarRows, databarEdge: databarEdge, isRender: isRender)
        }
    }
}

/// The Display section's rows without their section: colormap, the histogram's window, gamma, the pattern's log, the scale bar and
/// the databar. `ImageRoomDisplaySection` wraps them; a room with two pictures shows them under its one Display section's Map · Pattern
/// switch (`PaneDisplaySection`).
struct ImageRoomDisplayRows: View {
    @Bindable var presentation: ImagePresentation
    var colormapID = "image.colormap"
    var logID = "diffraction.log"
    var log: Binding<Bool>?
    var databarRows = 0
    var databarEdge = ImageDatabar.Edge.bottom
    /// A render: the note under Show Scale Bar (`ImagePresentation.renderScaleBarNote`).
    var isRender = false

    /// The picture's log switch is named for what it changes (#1042): the histogram's own log y-axis sits in the histogram's footer
    /// (EMSuiteUI's `HistogramChart`), and two rows that both read "Log" did not say which was which.
    nonisolated static let logTitle = "Log intensity"

    /// Gray first: the TEM convention.
    private static let colormaps: [ColormapKind] = [.gray, .inferno, .viridis, .rdbu]

    var body: some View {
        Group {
            InspectorRow("Colormap") {
                Picker("Colormap", selection: $presentation.colormap) {
                    ForEach(Self.colormaps) { Text($0.displayName).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .accessibilityIdentifier(colormapID)
            }
            if let histogram = presentation.canvas?.histogram {
                if let quantiles = presentation.defaultQuantiles { contrastRow(quantiles) }
                IntensityHistogramView(histogram: histogram,
                                       low: edge(\.windowLow, default: histogram.minimum),
                                       high: edge(\.windowHigh, default: histogram.maximum),
                                       reset: presentation.resetRange)
            } else {
                InspectorNote("No finite value: there is no histogram.")
            }
            AdjustmentSlider("Gamma", value: $presentation.gamma, in: 0.2...5,
                             format: .number.precision(.fractionLength(2)), defaultValue: 1)
            if let log {
                InspectorRow(Self.logTitle) {
                    Toggle(Self.logTitle, isOn: log)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .accessibilityIdentifier(logID)
                }
                .help("Draw log₁₀(1 + I): a pattern spans decades. Display only.")
            }
            InspectorRow("Show Scale Bar") {
                Toggle("Show Scale Bar", isOn: $presentation.showsScaleBar)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            // A render may carry its own bar in its pixels, where macTEM draws its own: why the bar started hidden.
            if isRender { InspectorNote(ImagePresentation.renderScaleBarNote) }
            if databarRows > 0 { SEMDatabarNote(rows: databarRows, edge: databarEdge) }
        }
    }

    /// Where the contrast window comes from, for a picture that opens without its outliers: Auto, or every value it holds. "Set by Hand" is
    /// listed only while the histogram's handles or a held stack frame set the window: a state, not a choice.
    private func contrastRow(_ quantiles: ClosedRange<Double>) -> some View {
        InspectorRow("Contrast") {
            Picker("Contrast", selection: Binding(get: { presentation.contrast }, set: { choice in
                switch choice {
                case .automatic: presentation.resetWindow()
                case .fullRange: presentation.showFullRange()
                case .own: break
                }
            })) {
                Text("Auto").tag(ImagePresentation.Contrast.automatic)
                Text("Full Range").tag(ImagePresentation.Contrast.fullRange)
                if presentation.contrast == .own { Text("Set by Hand").tag(ImagePresentation.Contrast.own) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            .accessibilityIdentifier("display.contrast")
        }
        .help(Self.contrastHelp(quantiles))
    }

    /// What Auto leaves out, said with the picture's own share: half a percent of an image at each end, the brightest of a pattern alone.
    nonisolated static func contrastHelp(_ quantiles: ClosedRange<Double>) -> String {
        func share(_ part: Double) -> String { (part * 100).formatted(.number.precision(.fractionLength(0...1))) }
        let auto = quantiles.lowerBound > 0
            ? "the darkest and the brightest \(share(quantiles.lowerBound)) % of the pixels, so a few hot or dead ones do not take the contrast."
            : "the brightest \(share(1 - quantiles.upperBound)) % of the pixels, so the direct beam does not take the contrast."
        return "Auto leaves out \(auto) Full Range shows every value. The histogram's handles set the window by hand. Display only."
    }

    /// A window edge as a value the histogram can drag: the stored edge, else the data's own extreme.
    private func edge(_ keyPath: ReferenceWritableKeyPath<ImagePresentation, Float?>, default extreme: Float) -> Binding<Float> {
        Binding(get: { presentation[keyPath: keyPath] ?? extreme },
                set: { presentation[keyPath: keyPath] = $0 })
    }
}

/// The histogram of the file's finite raw pixels: the bins and the extremes are TEMCore's `IntensityHistogram` (computed once at
/// open, off the main actor); the drawing, the contrast window's two handles and the min · mean · max footer are ShellControls'
/// `HistogramChart` (suite task 8, MacEMUI). This adapter holds the window in the image's raw values, as `ImagePresentation`
/// does, and hands the chart fractions of the data's range.
struct IntensityHistogramView: View {
    let histogram: IntensityHistogram
    @Binding var low: Float
    @Binding var high: Float
    let reset: () -> Void

    private var span: Float { histogram.maximum - histogram.minimum }

    /// A raw window edge as a fraction of the data's range, and back.
    private func fraction(of raw: Binding<Float>) -> Binding<Float> {
        Binding(
            get: { span > 0 ? min(max((raw.wrappedValue - histogram.minimum) / span, 0), 1) : 0 },
            set: { raw.wrappedValue = Self.edge(at: $0, from: histogram.minimum, to: histogram.maximum) })
    }

    /// The raw value at `fraction` of the data's range, never outside it: a handle is dragged past the chart's end as easily as to it, and
    /// an edge below the lowest value the file holds would dim the picture with nothing on the chart to show why.
    static func edge(at fraction: Float, from minimum: Float, to maximum: Float) -> Float {
        min(max(minimum + fraction * (maximum - minimum), minimum), maximum)
    }

    var body: some View {
        HistogramChart(
            counts: histogram.counts,
            statistics: HistogramStatistics(minimum: histogram.minimum, maximum: histogram.maximum, mean: Float(histogram.mean)),
            rangeLo: fraction(of: $low), rangeHi: fraction(of: $high),
            reset: reset)
            .padding(.vertical, 2)
    }
}
