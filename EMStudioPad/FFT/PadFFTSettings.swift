//
//  PadFFTSettings.swift
//  Role: the FFT step's settings on iPad, in inspector rows: the selected spot, the box, what is done before the transform, the transform's
//        contrast and how spots are found. Every value is the shared analysis's; nothing here computes one.
//

import ImagoCore
import ImagoFFT
import ShellControls
import ShellInspector
import ShellUndo
import SwiftUI
import TEMCore
import TEMSession

struct PadFFTSettings: View {
    let page: PadFFTPage

    var body: some View {
        if let image = page.image {
            Group {
                PadFFTBoxSection(page: page, image: image)
                PadFFTContrastSection(analysis: page.analysis)
                PadFFTPreprocessSection(page: page)
                // Below the transform's sliders: the first step of one empties the list, and what goes with it would move the slider under the finger.
                PadFFTFinderSection(page: page, image: image)
                if let spot = page.selected { PadFFTSpotSection(page: page, spot: spot, image: image) }
            }
            // A number half typed belongs to the image it was typed for.
            .id(ObjectIdentifier(page))
        } else {
            InspectorNote("The image is being read.")
        }
    }
}

private struct PadFFTSpotSection: View {
    let page: PadFFTPage
    let spot: FFTSpot
    let image: CalibratedImage

    var body: some View {
        InspectorSection("Spot \(spot.number)") {
            switch spot.outcome {
            case .measuring: InspectorNote(FFTRoomFormat.spotValue(spot))
            case .refused(let failure): InspectorWarning(FFTRoomFormat.touchRefusal(failure))
            case .measured(let measured):
                InspectorValueRow("Spacing", FFTRoomFormat.length(measured.d, unit: measured.units))
                InspectorValueRow("Spatial frequency", FFTRoomFormat.reciprocal(measured.q, realUnit: measured.units))
                if let angle = FFTSpotAngles.angles(page.spots)[spot.id] {
                    InspectorValueRow("Angle", FFTRoomFormat.angleText(angle), help: "To the first spot in the list that was measured.")
                }
                if let chance = FFTRoomFormat.chanceText(spot) {
                    InspectorValueRow("Chance it is noise", chance, help: FFTRoomFormat.chanceHelp)
                } else if let contrast = FFTRoomFormat.contrastText(spot) {
                    InspectorValueRow("Contrast", contrast, help: FFTRoomFormat.contrastHelp)
                }
                if measured.neighbour { InspectorWarning(FFTRoomFormat.neighbourNote) }
                let key = spot.spectrumKey
                InspectorNote(FFTRoomFormat.measuredOn(key.crop, imageWidth: image.width, imageHeight: image.height, preprocess: key.preprocess))
                if let accuracy = FFTRoomFormat.accuracyNote(width: key.crop?.width ?? image.width, height: key.crop?.height ?? image.height) { InspectorNote(accuracy) }
            }
            InspectorActionRow {
                Button("Remove", systemImage: "trash", role: .destructive) { page.remove([spot.id]) }
                    .accessibilityIdentifier("pad.fft.spot.remove")
            }
        }
    }
}

/// Where the box is, in numbers, and the two boxes nobody has to draw.
private struct PadFFTBoxSection: View {
    let page: PadFFTPage
    let image: CalibratedImage

    var body: some View {
        let region = page.analysis.region, centred = FFTRegion.centredSquare(width: image.width, height: image.height)
        InspectorSection("Box") {
            if let region {
                ForEach(FFTRoomFormat.RegionField.allCases, id: \.self) { field in
                    InspectorRow(field.title) {
                        OptionalNumericField(title: field.spokenTitle, value: field.value(of: region), format: IntegerFormatStyle<Int>.number.grouping(.never), unit: "px") { typed in
                            guard let current = page.analysis.region else { return }
                            page.set(FFTRoomFormat.region(typing: typed, into: field, current: current, width: image.width, height: image.height) ?? current, .changeRegion)
                        }
                        .accessibilityIdentifier("pad.\(field.identifier)")
                    }
                }
            } else {
                InspectorValueRow("Transformed", FFTRoomFormat.transformedKind(nil))
            }
            if let spectrum = page.analysis.spectrum { step(of: spectrum) }
            if centred == nil {
                InspectorNote(FFTRoomFormat.noRegionPossible)
            } else {
                InspectorActionRow {
                    Button("Whole Image") { page.set(nil, .clearRegion) }
                        .disabled(region == nil)
                        .accessibilityIdentifier("pad.fft.region.clear")
                    Button("Centred Square") { page.set(centred, .useCentredSquare) }
                        .disabled(centred == region)
                        .accessibilityIdentifier("pad.fft.region.centredSquare")
                }
            }
        }
    }

