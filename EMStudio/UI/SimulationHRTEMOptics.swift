//
//  SimulationHRTEMOptics.swift
//  Role: the HRTEM image's Microscope section and its transfer function strip (#895, plan row MA3; the mockup brief's "Shared:
//        Microscope" rows and section 3). Voltage, the Optics preset (Uncorrected by default), Cs, focal spread and angular spread;
//        the strip plots the kit's transfer function and envelope against spatial frequency and marks the point resolution, the
//        aperture edge and the phase's strongest spacings. Presentation only; the numbers are SimulatoKit's.
//
//        The strip is a pane under the HRTEM image (#921, `ImagePane`), not an inspector section: a chart is a result (control
//        placement §1). It moves with Defocus.
//

import Charts
import ShellControls
import ShellInspector
import ShellLayout
import SwiftUI
import TEMCore
import TEMSession

struct SimulationMicroscopeSection: View {
    let model: SimulationModel
    /// The document's diffraction state: its typed beam energy is the voltage of both its pattern and its image.
    let analysis: DiffractionAnalysis
    /// Called after every change, so the image follows.
    let changed: () -> Void

    var body: some View {
        let optics = model.optics
        InspectorSection("Microscope") {
            InspectorRow("Voltage") {
                OptionalNumericField(title: "Voltage", value: optics.volts / 1000, format: wholeFormat, unit: "kV") { kV in
                    if set({ $0.volts = kV * 1000 }) { analysis.typedBeamKV = kV }
                }
                .help("The beam energy of the document, its pattern's and its image's; a new voltage computes the exit waves again")
                .accessibilityIdentifier("simulation.microscope.voltage")
            }
            InspectorRow("Optics") {
                let current = HRTEMPreset.of(optics)
                Picker("Optics", selection: Binding(get: { current },
                                                    set: { preset in set { $0 = preset.applied(to: $0) } })) {
                    // Custom is the state the fields put the optics in, never a choice: picking it would change nothing.
                    ForEach(HRTEMPreset.allCases.filter { $0 != .custom || current == .custom }, id: \.self) { preset in
                        Text(preset.rawValue).tag(preset).disabled(preset == .custom)
                    }
                }
                .labelsHidden()
                .help("Uncorrected: Cs 1.0 mm, focal spread 5 nm. Cs Corrected: Cs −0.010 mm, focal spread 3 nm. Custom: the fields were changed")
                .accessibilityIdentifier("simulation.microscope.optics")
            }
            InspectorRow("Cₛ") {
                OptionalNumericField(title: "Spherical aberration", value: optics.csMM, format: fineFormat, unit: "mm") { cs in set { $0.csMM = cs } }
                    .help("Spherical aberration, Cₛ")
                    .accessibilityIdentifier("simulation.microscope.cs")
            }
            InspectorRow("Focal spread") {
                OptionalNumericField(title: "Focal spread", value: optics.focalSpreadNM, format: fineFormat, unit: "nm") { spread in
                    set { $0.focalSpreadNM = spread }
                }
                .help("The 1/e half-width of the focal spread (temporal coherence); 0 for none")
                .accessibilityIdentifier("simulation.microscope.focalSpread")
            }
            InspectorRow("Angular spread") {
                OptionalNumericField(title: "Angular spread", value: optics.angularSpreadMrad, format: fineFormat, unit: "mrad") { spread in
                    set { $0.angularSpreadMrad = spread }
                }
                .help("The beam's divergence (spatial coherence); 0 for none, abTEM's default")
                .accessibilityIdentifier("simulation.microscope.angularSpread")
            }
        }
    }

    /// Edits the optics through the model's one validated path; true when the edit was kept (and the image follows).
    @discardableResult
    private func set(_ edit: (inout HRTEMOptics) -> Void) -> Bool {
        guard model.changeOptics(edit) else { return false }
        changed()
        return true
    }
}

