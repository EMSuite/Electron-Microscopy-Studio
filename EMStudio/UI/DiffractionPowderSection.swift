//
//  DiffractionPowderSection.swift
//  Role: the Diffraction room's Powder section (plan row R11, #810): the powder pattern of the room's crystal, and of one more phase
//        to compare with, as rings against q at the pattern's beam energy or as an X-ray pattern against 2θ at a chosen line. The
//        section holds the settings; the stick chart (one colour a phase, the strongest peak of a phase at 100) with the headline of
//        each phase and the overlap and diagnostic marks is the Powder Pattern pane, the peaks the Peaks table under the pattern
//        (#921, `DiffractionSidePane`); its two files are in the toolbar's Export (#1349). Presentation only: every number is `PowderTable`'s over
//        DiffractoKit's `PowderPattern`. The Simulation document (R6, #788) takes the same table when it lands.
//

import Charts
import ShellControls
import ShellInspector
import ShellLayout
import ShellPhaseLibrary
import ShellUndo
import SwiftUI
import DiffractoCore
import DiffractoScattering
import TEMCore
import TEMSession

struct DiffractionPowderSection: View {
    let item: OpenItem
    @Environment(AppState.self) private var appState
    @Environment(\.undoManager) private var undoManager

    private static let degrees = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...2))
    private static let reach = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...3))

    var body: some View {
        let powder = item.diffractionPowder
        let settings = powder.settings
        let others = Self.comparable(for: item, openItems: appState.openItems)
        let table = Self.table(of: item, openItems: appState.openItems)
        InspectorSection("Powder", startsExpanded: false) {
            InspectorRow("Pattern") {
                Picker("Pattern", selection: Binding(get: { settings.kind }, set: { kind in change { $0.setKind(kind) } })) {
                    Text("Electron rings").tag(PowderKind.rings)
                    Text("X-ray").tag(PowderKind.xray)
                }
                .labelsHidden().fixedSize()
                .help("Rings against q at this pattern's beam energy, or an X-ray powder pattern against 2θ")
                .accessibilityIdentifier("diffraction.powder.kind")
            }
            if settings.kind == .xray {
                InspectorRow("Radiation") {
                    Picker("Radiation", selection: Binding(get: { settings.radiation.name ?? "" },
                                                           set: { name in if let line = XRayRadiation.named(name) { change { $0.setRadiation(line) } } })) {
                        ForEach(XRayRadiation.pymatgenLines, id: \.self) { line in
                            Text(PowderTable.radiationName(line)).tag(line.name ?? "")
                        }
                    }
                    .labelsHidden().fixedSize()
                    .help("The X-ray line, pymatgen's list (Cu Kα by default)")
                    .accessibilityIdentifier("diffraction.powder.radiation")
                }
                InspectorRow("2θ from") {
                    OptionalNumericField(title: "Two theta from", value: settings.twoThetaFrom, format: Self.degrees, unit: "°") { from in
                        change { $0.setTwoTheta(from: from, to: settings.twoThetaTo) }
                    }
                    .accessibilityIdentifier("diffraction.powder.from")
                }
                InspectorRow("2θ to") {
                    OptionalNumericField(title: "Two theta to", value: settings.twoThetaTo, format: Self.degrees, unit: "°") { to in
                        change { $0.setTwoTheta(from: settings.twoThetaFrom, to: to) }
                    }
                    .accessibilityIdentifier("diffraction.powder.to")
                }
            } else {
                InspectorRow("q max") {
                    OptionalNumericField(title: "Rings to q max", value: settings.ringReach, format: Self.reach, unit: "Å⁻¹") { reach in
                        change { $0.setReach(reach) }
                    }
                    .help("The rings out to this q (no 2π), 0.2 to 4 Å⁻¹")
                    .accessibilityIdentifier("diffraction.powder.reach")
                }
            }
            InspectorRow("Compare with") {
                Picker("Compare with", selection: Binding(get: { powder.compareWith ?? "" },
                                                          set: { name in change(.changeComparedPhase) { $0.setCompareWith(name.isEmpty ? nil : name) } })) {
                    Text("None").tag("")
                    ForEach(others, id: \.name) { Text($0.name).tag($0.name) }
                }
                .labelsHidden().fixedSize()
                .help("A second phase drawn beside this crystal: a standard, or the crystal of another open pattern")
                .accessibilityIdentifier("diffraction.powder.compare")
            }
            if table.phases.count > 1 {
                InspectorRow("Mark overlaps") {
                    Toggle("Mark overlaps", isOn: Binding(get: { settings.markOverlaps }, set: { on in change { $0.setMarkOverlaps(on) } }))
                        .toggleStyle(.switch).labelsHidden()
                        .help("Marks the peaks one phase shares with the other, and each phase's strongest peak that no other phase has")
                        .accessibilityIdentifier("diffraction.powder.markOverlaps")
                }
            }
            // The pattern, its headlines and its peaks are results: the Powder Pattern pane beside the pattern and the peaks table
            // under it in Powder, the part this section is shown in (#921, #1044).
            if table.patterns.contains(where: { $0 == nil }) {
                InspectorWarning("No pattern could be computed for a phase: the pane says why.")
            }
            InspectorNote("A line pattern for planning and comparison: no instrument profile, no texture, no absorption, no thermal motion.")
        }
    }

    private func change(_ name: UndoName = .changePowderPattern, _ body: (DiffractionPowder) -> Void) {
        item.diffractionPowder.steps.perform(name, in: undoManager, body)
    }

    /// The powder pattern the section draws and Export writes: the room's crystal and the phase it is compared with; none
    /// in a Simulation document that shows no phase (`SimulationEmptyState`), whose crystal is only the calibration standard.
    static func table(of item: OpenItem, openItems: OpenItems) -> PowderTable {
        let analysis = item.diffraction
        let phases = SimulationEmptyState.isShown(for: item) ? []
            : item.diffractionPowder.phases(crystal: analysis.crystal, others: comparable(for: item, openItems: openItems))
        return item.diffractionPowder.table(phases: phases, volts: analysis.volts(for: item.session.imageOrBlank))
    }

    /// The phases this crystal can be compared with: the library's phases (#1137), the room's standards, then the crystals of the
    /// other open patterns, each name once.
    static func comparable(for item: OpenItem, openItems: OpenItems, library: [Phase] = PhaseServices.library.phases) -> [PowderPhase] {
        var seen: Set<String> = [item.diffraction.crystal.name]
        var out: [PowderPhase] = []
        for p in DiffractionPhases.ordered(library) where seen.insert(p.name).inserted { out.append(PowderPhase(name: p.name, structure: p.structure())) }
        for s in StandardCrystals.all where seen.insert(s.name).inserted { out.append(PowderPhase(name: s.name, structure: s.structure)) }
        for other in openItems.items where other.id != item.id {
            let c = other.diffraction.crystal
            if seen.insert(c.name).inserted { out.append(PowderPhase(name: c.name, structure: c.structure)) }
        }
        return out
    }
}

