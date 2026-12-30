//
//  PadParticlesSettings.swift
//  Role: the Particles step's settings on iPad, in inspector rows, the ones the Mac has: what is a particle, how touching ones are parted, the
//        region, and what is done before the threshold. Every value is the shared analysis's; nothing here computes one.
//

import ImagoCore
import ShellControls
import ShellInspector
import ShellUndo
import SwiftUI
import TEMCore
import TEMSession

struct PadParticlesSettings: View {
    let page: PadParticlesPage

    var body: some View {
        if page.image != nil {
            Group {
                PadParticleThresholdSection(page: page)
                PadParticleSeparationSection(page: page)
                PadParticleRegionSection(page: page)
                PadParticleDetailsSection(page: page)
            }
            // A number half typed belongs to the image it was typed for.
            .id(ObjectIdentifier(page))
        } else {
            InspectorNote("The image is being read.")
        }
    }
}

private struct PadParticleThresholdSection: View {
    let page: PadParticlesPage

    var body: some View {
        let analysis = page.analysis, settings = analysis.settings
        InspectorSection("Particles") {
            SegmentedPicker(label: "Particles are", items: ParticleSettings.Polarity.allCases.map { ($0, .title($0.title)) },
                            selection: Binding(get: { settings.polarity }, set: { new in page.change(new == .bright ? .chooseBrightObjects : .chooseDarkObjects) { $0.polarity = new } }))
                .accessibilityIdentifier("pad.particles.polarity")
            SegmentedPicker(label: "Threshold", items: ParticleSettings.Method.allCases.map { ($0, .title($0.title)) },
                            selection: Binding(get: { settings.method }, set: { new in page.change(.changeThresholdMethod) { $0.method = new } }))
                .accessibilityIdentifier("pad.particles.method")
            if settings.method == .otsu {
                if let report = analysis.report, analysis.isCurrent {
                    InspectorValueRow("Otsu\u{2019}s level", ParticleFormat.number(Double(report.thresholdValue)))
                } else {
                    InspectorNote("Otsu\u{2019}s level is found with the particles.")
                }
            } else if let levels = page.levels {
                AdjustmentSlider("Level", value: level(in: levels), in: levels, format: .number.precision(.significantDigits(1...5)))
                    .accessibilityIdentifier("pad.particles.level")
            } else {
                InspectorWarning("The image has one value everywhere, or none: there is nothing to tell apart.")
            }
            InspectorSwitchRow("Tint what is taken", help: "Shows which pixels the threshold takes, while the settings are changed.",
                               isOn: Binding(get: { analysis.previewsMask }, set: { analysis.setPreviewsMask($0) }))
                .accessibilityIdentifier("pad.particles.tint")
            PadWholeNumberRow(title: "Minimum area", unit: "px\u{00B2}", value: settings.minimumArea, range: 1...100_000) { new in page.change(.changeMinimumArea) { $0.minimumArea = new } }
                .accessibilityIdentifier("pad.particles.minimumArea")
            if analysis.report != nil, analysis.showsObjects {
                InspectorActionRow {
                    Button("Hide Outlines") { analysis.hideObjects() }.accessibilityIdentifier("pad.particles.hide")
                }
            }
        }
    }

    /// The settings hold the level as a fraction of the image's range.
    private func level(in range: ClosedRange<Double>) -> Binding<Double> {
        let span = range.upperBound - range.lowerBound
        return Binding(get: { range.lowerBound + page.analysis.settings.thresholdFraction * span },
                       set: { new in page.adjust(.changeLevel) { $0.thresholdFraction = (new - range.lowerBound) / span } })
    }
}

/// What counts as one particle.
private struct PadParticleSeparationSection: View {
    let page: PadParticlesPage

    var body: some View {
        let settings = page.analysis.settings
        InspectorSection("Touching and Cut Particles") {
            InspectorSwitchRow("Split touching particles",
                               isOn: Binding(get: { settings.splitsTouching }, set: { new in page.change(new ? .splitTouchingParticles : .joinTouchingParticles) { $0.splitsTouching = new } }))
                .accessibilityIdentifier("pad.particles.split")
            if settings.splitsTouching {
                PadWholeNumberRow(title: "Centre distance", unit: "px", value: settings.minimumCentreDistance, range: 1...ParticleAnalysis.largestCentreDistance) { new in
                    page.change(.changeCentreDistance) { $0.minimumCentreDistance = new }
                }
                .accessibilityIdentifier("pad.particles.centreDistance")
                InspectorNote("The smallest distance between the centres of two particles. A long thin particle can be split too: raise the distance, or switch the split off.")
            }
            InspectorSwitchRow("Leave out edge particles",
                               isOn: Binding(get: { settings.leavesOutEdge }, set: { new in page.change(new ? .leaveOutEdgeParticles : .keepEdgeParticles) { $0.leavesOutEdge = new } }))
                .accessibilityIdentifier("pad.particles.leaveOutEdge")
        }
    }
}

private struct PadParticleRegionSection: View {
    let page: PadParticlesPage

    var body: some View {
        let region = page.region
        InspectorSection("Region") {
            InspectorValueRow("Looked for in", ParticleRegion.text(region))
            InspectorActionRow {
                if region == nil {
                    Button("Draw Region") { page.tool = .region }
                        .disabled(page.tool == .region)
                        .accessibilityIdentifier("pad.particles.region.draw")
                } else {
                    Button("Whole Image") { page.useWholeImage() }
                        .accessibilityIdentifier("pad.particles.region.clear")
                }
            }
            if region == nil, page.tool == .region { InspectorNote("Drag a box on the image. A particle its border cuts is an edge particle.") }
        }
    }
}

/// The smoothing before the threshold, and which pixels touch.
private struct PadParticleDetailsSection: View {
    let page: PadParticlesPage

    var body: some View {
        let settings = page.analysis.settings
        InspectorSection("Smoothing and Connectivity", startsExpanded: false) {
            AdjustmentSlider("Smoothing", help: "The \u{03C3} of a Gaussian; 0 is none.",
                             value: Binding(get: { settings.sigma }, set: { new in page.adjust(.changeSmoothing) { $0.sigma = new } }),
                             in: 0...10, step: 0.1, format: .number.precision(.fractionLength(1)), unit: "px", defaultValue: 0)
            SegmentedPicker(label: "Connectivity", items: [(Segmentation.Connectivity.four, .title("4-connected")), (.eight, .title("8-connected"))],
                            selection: Binding(get: { settings.connectivity }, set: { new in page.change(.changeConnectivity) { $0.connectivity = new } }))
                .accessibilityIdentifier("pad.particles.connectivity")
        }
    }
}

/// A whole number that is typed; one outside its range becomes the nearest inside.
private struct PadWholeNumberRow: View {
    let title: String
    let unit: String
    let value: Int
    let range: ClosedRange<Int>
    let set: (Int) -> Void

    var body: some View {
        InspectorRow(title) {
            OptionalNumericField(title: title, value: value, format: IntegerFormatStyle<Int>.number.grouping(.never), unit: unit) { typed in
                let new = min(max(typed, range.lowerBound), range.upperBound)
                if new != value { set(new) }
            }
            .keyboardType(.numberPad)
        }
    }
}