/// The transfer function strip under a Simulation document's HRTEM image (#921): the curve of the document's optics at its defocus,
/// with the phase's strongest spacings within reach; the kit's refusal in its words when it draws none. Nothing for another image, or
/// once the document is closed.
struct HRTEMTransferStrip: View {
    let item: OpenItem
    @Environment(AppState.self) private var appState

    var body: some View {
        if DemoDocuments.isHRTEM(item.url), let simulation = appState.simulationDocument(ofHRTEM: item) {
            let model = simulation.multislice
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                switch Result(catching: { try HRTEMTransferCurve.of(model.optics, defocusNM: model.effectiveDefocusNM) }) {
                case .success(let curve):
                    let reach = curve.frequencies.last ?? 0
                    SimulationTransferChart(curve: curve,
                                            spacings: simulation.diffraction.strongestSpacings().filter { 10 / $0.d <= reach })
                case .failure(let error):
                    InspectorWarning("No transfer function: \(ErrorDetail.text(error))", font: .callout)
                }
            }
            .padding(8)
        }
    }
}

/// The transfer function chart: it moves with Defocus. Each of the phase's strongest spacings has a line from the foot of the plot to a dot on
/// the curve, so how strongly and with which sign it is transferred is read at the dot.
struct SimulationTransferChart: View {
    let curve: HRTEMTransferCurve
    /// The phase's strongest spacings: hkl and d, Å.
    let spacings: [(label: String, d: Double)]

    /// −1 to 1, with a line of words over the curve (the names of its marks) and one under it (the spacings' indices).
    private static let transfer = PlotAxis(name: "Transfer function", domain: -1.4 ... 1.4,
                                           ticks: [PlotAxis.Tick(-1, label: "−1"), PlotAxis.Tick(0, label: "0"), PlotAxis.Tick(1, label: "1")])

    /// A spacing on the plot: its frequency, the curve's value there, and its indices where they have room.
    private struct Drop: Identifiable {
        let id: Int
        let frequency: Double
        let value: Double
        let indices: String?
    }

    /// The curve's last frequency, 1/nm: the axis ends there, and a mark beyond it is not drawn.
    private var reach: Double { curve.frequencies.last ?? 1 }

    var body: some View {
        Chart {
            edges(point: withinReach(curve.pointResolutionAngstrom.map { 10 / $0 }), aperture: withinReach(curve.apertureFrequency))
            dropLines(drops)
            curves
        }
        .plotAxes(x: .spanning("Spatial frequency (nm⁻¹)", 0 ... reach, locale: UnitDisplay.reader), y: Self.transfer,
                  key: curve.envelope == nil ? [] : [PlotKeyEntry("Transfer", ink: .model), PlotKeyEntry("Envelope", ink: .background)])
        .frame(height: LayoutPolicy.transferChartHeight)
        .spokenChart("Transfer function", accessibilityValue)
        .accessibilityIdentifier("simulation.hrtem.transfer")
    }

    private func withinReach(_ frequency: Double?) -> Double? { frequency.flatMap { $0 <= reach ? $0 : nil } }

    /// Every spacing keeps its line; indices that would overlap a stronger one's are left out (#1085), as the pattern's hkl labels are (#1045).
    /// The spoken value names them all.
    private var drops: [Drop] {
        let frequencies = spacings.map { 10 / $0.d }
        let labelled = TransferSpacingLabels.labelled(frequencies, across: reach)
        return frequencies.indices.map { i in
            Drop(id: i, frequency: frequencies[i], value: TransferSpacingLabels.value(of: curve.transfer, over: curve.frequencies, at: frequencies[i]),
                 indices: labelled.contains(i) ? spacings[i].label : nil)
        }
    }

    @ChartContentBuilder private var curves: some ChartContent {
        if let envelope = curve.envelope {
            ForEach(curve.frequencies.indices, id: \.self) { i in
                LineMark(x: .value("Spatial frequency", curve.frequencies[i]), y: .value("Transfer", envelope[i]), series: .value("Curve", "Envelope"))
                    .plotInk(.background)
            }
        }
        ForEach(curve.frequencies.indices, id: \.self) { i in
            LineMark(x: .value("Spatial frequency", curve.frequencies[i]), y: .value("Transfer", curve.transfer[i]), series: .value("Curve", "Transfer"))
                .plotInk(.model)
        }
    }