/// The sticks: each peak from 0 to its intensity at its position, one ink and one dash a phase; the strongest of each phase is 100. The peaks
/// that stand free have their indices over them, in their phase's ink (`PowderNames`).
struct DiffractionPowderChart: View {
    let table: PowderTable
    @Environment(\.colorSchemeContrast) private var contrast

    /// The phases' inks, in the table's order; each phase has its dash as well (`OverlaySignal.powderPhase`, #923).
    static let phaseInks: [PlotInk] = [.measured, .model]
    static func ink(_ phaseIndex: Int) -> PlotInk { phaseInks[phaseIndex % phaseInks.count] }

    private var xTitle: String { table.settings.kind == .xray ? "2θ (°)" : "q (Å⁻¹)" }

    /// The intensity of 100, with room over the strongest stick for its indices.
    static let intensity = PlotAxis(name: "Intensity (strongest 100)", domain: 0...118, ticks: [0, 50, 100].map { PlotAxis.Tick($0, label: "\(Int($0))") })

    var body: some View {
        Chart { sticks }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    if let plot = proxy.plotFrame.map({ geometry[$0] }) { names(proxy, plot: plot) }
                }
                .allowsHitTesting(false)
            }
            // The key: each phase's name beside a line in its colour and its dash, never a colour swatch alone.
            .plotAxes(x: .spanning(xTitle, table.settings.range, locale: UnitDisplay.reader), y: Self.intensity, key: key)
            .frame(minHeight: LayoutPolicy.powderChartHeight)
            .spokenChart("Powder pattern", table.phases.indices.map { table.headline(phase: $0, locale: UnitDisplay.reader) }.joined(separator: ". "))
    }

    private var key: [PlotKeyEntry] {
        guard table.phases.count > 1 else { return [] }
        return table.phases.enumerated().map { i, phase in PlotKeyEntry(phase.name, style: Self.ink(i), line: Self.line(i, contrast)) }
    }

    private static func line(_ phaseIndex: Int, _ contrast: ColorSchemeContrast) -> StrokeStyle {
        StrokeStyle(lineWidth: PlotLook.lineWidth(increasedContrast: contrast == .increased), dash: OverlaySignal.powderPhase(phaseIndex).dash)
    }

    @ChartContentBuilder private var sticks: some ChartContent {
        ForEach(table.rows) { row in
            RuleMark(x: .value("Position", row.position), yStart: .value("Foot", 0.0), yEnd: .value("Intensity", row.intensity))
                .foregroundStyle(Self.ink(row.phaseIndex))
                .lineStyle(Self.line(row.phaseIndex, contrast))
        }
    }

    private func names(_ proxy: ChartProxy, plot: CGRect) -> some View {
        let rows = table.rows
        let tops = rows.map { SIMD2(Double(proxy.position(forX: $0.position) ?? -1), Double(proxy.position(forY: $0.intensity) ?? 0)) }
        let boxes = PowderNames.boxes(rows.map(\.hkl), over: tops, strength: rows.map(\.intensity), width: Double(plot.width))
        return ForEach(rows.indices, id: \.self) { i in
            if let box = boxes[i] {
                Text(rows[i].hkl).font(PlotLook.numberFont).fixedSize()
                    .foregroundStyle(Self.ink(rows[i].phaseIndex))
                    .position(x: plot.minX + (box.low.x + box.high.x) / 2, y: plot.minY + (box.low.y + box.high.y) / 2)
            }
        }
    }
}

