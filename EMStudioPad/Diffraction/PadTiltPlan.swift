//
//  PadTiltPlan.swift
//  Role: the Tilt Plan step on iPad: what it says, and the holder's settings. The plan, its sentences and the calibration of the tilt axis are
//        the Mac's (`DiffractionHolder`, `TiltPlanning`).
//

import DiffractoGeometry
import Foundation
import ShellInspector
import ShellPad
import ShellUndo
import SwiftUI
import TEMCore
import TEMSession

nonisolated enum PadTiltWords {
    /// A sentence of the Mac's in two: its first statement in bold, the rest under it.
    static func parts(_ text: String, at separator: String) -> (title: String, detail: String?) {
        guard let cut = text.range(of: separator) else { return (text.withoutStop, nil) }
        let rest = String(text[cut.upperBound...])
        return (String(text[..<cut.lowerBound]).withoutStop, rest.isEmpty ? nil : rest.uppercasedFirst)
    }

    /// Where the tilt axis comes from. The Mac's sentence knows only a calibrated one.
    static func axis(_ plan: TiltPlan) -> String {
        guard plan.holder.calibration == nil, let axis = plan.holder.axisAngleDeg else { return plan.calibrationSentence }
        return "Tilt axis typed: \(UnitDisplay.number(axis))° in the pattern. \(TiltPlanning.betaSenseSentence(plan.holder))"
    }

    /// "+24.1°", with the reader's decimal sign and a true minus.
    static func tilt(_ degrees: Double) -> String {
        let text = UnitDisplay.fixed(abs(degrees), places: 1)
        return (degrees < 0 && text != UnitDisplay.fixed(0, places: 1) ? "\u{2212}" : "+") + text + "°"
    }
}

nonisolated extension String {
    var withoutStop: String { hasSuffix(".") ? String(dropLast()) : self }
}

extension PadPatternPage {
    var holder: DiffractionHolder { item.diffractionHolder }
    /// The zone axes and the tilts to them; nil before Index found an orientation.
    var tiltPlan: TiltPlan? { image.flatMap { holder.plan(analysis: analysis, image: $0) } }

    func setHolder(_ name: UndoName, _ body: (DiffractionHolder) -> Void) {
        goOn()
        holder.steps.perform(name, in: stepsUndoManager, body)
    }

    /// The other open patterns of this crystal that Index found an orientation for: each can calibrate the tilt axis.
    func tiltPartners(in items: OpenItems) -> [OpenItem] {
        items.items.filter { $0.id != item.id && $0.diffraction.indexOutcome?.orientation != nil && $0.diffraction.crystal.name == analysis.crystal.name }
    }

    /// The pattern the axis is calibrated from: the one chosen, or the only one there is.
    func tiltPartner(in items: OpenItems) -> OpenItem? {
        let partners = tiltPartners(in: items)
        return partners.first { $0.id == tiltPartnerID } ?? (partners.count == 1 ? partners[0] : nil)
    }

    func calibrateTiltAxis(from other: OpenItem) {
        setHolder(.calibrateTiltAxis) {
            $0.calibrate(analysis: analysis, other: other.diffraction, otherHolder: other.diffractionHolder,
                         otherName: other.session.image?.fileName ?? other.url.lastPathComponent)
        }
        // Said until the person goes on: the holder keeps it until an axis is found.
        if let why = holder.calibrationRefusal { refuse("The tilt axis was not calibrated", why) }
    }

    func setLimits(alpha: Double, beta: Double) {
        guard (0.0 ... 90).contains(alpha), (0.0 ... 90).contains(beta), alpha > 0, beta > 0 else {
            return refuse("Limit not set", "It must be more than 0° and at most 90°.")
        }
        setHolder(.changeTiltLimit) { $0.setLimits(alphaDeg: alpha, betaDeg: beta) }
    }

    /// Why the tilts to the zone axes are to be looked at before they are used: they follow from Index's answer.
    private var tiltDoubt: String? {
        if indexIsOutdated || !otherFrames.isEmpty { return "The pattern changed since Index: index it again." }
        return analysis.indexOutcome.map(PadIndexWords.isDoubtful) == true ? "Check Index\u{2019}s answer first." : nil
    }