    /// The point resolution and the aperture's edge. Where both are drawn, each has its name on its outer side, so the two never meet.
    @ChartContentBuilder private func edges(point: Double?, aperture: Double?) -> some ChartContent {
        if let point {
            RuleMark(x: .value("Point resolution", point))
                .plotInk(.selected)
                .ruleWord("point resolution \(UnitDisplay.number(10 / point, digits: 3)) Å", on: point < (aperture ?? 0) ? .leading : .trailing)
        }
        if let aperture {
            RuleMark(x: .value("Aperture", aperture))
                .foregroundStyle(PlotInk.selected)
                .lineStyle(StrokeStyle(lineWidth: PlotLook.baseWidth, dash: [2, 2]))
                .ruleWord("aperture", on: aperture <= (point ?? 0) ? .leading : .trailing)
        }
    }

    @ChartContentBuilder private func dropLines(_ drops: [Drop]) -> some ChartContent {
        ForEach(drops) { drop in
            RuleMark(x: .value("Spacing", drop.frequency), yStart: .value("Transfer", -1.0), yEnd: .value("Transfer", drop.value))
                .foregroundStyle(PlotRule.base)
                .lineStyle(StrokeStyle(lineWidth: PlotLook.baseWidth))
                .annotation(position: .bottom, spacing: 1, overflowResolution: .init(x: .fit(to: .plot), y: .disabled)) {
                    if let indices = drop.indices { Text(indices).font(PlotLook.numberFont).foregroundStyle(PlotLook.words).fixedSize() }
                }
        }
        ForEach(drops) { drop in
            PointMark(x: .value("Spacing", drop.frequency), y: .value("Transfer", drop.value))
                .foregroundStyle(PlotInk.model)
                .symbolSize(24)
        }
    }

    private var accessibilityValue: String {
        var parts: [String] = []
        if let r = curve.pointResolutionAngstrom { parts.append("point resolution \(UnitDisplay.number(r, digits: 3)) ångström") }
        if let edge = curve.apertureFrequency { parts.append("aperture at \(UnitDisplay.number(edge, digits: 3)) per nanometre") }
        parts += spacings.map { "\($0.label) at \(UnitDisplay.number($0.d, digits: 3)) ångström" }
        return parts.joined(separator: ", ")
    }
}

/// Which spacings under the transfer function carry their hkl (#1085): strongest first, a label only where it is at least `gap` of the
/// axis from every label already kept, so {220} is never drawn over {311}'s.
nonisolated enum TransferSpacingLabels {
    /// The share of the axis one caption label needs ("{220}" at caption size on the inspector's chart).
    static let gap = 0.12

    /// The indices of `frequencies` (1/nm, strongest first) whose labels are drawn, on an axis from 0 to `across` 1/nm.
    static func labelled(_ frequencies: [Double], across: Double) -> Set<Int> {
        guard across > 0 else { return Set(frequencies.indices) }
        var kept: [Double] = [], out = Set<Int>()
        for (i, f) in frequencies.enumerated() where kept.allSatisfy({ abs($0 - f) >= gap * across }) {
            kept.append(f)
            out.insert(i)
        }
        return out
    }

    /// The transfer at `frequency`, on the straight line between the curve's two points beside it; its end beyond them.
    static func value(of transfer: [Double], over frequencies: [Double], at frequency: Double) -> Double {
        guard let next = frequencies.firstIndex(where: { $0 >= frequency }) else { return transfer.last ?? 0 }
        guard next > 0 else { return transfer.first ?? 0 }
        let low = frequencies[next - 1], share = (frequency - low) / (frequencies[next] - low)
        return transfer[next - 1] + (transfer[next] - transfer[next - 1]) * share
    }
}

private let wholeFormat = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...1))
private let fineFormat = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...3))