    @ViewBuilder private func step(of spectrum: FFTSpectrumProduct) -> some View {
        let steps = FFTRoomFormat.frequencySteps(spacingX: spectrum.spacingX, unitsX: spectrum.unitsX, spacingY: spectrum.spacingY, unitsY: spectrum.unitsY)
        let help = "From one pixel of the transform to the next."
        if steps.x == steps.y {
            InspectorValueRow("Frequency step", steps.x, help: help)
        } else {
            InspectorValueRow("Frequency step, across", steps.x, help: help)
            InspectorValueRow("Frequency step, down", steps.y, help: help)
        }
    }
}

/// The transform's window over its histogram. It is only a view, so it is no step of undo.
private struct PadFFTContrastSection: View {
    let analysis: FFTAnalysis

    var body: some View {
        if let spectrum = analysis.spectrum, let histogram = spectrum.canvas.histogram {
            InspectorSection("Contrast") {
                HistogramChart(counts: histogram.counts,
                               statistics: HistogramStatistics(minimum: histogram.minimum, maximum: histogram.maximum, mean: Float(histogram.mean)),
                               rangeLo: edge(\.spectrumWindowLow, else: spectrum.defaultWindow?.low ?? histogram.minimum, histogram.minimum, histogram.maximum),
                               rangeHi: edge(\.spectrumWindowHigh, else: spectrum.defaultWindow?.high ?? histogram.maximum, histogram.minimum, histogram.maximum),
                               reset: { analysis.spectrumWindowLow = nil; analysis.spectrumWindowHigh = nil })
                    .accessibilityIdentifier("pad.fft.histogram")
                InspectorNote(FFTRoomFormat.displayValueNote)
            }
        }
    }

    /// A window edge as a fraction of the values' range.
    private func edge(_ path: ReferenceWritableKeyPath<FFTAnalysis, Float?>, else standard: Float, _ low: Float, _ high: Float) -> Binding<Float> {
        let span = max(high - low, .leastNormalMagnitude)
        return Binding(get: { min(max(((analysis[keyPath: path] ?? standard) - low) / span, 0), 1) },
                       set: { analysis[keyPath: path] = DisplayWindow.edge(at: $0, from: low, to: high) })
    }
}

/// How Find Spots looks; it uses these the next time.
private struct PadFFTFinderSection: View {
    let page: PadFFTPage
    let image: CalibratedImage

    var body: some View {
        let analysis = page.analysis
        InspectorSection("Find Spots") {
            if analysis.spotsWereFoundOnOpen, !page.spots.isEmpty { InspectorNote(FFTRoomFormat.foundOnOpen) }
            SegmentedPicker(label: "Find", items: FFTSpotFinder.Method.allCases.map { ($0, .title($0.title)) },
                            selection: Binding(get: { analysis.spotFinder.method }, set: { new in change { $0.setSpotFinder(method: new) } }))
                .accessibilityIdentifier("pad.fft.finderMethod")
            if analysis.spotFinder.method == .strongest {
                AdjustmentSlider("Threshold", help: "How far above the darkest value a spot must rise, as a part of the range.",
                                 value: Binding(get: { analysis.spotFinder.thresholdFraction }, set: { new in change { $0.setSpotFinder(thresholdFraction: new) } }), in: 0.05...0.99)
            }
            AdjustmentSlider("Minimum distance", help: "Between two spots.",
                             value: Binding(get: { Double(analysis.spotFinder.minDistance) }, set: { new in change { $0.setSpotFinder(minDistance: Int(new.rounded())) } }),
                             in: 2...64, step: 1, format: .number.precision(.fractionLength(0)), unit: "px")
            AdjustmentSlider("Most spots", value: Binding(get: { Double(analysis.spotFinder.count) }, set: { new in change { $0.setSpotFinder(count: Int(new.rounded())) } }),
                             in: 1...40, step: 1, format: .number.precision(.fractionLength(0)))
            InspectorActionRow {
                Button("Find Spots") { page.findSpots() }
                    .disabled(analysis.isFindingSpots || !analysis.isSpectrumCurrent)
                    .accessibilityIdentifier("pad.fft.find")
                Button("Remove All", role: .destructive) { page.remove(page.analysis.spots.map(\.id)) }
                    .disabled(analysis.spots.isEmpty)
                    .accessibilityIdentifier("pad.fft.removeAll")
            }
        }
    }

