//
//  PadEELSResults.swift
//  Role: what the EELS room says and lists on iPad: the bottom line's sentence, and in the tray the thickness, a row per fitted edge, the regions
//        and what the fit says about itself. The numbers and their words are the Mac's (`EELSRoomFormat`); iPad's `Table` hides columns in a
//        narrow window, so the rows are the tray's own.
//

import ShellInspector
import ShellPad
import ShellSpectroscopy
import SpectroEELS
import SwiftUI
import TEMCore
import TEMSession

struct PadEELSResults: View {
    let session: EELSSession
    /// Grows with the text, so a number never runs into the next column; the table scrolls sideways where the tray is narrower.
    @ScaledMetric(relativeTo: .body) private var leastWidth: CGFloat = 480

    var body: some View {
        let rows = session.resultRows, regions = session.pinRows.count
        let lambda = EELSRoomFormat.lambdaSource(session.meanFreePath, locale: UnitDisplay.reader)
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(EELSRoomFormat.resultsHeader(region: session.selectedRegionName, lambdaNM: session.map?.meanFreePathNM, lambdaSource: lambda, onlyCoreLoss: session.onlyCoreLoss))
                    .font(.headline)
                Text(EELSRoomFormat.thicknessLine(session.plot?.thickness, lambdaNM: session.map?.meanFreePathNM, lambdaSource: lambda, onlyCoreLoss: session.onlyCoreLoss))
                    .monospacedDigit()
                    .accessibilityIdentifier("eels.thicknessLine")
                if let warning = session.plot?.thicknessWarning { InspectorWarning(warning) }
            }
            .padding(.horizontal, 12)
            if !rows.isEmpty { edges(rows) }
            if regions > 0 {
                Text("Regions").font(.headline).padding(.horizontal, 12)
                EELSRegionsTable(session: session).frame(height: min(CGFloat(regions) * 30 + 70, 260))
            }
            if session.model != nil {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(session.fitNotes, id: \.self) { InspectorWarning($0) }
                    if let quality = session.resultQuality { Text("Fit · " + EELSRoomFormat.fitQualityText(quality)).font(.subheadline.weight(.semibold)) }
                    if let exponents = EELSRoomFormat.exponentsLine(rows) { InspectorNote(exponents) }
                    InspectorNote(session.fitFooter)
                    InspectorNote(EELSLiterature.tooltip)
                }
                .padding(.horizontal, 12)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("eels.results")
    }

    private func edges(_ rows: [EELSEdgeRow]) -> some View {
        ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 0) {
                PadTableColumns(first: 60) { Text("Edge"); Text("I"); Text("at%"); Text("wt%") }.padTableHeader()
                ForEach(rows) { row in
                    PadTableColumns(first: 60) {
                        Text(row.title).fontWeight(.semibold)
                        Text(EELSRoomFormat.intensityText(row))
                        Text(EELSRoomFormat.atomicText(row))
                        Text(EELSRoomFormat.weightText(row))
                    }
                    .padTableRow(isSelected: false)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(row.title)
                    .accessibilityValue("intensity \(EELSRoomFormat.intensityText(row)), \(EELSRoomFormat.atomicText(row)) atomic percent, \(EELSRoomFormat.weightText(row)) weight percent")
                    .accessibilityIdentifier("pad.eels.row.\(row.id)")
                }
            }
            .containerRelativeFrame(.horizontal, alignment: .leading) { width, _ in max(width, leastWidth) }
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .accessibilityIdentifier("eels.results.table")
    }
}

extension PadEELS {
    /// The bottom line for the room as it is.
    var sentence: PadSentence {
        let region = session.selectedRegionName
        if session.isOpening { return PadSentence(.working(nil), "Opening the file") }
        if session.isComputing { return PadSentence(.working(session.progress > 0 ? min(session.progress, 1) : nil), EELSStage.spinnerLabel(session.computingStage)) }
        if step != .edges, state.tool != .pointer { return PadSentence(.empty, state.tool.hint) }
        if let failure = session.failure ?? session.fitRefusal { return .check(failure) }
        switch step {
        case .thickness:
            let line = EELSRoomFormat.thicknessLine(session.plot?.thickness, lambdaNM: session.map?.meanFreePathNM,
                                                    lambdaSource: EELSRoomFormat.lambdaSource(session.meanFreePath, locale: UnitDisplay.reader), onlyCoreLoss: session.onlyCoreLoss)
            if session.plot?.thickness == nil { return PadSentence(.empty, line) }
            if session.thicknessState == .stale { return PadSentence(.check, "\(region): \(line)", detail: "The settings changed since. Run maps it again.") }
            return PadSentence(session.plot?.thicknessWarning == nil ? .result : .check, "\(region): \(line)", detail: session.plot?.thicknessWarning)
        case .edges:
            if session.workingCoreLoss == nil { return PadSentence(.empty, "This file holds no core loss") }
            if session.pickedEdges.isEmpty { return PadSentence(.empty, "Choose the elements to quantify", detail: "They are in the periodic table under Settings.") }
            return composition ?? unfitted
        case .fit: return composition ?? (session.isFittingSelectedRegion ? PadSentence(.working(nil), EELSRoomFormat.fittingLine(region: region)) : unfitted)
        }
    }

    /// What was picked, and what a fit still needs.
    private var unfitted: PadSentence {
        if session.pickedEdges.isEmpty { return PadSentence(.empty, "Choose the elements to quantify", detail: "They are under Edges.") }
        let edges = session.pickedEdges.map(EELSFitCompute.title).joined(separator: ", ")
        if let blocker = session.fitBlockerBeforeDeconvolution { return PadSentence(.check, edges, detail: blocker) }
        return PadSentence(.empty, "\(edges) picked", detail: "Run fits them.")
    }

    private var composition: PadSentence? {
        let rows = session.resultRows, region = session.selectedRegionName
        guard session.model != nil, !rows.isEmpty else { return nil }
        let isStale = session.fitState == .stale
        let doubt = isStale ? "The edges or the settings changed since this fit. Run fits again." : session.fitNotes.first
        let status: PadSentence.Status = doubt == nil ? .result : .check
        let shares = rows.filter { $0.atomicPercent != nil }
        guard !shares.isEmpty else {
            let row = rows[0]
            return PadSentence(status, "\(region): \(row.title) intensity \(EELSRoomFormat.intensityText(row))", detail: doubt ?? row.unavailable ?? row.atomicUnavailable)
        }
        let named = shares.prefix(3).map { "\($0.title) \(EELSRoomFormat.atomicText($0))" }.joined(separator: ", ") + " at%"
        return PadSentence(status, "\(region): \(named)" + (shares.count > 3 ? " and \(shares.count - 3) more" : ""),
                           detail: doubt ?? session.resultQuality.map { EELSRoomFormat.fitQualitySummary($0) })
    }
}
