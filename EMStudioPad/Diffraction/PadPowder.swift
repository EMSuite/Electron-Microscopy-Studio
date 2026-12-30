//
//  PadPowder.swift
//  Role: the Powder step on iPad: the calculated rings or X-ray peaks of the pattern's crystal and of one phase beside it, and how the rings
//        fitted in Calibrate lie on them. The calculated pattern, its marks and its words are the Mac's (`PowderTable`); a fitted ring and its q
//        are the readout's. A ring lies on a peak within the overlap tolerance the table itself uses.
//

import DiffractoGeometry
import DiffractoScattering
import Foundation
import ShellInspector
import ShellPad
import ShellUndo
import SwiftUI
import TEMCore
import TEMSession

/// The fitted rings against the calculated ones.
nonisolated struct PadPowderMatch {
    struct Ring: Identifiable, Equatable {
        let id: UUID
        let number: Int
        let q: Double
        /// It gave the scale, so it lies on its own peak whatever the pattern is.
        let isScale: Bool
    }

    let table: PowderTable
    let rings: [Ring]

    /// Only rings are compared: an X-ray pattern has another axis.
    init(table: PowderTable, rings: [Ring]) {
        self.table = table
        self.rings = table.settings.kind == .rings ? rings : []
    }

    /// The peak of a phase nearest to a ring, within the table's tolerance; nil where the ring lies on none.
    func peak(for ring: Ring, phase: Int) -> PowderRow? {
        table.rows.filter { $0.phaseIndex == phase && abs($0.position - ring.q) <= table.settings.ringResolutionFraction * $0.position }
            .min { abs($0.position - ring.q) < abs($1.position - ring.q) }
    }

    /// The ring that lies nearest to a peak, of those whose peak it is.
    func ring(on row: PowderRow) -> Ring? {
        rings.filter { peak(for: $0, phase: row.phaseIndex)?.id == row.id }.min { abs($0.q - row.position) < abs($1.q - row.position) }
    }

    /// The rings that say something about the phase: not the scale's, and not one past the last calculated peak.
    var telling: [Ring] { rings.filter { !$0.isScale && $0.q <= table.settings.ringReach } }
    /// The rings no peak was calculated for.
    var beyond: [Ring] { rings.filter { !$0.isScale && $0.q > table.settings.ringReach } }
    func count(phase: Int) -> Int { telling.count { peak(for: $0, phase: phase) != nil } }
}

extension PadPatternPage {
    var powder: DiffractionPowder { item.diffractionPowder }

    func powderMatch(in items: OpenItems) -> PadPowderMatch {
        PadPowderMatch(table: DiffractionPowderSection.table(of: item, openItems: items), rings: rows.compactMap { row in
            guard row.kind == .ring, let q = row.q, q.isFinite else { return nil }
            return PadPowderMatch.Ring(id: row.id, number: row.number, q: q, isScale: isScale(row.isCalibrating))
        })
    }

    func setPowder(_ name: UndoName = .changePowderPattern, _ body: (DiffractionPowder) -> Void) {
        goOn()
        powder.steps.perform(name, in: stepsUndoManager, body)
    }

    func setPowderRange(from: Double, to: Double) {
        guard min(from, to) >= 1, max(from, to) <= 179, from != to else { return refuse("Range not set", "2θ goes from 1° to 179°.") }
        setPowder { $0.setTwoTheta(from: from, to: to) }
    }

    func setPowderReach(_ reach: Double) {
        guard (0.2 ... 4).contains(reach) else { return refuse("q max not set", "It goes from 0.2 to 4 Å⁻¹.") }
        setPowder { $0.setReach(reach) }
    }

    /// The calculated ring under a touch on the pattern, within a finger's reach (in pixels).
    func powderPeak(at pixel: CGPoint, reach: Double, in table: PowderTable) -> PowderRow.ID? {
        guard table.settings.kind == .rings, let calibration, let centre = analysis.centre else { return nil }
        let at = PictureCorner.imagePoint(pixel), radius = hypot(at.x - centre.column, at.y - centre.row)
        return table.rows.map { ($0.id, abs(calibration.radius(q: $0.position) - radius)) }.filter { $0.1 <= reach }.min { $0.1 < $1.1 }?.0
    }