    /// The values a slider runs through are one step.
    private func change(_ body: (FFTAnalysis) -> Void) {
        page.goOn()
        page.analysis.steps.nudge(.changeSpotFinder, in: page.undoManager, body)
    }
}

/// What is done to the pixels before they are transformed: a window, smoothing, a band-pass.
private struct PadFFTPreprocessSection: View {
    let page: PadFFTPage

    private enum Band: String, CaseIterable, Identifiable {
        case none = "None", differenceOfGaussians = "Difference of Gaussians", highPass = "Butterworth high-pass", lowPass = "Butterworth low-pass"
        var id: String { rawValue }
    }

    var body: some View {
        let before = page.analysis.preprocess
        InspectorSection("Before the Transform") {
            InspectorRow("Window", help: "Tapers the edges: a hard edge draws a bright cross.") {
                Picker("Window", selection: Binding(get: { before.window }, set: { new in change(.changeWindow) { $0.window = new } })) {
                    ForEach(FFTPreprocess.Window.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .accessibilityIdentifier("pad.fft.window")
            }
            AdjustmentSlider("Smoothing", help: "The \u{03C3} of a Gaussian; 0 is none.", value: smoothing, in: 0...10, step: 0.1,
                             format: .number.precision(.fractionLength(1)), unit: "px", defaultValue: 0)
            InspectorRow("Band-pass") {
                Picker("Band-pass", selection: Binding(get: { band }, set: { choose($0) })) {
                    ForEach(Band.allCases) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()
                .accessibilityIdentifier("pad.fft.bandpass")
            }
            switch before.bandpass {
            case .none: EmptyView()
            case .differenceOfGaussians(let low):
                AdjustmentSlider("Low \u{03C3}", value: Binding(get: { low }, set: { new in change(.changeBandPass) { $0.bandpass = .differenceOfGaussians(lowSigma: new) } }),
                                 in: 0.1...50, step: 0.1, format: .number.precision(.fractionLength(1)), unit: "px", defaultValue: 2)
            case .butterworth(let cutoff, let isHigh):
                AdjustmentSlider("Cutoff", help: FFTPreprocess.cutoffHelp,
                                 value: Binding(get: { cutoff }, set: { new in change(.changeBandPass) { $0.bandpass = .butterworth(cutoff: new, highPass: isHigh) } }),
                                 in: 0.001...0.5, step: 0.001, format: .number.precision(.fractionLength(3)), unit: FFTPreprocess.cutoffUnit, defaultValue: 0.1)
            }
            if !before.isNone { InspectorNote("Before the transform: \(before.summary).") }
        }
    }

    private var smoothing: Binding<Double> {
        Binding(get: { if case .gaussian(let sigma) = page.analysis.preprocess.smoothing { sigma } else { 0 } },
                set: { new in change(.changeSmoothing) { $0.smoothing = new < 0.1 ? .none : .gaussian(sigma: new) } })
    }

    private var band: Band {
        switch page.analysis.preprocess.bandpass {
        case .none: .none
        case .differenceOfGaussians: .differenceOfGaussians
        case .butterworth(_, let isHigh): isHigh ? .highPass : .lowPass
        }
    }

    private func choose(_ band: Band) {
        change(.changeBandPass) {
            var cutoff = 0.1
            if case .butterworth(let now, _) = $0.bandpass { cutoff = now }
            switch band {
            case .none: $0.bandpass = .none
            case .differenceOfGaussians: $0.bandpass = .differenceOfGaussians(lowSigma: 2)
            case .highPass: $0.bandpass = .butterworth(cutoff: cutoff, highPass: true)
            case .lowPass: $0.bandpass = .butterworth(cutoff: cutoff, highPass: false)
            }
        }
    }

    /// The values a slider runs through are one step.
    private func change(_ name: UndoName, _ edit: (inout FFTPreprocess) -> Void) {
        var new = page.analysis.preprocess
        edit(&new)
        page.goOn()
        guard new != page.analysis.preprocess else { return }
        page.analysis.steps.nudge(name, in: page.undoManager) { $0.setPreprocess(new) }
    }
}