    var tiltSentence: PadSentence {
        if let refusal { return PadSentence(.check, refusal.title, detail: refusal.reason.asSentence) }
        guard let plan = tiltPlan else {
            let words = PadTiltWords.parts(DiffractionPaneWords.mapBlocker, at: ": ")
            return PadSentence(.empty, words.title, detail: words.detail)
        }
        func with(_ detail: String?) -> String { [detail, tiltDoubt].compactMap(\.self).joined(separator: " ") }
        guard let uvw = holder.selected, let row = plan.row(uvw) else {
            return PadSentence(tiltDoubt == nil ? .empty : .check, "Touch a zone axis", detail: with(PadTiltWords.axis(plan)))
        }
        let words = PadTiltWords.parts(plan.sentence(for: row), at: ". ")
        return PadSentence(tiltDoubt == nil && row.reachable != false ? .result : .check, words.title, detail: with(words.detail))
    }
}

struct PadTiltSettings: View {
    let room: PadImages
    let page: PadPatternPage
    static let axisID = "Tilt Axis"

    private static let degrees = FloatingPointFormatStyle<Double>.number.grouping(.never).precision(.fractionLength(0...2))

    var body: some View {
        let holder = page.holder, settings = holder.settings
        InspectorSection("Stage at This Pattern") {
            angle("α", settings.alphaDeg, id: "alpha") { alpha in page.setHolder(.changeStageTilt) { $0.setTilts(alphaDeg: alpha, betaDeg: settings.betaDeg) } }
            angle("β", settings.betaDeg, id: "beta") { beta in page.setHolder(.changeStageTilt) { $0.setTilts(alphaDeg: settings.alphaDeg, betaDeg: beta) } }
            InspectorNote(settings.source == .file ? "α and β from the file\u{2019}s stage readout."
                : settings.alphaDeg == 0 && settings.betaDeg == 0 ? "Type the stage\u{2019}s tilts at this pattern." : "α and β typed.")
        }
        InspectorSection("Tilt Axis") { axis(settings) }.id(Self.axisID)
        InspectorSection("Holder\u{2019}s Range") {
            angle("α limit", settings.alphaLimitDeg, id: "alphaLimit") { page.setLimits(alpha: $0, beta: settings.betaLimitDeg) }
            angle("β limit", settings.betaLimitDeg, id: "betaLimit") { page.setLimits(alpha: settings.alphaLimitDeg, beta: $0) }
            InspectorNote("How far the holder tilts either way.")
        }
        PadPatternFileSection(room: room, page: page)
    }

    /// The decimal pad has no minus.
    private func angle(_ title: String, _ value: Double?, id: String, prompt: String = "Not set", commit: @escaping (Double) -> Void) -> some View {
        InspectorRow(title) {
            OptionalNumericField(title: title, value: value, format: Self.degrees, unit: "°", prompt: prompt, onCommit: commit)
                .keyboardType(.numbersAndPunctuation)
                .accessibilityIdentifier("pad.pattern.tilt.\(id)")
        }
    }

    @ViewBuilder
    private func axis(_ settings: HolderSettings) -> some View {
        let partners = page.tiltPartners(in: room.items)
        angle("Axis in the pattern", settings.axisAngleDeg, id: "axis", prompt: "Not calibrated") { degrees in
            page.setHolder(.changeTiltAxis) { $0.setAxis(degrees: degrees) }
        }
        InspectorRow("β sense") {
            Picker("β sense", selection: Binding(get: { settings.betaSenseSetting }, set: { sense in page.setHolder(.changeBetaSense) { $0.setBetaSense(sense) } })) {
                Text(DiffractionHolderSection.foundLabel(settings)).tag(DoubleTiltHolder.BetaSense?.none)
                Text("Positive").tag(Optional(DoubleTiltHolder.BetaSense.positive))
                Text("Reversed").tag(Optional(DoubleTiltHolder.BetaSense.negative))
            }
            .labelsHidden()
            .fixedSize()
            .accessibilityIdentifier("pad.pattern.tilt.betaSense")
        }
        if partners.isEmpty {
            InspectorNote("To calibrate the axis, open and index a second pattern of this crystal at another tilt, 10° or more away.")
        } else {
            InspectorRow("Second pattern") {
                Picker("Second pattern", selection: Binding(get: { page.tiltPartner(in: room.items)?.id }, set: { page.tiltPartnerID = $0 })) {
                    Text("None").tag(OpenItem.ID?.none)
                    ForEach(partners, id: \.id) { Text($0.session.image?.fileName ?? $0.url.lastPathComponent).tag(Optional($0.id)) }
                }
                .labelsHidden()
                .fixedSize()
                .accessibilityIdentifier("pad.pattern.tilt.partner")
            }
        }
        if settings.axisAngleDeg != nil {
            InspectorActionRow {
                Button("Clear Tilt Axis") { page.setHolder(.clearTiltAxis) { $0.forgetAxis() } }
                    .accessibilityIdentifier("pad.pattern.tilt.clear")
            }
        }
    }
}