    func powderSentence(_ match: PadPowderMatch) -> PadSentence {
        if let refusal { return PadSentence(.check, refusal.title, detail: refusal.reason.asSentence) }
        let table = match.table, locale = UnitDisplay.reader
        if let row = table.rows.first(where: { $0.id == powderPeakID }) { return PadPowderWords.said(row, match) }
        if let index = table.patterns.firstIndex(where: { $0 == nil }) {
            let words = PadTiltWords.parts(table.headline(phase: index, locale: locale), at: ": ")
            return PadSentence(.check, "\(words.title) has no pattern", detail: words.detail?.asSentence)
        }
        guard !table.phases.isEmpty else { return PadSentence(.empty, "No phase") }
        let headline = PadTiltWords.parts(table.headline(phase: 0, locale: locale), at: " \u{00B7} ")
        guard table.settings.kind == .rings else { return PadSentence(.empty, headline.title, detail: headline.detail) }
        if calibration == nil { return PadSentence(.empty, "The pattern has no scale", detail: "Its rings are compared with the calculated ones once it has one.") }
        let telling = match.telling.count
        let beyond = match.beyond.count
        let past = beyond == 0 ? nil : "\(beyond) fitted \(beyond == 1 ? "ring lies" : "rings lie") past q max and \(beyond == 1 ? "is" : "are") not compared."
        guard telling > 0 else {
            if let past { return PadSentence(.empty, headline.title, detail: past + " Raise q max.") }
            return PadSentence(.empty, headline.title, detail: match.rings.isEmpty ? "Fit rings in Calibrate to compare them with the calculated ones."
                : "The one fitted ring set the scale. Fit another to compare the pattern with \(headline.title).")
        }
        func counted(_ phase: Int) -> String { "\(match.count(phase: phase)) of \(telling)" }
        let title = "\(counted(0)) fitted \(telling == 1 ? "ring lies" : "rings lie") on \(table.phases[0].name)"
        let others = table.phases.indices.dropFirst().map { "\(table.phases[$0].name): \(counted($0))." }
        let scale = match.rings.first(where: \.isScale).map { "Ring \($0.number) set the scale and is not counted." }
        return PadSentence(match.count(phase: 0) == telling ? .result : .check, title,
                           detail: (others + [past, scale].compactMap(\.self)).joined(separator: " ").nonEmpty ?? headline.detail)
    }
}

nonisolated extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

nonisolated extension DiffractionCalibration {
    /// The radius (px) a ring of `q` has: the inverse of `q(radius:)`.
    func radius(q: Double) -> Double {
        if let ring { return RingScale.radius(q: q, calibration: ring) }
        return deltaQ > 0 ? q / deltaQ : .nan
    }
}

enum PadPowderWords {
    static func said(_ row: PowderRow, _ match: PadPowderMatch) -> PadSentence {
        let table = match.table
        var parts = [table.positionText(row.position, locale: UnitDisplay.reader), "intensity \(UnitDisplay.fixed(row.intensity, places: 0)) of 100"]
        if let ring = match.ring(on: row) {
            let percent = 100 * (ring.q - row.position) / row.position
            parts.append("ring \(ring.number) lies \(percent < 0 ? "\u{2212}" : "+")\(UnitDisplay.fixed(abs(percent), places: 2)) % from it")
        }
        if row.isOverlapped { parts.append("together with \(row.overlaps.joined(separator: ", "))") }
        return PadSentence(.result, "\(row.phase) \(row.hkl): d = \(PadPatternFormat.spacing(row.d))", detail: "Calculated: " + parts.joined(separator: ", "),
                           spokenTitle: DiffractionPowderText.spoken(row, table: table))
    }
}

struct PadPowderSettings: View {
    let room: PadImages
    let page: PadPatternPage
    let phases: PadPhaseSheets

    private static let degrees = FloatingPointFormatStyle<Double>.number.grouping(.never).precision(.fractionLength(0...2))
    private static let reach = FloatingPointFormatStyle<Double>.number.grouping(.never).precision(.fractionLength(0...3))

    var body: some View {
        InspectorSection("Phase") {
            PadIndexPhaseRows(page: page, phases: phases, standardNote: "The standard \(page.analysis.standard.name), until you choose the crystal.")
        }
        InspectorSection("Powder Pattern") { rows }
        PadContrastSection(presentation: page.view.presentation)
        PadPatternFileSection(room: room, page: page)
    }