/// Which sticks of a powder pattern have their indices over them: the strongest first, each only where its name is free of the names already
/// there and of a taller stick beside it. Pure; points, y down.
nonisolated enum PowderNames {
    /// What a name keeps from a stick, its own below it and one beside it, and from the next name.
    static let gap = 2.0
    /// A stick under this share of 100 is a dot at the foot of the plot; a name over it would say more than the picture.
    static let weakest = 2.0

    /// The name's box over each of `tops`: centred on its stick; beginning or ending at it where another stick about as tall stands beside it, so
    /// that both have room, or where the middle is taken; nil without a free place.
    static func boxes(_ names: [String], over tops: [SIMD2<Double>], strength: [Double], width: Double) -> [HKLLabelPlacement.Box?] {
        var boxes = [HKLLabelPlacement.Box?](repeating: nil, count: names.count)
        func isFree(_ box: HKLLabelPlacement.Box, over own: Int) -> Bool {
            let wide: HKLLabelPlacement.Box = (box.low - SIMD2(gap, 0), box.high + SIMD2(gap, 0))
            guard box.low.x >= 0, box.high.x <= width else { return false }
            if boxes.contains(where: { $0.map { HKLLabelPlacement.meet($0, wide) } ?? false }) { return false }
            return !tops.indices.contains { $0 != own && tops[$0].x > wide.low.x && tops[$0].x < wide.high.x && tops[$0].y < box.high.y }
        }
        let order = names.indices.filter { strength[$0] >= weakest }.sorted { (strength[$0], tops[$1].x) > (strength[$1], tops[$0].x) }
        for i in order {
            let size = HKLLabelPlacement.estimatedLabelSize(names[i]), top = tops[i]
            let beside = size.x / 2 - 1
            let rivals = tops.filter { $0.x != top.x && abs($0.x - top.x) < size.x + gap && $0.y < top.y + size.y }
            let away = rivals.min { abs($0.x - top.x) < abs($1.x - top.x) }.map { $0.x > top.x ? -beside : beside } ?? 0
            for shift in [away, 0, beside, -beside] where boxes[i] == nil {
                let low = SIMD2(top.x + shift - size.x / 2, top.y - gap - size.y)
                if isFree((low, low + size), over: i) { boxes[i] = (low, low + size) }
            }
        }
        return boxes
    }
}

/// The words of a peak line. Pure.
nonisolated enum DiffractionPowderText {
    /// "Al 111  d 2.338 Å  38.51°  100 ◆", or "… ⧉ Au" for a peak another phase overlaps.
    static func line(_ row: PowderRow, table: PowderTable, locale: Locale = UnitDisplay.reader) -> String {
        var parts = ["\(row.phase) \(row.hkl)", "d \(Num.fixed(row.d, 3, locale: locale)) Å", table.positionText(row.position, locale: locale),
                     Num.fixed(row.intensity, 0, locale: locale)]
        if row.isDiagnostic { parts.append("◆") }
        if row.isOverlapped { parts.append("⧉ " + row.overlaps.joined(separator: ", ")) }
        return parts.joined(separator: "  ")
    }

    /// The line for VoiceOver: "Al 111, d 2.338 ångström, at 38.51°, intensity 100, diagnostic".
    static func spoken(_ row: PowderRow, table: PowderTable) -> String {
        var parts = ["\(row.phase) \(row.hkl)", "d \(Num.fixed(row.d, 3)) ångström", "at " + table.positionText(row.position, locale: .autoupdatingCurrent),
                     "intensity \(Num.fixed(row.intensity, 0))"]
        if row.isDiagnostic { parts.append("diagnostic") }
        if row.isOverlapped { parts.append("overlapped by " + row.overlaps.joined(separator: ", ")) }
        return parts.joined(separator: ", ")
    }
}