/// The zone axes near the beam, nearest first, with the tilts that bring them on once the axis is known.
struct PadTiltTable: View {
    let page: PadPatternPage
    @Environment(\.dynamicTypeSize) private var textSize

    private static let titles = ["Zone axis", "From the beam", "α", "β", "In range"]

    var body: some View {
        if let plan = page.tiltPlan {
            let isCalibrated = plan.holder.axisAngleDeg != nil, titles = isCalibrated ? Self.titles : Array(Self.titles.prefix(2))
            ScrollViewReader { list in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if !textSize.isAccessibilitySize {
                            PadPatternColumns(words: titles)
                                .foregroundStyle(.padSecondary)
                                .padding(.bottom, 4)
                                .accessibilityHidden(true)
                        }
                        ForEach(plan.rows) { line($0, titles: titles) }
                    }
                }
                .onChange(of: page.holder.selected, initial: true) { _, uvw in
                    // One touched on the map comes into view.
                    if let uvw { list.scrollTo(TiltPlanning.zoneText(uvw)) }
                }
            }
            .font(.subheadline.monospacedDigit())
        }
    }

    private func line(_ row: TiltListRow, titles: [String]) -> some View {
        let isSelected = page.holder.selected == row.uvw, cells = Array(Self.cells(row).prefix(titles.count))
        return PadPatternRow(isSelected: isSelected, cells: cells, titles: titles, heading: row.id, spoken: Self.spoken(row)) {
            page.selectZoneAxis(isSelected ? nil : row.uvw)
        }
        .accessibilityIdentifier("pad.pattern.tilt.row.\(row.id)")
    }

    static func cells(_ row: TiltListRow) -> [String] {
        [row.id, DiffractionZoneAxisMapText.angle(row), row.target.map { PadTiltWords.tilt($0.alpha) } ?? UnitDisplay.noValue,
         row.target.map { PadTiltWords.tilt($0.beta) } ?? UnitDisplay.noValue, row.reachable.map { $0 ? "Yes" : "No" } ?? UnitDisplay.noValue]
    }

    private static func spoken(_ row: TiltListRow) -> String {
        ["Zone axis \(row.id)", "\(DiffractionZoneAxisMapText.angle(row)) from the beam", DiffractionZoneAxisMapText.tilts(row)].compactMap(\.self).joined(separator: ", ")
    }
}

/// A row of the tray's tables: in columns, or at the accessibility sizes one line for each value under the row's name.
struct PadPatternRow: View {
    let isSelected: Bool
    let cells: [String]
    let titles: [String]
    let heading: String
    let spoken: String
    let press: () -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        Button(action: press) {
            Group {
                if textSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(heading).fontWeight(.semibold)
                        ForEach(Array(zip(titles, cells)).dropFirst().filter { !$0.1.isEmpty && $0.1 != UnitDisplay.noValue }, id: \.0) { Text("\($0) \($1)") }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                } else {
                    PadPatternColumns(words: cells)
                }
            }
            .padding(.vertical, 4)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background(isSelected ? AnyShapeStyle(.tint.opacity(0.25)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, press)
    }
}