    @ViewBuilder private var rows: some View {
        let powder = page.powder, settings = powder.settings
        InspectorRow("Pattern") {
            Picker("Pattern", selection: Binding(get: { settings.kind }, set: { kind in page.setPowder { $0.setKind(kind) } })) {
                Text("Electron rings").tag(PowderKind.rings)
                Text("X-ray").tag(PowderKind.xray)
            }
            .labelsHidden()
            .fixedSize()
            .accessibilityIdentifier("pad.pattern.powder.kind")
        }
        if settings.kind == .xray {
            InspectorRow("Radiation") {
                Picker("Radiation", selection: Binding(get: { settings.radiation.name ?? "" }, set: { name in
                    if let line = XRayRadiation.named(name) { page.setPowder { $0.setRadiation(line) } }
                })) {
                    ForEach(XRayRadiation.pymatgenLines, id: \.self) { Text(PowderTable.radiationName($0)).tag($0.name ?? "") }
                }
                .labelsHidden()
                .fixedSize()
                .accessibilityIdentifier("pad.pattern.powder.radiation")
            }
            field("2θ from", settings.twoThetaFrom, Self.degrees, "°", id: "from") { page.setPowderRange(from: $0, to: settings.twoThetaTo) }
            field("2θ to", settings.twoThetaTo, Self.degrees, "°", id: "to") { page.setPowderRange(from: settings.twoThetaFrom, to: $0) }
        } else {
            field("q max", settings.ringReach, Self.reach, "Å⁻¹", id: "reach") { page.setPowderReach($0) }
        }
        InspectorRow("Compare with") {
            Picker("Compare with", selection: Binding(get: { powder.compareWith ?? "" }, set: { name in
                page.setPowder(.changeComparedPhase) { $0.setCompareWith(name.nonEmpty) }
            })) {
                Text("None").tag("")
                ForEach(DiffractionPowderSection.comparable(for: page.item, openItems: room.items), id: \.name) { Text($0.name).tag($0.name) }
            }
            .labelsHidden()
            .fixedSize()
            .accessibilityIdentifier("pad.pattern.powder.compare")
        }
        if powder.compareWith != nil {
            InspectorSwitchRow("Mark overlaps", isOn: Binding(get: { settings.markOverlaps }, set: { isOn in page.setPowder { $0.setMarkOverlaps(isOn) } }))
                .accessibilityIdentifier("pad.pattern.powder.overlaps")
        }
        InspectorNote(DiffractionPaneWords.powderDisclaimer)
    }

    private func field(_ title: String, _ value: Double, _ format: FloatingPointFormatStyle<Double>, _ unit: String, id: String,
                       commit: @escaping (Double) -> Void) -> some View {
        InspectorRow(title) {
            OptionalNumericField(title: title, value: value, format: format, unit: unit, onCommit: commit)
                .keyboardType(.decimalPad)
                .accessibilityIdentifier("pad.pattern.powder.\(id)")
        }
    }
}

/// The calculated peaks, strongest first as on the Mac, each with the fitted ring that lies on it.
struct PadPowderTable: View {
    let page: PadPatternPage
    let match: PadPowderMatch
    @Environment(\.dynamicTypeSize) private var textSize

    private typealias Column = DiffractionPowderPeakFormat.Column

    var body: some View {
        let table = match.table, locale = UnitDisplay.reader
        let titles = ["Peak"] + [Column.d, .position].map { $0.title(table) } + ["Intensity"] + (match.rings.isEmpty ? [] : ["Fitted ring"])
            + (table.rows.contains { $0.isDiagnostic || $0.isOverlapped } ? ["Marks"] : [])
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(table.phases.indices, id: \.self) { index in
                        Text(table.headline(phase: index, locale: locale))
                        if let marks = table.marksSentence(phase: index, locale: locale) { Text(marks).foregroundStyle(.padSecondary) }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
                if !textSize.isAccessibilitySize {
                    PadPatternColumns(words: titles)
                        .foregroundStyle(.padSecondary)
                        .padding(.bottom, 4)
                        .accessibilityHidden(true)
                }
                ForEach(DiffractionPowderPeakFormat.ordered(table)) { row in
                    let isSelected = page.powderPeakID == row.id, cells = Array(cells(row, titles: titles))
                    PadPatternRow(isSelected: isSelected, cells: cells, titles: titles, heading: cells[0], spoken: DiffractionPowderText.spoken(row, table: table)) {
                        page.selectPowderPeak(isSelected ? nil : row.id)
                    }
                    .accessibilityIdentifier("pad.pattern.powder.row.\(row.id)")
                }
            }
        }
        .font(.subheadline.monospacedDigit())
    }

    private func cells(_ row: PowderRow, titles: [String]) -> [String] {
        func cell(_ column: Column) -> String { DiffractionPowderPeakFormat.cell(column, row, table: match.table) }
        var cells = ["\(row.phase) \(row.hkl)", cell(.d), cell(.position), cell(.intensity)]
        if titles.contains("Fitted ring") { cells.append(match.ring(on: row).map { "Ring \($0.number)" } ?? "") }
        if titles.contains("Marks") { cells.append(cell(.marks)) }
        return cells
    }
}
